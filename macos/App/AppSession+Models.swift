import MolisDropRuntime
import MolisDropJob
import MolisDropShelf
import Foundation

extension AppSession {
    static var modelsFile: URL { MolisDropPaths.root.appendingPathComponent("models.json") }
    var currentModel: ModelConnection? {
        guard let id = settings.connectionID else { return nil }
        return models.first { $0.id == id && $0.valid }
    }
    var needsAISetup: Bool { currentModel == nil && settings.tuiEngine.engine == nil && presence == .none }
    var modelBusy: Bool { modelTask != nil || managingModel }
    var modelTarget: String {
        guard let model = currentModel else { return tuiTitle }
        return (model.name.isEmpty ? model.model : "\(model.name) · \(model.model)") + " · " + model.host
    }

    func addOwnModel() {
        configureAI()
        if !machineBusy && !tuiProcessRunning && !enteringKey { wantsNewModel = true }
    }

    func configureAI() {
        settingsSection = .machine
        settingsOpen = true
    }

    func chooseModel(_ model: ModelConnection) {
        guard !tuiProcessRunning, !machineBusy, flushStageEdit(), models.contains(model) else { return }
        resetTUISession()
        settings.connectionID = model.id
        settings.tuiEngine = .unselected
        saveSettings()
        resetModelContext()
    }

    private func persist(_ values: [ModelConnection]) throws {
        guard !protectedFiles.contains(Self.modelsFile), MolisDropPaths.save(values, to: Self.modelsFile) else { throw ModelFailure.storage }
        models = values
    }

    func saveModel(_ draft: ModelConnection, key: String) async throws {
        guard draft.valid, !tuiProcessRunning, !machineBusy else { throw ModelFailure.invalid }
        managingModel = true
        defer { managingModel = false }
        var next = draft
        let old = models.first { $0.id == draft.id }
        next.revision = UUID()
        next.checked = nil
        if !key.isEmpty {
            next.credential = UUID()
            try await ModelVault.shared.add(next, token:key)
        } else {
            guard let old, old.endpoint == draft.endpoint, old.service == draft.service else { throw ModelFailure.invalid }
            next.credential = old.credential
        }
        let previous = models
        do {
            try persist(models.filter { $0.id != next.id } + [next])
            if let old, old.credential != next.credential { try await ModelVault.shared.remove(old.credential) }
        } catch {
            if models != previous { try persist(previous) }
            if !key.isEmpty { try? await ModelVault.shared.remove(next.credential) }
            throw error
        }
        managingModel = false
        chooseModel(next)
    }

    func removeModel(_ model: ModelConnection) async throws {
        guard !machineBusy, models.contains(model) else { throw ModelFailure.busy }
        guard !protectedFiles.contains(Self.modelsFile) else { throw ModelFailure.storage }
        managingModel = true
        defer { managingModel = false }
        let previous = models
        try persist(models.filter { $0.id != model.id })
        do { try await ModelVault.shared.remove(model.credential) }
        catch {
            try persist(previous)
            throw error
        }
        modelNote = nil
        if settings.connectionID == model.id {
            settings.connectionID = nil
            settings.tuiEngine = .unselected
            resetModelContext()
            saveSettings()
        }
    }

    func checkModel(_ model: ModelConnection) {
        guard !machineBusy, models.contains(model) else { return }
        checkingModel = model.id
        modelNote = nil
        modelTask = Task {
            defer { modelTask = nil; checkingModel = nil }
            do {
                let bridge = PrologueBridge(connection:model,checkpoint:{ _ in },progress:{ _ in })
                _ = try await bridge.perform(messages:[],probe:true)
                try Task.checkCancellation()
                guard let index = models.firstIndex(of:model) else { return }
                var updated = models
                updated[index].checked = Date()
                try persist(updated)
                modelNote = model.displayName + " · " + model.host + " " + Copy.t("连接成功。图片能力需单独验证。", "Connected. Vision requires separate testing.")
            } catch {
                modelNote = Task.isCancelled ? Copy.t("已停止", "Stopped") : error.localizedDescription
            }
        }
    }

    func invoke(_ connection: ModelConnection, messages: [ModelMessage], extraction: String?, sessionID: UUID, images: [Data] = [],
                        progress: @escaping (String) -> Void) async throws -> ModelReply {
        try Task.checkCancellation()
        guard currentModel == connection else { throw AgentError.runtimeChanged }
        let file = MolisDropPaths.root.appendingPathComponent("Sessions/\(sessionID.uuidString).sealed")
        let previous = try await ModelVault.shared.read(file)
        guard messages.reduce(0, { $0 + $1.text.utf8.count }) <= 180_000 else { throw ModelFailure.limit }
        #if DEBUG
        let transport = diagnosticTransport ?? .production
        #else
        let transport = ModelTransport.production
        #endif
        let runtime = PrologueBridge(connection:connection, transport:transport, checkpoint: { data in
            try await ModelVault.shared.write(data, to:file)
        }, progress:progress)
        let result = try await runtime.perform(messages:messages,previous:previous,extraction:extraction,images:images)
        try Task.checkCancellation()
        return result
    }

    var modelExecutor: ModelExecution? {
        guard let connection = currentModel else { return nil }
        return ModelExecution(connection:connection.id,revision:connection.revision,name:modelTarget,sendImages:sendImages,
            persistReply: { attempt, bytes in
                try Task.checkCancellation()
                try await ModelVault.shared.write(bytes,to:Self.sessionFile(attempt,"reply"))
            }, discard: { attempt in await Self.discardModelJob(attempt) }) {
            [weak self] messages, extraction, attempt, images in
            guard let self else { throw CancellationError() }
            return try await self.invoke(connection,messages:messages,extraction:extraction,sessionID:attempt,images:images) { _ in }
        }
    }

    nonisolated static func sessionFile(_ id:UUID, _ suffix:String) -> URL {
        MolisDropPaths.root.appendingPathComponent("Sessions/\(id.uuidString).\(suffix)")
    }

    @discardableResult
    static func discardModelJob(_ id:UUID) -> Bool {
        do {
            for ext in ["sealed","reply"] {
                let file = sessionFile(id,ext)
                if FileManager.default.fileExists(atPath:file.path) { try FileManager.default.removeItem(at:file) }
            }
            return true
        } catch { return false }
    }

    func savedReply(for record:ResultRecord) -> URL? {
        guard let dir = record.jobDirectory, record.output == nil,
              let id = UUID(uuidString:dir.lastPathComponent) else { return nil }
        let file = Self.sessionFile(id,"reply")
        return FileManager.default.fileExists(atPath:file.path) ? file : nil
    }

    func restoreResult(_ record:ResultRecord) async {
        guard !machineBusy, let file = savedReply(for:record) else { return }
        jobInFlight = true
        defer { jobInFlight = false }
        do {
            guard let bytes = try await ModelVault.shared.read(file) else { throw ModelFailure.storage }
            try job.restoreDelivery(record,authenticatedReceipt:bytes)
            errorText = nil
            refresh()
        } catch {
            errorText = Copy.t("无法恢复文件。请检查钥匙串、目录和同名文件。未重新调用模型。",
                               "Check Keychain, the output folder and any existing file. No request was sent.")
        }
    }
}
