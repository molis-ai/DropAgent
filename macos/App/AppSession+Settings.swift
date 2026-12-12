import AppKit
import DropAgentAgent
import DropAgentIngest
import DropAgentJob
import Foundation

extension AppSession {
    var machineBusy: Bool {
        savingResults || preparingTUI || addingRuntime || jobInFlight || !runningItems.isEmpty ||
            isCapturing || !pageTasks.isEmpty || importsInProgress > 0 || isAdmittingFiles || pendingTUI != nil
    }

    var busySettingsMessage: String {
        Copy.t("任务完成后可以切换工作区或终端。", "Wait for the current operation to finish before changing folders or runtimes.")
    }

    var activeTerminalMessage: String {
        Copy.t("先结束当前会话，再切换或修改执行器。", "End the current session before changing runtimes.")
    }

    private func canChangeMachine(runtime: Bool = true) -> Bool {
        guard !runtime || !tuiProcessRunning else { errorText = activeTerminalMessage; return false }
        guard !machineBusy else { errorText = busySettingsMessage; return false }
        return flushStageEdit()
    }

    func pickTUIExecutable() {
        let panel = NSOpenPanel()
        panel.title = Copy.t("选择终端 Agent 可执行文件", "Choose a terminal agent executable")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let url = OpenPanelHost.run(panel).first {
            Task { await adoptExecutable(url) }
        }
    }

    func adoptExecutable(_ url: URL) async {
        guard canChangeMachine() else { return }
        guard FileManager.default.isExecutableFile(atPath: url.path), !url.hasDirectoryPath else {
            errorText = Copy.t("请选择可执行文件。", "Choose an executable file.")
            return
        }
        addingRuntime = true
        let help = await Task.detached(priority: .userInitiated) { HeadlessCLI.readHelp(at: url) }.value
        addingRuntime = false
        guard canChangeMachine() else { return }
        if let engine = AgentEngine.identified(
            binaryName: url.lastPathComponent,
            help: help,
            path: url.path
        ) {
            if engine == .codex {
                settings.executableOverride = url.path
            }
            settings.tuiOverrides[engine.rawValue] = url.path
            settings.tuiEngine = TUIEnginePreference(rawValue: engine.rawValue) ?? .auto
            settings.selectedCustomID = nil
        } else if let existing = settings.customRuntimes.first(where: { $0.executable == url.path }) {
            settings.selectedCustomID = existing.id
        } else {
            let custom = CustomRuntime(
                title: url.deletingPathExtension().lastPathComponent,
                executable: url.path,
                kind: AgentEngine.detectedKind(binaryName: url.lastPathComponent, help: help)
            )
            settings.customRuntimes.append(custom)
            settings.selectedCustomID = custom.id
        }
        resetTUISession()
        saveSettings()
    }

    func addRuntimeCommand(_ raw: String) async -> String? {
        guard !tuiProcessRunning else { return activeTerminalMessage }
        guard !machineBusy else { return busySettingsMessage }
        switch RuntimeCommand.parse(raw) {
        case .failure(.empty):
            return Copy.t("写命令名或可执行文件路径。", "Enter a command name or executable path.")
        case .failure(.hasArguments):
            return Copy.t("只写命令本身，不要带参数。", "Enter the command only, without arguments.")
        case .success(let command):
            let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
            let home = FileManager.default.homeDirectoryForCurrentUser
            guard let url = RuntimeCommand.resolve(command: command, pathEnvironment: path, home: home) else {
                return Copy.t("本机没找到这个命令。", "That command was not found on this Mac.")
            }
            await adoptExecutable(url)
            return nil
        }
    }

    func setTUIPreference(_ preference: TUIEnginePreference) {
        guard canChangeMachine() else { return }
        settings.tuiEngine = preference
        settings.selectedCustomID = nil
        resetTUISession()
        saveSettings()
    }

    func setCustomRuntime(_ id: String) {
        guard canChangeMachine() else { return }
        settings.selectedCustomID = id
        resetTUISession()
        saveSettings()
    }

    func removeCustomRuntime(_ id: String) {
        guard canChangeMachine() else { return }
        settings.customRuntimes.removeAll { $0.id == id }
        if settings.selectedCustomID == id {
            settings.selectedCustomID = nil
            settings.tuiEngine = .auto
        }
        resetTUISession()
        saveSettings()
    }

    func setCustomRuntimeKind(_ id: String, kind: RuntimeKind) {
        guard canChangeMachine() else { return }
        guard let index = settings.customRuntimes.firstIndex(where: { $0.id == id }) else { return }
        settings.customRuntimes[index].kind = kind
        resetTUISession()
        saveSettings()
    }

    enum WorkspaceFolder {
        case inbox
        case jobs
    }

