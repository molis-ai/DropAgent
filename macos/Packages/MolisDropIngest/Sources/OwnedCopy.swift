import MolisDropShelf
import Foundation

public enum OwnedCopy {
    public static func isInside(_ url: URL, root: URL) -> Bool {
        let file = url.resolvingSymlinksInPath().standardizedFileURL.path
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        return file.hasPrefix(prefix)
    }

    public static func deleteInboxCopy(_ item: Item, inboxRoot: URL) throws {
        // A workspace can be a folder the user already owns. Never infer that
        // an arbitrary parent of a stored part belongs to molis-drop.
        guard UUID(uuidString: item.id.rawValue) != nil, !item.parts.isEmpty else { return }
        let fm = FileManager.default
        let folder = inboxRoot.appendingPathComponent(item.id.rawValue, isDirectory: true)
        guard fm.fileExists(atPath: folder.path) else { return }
        guard isInside(folder, root: inboxRoot),
              (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              item.parts.allSatisfy({ !fm.fileExists(atPath: $0.url.path) || isInside($0.url, root: folder) })
        else { throw CocoaError(.fileWriteNoPermission) }
        try fm.removeItem(at: folder)
    }
}
