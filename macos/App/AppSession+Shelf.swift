import MolisDropIngest
import MolisDropJob
import MolisDropShelf
import MolisDropPasteboard
import Foundation
import AppKit

// Capture the exact targets before showing the sheet. Focus can change before confirmation.
enum DeletionRequest {
    case material(ItemID, String)
    case result(ResultID, String)
    case clips([ClipID], String)

    var title: String {
        switch self {
        case .material(_, let name): return Copy.t("删除「\(name)」的工作副本？", "Delete the working copy of “\(name)”?")
        case .result(_, let name): return Copy.t("删除结果「\(name)」？", "Delete result “\(name)”?")
        case .clips(let ids, let name):
            return ids.count == 1 ? Copy.t("删除剪贴板记录「\(name)」？", "Delete clip “\(name)”?")
                : Copy.t("删除选中的 \(ids.count) 条剪贴板记录？", "Delete \(ids.count) selected clips?")
        }
    }

    var impact: String {
        switch self {
        case .material: return Copy.t("工作副本将永久删除。原件和已生成的结果保留。", "This permanently deletes the copy. Original files and results are kept.")
        case .result: return Copy.t("将删除本次任务的输出文件和执行记录。原材料、已导出的文件和重新加入的副本保留。", "Deletes the output and run history. Inputs, exports and reimported copies are kept.")
        case .clips: return Copy.t("删除本机历史记录和缓存的图片。不会清空系统剪贴板，也不会删除已加入的材料。", "Removes local history and cached images. Your clipboard and added materials are kept.")
        }
    }
}

extension AppSession {
    func confirmDeletion(_ request: DeletionRequest) {
        deletionRequest = nil
        switch request {
        case .material(let id, _): deleteItem(id)
        case .result(let id, _): deleteResult(id)
        case .clips(let ids, _): for id in ids { deleteClip(id) }
        }
    }

    var runningItems: [Item] { shelf.items().filter { $0.status == .running } }

    func openTab(_ tab: AITab) {
        onPanelInteraction?()
        resignStageEditor()
        if tab == .work { paneFocus = .input }
        if tab == .result, currentResult() == nil, let first = visibleResults.first {
            selectResult(first.id)
            return
        }
        aiTab = tab
    }

    func showRunningJob() {
        onPanelInteraction?()
        let ids = Set(runningItems.map(\.id))
        guard !ids.isEmpty else { return }
        spotlight.setText("")
        shelf.setSelection(ids)
        paneFocus = .input
        aiTab = .work
        refresh()
    }

    func selectMaterial(_ id: ItemID, extending: Bool = false) {
        onPanelInteraction?()
        resignStageEditor()
        if !shelfQuery.isEmpty { NSApp.keyWindow?.makeFirstResponder(nil) }
        let wasInput = paneFocus == .input
        paneFocus = .input
        comparingResult = false
        folderPreviewURL = nil
        if extending && wasInput { shelf.toggleSelect(id: id, command: true) }
        else { shelf.setSelection([id]) }
        aiTab = .work
        syncConfirmDrafts()
        refresh()
    }

    func toggleSelect(id: ItemID, command: Bool) {
        comparingResult = false
        folderPreviewURL = nil
        onPanelInteraction?()
        resignStageEditor()
        if command {
            paneFocus = .input
            shelf.toggleSelect(id: id, command: true)
            syncConfirmDrafts()
            refresh()
            return
        }
        if paneFocus != .input {
            paneFocus = .input
            shelf.setSelection([id])
        } else {
            paneFocus = .input
            shelf.toggleSelect(id: id, command: false)
            if selectedItems.isEmpty {
                syncConfirmDrafts()
                refresh()
                return
            }
        }
        if let item = shelf.item(id: id) {
            if item.status == .done || item.status == .failed { aiTab = .work }
            else if item.status == .sent {
                aiTab = canOpenTerminalTab ? .tty : .work
                if canOpenTerminalTab { otherOpen = true }
            } else { aiTab = .work }
        }
        syncConfirmDrafts()
        refresh()
    }

    var selectedResults: [ResultRecord] {
        guard paneFocus == .result else { return [] }
        return visibleResults.filter { $0.id == selectedResultID || additionalResultIDs.contains($0.id) }
    }

