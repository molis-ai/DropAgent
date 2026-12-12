import Foundation

/// Names in an agent's working directory have semantics. A rules file is
/// material for this job, not configuration to be applied by the runtime.
public enum AgentMaterialName {
    private static let configuration: Set<String> = [
        "agents.md", "agents.override.md", "agent.md", "claude.md", "claude.local.md", "gemini.md",
        "grok.md", "kimi.md", "qwen.md", "codebuddy.md", "skill.md", "mcp.json", "opencode.json",
        "opencode.jsonc", ".mcp.json", ".cursorrules", ".cursorignore", ".cursor", ".agents",
        ".claude", ".codex", ".gemini", ".grok", ".kimi", ".qwen", ".codebuddy", ".opencode",
        ".github", ".git", ".env", ".env.local"
    ]

    public static func fileName(_ original: String, ordinal: Int = 1) -> String {
        var name = original.components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: "-")
        if configuration.contains(name.lowercased()) || name.hasPrefix("-") { name = "material-" + name }
        let suffix = ordinal > 1 ? "-\(ordinal)" : ""
        if suffix.isEmpty && name.utf8.count <= 255 { return name }
        let ext = (name as NSString).pathExtension
        let tail = ext.isEmpty || ext.utf8.count > 48 ? "" : "." + ext
        var stem = String(name.dropLast(tail.count))
        let limit = 255 - suffix.utf8.count - tail.utf8.count
        while !stem.isEmpty && stem.utf8.count > limit { stem.removeLast() }
        return (stem.isEmpty ? "material" : stem) + suffix + tail
    }

    public static func list(_ names: [String]) -> String {
        names.map { name in
            let quoted = (try? JSONEncoder().encode(name)).map { String(decoding: $0, as: UTF8.self) }
            return "- " + (quoted ?? String(reflecting: name))
        }.joined(separator: "\n")
    }
}
