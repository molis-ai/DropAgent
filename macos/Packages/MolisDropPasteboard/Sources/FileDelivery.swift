import MolisDropShelf
import Foundation
import os

extension PasteboardService {
    static func isAvailable(_ item: Item) -> Bool {
        guard item.status != .running else { return false }
        if let output = item.output, item.status == .done || item.status == .failed {
            return readable(output, regular: true)
        }
        guard !item.parts.isEmpty else { return false }
        return item.parts.allSatisfy { readable($0.url) }
    }

    private static func readable(_ url: URL, regular: Bool = false) -> Bool {
        guard url.isFileURL, FileManager.default.isReadableFile(atPath: url.path),
              let info = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]),
              info.isSymbolicLink != true else { return false }
        return info.isRegularFile == true || (!regular && info.isDirectory == true)
    }

    static func safeName(_ name: String) -> Bool {
        !["", ".", ".."].contains(name) && !name.contains("/") && !name.utf8.contains(0)
    }

    static func uniqueName(_ name: String, among names: [String]) -> String {
        let used = Set(names.map { $0.lowercased() })
        if !used.contains(name.lowercased()) { return name }
        let ext = (name as NSString).pathExtension
        let suffix = ext.isEmpty ? "" : "." + ext
        var stem = String(name.dropLast(suffix.count))
        var index = 2
        while true {
            let tail = " \(index)" + suffix
            while !stem.isEmpty && stem.utf8.count + tail.utf8.count > 255 { stem.removeLast() }
            let candidate = stem + tail
            if !used.contains(candidate.lowercased()) { return candidate }
            index += 1
        }
    }

    // Receivers can request files after the drag ends. Give every drag its own
    // version and prune only old, app-created folders on the next use.
    private static let lastSweep = OSAllocatedUnfairLock(initialState: Date.distantPast)

    private static func sweepIfNeeded(_ root: URL) {
        let now = Date()
        let due = lastSweep.withLock { last in
            guard now.timeIntervalSince(last) >= 86_400 else { return false }
            last = now
            return true
        }
        guard due else { return }
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            let keys: Set<URLResourceKey> = [.creationDateKey, .isDirectoryKey, .isSymbolicLinkKey]
            guard (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                  let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys)) else { return }
            let cutoff = now.addingTimeInterval(-2 * 86_400)
            for child in children where UUID(uuidString: child.lastPathComponent) != nil {
                guard let info = try? child.resourceValues(forKeys: keys),
                      info.isDirectory == true, info.isSymbolicLink == false,
                      let created = info.creationDate, created < cutoff else { continue }
                try? fm.removeItem(at: child)
            }
        }
    }

    public static func temporaryFolder() throws -> URL {
        let fm = FileManager.default
        // FileManager.temporaryDirectory on macOS can ignore a process TMPDIR.
        // A dedicated workspace must never read or prune the normal transfer pool.
        let env = ProcessInfo.processInfo.environment
        let path = [env["MOLIS_DROP_ROOT"], env["DROPAGENT_ROOT"]].compactMap { $0 }.first { !$0.isEmpty }
        let override = path.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
        let root = (override ?? fm.temporaryDirectory).appendingPathComponent("molis-drop-Transfers", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let info = try root.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard info.isDirectory == true, info.isSymbolicLink == false else { throw CocoaError(.fileWriteNoPermission) }
        if override == nil { sweepIfNeeded(root) }
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return folder
    }

    static func copyToTemporaryFolder(_ url: URL, name: String) throws -> URL {
        let folder = try temporaryFolder()
        do {
            let dest = folder.appendingPathComponent(name)
            try FileManager.default.copyItem(at: url, to: dest)
            return dest
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// Each result is a file. Never replace a destination, even if another
    /// application claimed the same name after the directory was listed.
    public static func saveResults(_ records: [ResultRecord], to directory: URL) throws -> [URL] {
        guard !records.isEmpty, directory.isFileURL else { throw CocoaError(.fileNoSuchFile) }
        let files = try records.map { record -> (URL, String) in
            guard let output = record.output, safeName(record.title), readable(output, regular: true)
            else { throw CocoaError(.fileReadNoSuchFile) }
            return (output, record.title)
        }
        let fm = FileManager.default
        var names = [String]()
        var saved = [URL]()
        for (source, title) in files {
            while true {
                let name = uniqueName(title, among: names)
                let target = directory.appendingPathComponent(name)
                do {
                    try fm.copyItem(at: source, to: target)
                    names.append(name)
                    saved.append(target)
                    break
                } catch CocoaError.fileWriteFileExists {
                    names.append(name)
                }
            }
        }
        return saved
    }
}
