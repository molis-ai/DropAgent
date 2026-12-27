import MolisDropRuntime
import Foundation

public enum IsolatedTUIHome {
    public static func directory(in inboxRoot: URL, presence: AgentPresence) -> URL {
        inboxRoot.appendingPathComponent("\(presence.homeKey)-home", isDirectory: true)
    }

    public static func directory(in inboxRoot: URL, engine: AgentEngine) -> URL {
        inboxRoot.appendingPathComponent("\(engine.rawValue)-home", isDirectory: true)
    }

    public static func prepare(presence: AgentPresence, at home: URL, cwd: URL) throws {
        if let engine = presence.engine {
            try prepare(engine: engine, at: home, cwd: cwd)
            return
        }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    public static func prepare(engine: AgentEngine, at home: URL, cwd: URL) throws {
        switch engine {
        case .codex:
            try IsolatedCodexHome.prepare(at: home, trusting: cwd)
            try IsolatedCodexHome.copyLogin(into: home)
        case .claude:
            try IsolatedClaudeHome.prepare(at: home)
        case .gemini:
            try IsolatedGeminiHome.prepare(at: home)
        }
    }

}

enum IsolatedClaudeHome {
    static func prepare(at home: URL) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data("{}\n".utf8).write(to: home.appendingPathComponent("settings.json"), options: .atomic)
        try Data("{\"mcpServers\":{}}\n".utf8).write(to: home.appendingPathComponent("mcp.json"), options: .atomic)
    }
}

enum IsolatedGeminiHome {
    static func prepare(at home: URL) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data("{}\n".utf8).write(to: home.appendingPathComponent("settings.json"), options: .atomic)
    }
}
