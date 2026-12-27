import Combine
import MolisDropRuntime
import MolisDropIngest
import MolisDropJob
import MolisDropPasteboard
import MolisDropShelf
import MolisDropTUI
import Foundation
import SwiftUI
import AppKit

enum AITab: String {
    case work
    case tty
    case result
}

enum PaneFocus: String {
    case clipboard
    case input
    case result
}

struct TTYLine: Identifiable, Equatable {
    var id = UUID()
    var kind: String
    var text: String
}

@MainActor
final class AppSession: ObservableObject {
    let shelf: ShelfStore
    var ingest: IngestService
    var job: JobService
    let tui: TUIService
    let agent: AgentService
    let spotlight = SpotlightSearch()
    let jobRunner: (any AgentRunning)?
    var applyChrome: (() -> Void)?
    var onPanelInteraction: (() -> Void)?
    var onFinishExternalDrag: (() -> Void)?
    var onApplyHotKeys: (() -> Void)?
    let clipMenu = ClipHistoryWindow()
    let clipHistory: ClipHistoryStore
    @Published var clipHistoryOpen = false
    @Published var clipRecords: [ClipRecord] = []
    @Published var clipSelection: Set<ClipID> = []
    @Published var clipMultiSelect = false
    @Published var currentClipFingerprint: String?
    @Published var oversizedClipboard = false
    var clipDragging = false
    var clipWatchTask: Task<Void, Never>?
    var lastPasteboardChange = Int.min
    var enteringKey = false
    var autoStaged: (change: Int, urls: [URL], ids: [ItemID])?
    @Published var recordingHotKey: HotKeySlot?
    private var cancellables = Set<AnyCancellable>()

