import Foundation

enum DropAgentPaths {
    nonisolated(unsafe) static var inboxOverride: URL?
    nonisolated(unsafe) static var jobsOverride: URL?

    static var root: URL {
        if let override = ProcessInfo.processInfo.environment["DROPAGENT_ROOT"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let profile = switch Bundle.main.bundleIdentifier {
        case "local.dropagent.daily": "DropAgent Local"
        case "local.dropagent.review": "DropAgent Review"
        default: "DropAgent"
        }
        return base.appendingPathComponent(profile, isDirectory: true)
    }

    static var inbox: URL { inboxOverride ?? root.appendingPathComponent("Inbox", isDirectory: true) }
    static var jobs: URL { jobsOverride ?? root.appendingPathComponent("Jobs", isDirectory: true) }
    static var tuiInbox: URL { root.appendingPathComponent("TUIInbox", isDirectory: true) }
    static var shelfFile: URL { root.appendingPathComponent("shelf.json") }
    static var settingsFile: URL { root.appendingPathComponent("settings.json") }
    static var prefsFile: URL { root.appendingPathComponent("prefs.json") }
    static var openedFile: URL { root.appendingPathComponent("opened") }
    static var onboardedFile: URL { root.appendingPathComponent("onboarded") }
    static var clipboard: URL { root.appendingPathComponent("Clipboard", isDirectory: true) }

    static func load<Value: Decodable>(_ type: Value.Type, from file: URL, fallback: Value) throws -> Value {
        do {
            let data = try Data(contentsOf: file)
            return try JSONDecoder().decode(type, from: data)
        } catch CocoaError.fileReadNoSuchFile {
            return fallback
        } catch is DecodingError {
            let backup = root.appendingPathComponent("\(file.lastPathComponent)-recovery-\(UUID().uuidString)")
            try FileManager.default.moveItem(at: file, to: backup)
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    static func save<Value: Encodable>(_ value: Value, to file: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(value).write(to: file, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static var offscreen: Bool { CommandLine.arguments.contains("--background") }

    static func prepareDiagnostics(_ mode: String) {
        let fm = FileManager.default
        if ProcessInfo.processInfo.environment["DROPAGENT_ROOT"]?.isEmpty != false {
            let dir = fm.temporaryDirectory.appendingPathComponent("dropagent-\(mode)-\(UUID().uuidString)", isDirectory: true)
            setenv("DROPAGENT_ROOT", dir.path, 1)
        }
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let contents = try fm.contentsOfDirectory(atPath: root.path)
            guard contents.isEmpty else {
                fputs("\(mode): refusing nonempty DROPAGENT_ROOT. Use a new empty directory.\n", stderr)
                exit(2)
            }
            try ensure()
            fputs("\(mode): workspace \(root.path)\n", stdout)
            fflush(stdout)
        } catch {
            fputs("\(mode): cannot create a fresh diagnostic workspace \(error)\n", stderr)
            exit(2)
        }
    }

    static func ensure() throws {
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: jobs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tuiInbox, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: clipboard, withIntermediateDirectories: true)
    }
}
