import Foundation

enum MolisDropPaths {
    nonisolated(unsafe) static var inboxOverride: URL?
    nonisolated(unsafe) static var jobsOverride: URL?

    private static var explicitRoot: String? {
        let env = ProcessInfo.processInfo.environment
        return [env["MOLIS_DROP_ROOT"], env["DROPAGENT_ROOT"]].compactMap { $0 }.first { !$0.isEmpty }
    }

    static var root: URL {
        if let override = explicitRoot {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return profileRoot(base: base, bundleID: Bundle.main.bundleIdentifier)
    }

    // Stored jobs reference absolute paths. Reuse an existing profile in place.
    static func profileRoot(base: URL, bundleID: String?) -> URL {
        let suffix = switch bundleID {
        case "local.dropagent.daily": " Local"
        case "local.dropagent.review": " Review"
        default: ""
        }
        let current = base.appendingPathComponent("molis-drop" + suffix, isDirectory: true)
        let legacy = base.appendingPathComponent("DropAgent" + suffix, isDirectory: true)
        let fm = FileManager.default
        var directory: ObjCBool = false
        if !fm.fileExists(atPath: current.path), fm.fileExists(atPath: legacy.path, isDirectory: &directory),
           directory.boolValue { return legacy }
        return current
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

    /// Only rewrite a readable, round-trippable legacy preference file. The
    /// byte-identical backup is never passed to engine discovery.
    static func upgrade<Value: Codable & Equatable>(_ value: Value, file: URL, marker: String) throws -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else { return false }
        let meta = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .linkCountKey])
        guard meta.isSymbolicLink == false, meta.isRegularFile == true, meta.linkCount == 1
        else { throw CocoaError(.fileReadNoPermission) }
        let old = try Data(contentsOf: file)
        guard let object = try JSONSerialization.jsonObject(with: old) as? [String:Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if let version = object[marker] {
            guard version as? Int == 1 else { throw CocoaError(.fileReadCorruptFile) }
            return false
        }
        let replacement = try JSONEncoder().encode(value)
        guard try JSONDecoder().decode(Value.self, from: old) == value,
              try JSONDecoder().decode(Value.self, from: replacement) == value else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let backup = file.appendingPathExtension("before-prologue")
        if !fm.fileExists(atPath: backup.path) {
            let pending = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            try old.write(to: pending, options: .withoutOverwriting)
            defer { try? fm.removeItem(at: pending) }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: pending.path)
            try fm.moveItem(at: pending, to: backup)
        }
        guard try backup.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
              try Data(contentsOf: backup) == old, try Data(contentsOf: file) == old else {
            throw CocoaError(.fileWriteFileExists)
        }
        try replacement.write(to: file, options: .atomic)
        return true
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
        if explicitRoot == nil {
            let dir = fm.temporaryDirectory.appendingPathComponent("molis-drop-\(mode)-\(UUID().uuidString)", isDirectory: true)
            setenv("MOLIS_DROP_ROOT", dir.path, 1)
        }
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let contents = try fm.contentsOfDirectory(atPath: root.path)
            guard contents.isEmpty else {
                fputs("\(mode): refusing nonempty MOLIS_DROP_ROOT. Use a new empty directory.\n", stderr)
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
