import Foundation
import os

public final class AgentService: AgentRunning, @unchecked Sendable {
    public typealias PrepareHome = @Sendable (AgentPresence, URL, URL) throws -> Void
    private let prepareHome: PrepareHome?
    private let runner: CodexExecuting
    private let printCLI: PrintCLI
    private let fileManager: FileManager
    private let pathEnvironment: String
    private let home: URL
    private struct Help {
        var stamp: Date?
        var text: String
        var checked: TimeInterval
    }
    private let helpByPath = OSAllocatedUnfairLock<[String: Help]>(initialState: [:])
    private let storedSettings: OSAllocatedUnfairLock<AgentSettings>
    public var settings: AgentSettings {
        get { storedSettings.withLock { $0 } }
        set { storedSettings.withLock { $0 = newValue } }
    }

    public init(
        runner: CodexExecuting,
        printCLI: PrintCLI = PrintCLI(),
        settings: AgentSettings = AgentSettings(),
        fileManager: FileManager = .default,
        pathEnvironment: String? = nil,
        home: URL? = nil,
        prepareHome: PrepareHome? = nil
    ) {
        self.prepareHome = prepareHome
        self.runner = runner
        self.printCLI = printCLI
        self.storedSettings = OSAllocatedUnfairLock(initialState: settings)
        self.fileManager = fileManager
        self.pathEnvironment = pathEnvironment ?? ProcessInfo.processInfo.environment["PATH"] ?? ""
        self.home = home ?? FileManager.default.homeDirectoryForCurrentUser
    }

    public func discover(settings: AgentSettings) -> AgentPresence {
        recipePresence(settings: settings)
    }

    public func recipePresence(settings: AgentSettings) -> AgentPresence {
        recipePresence(for: tuiPresence(settings: settings))
    }

    private func recipePresence(for tui: AgentPresence, help suppliedHelp: String? = nil) -> AgentPresence {
        guard let path = tui.executable else { return .none }
        let help = suppliedHelp ?? helpText(at: path)
        guard HeadlessCLI.canRunJob(presence: tui, help: help) else { return .none }
        let isolation: IsolationGrade
        if tui.engine == .codex {
            isolation = runner.supportsWorkspaceSandbox(at: path) ? .workspace : .unknown
        } else {
            isolation = .unknown
        }
        return tui.withIsolation(isolation)
    }

    public func tuiPresence(settings: AgentSettings) -> AgentPresence {
        let merged = merge(settings)
        return selectedRuntime(settings: merged, installed: installedEngines(settings: merged))
    }

    public func probe(settings: AgentSettings, refreshHelp: Bool = false)
        -> (installed: [AgentPresence], tui: AgentPresence, recipe: AgentPresence, helpUnavailable: Bool) {
        if refreshHelp { helpByPath.withLock { $0.removeAll() } }
        let found = installedEngines(settings: settings)
        let tui = selectedRuntime(settings: settings, installed: found)
        guard let path = tui.executable else { return (found, tui, .none, false) }
        let help = helpText(at: path, manualRetry: refreshHelp)
        let recipe = recipePresence(for: tui, help: help)
        return (found, tui, recipe, help.isEmpty && recipe.executable == nil)
    }

    private func selectedRuntime(settings merged: AgentSettings, installed: [AgentPresence]) -> AgentPresence {
        if let id = merged.selectedCustomID {
            return installed.first { $0.runtimeKey == "custom:\(id)" } ?? .none
        }
        if let wanted = merged.tuiEngine.engine {
            return installed.first { $0.engine == wanted } ?? .none
        }
        for engine in AgentEngine.tuiCases {
            if let found = installed.first(where: { $0.engine == engine }) {
                return found
            }
        }
        for engine in AgentEngine.cliCases {
            if let found = installed.first(where: { $0.engine == engine }) {
                return found
            }
        }
        return installed.first { $0.engine == nil } ?? .none
    }

    public func installedEngines(settings: AgentSettings) -> [AgentPresence] {
        let merged = merge(settings)
        var found: [AgentPresence] = []
        for engine in AgentEngine.allCases {
            let item = presence(engine: engine, settings: merged, isolation: .tui)
            if item.executable != nil {
                found.append(item)
            }
        }
        for custom in merged.customRuntimes {
            let path = URL(fileURLWithPath: custom.executable)
            guard fileManager.isExecutableFile(atPath: path.path) else { continue }
            found.append(
                .custom(
                    id: custom.id,
                    title: custom.title,
                    path: path,
                    kind: custom.kind,
                    isolation: .tui
                )
            )
        }
        return found
    }

    public func isolationCopy(for presence: AgentPresence) -> String {
        presence.isolation.spokenFact
    }