    @Published var items: [Item] = []
    @Published var results: [ResultRecord] = []
    @Published var selectedResultID: ResultID? {
        didSet {
            if oldValue != selectedResultID { additionalResultIDs.removeAll() }
        }
    }
    @Published var additionalResultIDs = Set<ResultID>()
    var importGeneration = 0
    @Published var paneFocus: PaneFocus = .input
    @Published var comparingResult = false
    @Published var comparisonSourceID: ItemID?
    @Published var folderPreviewURL: URL?
    @Published var clipboardExpanded = true
    @Published var materialsExpanded = true
    @Published var resultsExpanded = true
    @Published var presence: AgentPresence = .none
    @Published var recipePresence: AgentPresence = .none
    @Published var installedEngines: [AgentPresence] = []
    @Published var probingRuntime = false
    @Published var cliLoginNeeded: AgentEngine?
    @Published var helpUnavailable = false
    @Published var addingRuntime = false
    private var presenceProbe: Task<Void, Never>?
    private var probingSettings: AgentSettings?
    private var lastProbeTime: TimeInterval = 0
    @Published var aiTab: AITab = .work
    @Published var otherOpen = false
    @Published var actionBarEditing = false
    @Published var draggingActionID: String?
    @Published var shortcutDraft: ShortcutDraft?
    @Published var shortcutPoolNotice: ShortcutPoolNotice?
    @Published private(set) var editingCopy: (id: ItemID, url: URL)?
    var stageEditing: Bool { editingCopy != nil }
    @Published var recipeOptions: [RecipeID: String] = [:]
    @Published var multiSelect = false
    @Published var promptText: String = ""
    @Published var copiedID: ItemID?
    @Published var lastExport: (ids: [ResultID], files: [URL])?
    @Published var ttyLines: [TTYLine] = []
    @Published var errorText: String?
    @Published var saveIssues = Set<SaveIssue>()
    var protectedFiles = Set<URL>()
    @Published var shortcutConflict: String?
    @Published var jobInFlight = false
    var activeRun: Task<JobID, Error>?
    @Published var savingResults = false
    @Published var pendingTUI: PreparedTUISend?
    @Published var preparingTUI = false
    var onStopTerminal: (() -> Void)?
    var terminalCleanup: Task<Void, Never>?
    @Published var confirmTerminalEnd = false
    var pendingNote = ""
    @Published var tuiSessionDirectory: URL?
    @Published var sendImages = false
    @Published var models: [ModelConnection] = []
    @Published var modelTask: Task<Void,Never>?
    @Published var managingModel = false
    @Published var modelNote: String?
    @Published var checkingModel: UUID?
    @Published var conversation: ModelConversation?
    @Published var answerNeedsSaving = false
    @Published var savingAnswer = false
    #if DEBUG
    var diagnosticTransport: ModelTransport?
    #endif
    @Published var excludedAttachments = Set<ItemID>()
    @Published var chatPreview = ""
    @Published var pendingQuestion: ChatQuestion?
    @Published var settings = AgentSettings()
    @Published var prefs = AppPreferences.default
    @Published var deletionRequest: DeletionRequest?
    @Published var directoryVisible = true
    @Published var wantsNewModel = false
    @Published var settingsOpen = false {
        didSet { if !settingsOpen { cancelRecording(); wantsNewModel = false } }
    }
    @Published var settingsSection: SettingsSection = .setup {
        didSet { if settingsSection != .shortcuts { cancelRecording() } }
    }
    @Published var offerPrivacySettings = false
    @Published var offerCaptureRetry = false
    @Published var setup = PageAdmitSetup.empty
    @Published var setupPermissionsOverride: PageAdmitSetup?
    @Published var suppressSetupCard = false
    @Published var setupCardRequested = false
    @Published var askedAccessibility = false
    @Published var authorizingID: String?
    @Published var tuiProcessRunning = false
    @Published var ptyLive = false
    @Published var isCapturing = false
    var isAdmittingFiles = false
    var captureInFlight = false
    var waitingForPages: (token: UUID, ids: Set<ItemID>)?
    var pageTasks: [ItemID: Task<Void, Never>] = [:]
    @Published var importsInProgress = 0
    var retryFrontFiles = false
    var filesPrivacy: FilesPrivacy = .none
    var lastFrontBundle: String?
    var lastFrontPID: pid_t = 0
    var hasFrozenFront = false
    @Published var systemDragActive = false
    @Published var panelDropOffered = false
    private var externalDropTaken = false
    private var externalDropChangeCount = Int.min
    let dragBoard: NSPasteboard
    let clipboardBoard: NSPasteboard
    var shelfDragGeneration = 0
    var shelfDragIDs: [ItemID] = []
    @Published var hotKeyToggleOK = true
    @Published var hotKeyCaptureOK = true
    @Published var hotKeyFilesOK = true
    @Published var tuiEpoch = UUID()
    @Published private var onboarded = false
    var lastCaptureToken: PageAdmitToken?
    var setupRefreshing = false
    @Published var authorizationSlow = false
    @Published var setupLoaded = false
    var setupPanelVisible = false
    var setupWatchCount = 0
    var setupWatchTask: Task<Void, Never>?

    enum FilesPrivacy {
        case none
        case accessibility
        case finder
    }

