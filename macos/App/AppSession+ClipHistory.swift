import AppKit
import DropAgentIngest
import DropAgentPasteboard
import Foundation

extension AppSession {
    func refreshClips() {
        setSaveIssue(.clipboard, clipHistory.hasUnsavedChanges)
        let records = clipHistory.records()
        if clipRecords != records { clipRecords = records }
        let remaining = clipSelection.intersection(records.map(\.id))
        if remaining != clipSelection { clipSelection = remaining }
        if clipHistoryOpen {
            clipMenu.relayout()
        }
    }

    func toggleClipHistory(anchor: CGRect = .zero) {
        onPanelInteraction?()
        if clipHistoryOpen {
            closeClipHistory()
            return
        }
        if spotlight.isActive {
            spotlight.setText("")
        }
        clipHistoryOpen = true
        notePasteboard()
        refreshClips()
        clipMenu.show(session: self, anchor: anchor)
    }

    func closeClipHistory() {
        clipHistoryOpen = false
        clipMultiSelect = false
        if paneFocus != .clipboard { clipSelection = [] }
        clipDragging = false
        clipMenu.hide()
    }

    func setClipMultiSelect(_ on: Bool) {
        clipMultiSelect = on
        if on == false, clipSelection.count > 1 {
            if let first = clipRecords.first(where: { clipSelection.contains($0.id) }) {
                clipSelection = [first.id]
            }
        }
    }

    func toggleClipSelect(id: ClipID, command: Bool) {
        onPanelInteraction?()
        if command || clipMultiSelect {
            if clipSelection.contains(id) {
                clipSelection.remove(id)
            } else {
                clipSelection.insert(id)
            }
        } else if clipSelection == [id] {
            clipSelection = []
        } else {
            clipSelection = [id]
        }
        if clipHistoryOpen {
            clipMenu.relayout()
        }
    }

    func deleteClip(_ id: ClipID) {
        clipSelection.remove(id)
        clipHistory.remove(id: id)
        refreshClips()
    }

    var selectedClips: [ClipRecord] { visibleClips.filter { clipSelection.contains($0.id) } }

    var clipCopyTitle: String {
        let group = selectedClips
        if group.count < 2 { return Copy.t("复制", "Copy") }
        return group.allSatisfy { $0.kind == .text || $0.kind == .url }
            ? Copy.t("合并复制", "Copy together") : Copy.t("复制为文件", "Copy as files")
    }

    func copySelectedClips() {
        let group = selectedClips
        guard let first = group.first else { return }
        if group.count == 1 { makeClipCurrent(first.id); return }
        guard group.allSatisfy({ clipboardPayload(for: $0) != nil }) else {
            errorText = Copy.t("部分记录已丢失或损坏，请重新选择。", "Some clips are missing or damaged. Select again.")
            return
        }
        let copied: Bool
        if group.allSatisfy({ $0.kind == .text || $0.kind == .url }) {
            let joined = group.compactMap(\.text).joined(separator: "\n\n")
            clipboardBoard.clearContents()
            copied = clipboardBoard.setString(joined, forType: .string)
        } else if let files = clipDragFileURLs(group) {
            copied = PasteboardService.copyFiles(files, to: clipboardBoard)
        } else { copied = false }
        guard copied else {
            errorText = Copy.t("未能复制全部记录。请检查所选文件是否可读。", "Could not copy all clips. Check that the files are readable.")
            return
        }
        notePasteboard(stageFiles: false)
    }

