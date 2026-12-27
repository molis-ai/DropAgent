import Darwin
import Foundation
import os

// One owner for launch, cancellation and both pipe readers. Never wait for
// process exit before draining stderr, or for EOF from a surviving grandchild.
final class AgentProcess: Sendable {
    struct Output: Sendable {
        var stdout = Data()
        var stderr = Data()
        var overflow = false
        var status: Int32 = 0
    }

    private final class Invocation: Sendable {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        func cancel() { cancelled.withLock { $0 = true } }
    }

    private let active = OSAllocatedUnfairLock<Invocation?>(initialState: nil)
    private let timeout: TimeInterval

    init(timeout: TimeInterval = 300) { self.timeout = timeout }

    func cancel() { active.withLock { $0 }?.cancel() }

    func run(executable: URL, arguments: [String], cwd: URL, environment: [String: String],
             onLine: (@Sendable (Data) -> Void)? = nil) async throws -> Output {
        let invocation = Invocation()
        guard active.withLock({ running in
            guard running == nil else { return false }
            running = invocation
            return true
        }) else { throw AgentError.busy }
        defer { active.withLock { $0 = nil } }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async { [timeout] in
                    continuation.resume(with: Result {
                        try Self.collect(executable: executable, arguments: arguments, cwd: cwd,
                                         environment: environment, invocation: invocation,
                                         timeout: timeout, onLine: onLine)
                    })
                }
            }
        } onCancel: { invocation.cancel() }
    }

    static func answerFile(_ url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .linkCountKey]),
              values.isRegularFile == true, values.isSymbolicLink != true, values.linkCount == 1,
              (values.fileSize ?? .max) <= 16_777_216 else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    static func help(at executable: URL, arguments: [String], manualRetry: Bool = false) -> String {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("molis-drop-help-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: dir) }
            var env = InteractiveLaunch.processEnvironmentMap(executable: executable)
            env["HOME"] = dir.path
            // Only a deliberate retry gets a longer cold start budget. Neither
            // an unsuccessful command nor a warning grants a runtime capability.
            let data = try collect(executable: executable, arguments: arguments, cwd: dir, environment: env,
                                   invocation: Invocation(), timeout: manualRetry ? 24 : 8, onLine: nil, probe: true)
            guard data.status == 0, !data.overflow else { return "" }
            let help = String(decoding: data.stdout, as: UTF8.self)
            if !help.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return help }
            // Some tools use stderr even for successful help requests.
            return String(decoding: data.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch { return "" }
    }

    private static func collect(executable: URL, arguments: [String], cwd: URL, environment: [String: String],
                                invocation: Invocation, timeout: TimeInterval,
                                onLine: (@Sendable (Data) -> Void)?, probe: Bool = false) throws -> Output {
        guard !invocation.cancelled.withLock({ $0 }) else { throw AgentError.cancelled }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = cwd
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let pid = process.processIdentifier
        // Record group ownership while the launcher exists. After it exits,
        // getpgid(pid) cannot tell us about a worker that ignored SIGTERM.
        let ownsGroup = pid > 1 && pid != getpgrp() && getpgid(pid) == pid
        let readers = [out.fileHandleForReading, err.fileHandleForReading]
        defer { for handle in readers { try? handle.close() } }
        var descriptors = readers.map { pollfd(fd: $0.fileDescriptor, events: Int16(POLLIN), revents: 0) }
        var output = Output()
        let start = ProcessInfo.processInfo.systemUptime
        var lastActivity = start
        var exitedAt: TimeInterval?
        var stoppedAt: TimeInterval?
        var termination: AgentError?
        var pending = Data()
        var bytes = [UInt8](repeating: 0, count: 32_768)
        let limit = probe ? 1_048_576 : 16_777_216
        while true {
            let now = ProcessInfo.processInfo.systemUptime
            if process.isRunning {
                if termination == nil {
                    if invocation.cancelled.withLock({ $0 }) { termination = .cancelled }
                    else if now - lastActivity >= timeout || now - start >= (probe ? timeout : 1_800) { termination = .timedOut }
                }
                if termination != nil, pid > 1 {
                    let target = ownsGroup ? -pid : pid
                    if let stoppedAt {
                        if now - stoppedAt > 0.75 { kill(target, SIGKILL) }
                    } else {
                        stoppedAt = now
                        kill(target, SIGTERM)
                    }
                }
            }
            let running = process.isRunning
            if !running {
                if let exitedAt, now - exitedAt > 0.5 { break }
                if exitedAt == nil { exitedAt = now }
            }
            let available = poll(&descriptors, 2, running ? 100 : 0)
            if available <= 0 {
                if !running { break }
                continue
            }
            for i in descriptors.indices where descriptors[i].revents != 0 {
                let count = Darwin.read(descriptors[i].fd, &bytes, bytes.count)
                guard count > 0 else { descriptors[i].fd = -1; continue }
                lastActivity = now
                if i == 1 {
                    output.stderr.append(contentsOf: bytes.prefix(min(count, 262_144 - output.stderr.count)))
                    continue
                }
                if output.stdout.count + count > limit { output.overflow = true }
                output.stdout.append(contentsOf: bytes.prefix(min(count, limit - output.stdout.count)))
                if let onLine {
                    pending.append(contentsOf: bytes.prefix(count))
                    while let newline = pending.firstIndex(of: 10) {
                        onLine(Data(pending[..<newline]))
                        pending.removeSubrange(...newline)
                    }
                    if pending.count > 1_048_576 { pending.removeAll() }
                }
            }
        }
        // Non-interactive commands own only this invocation. A launcher can
        // exit first, leaving workers alive or still writing to the workspace.
        // Never target the app's process group, a shared shell or another CLI.
        if ownsGroup && kill(-pid, 0) == 0 {
            let grace = stoppedAt ?? ProcessInfo.processInfo.systemUptime
            if stoppedAt == nil { kill(-pid, SIGTERM) }
            while kill(-pid, 0) == 0 {
                if ProcessInfo.processInfo.systemUptime - grace >= 0.75 {
                    kill(-pid, SIGKILL)
                    break
                }
                usleep(20_000)
            }
        }
        if let termination { throw termination }
        if invocation.cancelled.withLock({ $0 }) { throw AgentError.cancelled }
        if !pending.isEmpty { onLine?(pending) }
        output.status = process.terminationStatus
        return output
    }
}
