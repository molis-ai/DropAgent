import AppKit
import Carbon
import MolisDropJob
import MolisDropShelf

/// Background diagnostics must fail before their window could be ordered in.
final class DiagnosticWindow: NSWindow {
    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        if MolisDropPaths.offscreen && place != .out {
            fputs("e2e: fail attempted to show diagnostic window\n", stderr)
            exit(1)
        }
        super.order(place, relativeTo: otherWin)
    }
}

/// A fresh child starts the real job pipeline and pauses in a stub runtime.
/// Only the child we launched is interrupted. No login, system clipboard or UI.
@MainActor
enum StabilityE2E {
    private struct Failure: Error { let reason: String }

    static func monitorOffscreen() {
        guard MolisDropPaths.offscreen else { return }
        // Watch for transient windows as well as the final, quiescent state.
        for event in [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification,
                      NSWindow.didChangeOcclusionStateNotification, NSWindow.didExposeNotification] {
            _ = NotificationCenter.default.addObserver(forName: event, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    if NSApp.isActive || NSApp.windows.contains(where: \.isVisible) {
                        let windows = NSApp.windows.filter(\.isVisible).map { String(describing: type(of: $0)) }
                        fputs("e2e: fail \(event.rawValue), active=\(NSApp.isActive), visible=\(windows)\n", stderr)
                        exit(1)
                    }
                }
            }
        }
    }

    static func assertOffscreen() {
        guard NSApp.activationPolicy() == .prohibited, !NSApp.isActive,
              !NSApp.windows.contains(where: \.isVisible) else {
            let windows = NSApp.windows.filter(\.isVisible).map { String(describing:type(of:$0)) }
            fputs("e2e: fail unexpected visible window or activation, policy=\(NSApp.activationPolicy().rawValue) active=\(NSApp.isActive) visible=\(windows)\n", stderr)
            exit(1)
        }
        fputs("diagnostic: inactive, no visible windows\n", stdout)
    }

    static func run() async {
        do {
            guard MolisDropPaths.offscreen else { throw Failure(reason: "stability checks need --background") }
            if CommandLine.arguments.contains("--interruption-fixture") {
                guard let lease = WorkspaceLease(MolisDropPaths.root) else { throw Failure(reason: "fixture already open") }
                defer { withExtendedLifetime(lease) {} }
                let agent = RecipeStubAgent()
                let session = AppSession(jobRunner: agent)
                session.setLanguage(.zh)
                session.setAppearance(.dark)
                session.tryOnboardingSample()
                session.recipePresence = agent.discover(settings: agent.settings)
                session.presence = session.recipePresence
                session.chooseRecipe(.summarize)
                guard session.canConfirmRun else { throw Failure(reason: "fixture did not confirm") }
                await session.confirmRun()
                throw Failure(reason: "fixture exited before interruption")
            }
            try await restart()
            assertOffscreen()
            fputs("e2e: stability ok — interrupted job, duplicate prevention, cold load, local retry, focus and two exports\n", stdout)
        } catch {
            fputs("e2e: fail stability \(error)\n", stderr)
            exit(1)
        }
    }

    private static func verifySetupPolling(_ delegate: AppDelegate) async throws {
        let session = delegate.session
        session.setupPermissionsOverride = SetupFixtures.incomplete
        session.suppressSetupCard = false
        session.refreshSetup()
        defer {
            session.setSetupPanelVisible(false)
            session.suppressSetupCard = true
            session.setupPermissionsOverride = nil
        }
        for _ in 0..<3 {
            session.requestSetupCard()
            session.beginSetupWatch()
            session.dismissSetupCard()
            session.endSetupWatch()
        }
        guard session.setupWatchCount == 0 && session.setupWatchTask == nil else {
            throw Failure(reason: "closing a permission request left a running watch")
        }
        // Simulate the visibility input only. The test never orders in a window.
        session.beginSetupWatch()
        session.beginSetupWatch()
        session.setSetupPanelVisible(true)
        session.endSetupWatch()
        guard let active = session.setupWatchTask, !active.isCancelled else {
            throw Failure(reason: "still-visible permission view lost its watch")
        }
        delegate.prepareForSleep()
        delegate.resumeAfterSleep()
        guard active.isCancelled, session.setupWatchTask == nil else {
            throw Failure(reason: "hidden panel restarted polling after wake")
        }
        session.setSetupPanelVisible(true)
        session.setupPermissionsOverride = SetupFixtures.ready
        for _ in 0..<80 where session.setup != SetupFixtures.ready {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard session.setup == SetupFixtures.ready, let resumed = session.setupWatchTask else {
            throw Failure(reason: "visible permissions did not refresh")
        }
        delegate.hidePanel()
        session.setupPermissionsOverride = SetupFixtures.incomplete
        try await Task.sleep(for: .milliseconds(1400))
        guard resumed.isCancelled, session.setupWatchTask == nil, session.setup == SetupFixtures.ready else {
            throw Failure(reason: "hidden permission view kept polling")
        }
        session.endSetupWatch()
        fputs("e2e: settings poll stops on dismissal, sleep and hide, resumes while visible\n", stdout)
    }

    private static func verifySystemChanges(_ delegate: AppDelegate, _ panel: NSWindow) throws {
        // Construct input values for the matcher. No event is posted to an app.
        func key(_ code: Int, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                              windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                              isARepeat: false, keyCode: UInt16(code)) else { throw Failure(reason: "key fixture") }
            return event
        }
        let session = delegate.session
        guard delegate.matchesDelete(try key(kVK_Delete)), delegate.matchesDelete(try key(kVK_ForwardDelete)),
              !delegate.matchesDelete(try key(kVK_Delete, .command)), !delegate.matchesDelete(try key(kVK_ForwardDelete, .option))
        else { throw Failure(reason: "modified Delete matched the default") }
        session.settingsOpen = true
        session.settingsSection = .shortcuts
        for duplicate in [session.prefs.pasteHotKey, .forwardDelete, HotKeyChord(keyCode: UInt32(kVK_UpArrow), carbonModifiers: 0)] {
            session.setHotKey(.copy, duplicate)
            guard session.shortcutConflict != nil && session.prefs.copyHotKey == .copyDefault else {
                throw Failure(reason: "conflicting shortcut recorded")
            }
        }
        session.beginRecording(.toggle)
        session.applyRecordedHotKey(from: try key(kVK_Escape))
        guard session.recordingHotKey == nil && session.prefs.toggleHotKey == .toggleDefault else {
            throw Failure(reason: "Esc did not cancel shortcut recording")
        }
        session.beginRecording(.files)
        session.settingsSection = .appearance
        guard session.recordingHotKey == nil else { throw Failure(reason: "recording survived section change") }
        session.settingsSection = .shortcuts
        session.beginRecording(.files)
        delegate.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: panel))
        guard session.recordingHotKey == nil else { throw Failure(reason: "recording survived focus loss") }
        session.beginRecording(.files)
        session.settingsOpen = false
        guard session.recordingHotKey == nil else { throw Failure(reason: "recording survived closing settings") }
        session.settingsOpen = true
        session.beginRecording(.files)
        delegate.prepareForSleep()
        delegate.resumeAfterSleep()
        guard !panel.isVisible && session.recordingHotKey == nil else { throw Failure(reason: "sleep/wake stole focus") }
        session.settingsOpen = false
        PanelE2E.checkResizeMath()
        fputs("e2e: synthetic shortcuts, passive sleep/display callbacks and screen bounds ok\n", stdout)
    }

    /// Only a synthetic executable talks to the real embedded PTY here. It
    /// writes receipts in its private working directory, never screen output.
    private static func verifyTerminal(_ delegate: AppDelegate, item: Item, root: URL) async throws {
        let executable = root.appendingPathComponent("claude")
        let script = #"""
        #!/bin/bash
        if [[ "$1" == "--help" ]]; then echo "Claude Code interactive session"; exit 0; fi
        set -- "${!#}"
        [[ -t 0 && -f "molis-drop Sample.pdf" ]] || exit 18
        if [[ "$1" == *"FAIL-FIRST"* ]]; then exit 17; fi
        printf '%s' "$1" > first.txt
        while IFS= read -r -t 12 line; do
            if [[ "$line" == *"7319"* ]]; then
                trap '' HUP TERM
                printf '%s\n%s\n' "$$" "$line" > second.txt
                exec /bin/sleep 6
            fi
        done
        exit 19
        """#
        try Data(script.utf8).write(to: executable, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let session = delegate.session
        defer { session.resetTUISession() }
        await session.adoptExecutable(executable)
        guard session.settings.tuiEngine == .claude,
              session.presence.executable?.standardizedFileURL == executable.standardizedFileURL,
              session.hasAgent && !session.hasRecipe else { throw Failure(reason: "custom runtime selection or capabilities") }
        func settle(_ stage: String, until ready: () -> Bool) async throws {
            for _ in 0..<300 {
                delegate.hosting?.layoutSubtreeIfNeeded()
                if ready() { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw Failure(reason: "fixture PTY \(stage) timed out")
        }
        session.selectMaterial(item.id)
        session.promptText = "FAIL-FIRST 测试异常退出"
        session.sendToTUI()
        try await settle("initial exit") {
            !session.preparingTUI && session.pendingTUI == nil && !session.tuiProcessRunning && session.errorText != nil
        }
        let restored = session.promptText == "FAIL-FIRST 测试异常退出" && session.shelf.item(id: item.id)?.status == .idle
        session.dismissError()
        session.promptText = "只读取这份副本"
        session.sendToTUI()
        try await settle("reconnect") {
            guard let cwd = session.tuiSessionDirectory else { return false }
            return FileManager.default.fileExists(atPath: cwd.appendingPathComponent("first.txt").path)
        }
        guard let cwd = session.tuiSessionDirectory else { throw Failure(reason: "missing PTY cwd") }
        let text = try String(contentsOf: cwd.appendingPathComponent("first.txt"), encoding: .utf8)
        let copy = cwd.appendingPathComponent("molis-drop Sample.pdf")
        guard session.tuiProcessRunning, text.contains("只读取这份副本"), text.contains(copy.lastPathComponent),
              !text.contains(item.sourceURL.path), try Data(contentsOf: copy) == Data(contentsOf: item.sourceURL)
        else { throw Failure(reason: "PTY copy delivery") }
        let id = session.tuiEpoch
        session.setTUIPreference(.codex)
        guard session.errorText == session.activeTerminalMessage, session.settings.tuiEngine == .claude,
              session.tuiEpoch == id, session.tuiProcessRunning else { throw Failure(reason: "runtime change interrupted PTY") }
        session.dismissError()
        session.toggleOther()
        if let result = session.results.first { session.selectResult(result.id) }
        session.selectMaterial(item.id)
        session.toggleOther()
        guard session.tuiEpoch == id && session.tuiSessionDirectory == cwd else { throw Failure(reason: "PTY collapse") }
        session.promptText = "中文追问 7319"
        session.sendToTUI()
        let receipt = cwd.appendingPathComponent("second.txt")
        try await settle("follow-up") {
            (try? String(contentsOf: receipt, encoding: .utf8).contains("中文追问 7319")) == true
        }
        let lines = try String(contentsOf: receipt, encoding: .utf8).split(separator: "\n")
        guard let raw = lines.first, let pid = Int32(raw), pid > 1, kill(pid, 0) == 0 else { throw Failure(reason: "PTY PID") }
        session.resetTUISession()
        await session.terminalCleanup?.value
        for _ in 0..<35 where kill(pid, 0) == 0 { try await Task.sleep(for: .milliseconds(50)) }
        let reaped = kill(pid, 0) != 0 && errno == ESRCH
        session.setTUIPreference(.unselected)
        guard restored && reaped && !session.tuiProcessRunning && session.tuiSessionDirectory == nil &&
              session.settings.tuiEngine == .unselected else {
            throw Failure(reason: "PTY restored note and selection=\(restored), process reaped=\(reaped)")
        }
        fputs("e2e: fixture PTY error, retry, two receipts, copy, collapse, reset and child cleanup ok\n", stdout)
    }

    private static func restart() async throws {
        let parent = MolisDropPaths.root
        let trial = parent.appendingPathComponent("interruption", isDirectory: true)
        try FileManager.default.createDirectory(at: trial, withIntermediateDirectories: false)
        let process = Process()
        process.executableURL = Bundle.main.executableURL
        process.arguments = ["--e2e", "--background", "--interruption-fixture"]
        process.environment = ProcessInfo.processInfo.environment.merging(["MOLIS_DROP_ROOT": trial.path]) { _, trial in trial }
        process.currentDirectoryURL = trial
        process.standardInput = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        let signal = trial.appendingPathComponent("fixture-running")
        for _ in 0..<900 {
            if FileManager.default.fileExists(atPath: signal.path) || !process.isRunning { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let shelf = trial.appendingPathComponent("shelf.json")
        let recorded = try Data(contentsOf: shelf)
        guard process.isRunning, FileManager.default.fileExists(atPath: signal.path),
              let json = try JSONSerialization.jsonObject(with: recorded) as? [String: Any],
              let items = json["items"] as? [[String: Any]], items.count == 1, items[0]["status"] as? String == "running",
              WorkspaceLease(trial) == nil, try Data(contentsOf: shelf) == recorded
        else { throw Failure(reason: "running state or exclusive lease") }
        guard process.processIdentifier > 1, kill(process.processIdentifier, SIGKILL) == 0 else {
            throw Failure(reason: "could not interrupt fixture")
        }
        process.waitUntilExit()
        guard process.terminationReason == .uncaughtSignal, process.terminationStatus == SIGKILL,
              let lease = WorkspaceLease(trial) else { throw Failure(reason: "lease not released on exit") }
        defer { withExtendedLifetime(lease) {} }
        setenv("MOLIS_DROP_ROOT", trial.path, 1)
        defer { setenv("MOLIS_DROP_ROOT", parent.path, 1) }
        let delegate = AppDelegate()
        let session = delegate.session
        guard let item = session.items.first, item.status == .failed, session.runningItems.isEmpty,
              session.prefs.appearance == .dark, session.errorText?.contains("中断") == true,
              let copy = item.parts.first?.url, copy != item.sourceURL,
              try Data(contentsOf: item.sourceURL) == Data(contentsOf: copy) else {
            throw Failure(reason: "startup did not recover the interrupted sample")
        }
        let secondLoad = ShelfStore(fileURL: shelf)
        guard session.results.count == 1, let failed = session.results.first, failed.status == .failed,
              failed.sourceItemIDs == [item.id], failed.output == nil,
              let retained = session.job.retainedDirectory(for: failed),
              try Data(contentsOf: retained.appendingPathComponent("work/unfinished.md")) == Data("Draft in progress 7319".utf8),
              secondLoad.load() == .clean, secondLoad.results().map(\.id) == [failed.id] else {
            throw Failure(reason: "interrupted draft missing, duplicated or accepted as complete")
        }
        session.selectResult(failed.id)
        session.reselectResultSources(failed)
        guard session.selectedItems.map(\.id) == [item.id] else { throw Failure(reason: "retry lost the original selection") }
        session.deleteResult(failed.id)
        guard !FileManager.default.fileExists(atPath: retained.path), session.results.isEmpty,
              try Data(contentsOf: copy) == Data(contentsOf: item.sourceURL) else {
            throw Failure(reason: "explicit delete failed to remove only the interrupted job")
        }
        fputs("e2e: interrupted draft preserved separately, cold reload once, explicit cleanup ok\n", stdout)
        // Re-entrant window ordering on focus return once caused a stack overflow.
        // Drive the real delegate with an unordered panel, never activating the app.
        try await verifySetupPolling(delegate)
        delegate.setupPanel()
        guard let panel = delegate.panel else { throw Failure(reason: "panel missing") }
        try verifySystemChanges(delegate, panel)
        let generation = delegate.panelGeneration
        for _ in 0..<32 {
            PanelIdle.applyRecess(to: panel)
            delegate.panelRecessed = true
            delegate.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: panel))
            guard !delegate.panelRecessed, panel.alphaValue == 1, panel.level == PanelIdle.activeLevel,
                  !panel.isVisible, delegate.panelGeneration == generation else { throw Failure(reason: "focus attempted re-presentation") }
        }
        session.selectMaterial(item.id)
        session.chooseRecipe(.pdfText)
        await session.confirmRun()
        guard let result = session.selectedResult, let output = result.output, result.status == .done,
              session.results.count == 1, session.runningItems.isEmpty else { throw Failure(reason: "local retry") }
        let data = try Data(contentsOf: output)
        let folder = trial.appendingPathComponent("received", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        for expected in ["pdf.md", "pdf 2.md"] {
            await session.exportResults([result], to: folder)
            guard !session.savingResults, let dest = session.lastExport?.files.first,
                  dest.lastPathComponent == expected,
                  String(decoding: data, as: UTF8.self).contains("客户反馈"), try Data(contentsOf: dest) == data,
                  try Data(contentsOf: folder.appendingPathComponent("pdf.md")) == data else {
                throw Failure(reason: "export contents or collision")
            }
        }
        let reloaded = ShelfStore(fileURL: shelf)
        guard reloaded.load() == .clean, reloaded.results().count == 1,
              reloaded.item(id: item.id)?.status == .idle else { throw Failure(reason: "second reload") }
        try await verifyTerminal(delegate, item: item, root: trial)
        let afterTerminal = ShelfStore(fileURL: shelf)
        guard afterTerminal.load() == .clean, afterTerminal.results().count == 1,
              afterTerminal.item(id: item.id)?.status == .sent, try Data(contentsOf: copy) == Data(contentsOf: item.sourceURL)
        else { throw Failure(reason: "terminal delivery did not persist") }
    }
}