    func makeClipCurrent(_ id: ClipID, on board: NSPasteboard? = nil) {
        let pasteboard = board ?? clipboardBoard
        onPanelInteraction?()
        guard let record = clipRecords.first(where: { $0.id == id }),
              let payload = clipboardPayload(for: record) else {
            errorText = Copy.t("这条记录的内容已丢失或损坏，请重新复制。", "This clip is missing or damaged. Copy the source again.")
            return
        }
        let copied: Bool
        switch payload {
        case .empty:
            return
        case .text(let text):
            let item = NSPasteboardItem()
            guard item.setString(text, forType: .string) else { return }
            if ClipDraft.isHTTPURL(text) { item.setString(text, forType: .URL) }
            pasteboard.clearContents()
            copied = pasteboard.writeObjects([item])
        case .image(let data):
            let item = NSPasteboardItem()
            guard item.setData(data, forType: .png) else { return }
            pasteboard.clearContents()
            copied = pasteboard.writeObjects([item])
        case .files(let urls):
            copied = PasteboardService.copyFiles(urls, to: pasteboard)
        }
        guard copied else {
            errorText = Copy.t("未能写入剪贴板，请重试。", "Could not write to the clipboard. Try again.")
            return
        }
        notePasteboard(pasteboard, stageFiles: false)
        if clipSelection.contains(id) == false {
            clipSelection = [id]
        }
        if clipHistoryOpen {
            clipMenu.relayout()
        }
    }

    func clipDragGroup(starting id: ClipID) -> [ClipRecord] {
        let group = clipRecords.filter { clipSelection.contains(id) ? clipSelection.contains($0.id) : $0.id == id }
        guard group.contains(where: { $0.id == id }), group.allSatisfy({ clipIsAvailable($0) }) else { return [] }
        return group
    }

    func beginClipDrag(starting id: ClipID) -> NSItemProvider {
        if !clipSelection.contains(id) { clipSelection = [id] }
        let group = clipDragGroup(starting: id)
        func unavailable() -> NSItemProvider {
            endClipDrag()
            errorText = Copy.t("未能准备全部文件，请检查剪贴板记录。", "Could not prepare all files. Check the selected clipboard items.")
            return NSItemProvider()
        }
        // Check the actual contents at mouse-down, including any image blobs
        // that disappeared or became unreadable after the row was rendered.
        guard group.count == clipSelection.count, let first = group.first,
              group.allSatisfy({ clipboardPayload(for: $0) != nil }) else { return unavailable() }
        let urls: [URL]
        let provider: NSItemProvider
        if group.count > 1 {
            guard let files = clipDragFileURLs(group) else { return unavailable() }
            urls = files
            provider = PasteboardService.itemProvider(forClipFiles: urls)
        } else {
            urls = first.filePaths.map { URL(fileURLWithPath: $0) }
            provider = PasteboardService.itemProvider(forClip: first, imageURL: clipHistory.imageURL(for: first.id))
        }
        guard !provider.registeredTypeIdentifiers.isEmpty else { return unavailable() }
        clipDragging = true
        if urls.count > 1 {
            DispatchQueue.main.async { [weak self] in
                if let self, self.clipDragging {
                    PasteboardService.attachFileListToDragPasteboard(urls, to: self.dragBoard)
                }
            }
        }
        return provider
    }

    func endClipDrag() {
        clipDragging = false
    }

    private func clipDragFileURLs(_ records: [ClipRecord]) -> [URL]? {
        var urls: [URL] = []
        var scratch: URL?
        do {
            for record in records {
                switch record.kind {
                case .files:
                    guard !record.filesMissing, !record.filePaths.isEmpty else { throw CocoaError(.fileNoSuchFile) }
                    urls += record.filePaths.map { URL(fileURLWithPath: $0) }
                case .image:
                    guard let url = clipHistory.imageURL(for: record.id) else { throw CocoaError(.fileNoSuchFile) }
                    urls.append(url)
                case .text, .url:
                    guard let text = record.text else { throw CocoaError(.fileReadCorruptFile) }
                    if scratch == nil { scratch = try PasteboardService.temporaryFolder() }
                    guard let file = scratch?.appendingPathComponent("clip-\(urls.count + 1).txt") else { return nil }
                    try Data(text.utf8).write(to: file, options: .withoutOverwriting)
                    urls.append(file)
                }
            }
            return urls
        } catch {
            if let scratch { try? FileManager.default.removeItem(at: scratch) }
            return nil
        }
    }

    func setClipboardObservation(_ enabled: Bool) {
        prefs.observeClipboard = enabled
        savePreferences()
        updateClipboardObserver()
    }

    func updateClipboardObserver() {
        if (prefs.observeClipboard || prefs.stageCopiedFiles) && !enteringKey && !suppressSetupCard { startClipWatch() }
        else {
            clipWatchTask?.cancel()
            clipWatchTask = nil
            currentClipFingerprint = nil
            oversizedClipboard = false
        }
    }

