import Foundation

public enum AgentEngine: String, Codable, CaseIterable, Sendable, Identifiable {
    case codex, claude, gemini

    public var id: String { rawValue }

    public var shortTitle: String {
        switch self {
        case .claude: return "Claude Code"
        case .gemini: return "Gemini CLI"
        case .codex: return "Codex"
        }
    }

    public var binaryNames: [String] { [rawValue] }
    public var binaryName: String { binaryNames[0] }

    public var installURL: URL {
        switch self {
        case .claude:
            return URL(string: "https://docs.anthropic.com/en/docs/claude-code")!
        case .gemini:
            return URL(string: "https://github.com/google-gemini/gemini-cli")!
        case .codex:
            return URL(string: "https://github.com/openai/codex")!
        }
    }

    public static func identified(binaryName: String, help: String, path: String = "") -> AgentEngine? {
        guard let engine = Self(rawValue: binaryName) else { return nil }
        let lower = help.lowercased()
        guard lower.contains(engine.rawValue), HeadlessCLI.canRunJob(engine: engine, help: lower)
                || lower.contains("interactive") else { return nil }
        return engine
    }
}
