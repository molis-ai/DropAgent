import AppKit
import DropAgentShelf
import SwiftTerm
import SwiftUI

struct TerminalHostView: NSViewRepresentable {
    @ObservedObject var session: AppSession

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        let view = FirstMouseTerminalView(frame: .zero)
        view.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        view.wantsLayer = true
        Self.paintChrome(view)
        view.processDelegate = context.coordinator
        context.coordinator.view = view
        return view
    }

    func updateNSView(_ nsView: LocalProcessTerminalView, context: Context) {
        context.coordinator.session = session
        context.coordinator.view = nsView
        context.coordinator.paintIdleWell(nsView)
        if session.pendingTUI != nil {
            DispatchQueue.main.async { [weak coordinator = context.coordinator] in coordinator?.consumePending() }
        }
    }

    static func dismantleNSView(_ view: LocalProcessTerminalView, coordinator: Coordinator) {
        MainActor.assumeIsolated { coordinator.stop() }
    }

    static func paintChrome(_ view: LocalProcessTerminalView) {
        let bg = Palette.ttyWellNS
        view.nativeBackgroundColor = bg
        view.nativeForegroundColor = Palette.ttyInkNS
        view.caretColor = Palette.ttyInkNS
        view.backgroundOpacity = 1
        view.layer?.backgroundColor = bg.cgColor
        view.layer?.isOpaque = true
    }

    @MainActor
    final class Coordinator: NSObject, @MainActor LocalProcessTerminalViewDelegate {
        var session: AppSession
        weak var view: LocalProcessTerminalView?
        private var started = false
        private var launch: (time: TimeInterval, note: String, ids: [ItemID])?
        private let epoch: UUID
        private var feedWork: DispatchWorkItem?
        private var lastIdleFill = CGSize.zero
        private var lastDark: Bool?
        private var previewFed = false
        private var revealWork: DispatchWorkItem?

        init(session: AppSession) {
            self.session = session
            self.epoch = session.tuiEpoch
        }

        func stop() {
            feedWork?.cancel()
            revealWork?.cancel()
            view?.processDelegate = nil
            launch = nil
            if started, let process = view?.process, process.running {
                let pid = process.shellPid
                let ownsGroup = pid > 1 && pid != getpgrp() && getpgid(pid) == pid
                view?.terminate()
                session.reapTerminal(pid: pid, ownsGroup: ownsGroup)
            }
            started = false
            view = nil
        }

        func paintIdleWell(_ view: LocalProcessTerminalView) {
            TerminalHostView.paintChrome(view)
            let dark = Palette.isDark
            if started {
                if lastDark != dark {
                    lastDark = dark
                    view.feed(text: Palette.ttyOSCDefaults)
                }
                return
            }
            let size = view.bounds.size
            guard size.width > 8, size.height > 8 else { return }
            if lastDark != dark {
                lastIdleFill = .zero
                previewFed = false
            }
            lastDark = dark
            if isPreview, session.ptyLive {
                guard size != lastIdleFill || previewFed == false else { return }
                lastIdleFill = size
                previewFed = true
                feedPreview(view)
                return
            }
            guard size != lastIdleFill else { return }
            lastIdleFill = size
            view.feed(text: Palette.ttyIdleFill)
        }

        func consumePending() {
            guard epoch == session.tuiEpoch, feedWork == nil,
                  let prepared = session.pendingTUI, let view else { return }
            if !started {
                guard FileManager.default.isExecutableFile(atPath: prepared.session.executable.path) else {
                    session.failTUILaunch(itemIDs: prepared.itemIDs)
                    return
                }
                launch = (ProcessInfo.processInfo.systemUptime, session.pendingNote, prepared.itemIDs)
                view.startProcess(
                    executable: prepared.session.executable.path,
                    args: prepared.session.arguments,
                    environment: prepared.session.environment,
                    execName: prepared.session.executable.lastPathComponent,
                    currentDirectory: prepared.cwd.path
                )
                guard view.process?.running == true else {
                    session.failTUILaunch(itemIDs: prepared.itemIDs)
                    return
                }
                session.onStopTerminal = { [weak self] in self?.stop() }
                started = true
                lastIdleFill = .zero
                lastDark = Palette.isDark
                previewFed = false
                view.feed(text: Palette.ttyOSCDefaults)
                session.tuiProcessRunning = true
                session.ptyLive = false
                scheduleReveal()
                if session.otherOpen, session.aiTab == .tty,
                   let window = view.window, window.isVisible, window.isKeyWindow {
                    window.makeFirstResponder(view)
                }
                if prepared.feedOnLaunch {
                    feedInjection(prepared.injection, to: view, delay: 0.4)
                } else {
                    session.pendingTUI = nil
                    session.pendingNote = ""
                }
                return
            }
            launch = nil
            feedInjection(prepared.injection, to: view, delay: 0.2)
        }

        private func feedInjection(_ text: String, to view: LocalProcessTerminalView, delay: TimeInterval) {
            let injection: String
            if session.presence.engine == .codex {
                // Submit the complete follow-up as a single paste, including newlines.
                let note = text.replacingOccurrences(of: "\u{1B}", with: "").trimmingCharacters(in: .newlines)
                injection = "\u{1B}[200~" + note + "\u{1B}[201~\r"
            } else {
                injection = text.hasSuffix("\r") ? text : text + "\r"
            }
            let work = DispatchWorkItem { [weak self, weak view] in
                guard let self, let view, self.view === view, self.epoch == self.session.tuiEpoch,
                      self.started, let pending = self.session.pendingTUI else { return }
                self.feedWork = nil
                guard view.process?.running == true else {
                    self.session.failTUILaunch(itemIDs: pending.itemIDs)
                    return
                }
                view.send(txt: injection)
                self.session.pendingTUI = nil
                self.session.pendingNote = ""
            }
            feedWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }

        func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

        func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
            guard started, title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { return }
            revealWell()
        }

        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

        func processTerminated(source: TerminalView, exitCode: Int32?) {
            guard epoch == session.tuiEpoch, source === view else { return }
            feedWork?.cancel()
            feedWork = nil
            session.onStopTerminal = nil
            started = false
            lastIdleFill = .zero
            lastDark = nil
            previewFed = false
            revealWork?.cancel()
            revealWork = nil
            defer { launch = nil }
            if let pending = session.pendingTUI {
                session.failTUILaunch(itemIDs: pending.itemIDs)
            } else {
                if exitCode != 0 {
                    // An executable can start successfully, then immediately
                    // reject its arguments. Leave the draft available to retry.
                    if let launch, ProcessInfo.processInfo.systemUptime - launch.time < 5 {
                        if session.promptText.isEmpty { session.promptText = launch.note }
                        session.tui.revertSend(itemIDs: launch.ids)
                    }
                    session.errorText = Copy.t("终端已退出。检查登录和命令后重新发送。", "The terminal exited. Check sign-in and command, then resend.")
                }
                session.tuiProcessExited()
            }
        }

        private var isPreview: Bool {
            ProcessInfo.processInfo.arguments.contains("--preview")
        }

        private func scheduleReveal() {
            revealWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.revealWell()
            }
            revealWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
        }

        private func revealWell() {
            revealWork?.cancel()
            revealWork = nil
            guard started else { return }
            session.ptyLive = true
        }

        private func feedPreview(_ view: LocalProcessTerminalView) {
            var text = Palette.ttyIdleFill
            if session.ttyLines.isEmpty {
                text += "发送后，\(session.tuiTitle) 会出现在这里\r\n"
            } else {
                for line in session.ttyLines {
                    text += line.text + "\r\n"
                }
            }
            view.feed(text: text)
        }
    }
}

private final class FirstMouseTerminalView: LocalProcessTerminalView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
