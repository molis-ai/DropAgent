import Foundation
import os

public protocol CodexExecuting: Sendable {
    func supportsWorkspaceSandbox(at executable: URL) -> Bool
    func exec(executable: URL, request: AgentRunRequest, onEvent: (@Sendable (AgentEvent) -> Void)?) async throws -> AgentRunResult
    func cancel()
}

public final class CodexCLI: CodexExecuting, @unchecked Sendable {
    private let runner: AgentProcess
    private let capabilities = OSAllocatedUnfairLock<[String: (Date?, Bool)]>(initialState: [:])

    public init(timeout: TimeInterval = 300) { runner = AgentProcess(timeout: timeout) }

    public func cancel() { runner.cancel() }

    public func supportsWorkspaceSandbox(at executable: URL) -> Bool {
        let stamp = try? executable.resolvingSymlinksInPath().resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if let cached = capabilities.withLock({ $0[executable.path] }), cached.0 == stamp { return cached.1 }
        let text = AgentProcess.help(at: executable, arguments: ["exec", "--help"])
        let supported = HeadlessCLI.containsFlag(text, "--sandbox") && text.contains("workspace-write")
        if !text.isEmpty { capabilities.withLock { $0[executable.path] = (stamp, supported) } }
        return supported
    }

    public func exec(executable: URL, request: AgentRunRequest, onEvent: (@Sendable (AgentEvent) -> Void)?) async throws -> AgentRunResult {
        let prompt = try String(contentsOf: request.promptFile, encoding: .utf8)
        let events = OSAllocatedUnfairLock<[AgentEvent]>(initialState: [])
        let result = try await runner.run(
            executable: executable, arguments: Self.execArguments(request: request, prompt: prompt),
            cwd: request.workdir, environment: Self.recipeEnvironment(executable: executable)
        ) { line in
            guard let event = CodexJSONL.event(from: line) else { return }
            let changed = events.withLock { items in
                guard items.last != event else { return false }
                if items.count == 256 { items.removeFirst() }
                items.append(event)
                return true
            }
            if changed { onEvent?(event) }
        }
        guard result.status == 0 else {
            let message = PrintCLI.failureMessage(status: result.status, stderr: result.stderr, stdout: result.stdout)
            onEvent?(AgentEvent(message: message))
            throw AgentError.failed(result.status)
        }
        // Events describe progress only. Never manufacture a deliverable from one.
        let last = AgentProcess.answerFile(request.outputFile) ?? ""
        return AgentRunResult(exitCode: result.status, events: events.withLock { $0 }, lastMessage: last)
    }

    public static func recipeEnvironment(executable: URL) -> [String: String] {
        let bin = executable.deletingLastPathComponent().path
        var env: [String: String] = [
            "PATH": "\(bin):/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "LANG": "en_US.UTF-8",
        ]
        if let user = ProcessInfo.processInfo.environment["USER"] {
            env["USER"] = user
        }
        return env
    }

    public static func execArguments(request: AgentRunRequest, prompt: String) -> [String] {
        var arguments = [
            "exec",
            "--ephemeral",
            "--ignore-user-config",
            "--ignore-rules",
            "--skip-git-repo-check",
            "--json",
            "--cd", request.workdir.path,
            "--output-last-message", request.outputFile.path,
        ]
        if request.isolation == .workspace {
            arguments.append(contentsOf: ["--sandbox", "workspace-write"])
            if request.network {
                arguments.append(contentsOf: ["-c", "sandbox_workspace_write.network_access=true"])
            }
        }
        arguments.append(prompt)
        return arguments
    }
}
