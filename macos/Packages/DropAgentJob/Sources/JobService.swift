import DropAgentAgent
import DropAgentShelf
import Foundation
import os

public struct JobService: Sendable {
    private let shelf: ShelfStore
    private let agent: AgentRunning
    private let jobsRoot: URL
    private let control = JobControl()

    public init(shelf: ShelfStore, agent: AgentRunning, jobsRoot: URL) {
        self.shelf = shelf
        self.agent = agent
        self.jobsRoot = jobsRoot
    }

    public func cancel() {
        control.markCancelled()
        agent.cancelCurrent()
    }

    @discardableResult
    public func deleteOwnedOutput(_ record: ResultRecord) -> Bool {
        do {
            guard let directory = try ownedDirectory(for: record) else { return true }
            JobWorkspace.forceRemove(directory)
            return !FileManager.default.fileExists(atPath: directory.path)
        } catch {
            return false
        }
    }

    /// The user can inspect an interrupted task, without accepting any partial output.
    public func retainedDirectory(for record: ResultRecord) -> URL? {
        guard record.status == .failed, record.jobDirectory != nil else { return nil }
        return try? ownedDirectory(for: record)
    }

    private func ownedDirectory(for record: ResultRecord) throws -> URL? {
        let outputDir = record.output?.deletingLastPathComponent()
        // Legacy failures without a manifest reference have no provable owner.
        guard let jobDir = outputDir?.deletingLastPathComponent() ?? record.jobDirectory else { return nil }
        guard jobDir.isFileURL, UUID(uuidString: jobDir.lastPathComponent) != nil,
              outputDir == nil || outputDir?.lastPathComponent == "output",
              record.jobDirectory == nil || record.jobDirectory?.standardizedFileURL == jobDir.standardizedFileURL,
              jobDir.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
                == jobsRoot.resolvingSymlinksInPath().standardizedFileURL.path else { throw CocoaError(.fileReadCorruptFile) }

        let manifestURL = jobDir.appendingPathComponent("manifest.json")
        do {
            let properties = try jobDir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard properties.isDirectory == true, properties.isSymbolicLink == false else { throw CocoaError(.fileReadCorruptFile) }
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
        guard (try? manifestURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              manifest["id"] as? String == jobDir.lastPathComponent,
              record.output == nil || manifest["output"] as? String == record.output?.lastPathComponent,
              let inputs = manifest["items"] as? [[String: Any]],
              inputs.count == record.sourceItemIDs.count,
              inputs.compactMap({ $0["id"] as? String }) == record.sourceItemIDs.map(\.rawValue) else { throw CocoaError(.fileReadCorruptFile) }
        return jobDir.resolvingSymlinksInPath().standardizedFileURL
    }

    public func start(
        itemIDs: [ItemID],
        recipe: RecipeID,
        optionID: String? = nil,
        custom: CustomJobSpec? = nil,
        expectedRuntime: AgentPresence? = nil,
        model: ModelExecution? = nil
    ) async throws -> JobID {
        guard !itemIDs.isEmpty else { throw JobError.emptySelection }
        if recipe == .shortcut, custom == nil { throw JobError.notStartable }
        guard control.begin() else { throw JobError.notStartable }
        defer { control.end() }
        if Task.isCancelled { throw AgentError.cancelled }
        let spec = RecipeCatalog.spec(recipe)
        let requiresAgent = custom != nil || spec.requiresAgent
        let extraction = recipe == .extract ? optionID : nil
        let byok = requiresAgent ? model : nil
        let presence: AgentPresence = requiresAgent && byok == nil ? agent.discover(settings: agent.settings) : .none
        if control.isCancelled || Task.isCancelled { throw AgentError.cancelled }
        let accepted = custom?.acceptedKinds ?? spec.acceptedKinds
        let outputName = custom?.outputFileName ?? spec.outputFileName
        let displayTitle = custom?.title ?? spec.fullTitle
        guard Set(itemIDs).count == itemIDs.count, outputName == (outputName as NSString).lastPathComponent,
              !["", ".", ".."].contains(outputName) else { throw JobError.notStartable }
        if requiresAgent && byok == nil {
            guard presence.executable != nil else { throw JobError.noAgent }
            if let expectedRuntime, expectedRuntime != presence { throw AgentError.runtimeChanged }
        }

        var items: [Item] = []
        for id in itemIDs {
            guard let item = shelf.item(id: id), !item.parts.isEmpty else { throw JobError.missingItem }
            guard !item.isAwaitingPage else { throw JobError.pagePending }
            guard item.status == .idle || item.status == .confirm || item.status == .failed || item.status == .sent else {
                throw JobError.notStartable
            }
            guard accepted.contains(item.kind) else {
                throw JobError.notStartable
            }
            items.append(item)
        }
        guard items.count >= recipe.minimumCount else { throw JobError.notStartable }
        let jobID = JobID()
        let dir = jobsRoot.appendingPathComponent(jobID.rawValue, isDirectory: true)
        let input = dir.appendingPathComponent("input", isDirectory: true)
        let work = dir.appendingPathComponent("work", isDirectory: true)
        let output = dir.appendingPathComponent("output", isDirectory: true)
        let outputFile = output.appendingPathComponent(outputName)
        let shown: IsolationShown = byok != nil ? .safeCopy : requiresAgent ? Self.shown(for: presence.isolation) : .safeCopy
        do {
            let recovery = ResultRecord(
                sourceItemIDs: items.map(\.id), recipe: displayTitle,
                title: ResultRecord.uniqueTitle(outputName, among: shelf.results().map(\.title)),
                kind: spec.outputKind, jobDirectory: dir, isolationShown: shown, status: .failed,
                failureReason: byok != nil ? "上次请求结果未知，可能已计费。未自动重发。" : "上次处理已中断，请重新选择动作。"
            )
            try shelf.beginJob(items, recipe: displayTitle, isolation: shown, ifInterrupted: recovery)
        } catch {
            throw JobError.notStartable
        }
        var created = false
        var prepared = false
        var relativeNames: [String] = []
        do {
            try FileManager.default.createDirectory(at: jobsRoot, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            created = true
            try JobWorkspace.writeManifest(
                dir: dir,
                jobID: jobID,
                recipe: recipe,
                agent: byok.map { "Molis Prologue · " + $0.name } ?? localAgentName(recipe, presence: presence),
                isolation: requiresAgent ? presence.isolation : .none,
                outputName: outputName,
                items: items
            )
            try FileManager.default.createDirectory(at: input, withIntermediateDirectories: false)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

            var sources: [ModelMaterial.Source] = []
            for item in items {
                let start = relativeNames.count
                for part in item.parts {
                    if control.isCancelled || Task.isCancelled { throw AgentError.cancelled }
                    guard part.name == (part.name as NSString).lastPathComponent, !["", ".", ".."].contains(part.name) else {
                        throw JobError.missingItem
                    }
                    let destInput = JobWorkspace.uniqueURL(in: input, preferredName: part.name, reserving: outputName)
                    let destWork = work.appendingPathComponent(destInput.lastPathComponent)
                    try JobWorkspace.copyRegular(from: part.url, to: destInput)
                    if byok == nil { try FileManager.default.copyItem(at: destInput, to: destWork) }
                    relativeNames.append(destInput.lastPathComponent)
                }
                sources.append(.init(id: item.id, title: item.title, kind: item.kind, names: Array(relativeNames[start...]), originalNames: item.parts.map(\.name)))
            }
            try JSONEncoder().encode(sources).write(to: dir.appendingPathComponent("inputs.json"), options: .withoutOverwriting)
            try JobWorkspace.freezeReadOnly(at: input)
            try JobWorkspace.appendEvent(dir: dir, message: byok == nil ? "复制到 input/ 与 work/" : "已冻结 input/ 的任务副本")
            prepared = true
            let runningIDs = Set(itemIDs)
            if control.isCancelled || Task.isCancelled {
                throw AgentError.cancelled
            }
            var modelUsage: ModelUsage?
            var lastMessage = ""
            if let byok {
                let frozen = sources.compactMap { $0.item(in: input) }
                guard frozen.count == items.count, let attempt = UUID(uuidString: jobID.rawValue) else { throw JobError.missingItem }
                shelf.reportProgress("正在准备发送的材料", for: runningIDs)
                let (messages, images) = try await ModelMaterial.messages(recipe, option: optionID, custom: custom, items: frozen, includeImages: byok.sendImages)
                guard !control.isCancelled, !Task.isCancelled else { throw AgentError.cancelled }
                let choice = RecipeCatalog.resolvedChoiceID(recipe, optionID: optionID)
                let request: [String:String] = ["connection":byok.connection.uuidString, "revision":byok.revision.uuidString,
                    "attempt":jobID.rawValue,"action":recipe.rawValue, "option":choice,"images":String(images.count),
                    "output":outputName,"materials":itemIDs.map(\.rawValue).joined(separator:",")]
                try JSONEncoder().encode(request).write(to: dir.appendingPathComponent("request.json"), options:.withoutOverwriting)
                shelf.reportProgress("正在等待模型回复", for: runningIDs)
                let response = try await byok.execute(messages, recipe == .extract ? choice : nil, attempt, images)
                guard !control.isCancelled, !Task.isCancelled else { throw AgentError.cancelled }
                modelUsage = .init(input:response.input,output:response.output,total:response.total)
                let saved = CompletedModelJob(request:request,reply:response)
                try await byok.persistReply(attempt,try JSONEncoder().encode(saved))
                guard !control.isCancelled, !Task.isCancelled else { throw AgentError.cancelled }
                let receipt = ["attempt":jobID.rawValue,"run":response.run ?? "","session":response.session ?? "",
                               "input":response.input.map(String.init) ?? "unknown", "output":response.output.map(String.init) ?? "unknown"]
                try JSONEncoder().encode(receipt).write(to: dir.appendingPathComponent("receipt.json"), options:.atomic)
                try Self.deliver(response.text, at: outputFile, extraction: recipe == .extract ? choice : nil)
            } else if requiresAgent {
                let promptFile = dir.appendingPathComponent("prompt.txt")
                let listed = AgentMaterialName.list(relativeNames)
                // Print-only commands have no interactive write approval. Ask
                // for the body and let the app deliver it without changing permissions.
                let directReply = presence.engine == .claude || presence.engine == .gemini
                let body: String
                if let custom {
                    body = RecipeCatalog.fileGuardrail(outputFileName: outputName, directReply: directReply) + "\n" + custom.prompt + "\n"
                } else {
                    body = RecipeCatalog.prompt(for: recipe, choiceID: optionID, directReply: directReply)
                }
                let prompt = body + "\n材料：\n" + listed + "\n"
                try Data(prompt.utf8).write(to: promptFile)
                let request = AgentRunRequest(
                    workdir: work,
                    promptFile: promptFile,
                    outputFile: outputFile,
                    isolation: presence.isolation,
                    network: spec.needsNetwork,
                    runtime: presence
                )
                let result = try await agent.run(request) { event in
                    let text = Self.displayEvent(event.message)
                    try? JobWorkspace.appendEvent(dir: dir, message: event.message)
                    shelf.reportProgress(text, for: runningIDs)
                }
                if control.isCancelled || Task.isCancelled { throw AgentError.cancelled }
                guard result.exitCode == 0 else { throw AgentError.failed(result.exitCode) }
                lastMessage = result.lastMessage
            } else {
                switch recipe {
                case .imageText:
                    try await runImageText(
                        names: relativeNames,
                        work: work,
                        outputFile: outputFile,
                        dir: dir,
                        choiceID: optionID,
                        runningIDs: runningIDs
                    )
                case .pdfText:
                    try await runPdfText(
                        names: relativeNames,
                        work: work,
                        outputFile: outputFile,
                        dir: dir,
                        runningIDs: runningIDs
                    )
                default:
                    throw JobError.notStartable
                }
            }
            if requiresAgent && byok == nil {
                try RecipeOutput.collect(
                    into: outputFile, work: work, lastMessage: lastMessage,
                    inputNames: relativeNames, input: input, extraction: extraction
                )
            }
            try JobWorkspace.appendEvent(dir: dir, message: "写入 output/")
            let mismatch = items.contains(where: hashMismatch)
            if control.isCancelled || Task.isCancelled { throw AgentError.cancelled }
            shelf.finishJob(items, result:
                ResultRecord(
                    sourceItemIDs: items.map(\.id),
                    recipe: displayTitle,
                    title: ResultRecord.uniqueTitle(outputName, among: shelf.results().map(\.title)),
                    kind: spec.outputKind,
                    output: outputFile,
                    isolationShown: shown,
                    status: mismatch ? .failed : .done,
                    modelUsage: modelUsage,
                    failureReason: mismatch ? "原件中途变了，结果按副本做的" : nil
                )
            )
        } catch {
            let cancelled = control.isCancelled || error as? AgentError == .cancelled || error is CancellationError
            if created && (!prepared || cancelled) { JobWorkspace.forceRemove(dir) }
            if cancelled {
                if let byok, let attempt = UUID(uuidString:jobID.rawValue) { await byok.discard(attempt) }
                shelf.finishJob(items, result: nil)
                throw AgentError.cancelled
            }
            let reason = (error as? LocalizedError)?.errorDescription ?? Self.failureCopy(error, lastEvent: items.first.flatMap { shelf.item(id: $0.id)?.event } ?? "")
            // An agent may exit unsuccessfully after writing a genuine file in
            // work/. Keep that file accessible with the failure, never its log.
            if prepared, requiresAgent, byok == nil, !RecipeOutput.hasDeliverable(outputFile, extraction: extraction) {
                try? RecipeOutput.collect(into: outputFile, work: work, lastMessage: "",
                                          inputNames: relativeNames, input: input, extraction: extraction)
            }
            let existing = prepared && RecipeOutput.hasDeliverable(outputFile, extraction: extraction) ? outputFile : nil
            shelf.finishJob(items, result:
                ResultRecord(
                    sourceItemIDs: items.map(\.id),
                    recipe: displayTitle,
                    title: ResultRecord.uniqueTitle(outputName, among: shelf.results().map(\.title)),
                    kind: spec.outputKind,
                    output: existing,
                    jobDirectory: prepared && existing == nil ? dir : nil,
                    isolationShown: shown,
                    status: .failed,
                    failureReason: reason
                )
            )
            throw error
        }

        return jobID
    }

    private struct CompletedModelJob: Codable {
        let request: [String:String]
        let reply: ModelReply
    }

    /// Only an authenticated local receipt can authorize a repair. This path has
    /// no executor and cannot dispatch a model request, even on a failed retry.
    public func restoreDelivery(_ record: ResultRecord, authenticatedReceipt: Data) throws {
        guard control.begin() else { throw JobError.notStartable }
        defer { control.end() }
        let saved = try JSONDecoder().decode(CompletedModelJob.self,from:authenticatedReceipt)
        guard record.output == nil, record.status == .failed, shelf.result(id:record.id) == record,
              let dir = try ownedDirectory(for:record), saved.request["attempt"] == dir.lastPathComponent,
              let name = saved.request["output"], name == (name as NSString).lastPathComponent,
              !["",".",".."].contains(name), saved.reply.error == nil,
              saved.request["materials"] == record.sourceItemIDs.map(\.rawValue).joined(separator:",")
        else { throw JobError.notStartable }
        let requestFile = dir.appendingPathComponent("request.json")
        let folder = dir.appendingPathComponent("output",isDirectory:true)
        let file = folder.appendingPathComponent(name)
        let extraction = saved.request["action"] == RecipeID.extract.rawValue ? saved.request["option"] : nil
        guard try requestFile.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink == false,
              try JSONDecoder().decode([String:String].self,from:Data(contentsOf:requestFile)) == saved.request,
              try folder.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink == false,
              let object = try JSONSerialization.jsonObject(with:Data(contentsOf:dir.appendingPathComponent("manifest.json"))) as? [String:Any],
              object["output"] as? String == name, object["recipe"] as? String == saved.request["action"],
              let expected = RecipeOutput.validBody(saved.reply.text,named:name,extraction:extraction)
        else { throw JobError.missingOutput }
        if FileManager.default.fileExists(atPath:file.path) {
            guard RecipeOutput.hasDeliverable(file, extraction:extraction),
                  try Data(contentsOf:file) == Data(expected.utf8) else { throw JobError.missingOutput }
        } else {
            try Self.deliver(saved.reply.text,at:file,extraction:extraction)
        }
        shelf.patchResult(id:record.id) {
            $0.output = file
            $0.jobDirectory = nil
            $0.status = .done
            $0.modelUsage = .init(input:saved.reply.input,output:saved.reply.output,total:saved.reply.total)
            $0.failureReason = nil
        }
    }

    public func inputSnapshots(for record: ResultRecord) -> [Item] {
        guard let dir = try? ownedDirectory(for: record),
              let bytes = try? Data(contentsOf: dir.appendingPathComponent("inputs.json")),
              let sources = try? JSONDecoder().decode([ModelMaterial.Source].self, from: bytes),
              sources.map(\.id) == record.sourceItemIDs else { return [] }
        let root = dir.appendingPathComponent("input")
        guard (try? root.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink) == false else { return [] }
        let items = sources.compactMap { $0.item(in: root) }
        return items.count == sources.count ? items : []
    }

    private static func deliver(_ text: String, at file: URL, extraction: String?) throws {
        guard let value = RecipeOutput.validBody(text, named: file.lastPathComponent, extraction: extraction)
        else { throw extraction == nil ? JobError.missingOutput : JobError.invalidJSON }
        let scratch = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try Data(value.utf8).write(to: scratch, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: scratch) }
        try FileManager.default.moveItem(at: scratch, to: file)
        guard RecipeOutput.hasDeliverable(file, extraction: extraction) else { throw JobError.missingOutput }
    }

    public func saveReply(_ text: String, title: String = "reply.md") throws -> ResultRecord {
        guard title == (title as NSString).lastPathComponent, title.hasSuffix(".md") else { throw JobError.notStartable }
        let id = JobID()
        let root = jobsRoot.appendingPathComponent(id.rawValue, isDirectory: true)
        let file = root.appendingPathComponent("output", isDirectory: true).appendingPathComponent(title)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try JobWorkspace.writeManifest(dir: root, jobID: id, recipe: .shortcut, agent: "Molis Prologue",
                                           isolation: .none, outputName: title, items: [])
            try Self.deliver(text, at: file, extraction: nil)
            return shelf.addResult(ResultRecord(sourceItemIDs: [], recipe:"保存回答",
                title:ResultRecord.uniqueTitle(title, among:shelf.results().map(\.title)), kind:.markdown,
                output:file, isolationShown:.safeCopy, status:.done))
        } catch {
            JobWorkspace.forceRemove(root)
            throw error
        }
    }

    public func job(id: JobID) -> JobRecord? {
        let dir = jobsRoot.appendingPathComponent(id.rawValue, isDirectory: true)
        let manifestURL = dir.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        let recipe = RecipeID(rawValue: object["recipe"] as? String ?? "") ?? .summarize
        let itemIDs = ((object["items"] as? [[String: Any]]) ?? []).compactMap { row -> ItemID? in
            guard let value = row["id"] as? String, value.isEmpty == false else { return nil }
            return ItemID(rawValue: value)
        }
        let outputDir = dir.appendingPathComponent("output", isDirectory: true)
        let name = object["output"] as? String ?? RecipeCatalog.spec(recipe).outputFileName
        guard (name as NSString).lastPathComponent == name else { return nil }
        let outputFile = outputDir.appendingPathComponent(name)
        return JobRecord(
            id: id,
            recipe: recipe,
            itemIDs: itemIDs,
            directory: dir,
            outputFile: FileManager.default.fileExists(atPath: outputFile.path) ? outputFile : outputDir
        )
    }

    private func hashMismatch(_ item: Item) -> Bool {
        guard let expected = item.sourceChecksum else { return false }
        guard item.sourceURL.isFileURL else { return false }
        guard FileManager.default.fileExists(atPath: item.sourceURL.path) else { return true }
        let current = (try? FileDigest.sha256(of: item.sourceURL)) ?? ""
        return current != expected
    }

    private static func shown(for grade: IsolationGrade) -> IsolationShown {
        switch grade {
        case .workspace: return .workspace
        case .unknown: return .unconfirmed
        case .tui: return .tui
        case .none: return .none
        }
    }

    private func runImageText(
        names: [String],
        work: URL,
        outputFile: URL,
        dir: URL,
        choiceID: String?,
        runningIDs: Set<ItemID>
    ) async throws {
        let languages = ImageText.languages(
            choiceID: RecipeCatalog.resolvedChoiceID(.imageText, optionID: choiceID)
        )
        var pages: [(name: String, lines: [ImageTextLine])] = []
        for name in names {
            if control.isCancelled || Task.isCancelled { throw AgentError.cancelled }
            let event = "识别 \(name)"
            try JobWorkspace.appendEvent(dir: dir, message: event)
            shelf.reportProgress(event, for: runningIDs)
            let lines = try await ImageText.recognize(
                url: work.appendingPathComponent(name),
                languages: languages
            )
            pages.append((name, lines))
        }
        if control.isCancelled || Task.isCancelled { throw AgentError.cancelled }
        try ImageText.markdown(pages: pages).write(to: outputFile, atomically: true, encoding: .utf8)
    }

    private func runPdfText(
        names: [String],
        work: URL,
        outputFile: URL,
        dir: URL,
        runningIDs: Set<ItemID>
    ) async throws {
        var files: [(name: String, pages: [String])] = []
        for name in names {
            if control.isCancelled || Task.isCancelled { throw AgentError.cancelled }
            let event = "抽出 \(name)"
            try JobWorkspace.appendEvent(dir: dir, message: event)
            shelf.reportProgress(event, for: runningIDs)
            let pages = try await PDFText.pages(url: work.appendingPathComponent(name))
            guard !pages.isEmpty else { throw PDFTextError.noText }
            files.append((name, pages))
        }
        if control.isCancelled || Task.isCancelled { throw AgentError.cancelled }
        try PDFText.markdown(files: files).write(to: outputFile, atomically: true, encoding: .utf8)
    }

    private func localAgentName(_ recipe: RecipeID, presence: AgentPresence) -> String {
        if RecipeCatalog.spec(recipe).requiresAgent {
            return presence.engine?.rawValue ?? "none"
        }
        switch recipe {
        case .pdfText: return "pdfkit"
        default: return "vision"
        }
    }

}

private extension JobService {
    static func displayEvent(_ message: String) -> String {
        let line = message.split(whereSeparator: \.isNewline).first.map(String.init) ?? message
        if line.count <= 48 { return line }
        return String(line.prefix(47)) + "…"
    }

