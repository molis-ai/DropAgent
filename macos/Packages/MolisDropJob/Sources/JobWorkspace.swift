import MolisDropRuntime
import MolisDropShelf
import Foundation

enum JobWorkspace {
    static func copyRegular(from source: URL, to dest: URL) throws {
        guard try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw JobError.missingItem
        }
        try FileManager.default.copyItem(at: source, to: dest)
        try prepareCopiedTree(at: dest)
    }

    static func prepareCopiedTree(at url: URL) throws {
        let info = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        if info.isSymbolicLink == true {
            try FileManager.default.removeItem(at: url)
            return
        }
        guard info.isDirectory == true else { return }
        for child in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
            try prepareCopiedTree(at: child)
            let name = child.lastPathComponent
            if AgentMaterialName.fileName(name) != name, FileManager.default.fileExists(atPath: child.path) {
                let alias = uniqueURL(in: url, preferredName: name, reserving: "")
                try FileManager.default.moveItem(at: child, to: alias)
            }
        }
    }

    static func freezeReadOnly(at url: URL) throws {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return }
        if isDir.boolValue {
            for child in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
                try freezeReadOnly(at: child)
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: url.path)
        } else {
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        }
    }

    static func forceRemove(_ url: URL) {
        // Only directories need write permission to unlink their children.
        thaw(url)
        try? FileManager.default.removeItem(at: url)
    }

    private static func thaw(_ url: URL) {
        guard let info = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]),
              info.isSymbolicLink != true, info.isDirectory == true else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        for child in children {
            thaw(child)
        }
    }

    static func uniqueURL(in directory: URL, preferredName: String, reserving outputName: String) -> URL {
        var ordinal = 1
        var dest = directory.appendingPathComponent(AgentMaterialName.fileName(preferredName))
        while FileManager.default.fileExists(atPath: dest.path)
            || dest.lastPathComponent.caseInsensitiveCompare(outputName) == .orderedSame {
            ordinal += 1
            dest = directory.appendingPathComponent(AgentMaterialName.fileName(preferredName, ordinal: ordinal))
        }
        return dest
    }

    static func appendEvent(dir: URL, message: String) throws {
        let file = dir.appendingPathComponent("events.jsonl")
        let line = "{\"message\":\(jsonString(message))}\n"
        if FileManager.default.fileExists(atPath: file.path) {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
        } else {
            try Data(line.utf8).write(to: file)
        }
    }

    static func writeManifest(
        dir: URL,
        jobID: JobID,
        recipe: RecipeID,
        agent: String,
        isolation: IsolationGrade,
        outputName: String,
        items: [Item]
    ) throws {
        let listed: [[String: Any]] = items.map { item in
            var row: [String: Any] = [
                "id": item.id.rawValue,
                "title": item.title,
            ]
            if let checksum = item.sourceChecksum {
                row["checksum"] = checksum
            }
            return row
        }
        let payload: [String: Any] = [
            "id": jobID.rawValue,
            "recipe": recipe.rawValue,
            "agent": agent,
            "isolation": isolation.rawValue,
            "output": outputName,
            "items": listed,
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        try data.write(to: dir.appendingPathComponent("manifest.json"))
    }

    private static func jsonString(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }
}