    func selectResult(_ id: ResultID, extending: Bool = false) {
        onPanelInteraction?()
        resignStageEditor()
        if selectedResultID != id { comparisonSourceID = nil }
        if extending && paneFocus == .result {
            var group = Set(selectedResults.map(\.id))
            if group.contains(id) {
                group.remove(id)
                if selectedResultID == id { selectedResultID = results.first(where: { group.contains($0.id) })?.id }
            } else {
                group.insert(id)
                selectedResultID = id
            }
            additionalResultIDs = group.filter { $0 != selectedResultID }
            if selectedResultID == nil { paneFocus = .input; comparingResult = false; return }
        } else {
            selectedResultID = id
            additionalResultIDs.removeAll()
        }
        paneFocus = .result
        aiTab = .work
        syncConfirmDrafts()
        refresh()
    }

    func toggleResult(_ id: ResultID) {
        onPanelInteraction?()
        resignStageEditor()
        if paneFocus == .result, selectedResultID == id {
            selectedResultID = nil
            paneFocus = .input
            syncConfirmDrafts()
            refresh()
            return
        }
        if selectedResultID != id { comparisonSourceID = nil }
        selectedResultID = id
        paneFocus = .result
        aiTab = .work
        syncConfirmDrafts()
        refresh()
    }

    func openItem(_ item: Item) {
        onPanelInteraction?()
        guard let url = openURL(for: item) else {
            errorText = Copy.t("打不开这个文件。", "This file cannot be opened.")
            return
        }
        if NSWorkspace.shared.open(url) == false {
            errorText = Copy.t("打不开这个文件。", "This file cannot be opened.")
        }
    }

    func openURL(for item: Item) -> URL? {
        if let output = item.output {
            return existingFile(output)
        }
        if item.kind == .url || item.kind == .web {
            return SourceLink.isOpenable(item.sourceURL) ? item.sourceURL : nil
        }
        if let part = item.parts.first, let file = existingFile(part.url) {
            return file
        }
        if item.sourceURL.isFileURL { return nil }
        return SourceLink.isOpenable(item.sourceURL) ? item.sourceURL : nil
    }

    private func existingFile(_ url: URL) -> URL? {
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    func showRetainedJob(_ record: ResultRecord) {
        let service = job
        Task {
            let folder = await Task.detached(priority: .userInitiated) {
                service.retainedDirectory(for: record)
            }.value
            guard paneFocus == .result, selectedResultID == record.id else { return }
            guard let folder, NSWorkspace.shared.open(folder) else {
                errorText = Copy.t("无法确认任务目录。请检查工作区位置和文件夹权限。", "Cannot verify the job folder. Check workspace location and folder access.")
                return
            }
        }
    }

    func reselectResultSources(_ record: ResultRecord) {
        stopStageEdit()
        comparingResult = false
        folderPreviewURL = nil
        let ids = Set(record.sourceItemIDs.filter { shelf.item(id: $0) != nil })
        guard !ids.isEmpty else {
            errorText = Copy.t("原材料已不在工作区，请重新添加。", "The source materials are no longer in the workspace. Add them again.")
            return
        }
        spotlight.setText("")
        shelf.setSelection(ids)
        paneFocus = .input
        aiTab = .work
        errorText = ids.count == Set(record.sourceItemIDs).count ? nil
            : Copy.t("部分原材料已不在工作区。已选中余下材料，请补齐后再试。", "Some materials are no longer in the workspace. The remaining files are selected. Add the missing ones before retrying.")
        refresh()
    }

    func removeResult(_ id: ResultID) {
        hideResult(id)
    }

    func hideResult(_ id: ResultID) {
        hideResults([id])
    }

    private func hideResults(_ ids: [ResultID]) {
        guard !ids.isEmpty, flushStageEdit() else { return }
        let removed = Set(ids)
        let index = visibleResults.firstIndex { removed.contains($0.id) } ?? 0
        let retained = additionalResultIDs.subtracting(removed)
        shelf.removeResults(ids: ids)
        if let primary = selectedResultID, removed.contains(primary) {
            comparisonSourceID = nil
            let remaining = shelf.results().filter { matchesShelfQuery($0.title) }
            if let next = remaining.first(where: { retained.contains($0.id) }) {
                selectedResultID = next.id
                additionalResultIDs = retained.subtracting([next.id])
            } else {
                selectedResultID = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].id
            }
            if paneFocus == .result {
                stopStageEdit()
                comparingResult = false
                if selectedResultID == nil {
                    // A repeated Delete must never spill into the previous material selection.
                    shelf.setSelection([])
                    paneFocus = .input
                    aiTab = .work
                }
            }
        }
        refresh()
    }

