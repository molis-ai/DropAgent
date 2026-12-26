import AppKit
import DropAgentAgent
import DropAgentShelf
import DropAgentTUI
import Foundation

extension AppSession {
    func sendToTUI(itemIDs: [ItemID]? = nil) {
        if currentModel != nil { requestChatSend(); return }
        guard flushStageEdit(), !preparingTUI, pendingTUI == nil else { return }
        guard hasAgent else {
            errorText = Copy.t("未发现终端 Agent。文件已留在架子上。", "No terminal agent found. Files stayed on the shelf.")
            return
        }
        let ids: [ItemID]
        let titles: [String]
        let files: [URL]
        if let itemIDs {
            guard !itemIDs.isEmpty, itemIDs.allSatisfy({ id in
                guard let item = shelf.item(id: id) else { return false }
                return item.status != .running && item.status != .confirm && !item.isAwaitingPage
            }) else {
                errorText = Copy.t("材料正在处理或未就绪，请稍后再发。", "Materials are busy or still loading. Send again when ready.")
                return
            }
            ids = itemIDs
            titles = ids.compactMap { shelf.item(id: $0)?.title }
            files = []
        } else if paneFocus == .result {
            guard canSendToTUI else { return }
            ids = []
            titles = selectedResults.map(\.title)
            files = selectedResults.compactMap(\.output)
        } else {
            guard canSendToTUI else { return }
            ids = selectedItems.map(\.id)
            titles = selectedItems.map(\.title)
            files = []
        }
        let note = promptText
        let directory = tuiSessionDirectory
        let runtime = presence
        let epoch = tuiEpoch
        let service = tui
        preparingTUI = true
        Task {
            defer { preparingTUI = false }
            do {
                let prepared = try await Task.detached(priority: .userInitiated) {
                    try service.send(itemIDs: ids, text: note, sessionDirectory: directory, extraFiles: files, expectedRuntime: runtime)
                }.value
                guard epoch == tuiEpoch, directory == tuiSessionDirectory, runtime == presence else {
                    service.revertSend(itemIDs: ids)
                    throw AgentError.runtimeChanged
                }
                if ttyLines.isEmpty {
                    ttyLines.append(TTYLine(kind: "sys", text: Copy.t("\(runtime.shortTitle)  ·  本机会话", "\(runtime.shortTitle)  ·  this Mac")))
                }
                let prefix = files.isEmpty ? Copy.t("材料  ", "Material  ") : Copy.t("结果  ", "Result  ")
                for title in titles { ttyLines.append(TTYLine(kind: "file", text: prefix + title)) }
                let shown = note.trimmingCharacters(in: .whitespacesAndNewlines)
                ttyLines.append(TTYLine(kind: "in", text: shown.isEmpty ? Copy.t("›  （没有附带说明）", "›  (no extra note)") : "›  \(shown)"))
                if ttyLines.count > 100 { ttyLines.removeFirst(ttyLines.count - 100) }
                pendingNote = note
                if promptText == note { promptText = "" }
                pendingTUI = prepared
                tuiSessionDirectory = prepared.cwd
                otherOpen = true
                aiTab = .tty
                errorText = nil
            } catch { errorText = human(error) }
        }
    }

    func tuiProcessExited() {
        if confirmTerminalEnd { confirmTerminalEnd = false }
        tuiProcessRunning = false
        ptyLive = false
        tuiSessionDirectory = nil
    }

    func failTUILaunch(itemIDs: [ItemID]) {
        tui.revertSend(itemIDs: itemIDs)
        if promptText.isEmpty { promptText = pendingNote }
        pendingNote = ""
        errorText = Copy.t("没能打开 \(tuiTitle) 终端。", "Could not open the \(tuiTitle) terminal.")
        pendingTUI = nil
        tuiProcessExited()
    }

    func resetTUISession() {
        if errorText == activeTerminalMessage { errorText = nil }
        if confirmTerminalEnd { confirmTerminalEnd = false }
        onStopTerminal?()
        onStopTerminal = nil
        if let pendingTUI { tui.revertSend(itemIDs: pendingTUI.itemIDs) }
        if promptText.isEmpty { promptText = pendingNote }
        pendingNote = ""
        tuiSessionDirectory = nil
        pendingTUI = nil
        tuiProcessRunning = false
        ptyLive = false
        ttyLines = []
        tuiEpoch = UUID()
    }

    /// SwiftTerm closes the PTY and cancels its child monitor on terminate().
    /// Reap that exact forkpty child even if it ignores the first signal.
    func reapTerminal(pid: pid_t, ownsGroup: Bool) {
        guard pid > 1 else { return }
        let previous = terminalCleanup
        terminalCleanup = Task.detached(priority: .utility) {
            let start = ProcessInfo.processInfo.systemUptime
            var status: Int32 = 0
            var child = true
            var group = ownsGroup && pid != getpgrp()
            if group { kill(-pid, SIGTERM) }
            while child || group {
                if child {
                    let value = waitpid(pid, &status, WNOHANG)
                    if value == pid || (value < 0 && errno == ECHILD) { child = false }
                }
                if group && kill(-pid, 0) != 0 { group = false }
                if !child && !group { break }
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                if elapsed >= 0.75 {
                    if group { kill(-pid, SIGKILL) }
                    else if child { kill(pid, SIGKILL) }
                }
                if elapsed >= 2 { break }
                try? await Task.sleep(for: .milliseconds(25))
            }
            await previous?.value
        }
    }

    func openTUIInstall(_ engine: AgentEngine?) {
        let target = engine ?? presence.engine ?? installedEngines.first?.engine ?? .codex
        NSWorkspace.shared.open(target.installURL)
    }

    var terminalNotice: String {
        Copy.t("将副本交给 \(tuiTitle)。终端可能联网和读写副本目录外的文件，请核对其授权提示。",
               "\(tuiTitle) receives copies. It may use the network or files outside the copies folder. Review its permission prompts.")
    }

    var tuiCaption: String {
        if let file = ttyLines.last(where: { $0.kind == "file" }) {
            let name = file.text
                .replacingOccurrences(of: "材料  ", with: "")
                .replacingOccurrences(of: "Material  ", with: "")
                .replacingOccurrences(of: "结果  ", with: "")
                .replacingOccurrences(of: "Result  ", with: "")
            return "\(tuiTitle) · \(name)"
        }
        return ttyLines.last(where: { $0.kind == "sys" })?.text
            ?? Copy.t("\(tuiTitle)  ·  本机会话", "\(tuiTitle)  ·  this Mac")
    }
}