    init(jobRunner: (any AgentRunning)? = nil, dragBoard: NSPasteboard = .init(name: .drag),
         clipboardBoard: NSPasteboard = .general) {
        self.dragBoard = dragBoard
        self.clipboardBoard = clipboardBoard
        self.jobRunner = jobRunner
        let loadedPrefs = (try? MolisDropPaths.load(AppPreferences.self, from: MolisDropPaths.prefsFile, fallback: .default))
        let initialPreferences = loadedPrefs ?? .default
        prefs = initialPreferences
        MolisDropPaths.inboxOverride = initialPreferences.inboxURL
        MolisDropPaths.jobsOverride = initialPreferences.jobsURL
        Copy.language = initialPreferences.language
        try? MolisDropPaths.ensure()
        let savedSettings = try? MolisDropPaths.load(AgentSettings.self, from: MolisDropPaths.settingsFile, fallback: AgentSettings())
        let loaded = savedSettings ?? AgentSettings()
        settings = loaded
        let savedModels = try? MolisDropPaths.load([ModelConnection].self,from:Self.modelsFile,fallback:[])
        models = savedModels ?? []
        shelf = ShelfStore(fileURL: MolisDropPaths.shelfFile)
        clipHistory = ClipHistoryStore(directory: MolisDropPaths.clipboard)
        ingest = IngestService(shelf: shelf, inboxRoot: MolisDropPaths.inbox)
        agent = AgentService(runner: CodexCLI(), settings: loaded) { runtime, home, cwd in
            try IsolatedTUIHome.prepare(presence: runtime, at: home, cwd: cwd)
        }
        job = JobService(shelf: shelf, agent: jobRunner ?? agent, jobsRoot: MolisDropPaths.jobs)
        tui = TUIService(shelf: shelf, agent: agent, inboxRoot: MolisDropPaths.tuiInbox)
        Palette.isDark = prefs.appearance.resolvedIsDark
        let args = ProcessInfo.processInfo.arguments
        suppressSetupCard = args.contains("--e2e") || args.contains("--preview") || args.contains("--capture")
        onboarded = FileManager.default.fileExists(atPath: MolisDropPaths.onboardedFile.path)
        if let savedSettings {
            do {
                if try MolisDropPaths.upgrade(savedSettings, file: MolisDropPaths.settingsFile, marker: "runtimeFormat"),
                   savedSettings.tuiEngine == .unselected && savedSettings.connectionID == nil {
                    errorText = Copy.t("已保留旧设置。请在「AI 与存储」中配置模型，或选择 Codex、Claude Code、Gemini CLI。",
                                       "Previous settings were saved. In AI & Storage, add a model or choose Codex, Claude Code or Gemini CLI.")
                }
            } catch { protectUnreadable(MolisDropPaths.settingsFile) }
        }
        if let loadedPrefs {
            do {
                if try MolisDropPaths.upgrade(loadedPrefs, file: MolisDropPaths.prefsFile, marker: "clipboardConsentVersion"),
                   protectedFiles.isEmpty {
                    let tip = Copy.t("剪贴板记录和自动暂存已暂停，可在设置中分别开启。", "Clipboard history and automatic staging are paused. Enable either in Settings.")
                    errorText = [errorText, tip].compactMap { $0 }.joined(separator: " ")
                }
            } catch { protectUnreadable(MolisDropPaths.prefsFile) }
        }
        if loadedPrefs == nil { protectUnreadable(MolisDropPaths.prefsFile) }
        if savedSettings == nil { protectUnreadable(MolisDropPaths.settingsFile) }
        if savedModels == nil { protectUnreadable(Self.modelsFile) }
        switch shelf.load() {
        case .clean: break
        case .interrupted:
            errorText = Copy.t("上次有任务中断。材料已保留，可重新选择动作。", "A task was interrupted. Your materials are here. Choose an action to retry.")
        case .backedUp(let file):
            errorText = Copy.t("上次的材料列表无法读取，已保留为 ", "Unreadable file list saved as ") + file.lastPathComponent
        case .unreadable: setSaveIssue(.shelf, true)
        }
        StageEdit.onSaveStateChange { [weak self] saved in
            Task { @MainActor in self?.setSaveIssue(.draft, !saved) }
        }
        refreshPresence()
        refresh()
        refreshSetup()
        shelf.onChange = { [weak self] in
            Task { @MainActor in
                self?.refresh()
            }
        }
        clipHistory.onChange = { [weak self] in
            Task { @MainActor in
                self?.refreshClips()
            }
        }
        refreshClips()
        if !suppressSetupCard && (prefs.observeClipboard || prefs.stageCopiedFiles) {
            startClipWatch()
        }
        spotlight.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    func refresh() {
        setSaveIssue(.shelf, shelf.hasUnsavedChanges)
        items = shelf.items()
        if items.isEmpty == false { markOnboarded() }
        results = shelf.results()
        if items.isEmpty { multiSelect = false }
        if !additionalResultIDs.isEmpty {
            let retained = additionalResultIDs.intersection(results.map(\.id))
            if retained != additionalResultIDs { additionalResultIDs = retained }
        }
        if let id = selectedResultID, shelf.result(id: id) == nil {
            selectedResultID = nil
            if paneFocus == .result { paneFocus = .input }
        }
    }

    var showsOnboarding: Bool {
        Onboarding.shouldShow(markerExists: onboarded, isEmpty: items.isEmpty && results.isEmpty)
    }

    func dismissOnboarding() {
        markOnboarded()
        dismissSetupCard()
    }

    func tryOnboardingSample() {
        do {
            let folder = MolisDropPaths.root.appendingPathComponent("Samples/\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(Onboarding.sampleFileName)
            try OnboardingSample.write(to: url)
            let result = ingest.admit(urls: [url])
            follow(result)
            if let item = result.admitted.first {
                prefs.firstActionHintDismissed = false
                savePreferences()
                settingsOpen = false
                shelf.setSelection([item.id])
                aiTab = .work
                paneFocus = .input
            }
        } catch {
            errorText = Copy.t("没能加入示例 PDF，请重试或添加自己的文件。", "Could not add the sample. Try again or add your own file.")
        }
    }

    private func markOnboarded() {
        guard onboarded == false else { return }
        onboarded = true
        saveOnboarding()
    }

    func refreshPresence(force: Bool = false, refreshHelp: Bool = false) {
        let requested = settings
        if refreshHelp { cliLoginNeeded = nil }
        // The snapshot harness configures fixture presence synchronously.
        if suppressSetupCard {
            let snapshot = agent.probe(settings: requested, refreshHelp: refreshHelp)
            installedEngines = snapshot.installed
            presence = snapshot.tui
            recipePresence = snapshot.recipe
            helpUnavailable = snapshot.helpUnavailable
            return
        }
        if !force && probingSettings == requested &&
           (probingRuntime || ProcessInfo.processInfo.systemUptime - lastProbeTime < 4) { return }
        presenceProbe?.cancel()
        if probingSettings != requested {
            helpUnavailable = false
            presence = .none
            recipePresence = .none
        }
        probingSettings = requested
        probingRuntime = true
        let detector = agent
        presenceProbe = Task { [weak self] in
            let snapshot = await Task.detached(priority: .utility) { detector.probe(settings: requested, refreshHelp: refreshHelp) }.value
            guard let self, !Task.isCancelled, self.settings == requested else { return }
            self.lastProbeTime = ProcessInfo.processInfo.systemUptime
            self.probingRuntime = false
            self.installedEngines = snapshot.installed
            // An automatic preference must not silently reconnect a live PTY to another binary.
            if (!self.tuiProcessRunning || self.presence == snapshot.tui) &&
                !self.jobInFlight && !self.preparingTUI && self.pendingTUI == nil {
                self.presence = snapshot.tui
                self.recipePresence = snapshot.recipe
                self.helpUnavailable = snapshot.helpUnavailable
            }
        }
    }

    func saveSettings() {
        saveRuntimePreferences()
        agent.settings = settings
        refreshPresence(force: true)
    }

    func beginExternalDrag() {
        let count = dragBoard.changeCount
        if externalDropChangeCount == count {
            systemDragActive = true
            return
        }
        systemDragActive = true
        externalDropChangeCount = count
        externalDropTaken = false
    }

    func consumeExternalDrop() -> Bool {
        if externalDropTaken { return false }
        externalDropTaken = true
        return true
    }

    func finishIfAlreadyAdmitted() -> Bool {
        guard externalDropTaken else { return false }
        finishExternalDrag()
        return true
    }

    var isExternalPanelDrop: Bool {
        isShelfDrag == false
            && clipDragging == false
            && draggingActionID == nil
            && PasteboardService.isShelfDrag(dragBoard) == false
    }

    func finishExternalDrag() {
        systemDragActive = false
        panelDropOffered = false
        onFinishExternalDrag?()
    }

    var panelWidth: CGFloat {
        LivePanelChrome.panelWidth
    }

    var panelHeight: CGFloat {
        LivePanelChrome.panelHeight + LivePanelChrome.dockShadowPad * 2
    }

    var showsComposer: Bool {
        showsFloat
    }

    var showsFloat: Bool {
        if settingsOpen || showsSetupCard { return false }
        return otherOpen
    }

    var showsActionBar: Bool {
        !settingsOpen && !showsSetupCard
    }

    var stagedItem: Item? {
        guard paneFocus != .clipboard else { return nil }
        if paneFocus == .result { return selectedResult?.takeawayItem() }
        return selectedItems.first
    }

    func choiceID(for recipe: RecipeID) -> String {
        RecipeCatalog.resolvedChoiceID(recipe, optionID: recipeOptions[recipe])
    }

    func setChoice(_ id: String, for recipe: RecipeID) {
        onPanelInteraction?()
        recipeOptions[recipe] = id
    }

    func toggleOther() {
        if needsAISetup && !otherOpen { configureAI(); return }
        onPanelInteraction?()
        withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : Palette.floatExpand) {
            otherOpen.toggle()
            if otherOpen { aiTab = canOpenTerminalTab ? .tty : .work }
        }
    }

    @discardableResult
    func flushStageEdit() -> Bool {
        let saved = StageEdit.flush()
        setSaveIssue(.draft, !saved)
        return saved
    }

    func beginStageEdit() {
        guard let item = stagedItem, item.status != .running, item.status != .confirm else { return }
        guard let url = StageEdit.editableURL(item, inboxRoot: MolisDropPaths.inbox, jobsRoot: MolisDropPaths.jobs) else {
            errorText = Copy.t("副本已变化或无法编辑，请重新选择文件。", "This copy changed or cannot be edited. Select the file again.")
            return
        }
        editingCopy = (item.id, url)
    }

    func stopStageEdit() {
        flushStageEdit()
        if stageEditing { editingCopy = nil }
    }

    func resignStageEditor() {
        stopStageEdit()
        guard let window = NSApp.keyWindow, window.firstResponder is StageTextView else { return }
        window.makeFirstResponder(nil)
    }

    func setMultiSelect(_ on: Bool) {
        multiSelect = on
    }

    func human(_ error: Error) -> String {
        switch error {
        case IngestError.emptyClipboard: return Copy.t("剪贴板是空的", "Clipboard is empty")
        case IngestError.missingSource: return Copy.t("找不到原文件", "Original file is missing")
        case IngestError.captureFailed: return Copy.t("没能获取当前页。请重试或直接粘贴网址。", "Could not capture the current page. Retry or paste the URL.")
        case IngestError.symlinkRejected: return Copy.t("不接收符号链接", "Symbolic links are not accepted")
        case IngestError.recursiveCopy: return Copy.t("文件夹包含当前副本目录，请改选其中的文件。", "The folder includes the inbox. Select files inside it instead.")
        case IngestError.copyFailed: return Copy.t("无法创建副本，请检查目录权限和可用空间。", "Could not copy. Check folder access and free space.")
        case JobError.pagePending: return Copy.t("正在取回网页正文，完成后即可处理。", "Waiting for page content. Try again when it has loaded.")
        case JobError.invalidJSON: return Copy.t("抽取结果缺少所选字段或 JSON 格式有误，请重试。", "The JSON is invalid or missing the requested fields. Try again.")
        case JobError.missingItem, TUIError.missingItem: return Copy.t("副本缺失或未就绪，请检查材料后再试。", "A copy is missing or not ready. Check the materials and try again.")
        case JobError.noAgent: return recipeUnavailableText
        case AgentError.failed: return Copy.t("执行失败，请查看结果中的原因。", "The runtime failed. See the result for details.")
        case TUIError.noAgent, AgentError.notFound: return Copy.t("未找到所选终端工具", "Selected CLI not found")
        case TUIError.launchFailed: return Copy.t("没能打开 \(tuiTitle) 终端。", "Could not open the \(tuiTitle) terminal.")
        case AgentError.cancelled: return ""
        case AgentError.runtimeChanged: return Copy.t("执行器已变化，请重新确认。", "The selected runtime changed. Confirm the action again.")
        case AgentError.timedOut: return Copy.t("终端长时间没有响应，请检查登录后重试。", "The runtime timed out. Check sign-in and retry.")
        case AgentError.outputTooLarge: return Copy.t("终端输出过大，请减少材料后重试。", "The runtime returned too much output. Try fewer materials.")
        case JobError.notStartable: return Copy.t("这项现在不能跑这个动作", "This item cannot run that action now")
        case JobError.emptySelection, TUIError.empty: return Copy.t("先选文件，或写一句话再发送", "Select a file, or write something and send")
        case JobError.missingOutput: return Copy.t("这次没有生成文件", "No file was produced")
        case PDFTextError.unreadable: return Copy.t("打不开这份 PDF", "This PDF cannot be opened")
        case PDFTextError.locked: return Copy.t("这份 PDF 有密码，抽不出文字", "This PDF is password-protected")
        default: return Copy.t("没能完成这一步", "Could not finish this step")
        }
    }
}