    public func run(_ request: AgentRunRequest, onEvent: (@Sendable (AgentEvent) -> Void)?) async throws -> AgentRunResult {
        let presence = recipePresence(settings: settings)
        if let runtime = request.runtime, runtime != presence { throw AgentError.runtimeChanged }
        guard let path = presence.executable else { throw AgentError.notFound }
        let help = helpText(at: path)
        if presence.engine == .codex {
            return try await runner.exec(executable: path, request: request, onEvent: onEvent)
        }
        let arguments = HeadlessCLI.arguments(presence: presence, help: help, request: request, prompt: String(decoding: try Data(contentsOf: request.promptFile), as: UTF8.self))
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("dropagent-run-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: home) }
        try prepareHome?(presence, home, request.workdir)
        let environment = InteractiveLaunch.isolatedEnvironment(executable: path, engine: presence.engine, home: home)
        return try await printCLI.run(
            executable: path,
            arguments: arguments,
            request: request,
            onEvent: onEvent,
            environment: environment
        )
    }

    public func ensureInteractiveSession() throws -> SessionHandle {
        let presence = tuiPresence(settings: settings)
        guard let path = presence.executable else { throw AgentError.notFound }
        return SessionHandle(
            executable: path,
            arguments: [],
            environment: InteractiveLaunch.processEnvironment(executable: path)
        )
    }

    public func cancelCurrent() {
        runner.cancel()
        printCLI.cancel()
    }

    private func helpText(at url: URL, manualRetry: Bool = false) -> String {
        let stamp = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = helpByPath.withLock({ $0[url.path] }), cached.stamp == stamp,
           !(manualRetry && cached.text.isEmpty),
           now - cached.checked < (cached.text.isEmpty ? 5 : 300) { return cached.text }
        let text = HeadlessCLI.readHelp(at: url, manualRetry: manualRetry)
        helpByPath.withLock { $0[url.path] = Help(stamp: stamp, text: text, checked: ProcessInfo.processInfo.systemUptime) }
        return text
    }

    public static func candidates(settings: AgentSettings, pathEnvironment: String, home: URL) -> [URL] {
        candidates(engine: .codex, settings: settings, pathEnvironment: pathEnvironment, home: home)
    }

    public static func candidates(
        engine: AgentEngine,
        settings: AgentSettings,
        pathEnvironment: String,
        home: URL
    ) -> [URL] {
        var urls: [URL] = []
        if engine == .codex, let override = settings.executableOverride, !override.isEmpty {
            urls.append(URL(fileURLWithPath: override))
        }
        if let override = settings.tuiOverrides[engine.rawValue], !override.isEmpty {
            urls.append(URL(fileURLWithPath: override))
        }
        let binaryNames = engine.binaryNames
        let directories = searchDirectories(pathEnvironment: pathEnvironment, home: home)
        for directory in directories {
            for binary in binaryNames {
                urls.append(directory.appendingPathComponent(binary))
            }
        }
        if engine == .cursor {
            for directory in directories where directory.path.contains(".grok") == false {
                urls.append(directory.appendingPathComponent("agent"))
            }
        }
        var seen = Set<String>()
        return urls.filter { seen.insert($0.path).inserted }
    }

    public static func searchDirectories(pathEnvironment: String, home: URL) -> [URL] {
        var directories: [URL] = pathEnvironment.split(separator: ":").map {
            URL(fileURLWithPath: String($0), isDirectory: true)
        }
        directories.append(contentsOf: [
            home.appendingPathComponent(".grok/bin", isDirectory: true),
            home.appendingPathComponent(".local/bin", isDirectory: true),
            home.appendingPathComponent(".opencode/bin", isDirectory: true),
            home.appendingPathComponent(".cursor/bin", isDirectory: true),
            home.appendingPathComponent(".kimi-code/bin", isDirectory: true),
            home.appendingPathComponent(".codebuddy/bin", isDirectory: true),
            home.appendingPathComponent(".qwen/bin", isDirectory: true),
            home.appendingPathComponent("bin", isDirectory: true),
            URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true),
            URL(fileURLWithPath: "/usr/local/bin", isDirectory: true),
            URL(
                fileURLWithPath: "/Applications/WorkBuddy.app/Contents/Resources/app.asar.unpacked/cli/bin",
                isDirectory: true
            ),
            home.appendingPathComponent(
                "Applications/WorkBuddy.app/Contents/Resources/app.asar.unpacked/cli/bin",
                isDirectory: true
            ),
        ])
        var seen = Set<String>()
        return directories.filter { seen.insert($0.path).inserted }
    }

    private func merge(_ settings: AgentSettings) -> AgentSettings {
        var merged = self.settings
        if let override = settings.executableOverride {
            merged.executableOverride = override
        }
        merged.tuiEngine = settings.tuiEngine
        merged.selectedCustomID = settings.selectedCustomID
        merged.customRuntimes = settings.customRuntimes
        if settings.tuiOverrides.isEmpty == false {
            merged.tuiOverrides = settings.tuiOverrides
        }
        return merged
    }

    private enum IsolationKind {
        case recipe
        case tui
    }

    private func presence(engine: AgentEngine, settings: AgentSettings, isolation kind: IsolationKind) -> AgentPresence {
        let candidates = Self.candidates(
            engine: engine,
            settings: settings,
            pathEnvironment: pathEnvironment,
            home: home
        )
        guard let path = candidates.first(where: { url in
            guard fileManager.isExecutableFile(atPath: url.path), !url.hasDirectoryPath else { return false }
            if engine == .cursor, url.lastPathComponent == "agent" {
                return AgentEngine.identified(
                    binaryName: url.lastPathComponent,
                    help: helpText(at: url),
                    path: url.path
                ) == .cursor
            }
            return true
        }) else {
            return .none
        }
        let isolation: IsolationGrade
        switch kind {
        case .tui:
            isolation = .tui
        case .recipe:
            isolation = engine == .codex && runner.supportsWorkspaceSandbox(at: path) ? .workspace : .unknown
        }
        return .installed(engine: engine, path: path, isolation: isolation)
    }
}