    static func failureCopy(_ error: Error, lastEvent: String) -> String {
        if lastEvent.contains("失败") {
            return lastEvent
        }
        switch error {
        case JobError.missingOutput:
            return "这次没有生成文件"
        case JobError.invalidJSON:
            return "抽取结果缺少所选字段或 JSON 格式有误，请重试。"
        case AgentError.notFound:
            return "未找到所选终端 Agent"
        case AgentError.timedOut:
            return "终端长时间没有响应，请检查登录状态后重试。"
        case AgentError.outputTooLarge:
            return "终端输出过大，请缩小材料范围后重试。"
        case AgentError.runtimeChanged:
            return "执行器已变化，请重新确认。"
        case CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile, JobError.missingItem:
            return "材料副本已缺失，请重新添加。"
        case CocoaError.fileWriteOutOfSpace:
            return "磁盘空间不足，清理空间后请重试。"
        case CocoaError.fileWriteNoPermission, CocoaError.fileWriteVolumeReadOnly:
            return "无法写入任务目录，请检查工作区权限。"
        case ImageTextError.unreadable:
            return "打不开这张图"
        case PDFTextError.unreadable:
            return "打不开这份 PDF"
        case PDFTextError.noText:
            return "PDF 没有可读取的文字，本机识别也未找到正文。"
        case PDFTextError.locked:
            return "这份 PDF 有密码，抽不出文字"
        default:
            return "任务失败"
        }
    }
}