    func setAppearance(_ value: AppearancePreference) {
        Palette.isDark = value.resolvedIsDark
        prefs.appearance = value
        savePreferences()
        applyChrome?()
    }

    func setLanguage(_ value: AppLanguage) {
        Copy.language = value
        prefs.language = value
        savePreferences()
        objectWillChange.send()
    }

    func setShowDropWheel(_ on: Bool) {
        prefs.showDropWheel = on
        savePreferences()
    }

    func chord(for slot: HotKeySlot) -> HotKeyChord {
        switch slot {
        case .toggle: return prefs.toggleHotKey
        case .capture: return prefs.captureHotKey
        case .files: return prefs.filesHotKey
        case .hide: return prefs.hideHotKey
        case .paste: return prefs.pasteHotKey
        case .copy: return prefs.copyHotKey
        case .delete: return prefs.deleteHotKey
        }
    }

    func beginRecording(_ slot: HotKeySlot) {
        shortcutConflict = nil
        recordingHotKey = slot
    }

    func cancelRecording() {
        if recordingHotKey != nil { recordingHotKey = nil }
        if shortcutConflict != nil { shortcutConflict = nil }
    }

    func applyRecordedHotKey(from event: NSEvent) {
        guard let slot = recordingHotKey, let chord = HotKeyChord.from(event: event) else { return }
        if chord == .hideDefault {
            cancelRecording()
            return
        }
        if slot.isGlobal, !chord.hasModifier {
            shortcutConflict = Copy.t("请加上修饰键，或按 Esc 取消。", "Add a modifier key or press Esc to cancel.")
            return
        }
        setHotKey(slot, chord)
        recordingHotKey = nil
    }

    func resetHotKey(_ slot: HotKeySlot) {
        setHotKey(slot, slot.defaultChord)
    }

    func setHotKey(_ slot: HotKeySlot, _ chord: HotKeyChord) {
        if slot.isGlobal, chord.hasModifier == false { return }
        let conflict = HotKeySlot.allCases.contains { other in
            guard other != slot else { return false }
            let current = self.chord(for: other)
            return current == chord ||
                (other == .delete && current == .deleteDefault && chord == .forwardDelete) ||
                (slot == .delete && chord == .deleteDefault && current == .forwardDelete)
        }
        if conflict || chord.navigatesShelf {
            shortcutConflict = Copy.t("这个组合已分配给其他操作，请换一个。", "This shortcut is in use by another action. Try another combination.")
            return
        }
        shortcutConflict = nil
        switch slot {
        case .toggle: prefs.toggleHotKey = chord
        case .capture: prefs.captureHotKey = chord
        case .files: prefs.filesHotKey = chord
        case .hide: prefs.hideHotKey = chord
        case .paste: prefs.pasteHotKey = chord
        case .copy: prefs.copyHotKey = chord
        case .delete: prefs.deleteHotKey = chord
        }
        savePreferences()
        onApplyHotKeys?()
    }

    func pickWorkspaceFolder(_ kind: WorkspaceFolder) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = Copy.t("选择", "Choose")
        panel.message = kind == .inbox
            ? Copy.t("选择存放文件副本的文件夹。", "Choose the folder for staged file copies.")
            : Copy.t("选择存放输出结果的文件夹。", "Choose the folder for recipe results.")
        guard let url = OpenPanelHost.run(panel).first else { return }
        setWorkspaceFolder(kind, url: url)
    }

    func setWorkspaceFolder(_ kind: WorkspaceFolder, url: URL?) {
        guard canChangeMachine(runtime: false) else { return }
        if let url {
            do {
                try Self.prepareWorkspaceDirectory(url)
            } catch {
                errorText = Copy.t("这个文件夹不能用。", "That folder cannot be used.")
                return
            }
        }
        switch kind {
        case .inbox:
            prefs.inboxPath = url?.path
            DropAgentPaths.inboxOverride = url
        case .jobs:
            prefs.jobsPath = url?.path
            DropAgentPaths.jobsOverride = url
        }
        try? DropAgentPaths.ensure()
        ingest = IngestService(shelf: shelf, inboxRoot: DropAgentPaths.inbox)
        job = JobService(shelf: shelf, agent: jobRunner ?? agent, jobsRoot: DropAgentPaths.jobs)
        savePreferences()
    }

    private static func prepareWorkspaceDirectory(_ url: URL) throws {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: url.path, isDirectory: &isDir) {
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
            if values.isSymbolicLink == true { throw IngestError.symlinkRejected }
            if isDir.boolValue == false { throw IngestError.unsupported }
        } else {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
        if fm.isWritableFile(atPath: url.path) == false {
            throw IngestError.unsupported
        }
    }
}
