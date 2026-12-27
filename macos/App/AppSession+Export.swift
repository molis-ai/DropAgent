import AppKit
import MolisDropIngest
import MolisDropPasteboard
import MolisDropShelf
import Foundation

extension AppSession {
    var resultItemsForDelivery: [Item] {
        // Keep unavailable records in the group so a drag cannot silently
        // lose them when it starts on a neighbouring, valid result.
        selectedResults.map { $0.takeawayItem() }
    }

    func copySelected() {
        guard flushStageEdit() else { return }
        if paneFocus == .clipboard {
            copySelectedClips()
            return
        }
        let group = paneFocus == .result ? resultItemsForDelivery : selectedItems
        if paneFocus == .result && group.contains(where: { $0.output == nil }) {
            errorText = Copy.unavailableResults
            return
        }
        guard group.isEmpty == false else { return }
        if group.count == 1 {
            copyItem(group[0])
            return
        }
        guard PasteboardService.copy(group, to: clipboardBoard) else { deliveryUnavailable(); return }
        notePasteboard(stageFiles: false)
        copiedID = group[0].id
        Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if copiedID == group[0].id { copiedID = nil }
        }
    }

    func copyItem(_ item: Item, to board: NSPasteboard? = nil) {
        let pasteboard = board ?? clipboardBoard
        guard flushStageEdit() else { return }
        guard PasteboardService.copy(item, to: pasteboard) else { deliveryUnavailable(); return }
        if pasteboard.name == clipboardBoard.name {
            notePasteboard(pasteboard, stageFiles: false)
        }
        copiedID = item.id
        Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if copiedID == item.id { copiedID = nil }
        }
    }

    private func deliveryUnavailable() {
        copiedID = nil
        errorText = Copy.t("复制失败。请检查所选文件是否存在且可读。", "Could not copy. Check that all selected files exist and are readable.")
    }

    func saveSelectedResults() {
        guard !savingResults, flushStageEdit() else { return }
        let records = selectedResults
        guard !records.isEmpty, records.allSatisfy({ $0.output != nil }) else { errorText = Copy.unavailableResults; return }
        onPanelInteraction?()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.canChooseFiles = false
        panel.prompt = Copy.t("导出", "Export")
        panel.message = Copy.t("选择存放结果的文件夹。同名文件会自动编号。", "Choose a destination. Files with matching names will be numbered.")
        savingResults = true
        guard let directory = OpenPanelHost.run(panel).first else {
            savingResults = false
            return
        }
        Task { await exportResults(records, to: directory) }
    }

    func exportResults(_ records: [ResultRecord], to directory: URL) async {
        savingResults = true
        defer { savingResults = false }
        lastExport = nil
        do {
            let files = try await Task.detached(priority: .userInitiated) {
                try PasteboardService.saveResults(records, to: directory)
            }.value
            lastExport = (records.map(\.id), files)
        } catch {
            errorText = Copy.t("未能全部导出。请检查文件、目标目录权限与可用空间。已复制的文件仍在目标目录。", "Export incomplete. Check files, destination permissions and space. Files already copied were kept.")
        }
    }

    func importSelectedResults() {
        guard flushStageEdit() else { return }
        onPanelInteraction?()
        let sources = selectedResults
        let urls = sources.compactMap(\.output)
        guard !urls.isEmpty, urls.count == sources.count else {
            errorText = Copy.unavailableResults
            return
        }
        loadFiles(urls, capture: false, resultTitles: sources.map(\.title))
    }
}
