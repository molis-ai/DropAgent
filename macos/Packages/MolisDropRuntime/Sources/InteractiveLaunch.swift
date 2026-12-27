import Foundation

public enum InteractiveLaunch {
    public static func configure(
        _ session: inout SessionHandle,
        engine: AgentEngine,
        cwd: URL,
        injection: String,
        isolatedHome: URL
    ) {
        session.arguments = arguments(engine: engine, cwd: cwd, injection: injection, isolatedHome: isolatedHome)
        if engine == .codex, HeadlessCLI.containsFlag(HeadlessCLI.readHelp(at: session.executable), "--no-daemon") {
            // Keep the process lifetime tied to the panel, including in temporary homes.
            session.arguments.insert("--no-daemon", at: 0)
        }
        session.environment = environment(
            existing: session.environment,
            executable: session.executable,
            engine: engine,
            isolatedHome: isolatedHome
        )
    }

    public static func arguments(
        engine: AgentEngine,
        cwd: URL,
        injection: String,
        isolatedHome: URL
    ) -> [String] {
        switch engine {
        case .codex:
            return [
                "--disable", "apps",
                "--disable", "hooks",
                "--disable", "computer_use",
                "--no-alt-screen",
                "-C", cwd.path,
                injection,
            ]
        case .claude:
            return [
                "--strict-mcp-config",
                "--mcp-config", isolatedHome.appendingPathComponent("mcp.json").path,
                "--setting-sources", "",
                // The PTY already starts in cwd. A variadic --add-dir absorbs the message.
                injection,
            ]
        case .gemini:
            return ["--prompt-interactive", injection]
        }
    }

    public static func environment(
        existing: [String],
        executable: URL,
        engine: AgentEngine,
        isolatedHome: URL
    ) -> [String] {
        var env = existing.isEmpty
            ? processEnvironment(executable: executable)
            : existing
        env.removeAll {
            $0.hasPrefix("CODEX_HOME=")
                || $0.hasPrefix("GROK_HOME=")
                || $0.hasPrefix("CLAUDE_CONFIG_DIR=")
                || $0.hasPrefix("GEMINI_CONFIG_DIR=")
                || $0.hasPrefix("OPENCODE_CONFIG_DIR=")
                || $0.hasPrefix("OPENCODE_DISABLE_DEFAULT_PLUGINS=")
                || $0.hasPrefix("OPENCODE_DISABLE_CLAUDE_CODE=")
        }
        env.removeAll { $0.hasPrefix("HOME=") }
        env.append("HOME=\(isolatedHome.path)")
        switch engine {
        case .codex:
            env.append("CODEX_HOME=\(isolatedHome.path)")
        case .claude:
            env.append("CLAUDE_CONFIG_DIR=\(isolatedHome.path)")
        case .gemini:
            env.append("GEMINI_CONFIG_DIR=\(isolatedHome.path)")
        }
        return env
    }

    public static func isolatedEnvironment(executable: URL, engine: AgentEngine?, home: URL) -> [String: String] {
        var env = processEnvironmentMap(executable: executable)
        env["HOME"] = home.path
        if let engine {
            for entry in environment(existing: [], executable: executable, engine: engine, isolatedHome: home) {
                guard let separator = entry.firstIndex(of: "=") else { continue }
                env[String(entry[..<separator])] = String(entry[entry.index(after: separator)...])
            }
        }
        return env
    }

    public static func processEnvironmentMap(executable: URL) -> [String: String] {
        let allowed: Set<String> = ["PATH", "HOME", "USER", "LOGNAME", "SHELL", "TMPDIR",
                                    "LANG", "LC_ALL", "LC_CTYPE", "TZ"]
        var env = ProcessInfo.processInfo.environment.filter { allowed.contains($0.key) }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let bin = executable.deletingLastPathComponent().path
        let extras = [
            bin,
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
        ]
        let current = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        var parts: [String] = []
        var seen = Set<String>()
        for item in extras + current where seen.insert(item).inserted && !item.isEmpty {
            parts.append(item)
        }
        env["PATH"] = parts.joined(separator: ":")
        env["HOME"] = env["HOME"] ?? home
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        return env
    }

    public static func processEnvironment(executable: URL) -> [String] {
        processEnvironmentMap(executable: executable).map { "\($0.key)=\($0.value)" }
    }
}
