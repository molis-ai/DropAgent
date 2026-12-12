import Foundation

public enum HeadlessCLI {
    public static func canRunJob(engine: AgentEngine, help: String) -> Bool {
        switch engine {
        case .codex:
            return help.range(of: #"\bexec\b"#, options: .regularExpression) != nil
        case .grok:
            return containsFlag(help, "--prompt-file") || containsFlag(help, "--single")
        case .claude, .cursor, .codebuddy:
            return containsFlag(help, "--print") || containsFlag(help, "-p")
        case .gemini:
            return containsFlag(help, "--prompt")
        case .kimi, .qwen:
            return containsFlag(help, "--prompt") || containsFlag(help, "-p")
        case .opencode:
            return hasRunCommand(help)
        }
    }

    public static func canRunJob(presence: AgentPresence, help: String) -> Bool {
        if let engine = presence.engine {
            return canRunJob(engine: engine, help: help)
        }
        switch presence.kind {
        case .cli:
            return true
        case .tui:
            return containsFlag(help, "--print")
                || containsFlag(help, "--prompt-file")
                || containsFlag(help, "--prompt")
                || hasRunCommand(help)
        }
    }

    public static func arguments(
        engine: AgentEngine,
        help: String,
        request: AgentRunRequest,
        prompt: String
    ) -> [String] {
        switch engine {
        case .codex:
            return CodexCLI.execArguments(request: request, prompt: prompt)
        case .grok:
            return grokArguments(help: help, request: request, prompt: prompt)
        case .claude:
            return claudeArguments(help: help, prompt: prompt)
        case .gemini:
            return geminiArguments(help: help, request: request, prompt: prompt)
        case .opencode:
            return opencodeArguments(help: help, request: request, prompt: prompt)
        case .cursor, .codebuddy:
            return cursorArguments(help: help, prompt: prompt)
        case .kimi, .qwen:
            return geminiArguments(help: help, request: request, prompt: prompt)
        }
    }

    public static func arguments(
        presence: AgentPresence,
        help: String,
        request: AgentRunRequest,
        prompt: String
    ) -> [String] {
        if let engine = presence.engine {
            return arguments(engine: engine, help: help, request: request, prompt: prompt)
        }
        if containsFlag(help, "--prompt-file") {
            return ["--prompt-file", request.promptFile.path]
        }
        if containsFlag(help, "--prompt"), !containsFlag(help, "--print") {
            return ["--prompt", prompt]
        }
        if presence.kind == .cli {
            if containsFlag(help, "--print") {
                return ["--print", prompt]
            }
            return [prompt]
        }
        if hasRunCommand(help) {
            return opencodeArguments(help: help, request: request, prompt: prompt)
        }
        if containsFlag(help, "--print") {
            return claudeArguments(help: help, prompt: prompt)
        }
        if containsFlag(help, "--prompt") {
            return geminiArguments(help: help, request: request, prompt: prompt)
        }
        return []
    }

    public static func readHelp(at executable: URL, manualRetry: Bool = false) -> String {
        AgentProcess.help(at: executable, arguments: ["--help"], manualRetry: manualRetry)
    }

    public static func containsFlag(_ help: String, _ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        let option = NSRegularExpression.escapedPattern(for: token)
        return help.range(of: #"(?<![a-zA-Z0-9_-])"# + option + #"(?![a-zA-Z0-9_-])"#,
                          options: .regularExpression) != nil
    }

    private static func grokArguments(help: String, request: AgentRunRequest, prompt: String) -> [String] {
        var arguments: [String] = []
        if containsFlag(help, "--cwd") {
            arguments.append(contentsOf: ["--cwd", request.workdir.path])
        }
        if containsFlag(help, "--prompt-file") {
            arguments.append(contentsOf: ["--prompt-file", request.promptFile.path])
        } else if containsFlag(help, "--single") {
            arguments.append(contentsOf: ["--single", prompt])
        }
        if containsFlag(help, "--output-format") {
            let format = help.contains("streaming-messages-json") ? "streaming-messages-json" : "json"
            arguments.append(contentsOf: ["--output-format", format])
        }
        return arguments
    }

    private static func claudeArguments(help: String, prompt: String) -> [String] {
        var arguments: [String] = []
        if containsFlag(help, "--print") {
            arguments.append("--print")
        } else if containsFlag(help, "-p") {
            arguments.append("-p")
        }
        if containsFlag(help, "--strict-mcp-config") { arguments.append("--strict-mcp-config") }
        if containsFlag(help, "--setting-sources") { arguments += ["--setting-sources", ""] }
        if containsFlag(help, "--no-session-persistence") { arguments.append("--no-session-persistence") }
        if containsFlag(help, "--output-format") {
            arguments.append(contentsOf: ["--output-format", "text"])
        }
        // The process already starts in work/. --add-dir is variadic and
        // would consume the positional prompt as another directory.
        arguments.append(prompt)
        return arguments
    }

    private static func geminiArguments(help: String, request: AgentRunRequest, prompt: String) -> [String] {
        _ = request
        var arguments: [String] = []
        if containsFlag(help, "--prompt") {
            arguments.append(contentsOf: ["--prompt", prompt])
        } else if containsFlag(help, "-p") {
            arguments.append(contentsOf: ["-p", prompt])
        }
        return arguments
    }

    private static func opencodeArguments(help: String, request: AgentRunRequest, prompt: String) -> [String] {
        var arguments = ["run"]
        if containsFlag(help, "--dir") {
            arguments.append(contentsOf: ["--dir", request.workdir.path])
        }
        arguments.append(prompt)
        return arguments
    }

    private static func cursorArguments(help: String, prompt: String) -> [String] {
        if containsFlag(help, "--print") {
            return ["--print", prompt]
        }
        if containsFlag(help, "-p") {
            return ["-p", prompt]
        }
        return []
    }

    private static func hasRunCommand(_ help: String) -> Bool {
        help.contains("run [message")
            || help.contains("opencode run")
            || help.range(of: #"(?m)^\s+run\b"#, options: .regularExpression) != nil
    }

}
