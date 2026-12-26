import AppKit
import DropAgentIngest
import DropAgentPasteboard
import DropAgentShelf
import Foundation

extension AppSession {
    func admit(urls: [URL]) {
        loadFiles(urls)
        finishExternalDrag()
    }

    // Keep fast single-item drops synchronous, but do not hash files or walk
    // folders on the UI thread. A later click owns focus when a copy finishes.
    func needsBackgroundCopy(_ urls: [URL]) -> Bool {
        guard urls.count == 1, let url = urls.first else { return true }
        guard url.isFileURL else { return false }
        if url.hasDirectoryPath { return true }
        let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey, .volumeIsLocalKey])
        return info?.isDirectory == true || info?.volumeIsLocal != true || (info?.fileSize ?? .max) > 262_144
    }

    func needsBackgroundCopy(_ payload: ClipboardPayload) -> Bool {
        switch payload {
        case .files(let urls): return needsBackgroundCopy(urls)
        case .text(let text): return text.utf8.count > 262_144
        case .image(let data): return data.count > 262_144
        case .empty: return false
        }
    }

    // Snapshot before any provider, Finder request, or background copy can suspend.
    func importFocus(automatic: Bool = false) -> () -> Bool {
        let original = shelf.selection
        let activeResult = selectedResultID
        let focus = paneFocus
        let clip = clipSelection
        let wasEditing = stageEditing
        let draft = shortcutDraft
        let preserveFocus = automatic && (importsInProgress > 0 || stageEditing || settingsOpen || otherOpen || paneFocus != .input ||
                                         selectedItems.contains { $0.status == .confirm || $0.status == .running })
        if !preserveFocus { importGeneration += 1 }
        let generation = importGeneration
        let query = shelfQuery
        let inSettings = settingsOpen
        let inTerminal = otherOpen
        return { [weak self] in
            guard let self else { return false }
            return !preserveFocus && generation == importGeneration && shelf.selection == original &&
                paneFocus == focus && activeResult == selectedResultID && clip == clipSelection &&
                draft == shortcutDraft && wasEditing == stageEditing &&
                query == shelfQuery && inSettings == settingsOpen && inTerminal == otherOpen
        }
    }

    func finishAdmission(_ result: AdmitResult, selecting current: Bool, wheel: WheelAction? = nil) {
        if current && !result.admitted.isEmpty {
            shelf.setSelection(Set(result.admitted.map(\.id)))
            aiTab = .work
            if !shelfQuery.isEmpty { spotlight.setText("") }
            follow(result)
            syncConfirmDrafts()
        } else {
            note(result)
            refresh()
            followPageCaptures(result)
        }
        guard let wheel, result.failures.isEmpty else { return }
        if !current && wheel == .shelf { return }
        if !current && wheel == .send {
            errorText = Copy.t("选择已变化，副本已保留。请重新发送。", "Selection changed. Copies kept. Send again when ready.")
            return
        }
        routeWheel(result, action: wheel)
    }

    func loadFiles(_ urls: [URL], capture: Bool = true, resultTitles: [String]? = nil,
                   automatic: Bool = false, wheel: WheelAction? = nil) {
        guard !urls.isEmpty else { return }
        let service = ingest
        let canFollow = importFocus(automatic: automatic)
        let change = lastPasteboardChange
        if automatic { autoStaged = (change, urls, []) }
        let copy: @Sendable () -> AdmitResult = {
            if let resultTitles { return service.admitResults(urls, titles: resultTitles, selecting: false) }
            return service.admit(urls: urls, capturePages: capture, selecting: false)
        }
        func complete(_ result: AdmitResult) {
            if automatic && autoStaged?.change == change {
                autoStaged = result.failures.isEmpty ? (change, urls, result.admitted.map(\.id)) : nil
            }
            finishAdmission(result, selecting: canFollow(), wheel: wheel)
        }
        if needsBackgroundCopy(urls) {
            importsInProgress += 1
            Task {
                let result = await Task.detached(priority: .userInitiated, operation: copy).value
                importsInProgress -= 1
                complete(result)
            }
        } else {
            complete(copy())
        }
    }

    func pickFilesToAdmit() {
        onPanelInteraction?()
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.prompt = Copy.t("加入", "Add")
        panel.message = Copy.t("选择要放到架子上的文件或文件夹。原件不动。", "Choose files or folders to put on the shelf. Originals stay put.")
        let urls = OpenPanelHost.run(panel)
        onPanelInteraction?()
        guard urls.isEmpty == false else { return }
        admit(urls: urls)
    }

    func admitSpotlight(_ hit: SpotlightHit) {
        spotlight.setText("")
        admit(urls: [hit.url])
    }

    @discardableResult
    func beginShelfDrag(ids: [ItemID]) -> Bool {
        guard flushStageEdit() else { return false }
        guard !ids.isEmpty else { return false }
        shelfDragGeneration &+= 1
        shelfDragIDs = ids
        PasteboardService.markShelfDrag(on: dragBoard)
        return true
    }

    func endShelfDrag() {
        guard isShelfDrag else { return }
        let generation = shelfDragGeneration
        PasteboardService.clearShelfDrag(on: dragBoard)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.shelfDragGeneration == generation else { return }
            self.shelfDragIDs = []
            PasteboardService.clearShelfDrag(on: self.dragBoard)
        }
    }

    var isShelfDrag: Bool {
        shelfDragIDs.isEmpty == false
    }

    func admitDrop(providers: [NSItemProvider]) {
        if draggingActionID != nil {
            finishExternalDrag()
            return
        }
        if isShelfDrag || PasteboardService.isShelfDrag(dragBoard) {
            finishExternalDrag()
            return
        }
        guard consumeExternalDrop() else {
            finishExternalDrag()
            return
        }
        let fallback = ClipboardPayload.from(pasteboard: dragBoard)
        let canFollow = importFocus()
        importsInProgress += 1
        Task {
            defer { importsInProgress -= 1 }
            let service = ingest
            var result = await service.admitProviders(providers, selecting: false)
            if result.admitted.isEmpty, fallback != .empty {
                result = await Task.detached(priority: .userInitiated) {
                    service.admitPayload(fallback, selecting: false)
                }.value
            }
            finishAdmission(result, selecting: canFollow())
            finishExternalDrag()
        }
    }

    @discardableResult
    func admitPasteboard(_ pasteboard: NSPasteboard) -> Bool {
        if isShelfDrag || PasteboardService.isShelfDrag(pasteboard) {
            finishExternalDrag()
            return false
        }
        if finishIfAlreadyAdmitted() { return true }
        let payload = ClipboardPayload.from(pasteboard: pasteboard)
        guard payload != .empty else { return false }
        guard consumeExternalDrop() else {
            finishExternalDrag()
            return true
        }
        admitPayload(payload)
        return true
    }

    func admitPayload(_ payload: ClipboardPayload) {
        loadPayload(payload)
        finishExternalDrag()
    }

    private func loadPayload(_ payload: ClipboardPayload, wheel: WheelAction? = nil) {
        let capture = wheel != .send
        if case .files(let urls) = payload {
            loadFiles(urls, capture: capture, wheel: wheel)
            return
        }
        let canFollow = importFocus()
        let service = ingest
        let copy: @Sendable () -> AdmitResult = {
            service.admitPayload(payload, capturePages: capture, selecting: false)
        }
        if needsBackgroundCopy(payload) {
            importsInProgress += 1
            Task {
                let result = await Task.detached(priority: .userInitiated, operation: copy).value
                importsInProgress -= 1
                finishAdmission(result, selecting: canFollow(), wheel: wheel)
            }
        } else {
            finishAdmission(copy(), selecting: canFollow(), wheel: wheel)
        }
    }

    func admitFromWheel(_ payload: ClipboardPayload, action: WheelAction) {
        guard consumeExternalDrop() else {
            finishExternalDrag()
            return
        }
        if isShelfDrag {
            let ids = shelfDragIDs
            finishExternalDrag()
            guard ids.isEmpty == false else { return }
            switch action {
            case .shelf:
                return
            case .send:
                prepareWheelChat(ids)
            case .recipe(let recipe):
                Task { await startWheelRecipe(ids: ids, recipe: recipe) }
            }
            return
        }
        loadPayload(payload, wheel: action)
        finishExternalDrag()
    }

    private func prepareWheelChat(_ ids: [ItemID]) {
        guard flushStageEdit() else { return }
        shelf.setSelection(Set(ids))
        paneFocus = .input
        excludedAttachments.removeAll()
        aiTab = .work
        otherOpen = true
        if !hasAgent { configureAI() }
        refresh()
    }

    private func routeWheel(_ result: AdmitResult, action: WheelAction) {
        let ids = result.admitted.map(\.id)
        guard !ids.isEmpty else { return }
        switch action {
        case .shelf:
            aiTab = .work
        case .send:
            prepareWheelChat(ids)
        case .recipe(let recipe):
            Task { await startWheelRecipe(ids: ids, recipe: recipe) }
        }
    }

    func admitToTUI(urls: [URL]) {
        loadFiles(urls, capture: false, wheel: .send)
    }

    func pasteFromClipboard(_ clipboard: (any ClipboardReading)? = nil) {
        if clipboard == nil, ClipPasteboard.isIgnored(clipboardBoard) {
            errorText = Copy.t("剪贴板内容已标记为私密，未添加。", "Private clipboard content was not added.")
            return
        }
        let payload = clipboard?.read() ?? ClipboardPayload.from(pasteboard: clipboardBoard)
        if case .files(let urls) = payload {
            if clipboard == nil, let pending = autoStaged, pending.change == clipboardBoard.changeCount,
               pending.urls == urls,
               pending.ids.allSatisfy({ shelf.item(id: $0) != nil }) {
                if pending.ids.isEmpty { return }
                shelf.setSelection(Set(pending.ids))
                paneFocus = .input
                syncConfirmDrafts()
                refresh()
                return
            }
            if clipboard == nil { lastPasteboardChange = clipboardBoard.changeCount }
            loadFiles(urls)
            return
        }
        if case .empty = payload {
            errorText = human(IngestError.emptyClipboard)
            return
        }
        loadPayload(payload)
    }

    func follow(_ result: AdmitResult) {
        if result.admitted.isEmpty == false {
            stopStageEdit()
            folderPreviewURL = nil
            comparingResult = false
            paneFocus = .input
            errorText = nil
        }
        note(result)
        refresh()
        followPageCaptures(result)
    }

    private func followPageCaptures(_ result: AdmitResult) {
        for id in result.pageCaptureIDs {
            guard pageTasks[id] == nil else { continue }
            let service = ingest
            pageTasks[id] = Task { [weak self] in
                await service.captureDroppedPages(ids: [id])
                guard let self else { return }
                self.pageTasks[id] = nil
                self.refresh()
            }
        }
    }

    func retryPage(_ item: Item) {
        guard let live = shelf.item(id: item.id), live.kind == .web, !live.isAwaitingPage,
              live.status != .running, live.status != .confirm, pageTasks[item.id] == nil,
              !Set(live.parts.map(\.name)).isSuperset(of: ["page.md", "snapshot.png"]),
              flushStageEdit() else { return }
        guard (try? shelf.patch(id: item.id, mutate: { $0.event = IngestService.pageCapturePendingEvent })) != nil else { return }
        followPageCaptures(AdmitResult(admitted: [], failures: [], pageCaptureIDs: [item.id]))
        refresh()
    }

    private func note(_ result: AdmitResult) {
        if let failure = result.failures.first, result.admitted.isEmpty {
            errorText = human(failure.error)
        } else if !result.failures.isEmpty {
            errorText = Copy.t(
                "有 \(result.failures.count) 项没能加入",
                "\(result.failures.count) items could not be added"
            )
        }
    }
}
