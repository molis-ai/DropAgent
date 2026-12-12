import AppKit
import DropAgentPasteboard
import DropAgentIngest
import DropAgentShelf

extension AppSession {
    var selectedClipboard: ClipRecord? { visibleClips.first { clipSelection.contains($0.id) } }

    var shelfQuery: String {
        spotlight.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func matchesShelfQuery(_ title: String) -> Bool {
        let query = shelfQuery
        if query.isEmpty { return true }
        return title.localizedStandardContains(query)
    }

    var visibleItems: [Item] { items.filter { matchesShelfQuery($0.title) } }
    var visibleResults: [ResultRecord] { results.filter { matchesShelfQuery($0.title) } }
    var visibleClips: [ClipRecord] { clipRecords.filter { matchesShelfQuery($0.title) } }

    func updateShelfQuery(_ text: String) {
        spotlight.setText(text)
        guard !shelfQuery.isEmpty else { return }
        let visible = Set(visibleItems.map(\.id))
        let previous = Set(shelf.selectedItems().map(\.id))
        if !previous.isSubset(of: visible) { shelf.setSelection(previous.intersection(visible)) }
        clipSelection.formIntersection(visibleClips.map(\.id))
        additionalResultIDs.formIntersection(visibleResults.map(\.id))
        if let id = selectedResultID, !visibleResults.contains(where: { $0.id == id }) {
            var retained = additionalResultIDs
            selectedResultID = visibleResults.first(where: { retained.contains($0.id) })?.id
            if let selectedResultID { retained.remove(selectedResultID) }
            additionalResultIDs = retained
            comparingResult = false
        }
        syncConfirmDrafts()
        refresh()
    }

    func submitShelfQuery() {
        guard !shelfQuery.isEmpty else { return }
        if let row = visibleItems.first { selectMaterial(row.id) }
        else if let row = visibleResults.first { selectResult(row.id) }
        else if let row = visibleClips.first { selectClipboard(row.id) }
        else if let hit = spotlight.hits.first { admitSpotlight(hit) }
    }

    func selectClipboard(_ id: ClipID, extending: Bool = false) {
        onPanelInteraction?()
        resignStageEditor()
        let wasClipboard = paneFocus == .clipboard
        paneFocus = .clipboard
        comparingResult = false
        if extending && wasClipboard { toggleClipSelect(id: id, command: true) }
        else { clipSelection = [id] }
        syncConfirmDrafts()
        refresh()
    }

    func admitSelectedClips() {
        let records = selectedClips
        guard !records.isEmpty else { return }
        var missing = [String]()
        let payloads = records.compactMap { record -> ClipboardPayload? in
            guard let payload = clipboardPayload(for: record) else {
                missing.append(record.title)
                return nil
            }
            return payload
        }
        let names = missing.joined(separator: Copy.t("、", ", "))
        let unavailable = missing.isEmpty ? nil : Copy.t("文件或图片已丢失或损坏，未加入「\(names)」。",
                                                          "Skipped missing or damaged files or images (\(names)).")
        guard !payloads.isEmpty else { errorText = unavailable; return }
        func complete(_ batch: AdmitResult, selecting: Bool) {
            finishAdmission(batch, selecting: selecting)
            if let unavailable {
                errorText = batch.failures.isEmpty ? unavailable : [errorText, unavailable].compactMap { $0 }.joined(separator: " ")
            }
        }
        let service = ingest
        let canFollow = importFocus()
        let collect: @Sendable () -> AdmitResult = {
            var batch = AdmitResult(admitted: [], failures: [])
            for payload in payloads {
                let part = service.admitPayload(payload, selecting: false)
                batch.admitted += part.admitted
                batch.failures += part.failures
                batch.pageCaptureIDs += part.pageCaptureIDs
            }
            return batch
        }
        let shouldOffload = payloads.count > 1 || payloads.contains { needsBackgroundCopy($0) }
        if shouldOffload {
            importsInProgress += 1
            Task {
                let batch = await Task.detached(priority: .userInitiated, operation: collect).value
                importsInProgress -= 1
                complete(batch, selecting: canFollow())
            }
        } else {
            complete(collect(), selecting: canFollow())
        }
    }

    var comparisonSources: [Item] { selectedResult?.sourceItemIDs.compactMap { shelf.item(id: $0) } ?? [] }
    var comparisonSource: Item? { comparisonSources.first { $0.id == comparisonSourceID } ?? comparisonSources.first }

    func toggleComparison() {
        stopStageEdit()
        comparingResult.toggle()
        if comparisonSourceID == nil { comparisonSourceID = comparisonSources.first?.id }
    }
}
