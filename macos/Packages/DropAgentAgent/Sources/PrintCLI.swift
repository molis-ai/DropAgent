import Foundation
import os

public final class PrintCLI: @unchecked Sendable {
    private let runner: AgentProcess

    public init(timeout: TimeInterval = 300) { runner = AgentProcess(timeout: timeout) }

    public func cancel() { runner.cancel() }

    public func run(
        executable: URL,
        arguments: [String],
        request: AgentRunRequest,
        onEvent: (@Sendable (AgentEvent) -> Void)?,
        environment: [String: String]? = nil
    ) async throws -> AgentRunResult {
        guard !arguments.isEmpty else { throw AgentError.notFound }
        let format = arguments.firstIndex(of: "--output-format").flatMap { index in
            arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
        }
        onEvent?(AgentEvent(message: "开始运行"))
        let result = try await runner.run(
            executable: executable, arguments: arguments, cwd: request.workdir,
            environment: environment ?? InteractiveLaunch.processEnvironmentMap(executable: executable)
        ) { line in
            if format == "streaming-messages-json", let event = Self.progressEvent(line) { onEvent?(event) }
        }
        guard result.status == 0 else {
            let message = Self.failureMessage(status: result.status, stderr: result.stderr, stdout: result.stdout)
            onEvent?(AgentEvent(message: message))
            throw AgentError.failed(result.status)
        }
        let last: String
        if let file = AgentProcess.answerFile(request.outputFile), !file.isEmpty {
            last = file
        } else {
            guard !result.overflow else { throw AgentError.outputTooLarge }
            let text: String
            if format == "streaming-messages-json" {
                let record = result.stdout.split(separator: 10).reversed().lazy.compactMap { line in
                    try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
                }.first { $0["type"] as? String == "result" }
                guard let record, record["is_error"] as? Bool == false,
                      record["subtype"] as? String == "success",
                      let answer = record["result"] as? String else { throw AgentError.failed(-1) }
                text = answer
            } else if format == "json" {
                guard let object = try? JSONSerialization.jsonObject(with: result.stdout) as? [String: Any],
                      object["is_error"] as? Bool != true,
                      let answer = (object["text"] ?? object["result"]) as? String else { throw AgentError.failed(-1) }
                text = answer
            } else {
                guard let body = String(data: result.stdout, encoding: .utf8) else { throw AgentError.failed(-1) }
                text = body
            }
            last = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !last.isEmpty { try last.write(to: request.outputFile, atomically: true, encoding: .utf8) }
        }
        return AgentRunResult(exitCode: result.status, events: [], lastMessage: last)
    }

    static func failureMessage(status: Int32, stderr: Data, stdout: Data) -> String {
        // Classify only. A raw CLI error can contain material, paths or secrets.
        let diagnostic = (String(decoding: stderr.prefix(16_384), as: UTF8.self)
            + "\n" + String(decoding: stdout.suffix(4_096), as: UTF8.self)).lowercased()
        func contains(_ phrases: [String]) -> Bool { phrases.contains(where: diagnostic.contains) }
        if contains(["not logged in", "unauthorized", "authentication failed", "login required", "please log in",
                     "not authenticated", "sign in", "no api key", "401 ", "invalid api key"]) { return "任务失败，当前执行环境未通过登录验证。请检查登录状态或更换 Agent。" }
        if contains(["rate limit", "quota", "limit reached", "429 ", "insufficient credits"]) { return "任务失败，Agent 额度不足或请求过于频繁，请稍后重试" }
        if contains(["unknown argument", "unrecognized option", "unexpected argument", "unknown option", "invalid value", "usage:"]) {
            return "任务失败，命令参数不兼容，请检查 Agent 版本"
        }
        if contains(["permission denied", "approval required", "permission required", "permission prompt", "permissions denied"]) {
            return "任务失败，Agent 需要授权，可改用终端处理"
        }
        if contains(["network", "connection", "timed out", "failed to connect", "dns error", "tls error"]) {
            return "任务失败，请检查网络连接后重试"
        }
        return "任务失败（退出码 \(status)），请检查终端登录、版本或权限"
    }

    private static func progressEvent(_ line: Data) -> AgentEvent? {
        guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        if record["type"] as? String == "result" { return AgentEvent(message: "正在收取结果") }
        guard record["type"] as? String == "assistant",
              let message = record["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]],
              let tool = content.first(where: { $0["type"] as? String == "tool_use" }),
              let name = tool["name"] as? String else { return nil }
        let text: String
        switch name {
        case "read_file": text = "正在读取材料"
        case "list_dir", "glob", "search": text = "正在查找任务材料"
        case "write_file", "edit_file", "apply_patch": text = "正在整理交付文件"
        default: text = "Agent 正在处理材料"
        }
        return AgentEvent(message: text)
    }

}
