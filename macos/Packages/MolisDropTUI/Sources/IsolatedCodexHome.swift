import Foundation

/// molis-drop-owned Codex home for the in-panel TUI.
/// Copies login only; never copies the user's MCP, hooks, plugins, or config.toml.
public enum IsolatedCodexHome {
    public static func prepare(at home: URL, trusting cwd: URL) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        // Foundation can present /private/tmp as /tmp. The CLI resolves its
        // working directory with realpath. Both spellings refer to this one session.
        let directory = cwd.resolvingSymlinksInPath().path
        guard let canonicalPath = realpath(directory, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(canonicalPath) }
        let paths = Set([directory, String(cString: canonicalPath)])
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let config = try paths.sorted().map { path in
            let quoted = String(decoding: try encoder.encode(path), as: UTF8.self)
            return "[projects.\(quoted)]\ntrust_level = \"trusted\"\n"
        }.joined(separator: "\n")
        try config.write(to: home.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)
    }

    public static func copyLogin(into home: URL) throws {
        try copyLogin(from: userHome(), into: home)
    }

    public static func copyLogin(from userHome: URL, into home: URL) throws {
        let source = userHome.appendingPathComponent("auth.json")
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let dest = home.appendingPathComponent("auth.json")
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: source, to: dest)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dest.path)
    }

    public static func userHome() -> URL {
        if let override = ProcessInfo.processInfo.environment["CODEX_HOME"], override.isEmpty == false {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
    }
}
