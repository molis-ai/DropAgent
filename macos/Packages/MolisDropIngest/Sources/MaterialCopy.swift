import Foundation

enum MaterialCopy {
    static func stripSymlinks(at url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        if values.isSymbolicLink == true {
            try FileManager.default.removeItem(at: url)
            return
        }
        guard values.isDirectory == true else { return }
        let children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        for child in children {
            try stripSymlinks(at: child)
        }
    }
}
