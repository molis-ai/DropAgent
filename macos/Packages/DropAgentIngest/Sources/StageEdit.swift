import DropAgentShelf
import Foundation

public enum StageEditError: Error, Equatable, Sendable {
    case notOwned
    case notText
}

public enum StageEdit {
    public static let debounceNanos: UInt64 = 400_000_000
    public static let maxBytes = 512 * 1024

    public static let textExtensions: Set<String> = [
        "txt", "md", "markdown", "json",
        "swift", "py", "js", "ts", "mjs", "css",
        "yaml", "yml", "xml", "toml", "ini",
        "rs", "go", "rb", "sh", "zsh",
        "c", "h", "cc", "cpp", "m", "mm",
        "csv", "log",
    ]

    /// A possible target for the view's version check, never a grant to edit.
    public static func textCandidate(_ item: Item) -> URL? {
        guard item.status != .running, item.status != .confirm else { return nil }
        switch item.kind {
        case .image, .pdf, .folder, .url: return nil
        case .web: return item.parts.first { $0.name.lowercased().hasSuffix(".md") }?.url
        case .clip, .markdown, .file:
            return item.output ?? item.parts.first { isListedText($0.url) }?.url
        }
    }

    public static func editableURL(_ item: Item, inboxRoot: URL, jobsRoot: URL) -> URL? {
        guard let url = textCandidate(item) else { return nil }
        return ownedEditableFile(url, inboxRoot: inboxRoot, jobsRoot: jobsRoot)
    }

    public static func read(_ url: URL) -> String {
        if let draft = buffer.queue.sync(execute: { buffer.pending[url]?.text }) { return draft }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    public static func write(_ text: String, to url: URL, inboxRoot: URL, jobsRoot: URL) throws {
        guard isOwned(url, inboxRoot: inboxRoot, jobsRoot: jobsRoot) else {
            throw StageEditError.notOwned
        }
        let parent = url.deletingLastPathComponent()
        guard isOwned(parent, inboxRoot: inboxRoot, jobsRoot: jobsRoot) else {
            throw StageEditError.notOwned
        }
        guard isListedText(url) else { throw StageEditError.notText }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .linkCountKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, values.linkCount == 1 else {
            throw StageEditError.notText
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    public static func schedule(_ text: String, to url: URL, inboxRoot: URL, jobsRoot: URL) {
        buffer.queue.async {
            buffer.pending[url] = Pending(url: url, text: text, inboxRoot: inboxRoot, jobsRoot: jobsRoot)
            buffer.work?.cancel()
            let work = DispatchWorkItem {
                writePending()
            }
            buffer.work = work
            buffer.queue.asyncAfter(
                deadline: .now() + .nanoseconds(Int(debounceNanos)),
                execute: work
            )
        }
    }

    public static func onSaveStateChange(_ action: @escaping @Sendable (Bool) -> Void) {
        buffer.queue.sync { buffer.onState = action }
    }

    @discardableResult
    public static func flush() -> Bool {
        buffer.queue.sync {
            buffer.work?.cancel()
            buffer.work = nil
            writePending()
            return buffer.pending.isEmpty
        }
    }

    /// Called only after an explicit choice of destination. New copies are
    /// verified before removing anything from the retry buffer.
    public static func rescueDrafts(in directory: URL) throws -> URL? {
        try buffer.queue.sync {
            guard !buffer.pending.isEmpty else { return nil }
            let folder = directory.appendingPathComponent("DropAgent Drafts " + UUID().uuidString.prefix(8), isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            for (index, draft) in buffer.pending.values.enumerated() {
                var name = draft.url.lastPathComponent
                while name.utf8.count > 220 { name.removeLast() }
                let dest = folder.appendingPathComponent("\(index + 1) - \(name)")
                let bytes = Data(draft.text.utf8)
                try bytes.write(to: dest, options: .withoutOverwriting)
                guard try Data(contentsOf: dest) == bytes else { throw CocoaError(.fileWriteUnknown) }
            }
            buffer.pending.removeAll()
            buffer.work?.cancel()
            buffer.work = nil
            buffer.onState?(true)
            return folder
        }
    }

    public static func isListedText(_ url: URL) -> Bool {
        if ReadableHTML.isHTMLFile(url) { return false }
        return textExtensions.contains(url.pathExtension.lowercased())
    }

    private static func ownedEditableFile(_ url: URL, inboxRoot: URL, jobsRoot: URL) -> URL? {
        guard isOwned(url, inboxRoot: inboxRoot, jobsRoot: jobsRoot) else { return nil }
        guard isListedText(url) else { return nil }
        guard let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey, .linkCountKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, info.linkCount == 1, (info.fileSize ?? .max) <= maxBytes else {
            return nil
        }
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return nil }
        if data.count > maxBytes { return nil }
        if data.contains(0) { return nil }
        if data.isEmpty { return url }
        guard String(data: data, encoding: .utf8) != nil else { return nil }
        return url
    }

    private static func isOwned(_ url: URL, inboxRoot: URL, jobsRoot: URL) -> Bool {
        OwnedCopy.isInside(url, root: inboxRoot) || OwnedCopy.isInside(url, root: jobsRoot)
    }

    private static func writePending() {
        guard !buffer.pending.isEmpty else { return }
        for pending in buffer.pending.values {
            do {
                try write(pending.text, to: pending.url, inboxRoot: pending.inboxRoot, jobsRoot: pending.jobsRoot)
                buffer.pending[pending.url] = nil
            } catch {
                // Keep this draft even if the user switches editors before retrying.
                continue
            }
        }
        buffer.onState?(buffer.pending.isEmpty)
    }

    private struct Pending {
        var url: URL
        var text: String
        var inboxRoot: URL
        var jobsRoot: URL
    }

    private final class Buffer: @unchecked Sendable {
        let queue = DispatchQueue(label: "local.dropagent.stage-edit")
        var pending: [URL: Pending] = [:]
        var onState: (@Sendable (Bool) -> Void)?
        var work: DispatchWorkItem?
    }

    private static let buffer = Buffer()
}
