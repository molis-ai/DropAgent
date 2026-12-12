import Foundation

public enum RecipeOutput {
    public static func finalize(_ text: String, fileName: String) -> String {
        guard fileName.lowercased().hasSuffix(".json") else { return text }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return unwrapJSON(trimmed)
    }

    public static func finalizeFile(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        guard let raw = readRegularFile(url) else { throw JobError.missingOutput }
        let cleaned = finalize(raw, fileName: url.lastPathComponent)
        if url.pathExtension.lowercased() == "json", !isJSON(cleaned) { throw JobError.invalidJSON }
        if cleaned != raw { try cleaned.write(to: url, atomically: true, encoding: .utf8) }
    }

    private static func readRegularFile(_ url: URL) -> String? {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .linkCountKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, info.linkCount == 1,
              (try? url.deletingLastPathComponent().resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false
        else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    private static func validBody(_ text: String, named name: String, extraction: String?) -> String? {
        let body = finalize(text, fileName: name)
        guard !body.utf8.contains(0) else { return nil }
        if name.lowercased().hasSuffix(".json") { return isJSON(body, extraction: extraction) ? body : nil }
        return looksLikeDeliverable(body) ? body : nil
    }

    public static func hasDeliverable(_ url: URL, extraction: String? = nil, fileManager: FileManager = .default) -> Bool {
        guard fileManager.fileExists(atPath: url.path), let raw = readRegularFile(url) else { return false }
        return validBody(raw, named: url.lastPathComponent, extraction: extraction) != nil
    }

    public static func looksLikeDeliverable(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.utf8.contains(0) else { return false }
        if trimmed.hasPrefix("{"), let object = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [String: Any],
           isRuntimeEnvelope(object) { return false }
        let lines = trimmed.split(whereSeparator: \.isNewline)
        return !lines.allSatisfy { raw in
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            return line.isEmpty || isProgress(line) || isCompletionReport(line)
        }
    }

    public static func collect(
        into outputFile: URL,
        work: URL,
        lastMessage: String,
        inputNames: [String],
        input: URL,
        extraction: String? = nil,
        fileManager: FileManager = .default
    ) throws {
        // A coding agent writes the requested file in its cwd. The CLI's last
        // message may just *describe* it. Never guess by modification time.
        let name = outputFile.lastPathComponent
        let requested = work.appendingPathComponent(name)
        let directory = outputFile.deletingLastPathComponent()
        guard (try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else {
            throw JobError.missingOutput
        }
        var invalidJSON = false
        func check(_ raw: String) -> String? {
            let body = validBody(raw, named: name, extraction: extraction)
            if name.lowercased().hasSuffix(".json"), body == nil, looksLikeDeliverable(raw) { invalidJSON = true }
            return body
        }
        if !inputNames.contains(name), !fileManager.fileExists(atPath: input.appendingPathComponent(name).path),
           let raw = readRegularFile(requested), let body = check(raw) {
            try body.write(to: outputFile, atomically: true, encoding: .utf8)
            return
        }
        if let raw = readRegularFile(outputFile), let body = check(raw) {
            if raw != body { try body.write(to: outputFile, atomically: true, encoding: .utf8) }
            return
        }
        if let body = check(lastMessage) {
            try body.write(to: outputFile, atomically: true, encoding: .utf8)
            return
        }
        if (try? outputFile.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == false {
            try? fileManager.removeItem(at: outputFile)
        }
        throw invalidJSON ? JobError.invalidJSON : JobError.missingOutput
    }

    private static func isCompletionReport(_ text: String) -> Bool {
        guard text.utf8.count <= 600 else { return false }
        // "Done. Saved to summary.md" describes the delivery. If even one clause
        // contains real information, keep the whole sentence as part of the document.
        let clauses = text.replacingOccurrences(
            of: #"[，,；;。！？!]|\.\s+|\s+[—–-]\s+"#, with: "\n", options: .regularExpression
        ).split(separator: "\n")
        return clauses.allSatisfy { clause in
            let part = clause.trimmingCharacters(in: .whitespaces)
            return isProgress(part) || isReceiptClause(part)
        }
    }

    private static func isReceiptClause(_ text: String) -> Bool {
        let plain = text.trimmingCharacters(in: CharacterSet.whitespaces.union(.punctuationCharacters)
            .union(CharacterSet(charactersIn: "✅✓✔️`")))
        let lower = plain.lowercased()
        if lower.isEmpty { return true }
        if ["已完成", "已生成", "已整合", "完成", "done", "completed", "success",
            "task completed", "task complete", "task completed successfully", "completed successfully",
            "finished", "processing", "analyzing files", "working", "waiting for approval", "approval required",
            "处理中", "正在处理", "正在分析", "处理完成", "已生成文件", "已生成摘要", "已完成任务", "任务完成", "任务已完成",
            "已保存文件", "已写入文件", "已写入结果", "文件已写入", "文件已保存", "结果已保存", "结果已生成"].contains(lower) { return true }
        // Only reject a standalone receipt. A summary may describe a completed
        // task or contain a real link among other content.
        if text.range(of: #"^\[[^\]\n]*\]\((?:\./|/|file:)?[^)\n]*\.(?:md|json|txt)\)[。.!]?$"#,
                      options: [.regularExpression, .caseInsensitive]) != nil { return true }
        if lower.range(of: #"^(?:work/|output/)?[^\s/]+\.(md|txt|json)$"#, options: .regularExpression) != nil { return true }
        let hasName = [".md", ".json", ".txt"].contains(where: lower.contains)
        // A standalone merge acknowledgement can omit the target filename.
        // Match the whole clause so that an actual claim about the work survives.
        if plain.hasPrefix("已") {
            let merged = #"^已(?:把|将)?(?:这|全部|以上|所选)?(?:[零一二两三四五六七八九十几多0-9]+\s*份)?(?:材料|文件|文稿|资料|文档)(?:整合|合并)(?:完成|完毕|好|为(?:一份)?(?:文稿|文档|合成稿))$"#
            if plain.range(of: merged, options: .regularExpression) != nil { return true }
            if plain.hasPrefix("已整合") && plain.hasSuffix("材料") { return true }
        }
        let receipt = #"^(?:(?:i|we)(?:'ve| have)? )?(?:combined|merged|summarized) (?:the |all )?(?:[a-z0-9]+ )?(?:materials|documents|files|inputs)$"#
        if lower.range(of: receipt, options: .regularExpression) != nil { return true }
        if lower.range(of: #"^(?:the )?(?:summary|output|file|result) (?:was |has been )?(?:written|saved|created|generated)$"#,
                       options: .regularExpression) != nil { return true }
        if hasName {
            let report = ["已把", "已将", "已写入", "已生成", "已整合", "已完成", "已保存",
                          "已经写入", "已经生成", "文件已", "结果已", "摘要已", "输出已"]
            if report.contains(where: plain.hasPrefix) { return true }
        }
        guard hasName || lower.hasSuffix(" file") || lower.hasSuffix(" files") else { return false }
        return lower.range(of: #"^(?:(?:i|we)(?:'ve| have)? |(?:the )?(?:file|result|summary) (?:has been |was )?)?(?:wrote|written|created|saved|combined|generated|completed) "#,
                           options: .regularExpression) != nil
    }

    private static func isProgress(_ text: String) -> Bool {
        let progress: Set<String> = [
            "开始运行",
            "收尾",
            "在写结果",
            "在写文件",
            "工具调用",
            "工具调用完成",
            "联网",
            "思考中",
            "进行中",
            "失败",
            "等待授权",
            "写入 output/",
            "正在收取结果",
            "正在读取材料",
            "正在查找任务材料",
            "正在整理交付文件",
            "Agent 正在处理材料",
        ]
        if progress.contains(text) { return true }
        if text.hasPrefix("任务失败") { return true }
        if text.hasPrefix("识别 ") && text.range(of: #"\.[a-z0-9]{2,6}$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        return false
    }

    private static func unwrapJSON(_ text: String) -> String {
        if isJSON(text) { return text }
        guard text.hasPrefix("```") else { return text }
        var lines = text.components(separatedBy: "\n")
        guard lines.count >= 2 else { return text }
        lines.removeFirst()
        if lines.last?.hasPrefix("```") == true {
            lines.removeLast()
        }
        let inner = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return isJSON(inner) ? inner : text
    }

    private static func isRuntimeEnvelope(_ object: [String: Any]) -> Bool {
        if object["is_error"] as? Bool == true { return true }
        if object.count == 1 && object["error"] != nil { return true }
        // A business record can contain a "status" or "message". Treat it as a CLI
        // receipt only when it contains nothing except run state and acknowledgements.
        let metadata: Set<String> = ["status", "message", "result", "progress", "ok", "success", "is_error", "error"]
        if !object.isEmpty, object.keys.allSatisfy(metadata.contains) {
            let states: Set<String> = ["completed", "complete", "done", "ok", "success", "pending", "running",
                                       "started", "in_progress", "failed", "processing", "error", "waiting", "finished"]
            return object.allSatisfy { key, value in
                if value is NSNull || value is NSNumber { return true }
                guard let string = value as? String else { return false }
                let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
                return states.contains(text.lowercased()) || isProgress(text) || isCompletionReport(text)
            }
        }
        guard let event = object["type"] as? String else { return false }
        return ["thread.started", "turn.started", "turn.completed", "turn.failed", "item.started",
                "item.updated", "item.completed", "message_start", "message_stop"].contains(event)
            || (event == "result" && object["is_error"] != nil)
    }

    private static func isJSON(_ text: String, extraction: String? = nil) -> Bool {
        guard let data = text.data(using: .utf8), data.isEmpty == false else { return false }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        guard !object.isEmpty, !isRuntimeEnvelope(object) else { return false }
        switch extraction {
        case "points":
            guard let points = object["points"] as? [String], !points.isEmpty else { return false }
            return points.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                && points.contains(where: looksLikeDeliverable)
        case "quotes":
            guard let quotes = object["quotes"] as? [Any], let data = object["data"] as? [Any] else { return false }
            func hasText(_ value: Any) -> Bool {
                guard let text = value as? String else { return false }
                return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            return (quotes + data).allSatisfy { value in
                if let entry = value as? [String: Any] { return entry.values.contains(where: hasText) }
                return hasText(value)
            }
        case "todos":
            guard let tasks = object["todos"] as? [[String: Any]] else { return false }
            return tasks.allSatisfy { row in
                guard let task = row["task"] as? String, !task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
                return ["owner", "due"].allSatisfy { row[$0] is String || row[$0] is NSNull }
            }
        default: return true
        }
    }
}
