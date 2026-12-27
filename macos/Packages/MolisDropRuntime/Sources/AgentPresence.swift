import Foundation

public enum TUIEnginePreference: String, Codable, CaseIterable, Sendable {
    case unselected, codex, claude, gemini

    public var engine: AgentEngine? {
        AgentEngine(rawValue: rawValue)
    }

    public var menuTitle: String {
        switch self {
        case .unselected: return "待选择"
        default: return engine?.shortTitle ?? rawValue
        }
    }
}

public enum IsolationGrade: String, Sendable, Equatable {
    case workspace
    case unknown
    case none
    case tui

    /// Agent 对外说的那一句。IsolationShown 重叠档必须逐字相同。
    public var spokenFact: String {
        switch self {
        case .workspace:
            return "已请求 Workspace Sandbox，实际限制由执行器提供"
        case .unknown:
            return "未确认工作区限制，仍在副本目录跑"
        case .tui:
            return "在终端执行，不是副本沙箱"
        case .none:
            return "未发现 Agent"
        }
    }
}

public enum AgentPresence: Equatable, Sendable {
    case none
    case codex(path: URL, isolation: IsolationGrade)
    case claude(path: URL, isolation: IsolationGrade)
    case gemini(path: URL, isolation: IsolationGrade)

    public var executable: URL? {
        switch self {
        case .none: nil
        case .codex(let path, _), .claude(let path, _), .gemini(let path, _): path
        }
    }

    public var isolation: IsolationGrade {
        switch self {
        case .none: .none
        case .codex(_, let grade), .claude(_, let grade), .gemini(_, let grade): grade
        }
    }

    public var engine: AgentEngine? {
        switch self {
        case .none: nil
        case .codex: .codex
        case .claude: .claude
        case .gemini: .gemini
        }
    }
    public var runtimeKey: String { engine?.rawValue ?? "" }
    public var homeKey: String { engine?.rawValue ?? "runtime" }
    public var shortTitle: String { engine?.shortTitle ?? "Agent" }

    public static func installed(engine: AgentEngine, path: URL, isolation: IsolationGrade) -> AgentPresence {
        switch engine {
        case .claude: return .claude(path: path, isolation: isolation)
        case .gemini: return .gemini(path: path, isolation: isolation)
        case .codex: return .codex(path: path, isolation: isolation)
        }
    }

    public func withIsolation(_ isolation: IsolationGrade) -> AgentPresence {
        switch self {
        case .none:
            return .none
        default:
            guard let engine, let path = executable else { return .none }
            return .installed(engine: engine, path: path, isolation: isolation)
        }
    }
}
