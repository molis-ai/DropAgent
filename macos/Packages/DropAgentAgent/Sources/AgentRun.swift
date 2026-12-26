import Foundation

public struct AgentSettings: Codable, Equatable, Sendable {
    public var executableOverride: String?
    public var tuiEngine: TUIEnginePreference
    public var tuiOverrides: [String: String]
    public var connectionID: UUID?

    public init(
        executableOverride: String? = nil,
        tuiEngine: TUIEnginePreference = .unselected,
        tuiOverrides: [String: String] = [:],
        connectionID: UUID? = nil
    ) {
        self.executableOverride = executableOverride
        self.tuiEngine = tuiEngine
        self.tuiOverrides = tuiOverrides
        self.connectionID = connectionID
    }

    enum CodingKeys: String, CodingKey {
        case executableOverride
        case tuiEngine
        case tuiOverrides
        case connectionID
        case selectedCustomID
        case runtimeFormat
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        executableOverride = try container.decodeIfPresent(String.self, forKey: .executableOverride)
        if let raw = try container.decodeIfPresent(String.self, forKey: .tuiEngine) {
            tuiEngine = TUIEnginePreference(rawValue: raw) ?? .unselected
        } else {
            tuiEngine = .unselected
        }
        tuiOverrides = try container.decodeIfPresent([String: String].self, forKey: .tuiOverrides) ?? [:]
        connectionID = try container.decodeIfPresent(UUID.self, forKey: .connectionID)
        if container.contains(.selectedCustomID) || connectionID != nil { tuiEngine = .unselected }
        if let file = executableOverride, !file.hasPrefix("/") || (file as NSString).lastPathComponent != "codex" {
            executableOverride = nil
        }
        tuiOverrides = tuiOverrides.filter {
            AgentEngine(rawValue: $0.key) != nil && $0.value.hasPrefix("/") && ($0.value as NSString).lastPathComponent == $0.key
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(1, forKey: .runtimeFormat)
        try container.encodeIfPresent(executableOverride, forKey: .executableOverride)
        try container.encode(tuiEngine, forKey: .tuiEngine)
        if tuiOverrides.isEmpty == false {
            try container.encode(tuiOverrides, forKey: .tuiOverrides)
        }
        try container.encodeIfPresent(connectionID, forKey: .connectionID)
    }
}

public struct AgentRunRequest: Equatable, Sendable {
    public var workdir: URL
    public var promptFile: URL
    public var outputFile: URL
    public var isolation: IsolationGrade
    public var network: Bool
    public var runtime: AgentPresence?

    public init(
        workdir: URL,
        promptFile: URL,
        outputFile: URL,
        isolation: IsolationGrade,
        network: Bool = false,
        runtime: AgentPresence? = nil
    ) {
        self.workdir = workdir
        self.promptFile = promptFile
        self.outputFile = outputFile
        self.isolation = isolation
        self.network = network
        self.runtime = runtime
    }
}

public struct AgentEvent: Equatable, Sendable {
    public var message: String

    public init(message: String) {
        self.message = message
    }
}

public struct AgentRunResult: Equatable, Sendable {
    public var exitCode: Int32
    public var events: [AgentEvent]
    public var lastMessage: String

    public init(exitCode: Int32, events: [AgentEvent], lastMessage: String) {
        self.exitCode = exitCode
        self.events = events
        self.lastMessage = lastMessage
    }
}

public struct SessionHandle: Equatable, Sendable {
    public var executable: URL
    public var arguments: [String]
    public var environment: [String]

    public init(executable: URL, arguments: [String] = [], environment: [String] = []) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
    }
}

public enum AgentError: Error, Equatable, Sendable {
    case busy
    case timedOut
    case outputTooLarge
    case runtimeChanged
    case notFound
    case failed(Int32)
    case cancelled
}

public protocol AgentRunning: Sendable {
    var settings: AgentSettings { get }
    func discover(settings: AgentSettings) -> AgentPresence
    func recipePresence(settings: AgentSettings) -> AgentPresence
    func tuiPresence(settings: AgentSettings) -> AgentPresence
    func installedEngines(settings: AgentSettings) -> [AgentPresence]
    func isolationCopy(for presence: AgentPresence) -> String
    func run(_ request: AgentRunRequest, onEvent: (@Sendable (AgentEvent) -> Void)?) async throws -> AgentRunResult
    func ensureInteractiveSession() throws -> SessionHandle
    func cancelCurrent()
}

public extension AgentRunning {
    func recipePresence(settings: AgentSettings) -> AgentPresence {
        discover(settings: settings)
    }

    func tuiPresence(settings: AgentSettings) -> AgentPresence {
        discover(settings: settings)
    }

    func installedEngines(settings: AgentSettings) -> [AgentPresence] {
        let found = discover(settings: settings)
        return found.executable == nil ? [] : [found]
    }
}