    func startClipWatch() {
        clipWatchTask?.cancel()
        // A relaunch is not a copy. Never stage the previous system clipboard on startup.
        lastPasteboardChange = clipboardBoard.changeCount
        clipWatchTask = Task { @MainActor [weak self] in
            while Task.isCancelled == false {
                try? await Task.sleep(for: .milliseconds(400), tolerance: .milliseconds(80))
                guard let self, !Task.isCancelled else { return }
                self.notePasteboard()
            }
        }
    }

    func notePasteboard(_ board: NSPasteboard? = nil, stageFiles: Bool = true) {
        let pasteboard = board ?? clipboardBoard
        let isObservedBoard = pasteboard.name == clipboardBoard.name
        guard !enteringKey, prefs.observeClipboard || prefs.stageCopiedFiles || !isObservedBoard else { return }
        let change = pasteboard.changeCount
        if isObservedBoard {
            if change == lastPasteboardChange { return }
            lastPasteboardChange = change
        }
        if oversizedClipboard { oversizedClipboard = false }
        if ClipPasteboard.isIgnored(pasteboard) {
            if isObservedBoard { currentClipFingerprint = nil }
            return
        }
        let payload = ClipboardPayload.from(pasteboard: pasteboard)
        switch payload {
        case .text(let text) where text.utf8.count > ClipDraft.maxTextBytes:
            oversizedClipboard = true
        case .image(let data) where data.count > ClipDraft.maxImageBytes:
            oversizedClipboard = true
        default: break
        }
        if oversizedClipboard {
            currentClipFingerprint = nil
            return
        }
        let toStage = ClipboardStaging.filesToAdmit(
            payload: payload,
            inboxRoot: DropAgentPaths.inbox,
            jobsRoot: DropAgentPaths.jobs,
            suppress: !stageFiles || isAdmittingFiles || (isObservedBoard && !prefs.stageCopiedFiles)
        )
        if toStage.isEmpty == false {
            loadFiles(toStage, automatic: isObservedBoard)
            if isObservedBoard { currentClipFingerprint = nil }
            refreshClips()
            return
        }
        if isAdmittingFiles, case .files = payload {
            if isObservedBoard { currentClipFingerprint = nil }
            return
        }
        guard prefs.observeClipboard || !isObservedBoard else { return }
        guard let draft = clipDraft(from: payload) else {
            if isObservedBoard { currentClipFingerprint = nil }
            return
        }
        currentClipFingerprint = draft.fingerprint
        clipHistory.record(draft)
        refreshClips()
    }

    func clipDraft(from payload: ClipboardPayload) -> ClipDraft? {
        switch payload {
        case .empty:
            return nil
        case .text(let text):
            if ClipDraft.isHTTPURL(text) {
                return ClipDraft(kind: .url, title: ClipDraft.titleForURL(text), text: text)
            }
            return ClipDraft(kind: .text, title: ClipDraft.titleForText(text), text: text)
        case .image(let data):
            return ClipDraft(kind: .image, title: Copy.t("图片", "Image"), imagePNG: data)
        case .files(let urls):
            let paths = urls.map(\.path)
            return ClipDraft(kind: .files, title: ClipDraft.titleForFiles(paths), filePaths: paths)
        }
    }

    // Menu and row updates must not load all image blobs on every keystroke.
    func clipIsAvailable(_ record: ClipRecord) -> Bool {
        switch record.kind {
        case .text, .url: return record.text?.isEmpty == false
        case .image: return clipHistory.hasImage(for: record.id)
        case .files: return !record.filePaths.isEmpty && !record.filesMissing
        }
    }

    func clipboardPayload(for record: ClipRecord) -> ClipboardPayload? {
        switch record.kind {
        case .text, .url:
            guard let text = record.text, text.isEmpty == false else { return nil }
            return .text(text)
        case .image:
            guard let data = clipHistory.imageData(for: record.id), NSImage(data: data) != nil else { return nil }
            return .image(data)
        case .files:
            guard clipIsAvailable(record) else { return nil }
            return .files(record.filePaths.map { URL(fileURLWithPath: $0) })
        }
    }
}