    func deleteResult(_ id: ResultID) {
        guard flushStageEdit() else { return }
        guard let record = shelf.result(id:id) else { return }
        let directory = record.jobDirectory ?? record.output?.deletingLastPathComponent().deletingLastPathComponent()
        if !job.deleteOwnedOutput(record) {
            errorText = Copy.t("无法删除结果。请检查工作区和目录权限，或仅从列表隐藏。", "Could not delete this result. Check the workspace and permissions, or hide it from the list.")
            return
        }
        if let directory, let attempt = UUID(uuidString:directory.lastPathComponent),
           !Self.discardModelJob(attempt) {
            errorText = Copy.t("文件已删除，执行记录暂时无法清除。", "The file was deleted but the run history could not be cleared.")
            return
        }
        hideResult(id)
    }

    func remove(id: ItemID) {
        hideItem(id)
    }

    func hideItem(_ id: ItemID) {
        guard flushStageEdit() else { return }
        guard let item = shelf.item(id: id), item.status != .running else { return }
        pageTasks[id]?.cancel()
        try? shelf.remove(ids: [id])
        syncConfirmDrafts()
        refresh()
    }

    func deleteItem(_ id: ItemID) {
        guard flushStageEdit() else { return }
        guard let item = shelf.item(id: id), item.status != .running else { return }
        if item.parts.contains(where: {
            FileManager.default.fileExists(atPath: $0.url.path) && !OwnedCopy.isInside($0.url, root: MolisDropPaths.inbox)
        }) {
            errorText = Copy.t("副本在其他工作区。请切回原来的文件夹后删除，或仅从列表隐藏。",
                               "The copy belongs to another workspace. Switch back to delete it, or hide it from this list.")
            return
        }
        pageTasks[id]?.cancel()
        do { try ingest.deleteOwnedCopy(item) }
        catch {
            errorText = Copy.t("无法删除副本。请检查工作区和目录权限，或仅从列表隐藏。", "Could not delete the copy. Check the workspace and permissions, or hide it from the list.")
        }
        syncConfirmDrafts()
        refresh()
    }

    func removeSelected() {
        guard flushStageEdit() else { return }
        if paneFocus == .clipboard {
            let clips = visibleClips.filter { clipSelection.contains($0.id) }
            if let first = clips.first { deletionRequest = .clips(clips.map(\.id), first.title) }
            return
        }
        if paneFocus == .result {
            hideResults(selectedResults.map(\.id))
            return
        }
        let ids = selectedItems.filter { $0.status != .running }.map(\.id)
        guard !ids.isEmpty else { return }
        for id in ids { pageTasks[id]?.cancel() }
        try? shelf.remove(ids: ids)
        refresh()
    }

    func moveSelection(offset: Int) {
        stopStageEdit()
        func next<T: Identifiable>(_ rows: [T], selection: Set<T.ID>) -> T? {
            guard !rows.isEmpty else { return nil }
            let current = rows.firstIndex { selection.contains($0.id) } ?? (offset > 0 ? -1 : rows.count)
            return rows[min(rows.count - 1, max(0, current + offset))]
        }
        switch paneFocus {
        case .clipboard:
            if let record = next(visibleClips, selection: clipSelection) { selectClipboard(record.id) }
        case .result:
            if let record = next(visibleResults, selection: Set([selectedResultID].compactMap { $0 })) { selectResult(record.id) }
        case .input:
            if let item = next(visibleItems, selection: shelf.selection) { selectMaterial(item.id) }
        }
    }

    func currentResult() -> Item? {
        guard paneFocus != .clipboard else { return nil }
        if paneFocus == .result { return selectedResult?.takeawayItem() }
        return selectedItems.first { $0.status == .done || $0.status == .failed }
            ?? selectedItems.first { $0.status == .sent }
            ?? selectedItems.first
    }
}
