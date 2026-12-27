import AppKit
import Carbon
import SwiftTerm
import SwiftUI

private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func take() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let session = AppSession()
    var statusItem: NSStatusItem?
    var panel: MolisDropPanel?
    var hosting: PaperHostView<PanelRootView>?
    private var edgeDrop: EdgeDropController?
    private var dragMonitor: Any?
    private var localDragMonitor: Any?
    private var localMonitor: Any?
    private var appearanceObserver: NSObjectProtocol?
    private var localeObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?

    func application(_ application: NSApplication, open urls: [URL]) {
        session.admit(urls: urls)
        showPanel()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isDiagnosticLaunch { return .terminateNow }
        session.retrySaving()
        if !session.saveIssues.isEmpty || session.machineBusy || session.tuiProcessRunning {
            let alert = NSAlert()
            alert.messageText = Copy.t("现在退出 molis-drop？", "Quit molis-drop now?")
            alert.informativeText = session.answerNeedsSaving
                ? Copy.t("回答尚未保存到本机，退出后将丢失。请先在对话中重试保存或复制回答。", "Your answer is unsaved and will be lost. Retry saving or copy the answer in chat first.")
                : session.saveIssues.isEmpty
                ? Copy.t("正在处理的任务或终端会话将中断。", "Active tasks or terminal sessions will be interrupted.")
                : session.saveWarning + Copy.t(" 退出会丢失未保存的更改。", " Quitting will discard unsaved changes.")
            alert.addButton(withTitle: Copy.t("继续使用", "Keep working"))
            alert.addButton(withTitle: Copy.t("仍然退出", "Quit anyway"))
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }
        session.setSetupPanelVisible(false)
        session.clipWatchTask?.cancel()
        for task in session.pageTasks.values { task.cancel() }
        session.resetTUISession()
        session.cancelRun()
        let pendingModel = session.modelTask
        pendingModel?.cancel()
        let running = session.activeRun
        let terminal = session.terminalCleanup
        guard running != nil || terminal != nil || pendingModel != nil else { return .terminateNow }
        // Give the process owner time to drain pipes and reap its cancelled child.
        // A blocked file system must not prevent an explicitly confirmed quit.
        let finished = OnceFlag()
        Task { @MainActor in
            _ = await running?.result
            await pendingModel?.value
            await terminal?.value
            if finished.take() { sender.reply(toApplicationShouldTerminate: true) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            if finished.take() { sender.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupPanel()
        let edge = EdgeDropController(
            session: session,
            panelVisible: { [weak self] in self?.panel?.isVisible == true },
            panelFrame: { [weak self] in self?.panel?.frame },
            onDragOverPanel: { [weak self] in self?.wakePanel(makeKey: false) },
            onDragAwayFromPanel: { [weak self] in self?.recessAfterDragLeft() }
        )
        edge.setup()
        edgeDrop = edge
        session.onApplyHotKeys = { [weak self] in self?.reregisterHotKeys() }
        reregisterHotKeys()
        session.applyChrome = { [weak self] in self?.applyPanelAppearance() }
        session.onPanelInteraction = { [weak self] in
            self?.session.flushStageEdit()
            self?.wakePanel(makeKey: true)
        }
        session.onFinishExternalDrag = { [weak self] in
            self?.edgeDrop?.hide()
            self?.scheduleRecess()
        }
        applyPanelAppearance()
        appearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.session.prefs.appearance == .system else { return }
                Palette.isDark = AppearancePreference.system.resolvedIsDark
                self.session.objectWillChange.send()
                self.applyPanelAppearance()
            }
        }
        localeObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleLanguagePreferencesChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.session.prefs.language == .system else { return }
                Copy.language = .system
                self.session.objectWillChange.send()
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        sleepObserver = workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.prepareForSleep() }
        }
        wakeObserver = workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.resumeAfterSleep() }
        }
        let onDrag: (NSEvent) -> Void = { [weak self] event in
            let type = event.type
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.notePanelExportDrag(type)
                    self?.edgeDrop?.handleDrag(type: type)
                }
            } else {
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        self?.notePanelExportDrag(type)
                        self?.edgeDrop?.handleDrag(type: type)
                    }
                }
            }
        }
        dragMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp], handler: onDrag)
        localDragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { event in
            onDrag(event)
            return event
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.panel?.isKeyWindow == true, self.panel?.attachedSheet == nil else { return event }
            if self.session.recordingHotKey != nil {
                self.session.applyRecordedHotKey(from: event)
                return nil
            }
            let first = NSApp.keyWindow?.firstResponder
            let typing = self.isTyping(in: first)
            if self.session.prefs.hideHotKey.matches(event) {
                if typing { return event }
                if self.session.spotlight.isActive {
                    self.session.spotlight.setText("")
                    return nil
                }
                self.hidePanel()
                return nil
            }
            if typing || self.session.settingsOpen || self.session.showsSetupCard { return event }
            if self.session.prefs.pasteHotKey.matches(event) {
                self.session.pasteFromClipboard()
                return nil
            }
            if self.session.prefs.copyHotKey.matches(event) {
                if self.panel?.isVisible == true {
                    self.session.copySelected()
                    return nil
                }
            }
            if self.panel?.isVisible == true {
                if HotKeyChord.from(event: event)?.navigatesShelf == true {
                    self.session.moveSelection(offset: event.keyCode == UInt16(kVK_DownArrow) ? 1 : -1)
                    return nil
                }
                if self.matchesDelete(event) {
                    if !event.isARepeat { self.session.removeSelected() }
                    return nil
                }
            }
            return event
        }
        if CommandLine.arguments.contains("--capture") {
            let finished = OnceFlag()
            DispatchQueue.global().asyncAfter(deadline: .now() + 25) {
                guard finished.take() else { return }
                let line = "capture: timeout\n"
                fputs(line, stdout)
                fflush(stdout)
                try? MolisDropPaths.ensure()
                try? Data(line.utf8).write(to: MolisDropPaths.root.appendingPathComponent("capture-result.txt"))
                kill(getpid(), SIGTERM)
                DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                    kill(getpid(), SIGKILL)
                }
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.session.captureCurrentPage()
                guard finished.take() else { return }
                let line: String
                let item = self.session.shelf.items().first(where: { $0.kind == .web })
                if let item {
                    line = "capture: WEB \(item.kind.tag) \(item.title) \(item.sourceURL.absoluteString)\n"
                } else {
                    line = "capture: \(self.session.errorText ?? "empty")\n"
                }
                fputs(line, stdout)
                fflush(stdout)
                try? MolisDropPaths.ensure()
                try? Data(line.utf8).write(to: MolisDropPaths.root.appendingPathComponent("capture-result.txt"))
                guard item != nil, !self.session.shelf.hasUnsavedChanges else { exit(1) }
                NSApp.terminate(nil)
            }
        } else if isDiagnosticLaunch == false {
            DispatchQueue.main.async { [weak self] in
                self?.revealOnFirstOpenIfNeeded()
            }
        }
    }

    func resumeAfterSleep() {
        session.setSetupPanelVisible(panel?.isVisible == true)
        refreshScreenLayout()
    }

    func prepareForSleep() {
        session.setSetupPanelVisible(false)
        session.cancelRecording()
        session.flushStageEdit()
        edgeDrop?.hide()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        refreshScreenLayout()
    }

    func refreshScreenLayout() {
        // Never present or activate a window in response to display changes.
        edgeDrop?.hide()
        guard let panel, panel.isVisible, panel.attachedSheet == nil, !applyingPanelFrame else { return }
        positionPanel()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard isDiagnosticLaunch == false else { return false }
        showPanel()
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if StatusChrome.restoresOnActivate {
            StatusChrome.restore()
        }
        pinStatusItem()
        session.refreshSetup()
    }

    func revealOnFirstOpenIfNeeded() {
        try? MolisDropPaths.ensure()
        let marker = MolisDropPaths.openedFile
        guard FirstOpen.shouldReveal(
            markerExists: FileManager.default.fileExists(atPath: marker.path),
            isDiagnostic: isDiagnosticLaunch
        ) else { return }
        showPanel()
        FileManager.default.createFile(atPath: marker.path, contents: Data("1".utf8))
    }

    func reregisterHotKeys() {
        let keys = HotKeyCenter.shared.register(
            toggle: { [weak self] in
                guard self?.session.recordingHotKey == nil else { return }
                self?.togglePanel()
            },
            capture: { [weak self] in
                guard self?.session.recordingHotKey == nil else { return }
                Task { @MainActor in
                    self?.session.prepareCapture()
                    self?.showPanel()
                    await self?.session.captureCurrentPage()
                }
            },
            files: { [weak self] in
                guard self?.session.recordingHotKey == nil else { return }
                Task { @MainActor in
                    self?.session.prepareFrontFiles()
                    self?.showPanel()
                    await self?.session.admitFrontSelection()
                }
            },
            toggleChord: session.prefs.toggleHotKey,
            captureChord: session.prefs.captureHotKey,
            filesChord: session.prefs.filesHotKey,
            hideChord: session.prefs.hideHotKey,
            pasteChord: session.prefs.pasteHotKey,
            copyChord: session.prefs.copyHotKey,
            deleteChord: session.prefs.deleteHotKey
        )
        session.hotKeyToggleOK = keys.toggle
        session.hotKeyCaptureOK = keys.capture
        session.hotKeyFilesOK = keys.files
    }

    func matchesDelete(_ event: NSEvent) -> Bool {
        let chord = session.prefs.deleteHotKey
        return chord.matches(event) || (chord == .deleteDefault && HotKeyChord.forwardDelete.matches(event))
    }

    var panelGeneration = 0
    var presentingPanel = false
    var panelRecessed = false
    var exportingFromPanel = false
    var applyingPanelFrame = false
    var recessWork: DispatchWorkItem?

    var isDiagnosticLaunch: Bool {
        let args = ProcessInfo.processInfo.arguments
        return args.contains("--capture") || args.contains("--preview") || args.contains("--e2e")
    }

    func isTyping(in responder: NSResponder?) -> Bool {
        if Self.isTextInput(responder) { return true }
        if Self.isTextInput(panel?.firstResponder) { return true }
        return false
    }

    private static func isTextInput(_ responder: NSResponder?) -> Bool {
        responder is NSTextView || responder is NSTextField || responder is TerminalView
    }
}
