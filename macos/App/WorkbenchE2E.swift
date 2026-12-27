import AppKit
import MolisDropRuntime
import MolisDropIngest
import MolisDropJob
import MolisDropPasteboard
import MolisDropShelf
import PDFKit
import SwiftTerm
import SwiftUI

@MainActor
enum WorkbenchE2E {
    static func run(session: AppSession, window: NSWindow, host: NSView) async {
        let out = MolisDropPaths.root.appendingPathComponent("ui")
        session.setLanguage(.zh)
        session.setAppearance(.light)
        session.tryOnboardingSample()
        session.dismissFirstActionHint()
        session.presence = .none
        session.recipePresence = .none
        guard let sample = session.selectedItems.first else { fail("sample not admitted") }
        let original = try? Data(contentsOf: sample.sourceURL)
        let size = NSSize(width: session.panelWidth, height: session.panelHeight)
        window.setContentSize(size)
        host.frame.size = size
        let stableHeight = session.panelHeight
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("访谈记录\n\n用户希望随时看见输入材料，以及每次操作生成的新文件。\n\n下一步：整理意见，验证首次使用流程。", forType: .string)
        session.notePasteboard(board, stageFiles: false)
        board.clearContents()
        board.setString("https://linear.app", forType: .string)
        session.notePasteboard(board, stageFiles: false)
        board.clearContents()
        board.setString("本周待办：完善文件预览与结果对照。", forType: .string)
        session.notePasteboard(board, stageFiles: false)
        await shot("01-material", host, out)
        require(sample.parts.first?.url != sample.sourceURL, "preview must use a copy")
        await verifyPDF(host, sample: sample, pageImage: out.appendingPathComponent("01a-pdfkit-page.png"))
        require(contains(host, "shelf-search") && contains(host, "shelf-add"), "search field or add button missing")
        let materialMenu = verifyMenu(host, "delete-item-menu", actions: ["item-copy", "hide-item", "delete-item"])
        require(materialMenu.items.last?.title.contains("工作副本") == true, "material menu does not identify the copy")
        guard session.clipboardBoard.name != NSPasteboard.general.name else { fail("expected private test pasteboard") }
        materialMenu.performActionForItem(at: 1)
        require(session.copiedID == sample.id, "material menu did not copy the selected file")
        session.directoryVisible = false
        await settle(host)
        require(!contains(host, "workbench-sidebar") && session.stagedItem?.id == sample.id, "reader mode lost the file")
        session.directoryVisible = true
        await settle(host)
        require(contains(host, "shelf-search-toggle") == false, "search toggle still present")
        session.materialsExpanded = false
        await settle(host)
        require(contains(host, "delete-item-menu") == false, "collapsed materials still listed files")
        session.materialsExpanded = true
        session.selectMaterial(sample.id)
        session.selectMaterial(sample.id)
        require(session.selectedItems.map(\.id) == [sample.id], "repeated selection cleared preview")
        session.chooseRecipe(.pdfText)
        require(session.stagedItem?.id == sample.id && session.showsActionBar && session.canConfirmRun, "confirmation lost preview or controls")
        await shot("02-confirm", host, out)
        verifyButton(host, "confirm-run")
        verifyButton(host, "cancel-confirm")
        await session.confirmRun()
        guard let result = session.selectedResult, let output = result.output else { fail("PDF result missing") }
        let body = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
        require(body.contains("季度报告") && body.contains("客户反馈"), "PDF extraction did not preserve actual content")
        require((try? Data(contentsOf: sample.sourceURL)) == original, "original modified")
        require(session.panelHeight == stableHeight, "window changed size")
        await shot("03-result", host, out)
        let resultMenu = verifyMenu(host, "delete-result-menu", actions: ["result-copy", "hide-result", "delete-result"])
        require(resultMenu.items.last?.title.contains("执行记录") == true, "result menu does not name run history")
        require(!session.showsFirstActionHint, "result still offered the initial extraction")
        session.toggleComparison()
        require(session.comparisonSource?.id == sample.id, "wrong comparison source")
        await shot("04-compare", host, out)
        guard let snapshot = session.comparisonSource, let copy = snapshot.parts.first?.url,
              copy.deletingLastPathComponent().lastPathComponent == "input",
              copy != sample.parts.first?.url, copy != sample.sourceURL, (try? Data(contentsOf:copy)) == original
        else { fail("comparison does not use a frozen copy") }
        await verifyPDF(host, sample: snapshot, pageImage: out.appendingPathComponent("04a-pdfkit-source.png"))
        session.setAppearance(.dark)
        await shot("05-compare-dark", host, out)
        session.setAppearance(.light)
        if CommandLine.arguments.contains("--workbench-review") { return }
        let clipboardCount = session.clipboardBoard.changeCount
        let materialCount = session.items.count
        guard let clip = session.clipRecords.first else { fail("history missing") }
        session.selectClipboard(clip.id)
        await settle(host)
        let clipMenu = verifyMenu(host, "clip-row-delete-menu", actions: ["clip-row-copy", "clip-row-admit", "clip-row-delete"])
        require(clipMenu.items.last?.title.contains("记录") == true, "clipboard menu must identify the record")
        require(session.clipboardBoard.changeCount == clipboardCount && session.items.count == materialCount, "clipboard preview mutated state")
        require(session.stagedItem == nil && !session.canRunSlot(.recipe(.pdfText)) && !session.canSendToTUI, "clipboard used stale material selection")
        session.presentJobResult(sourceIDs: [sample.id])
        require(session.paneFocus == .clipboard, "result stole clipboard focus")
        await shot("06-clipboard", host, out)
        session.admitSelectedClips()
        guard let admittedClip = session.selectedItems.first, let copy = admittedClip.parts.first?.url else { fail("clipboard not admitted") }
        require((try? String(contentsOf: copy, encoding: .utf8)) == clip.text, "clipboard copy content differs")
        session.selectClipboard(clip.id)
        session.moveSelection(offset: 1)
        require(session.selectedClipboard?.id != clip.id && session.paneFocus == .clipboard, "clipboard arrow moved materials")
        session.selectMaterial(sample.id)
        session.selectClipboard(clip.id)
        session.removeSelected()
        require(session.deletionRequest != nil && session.clipRecords.contains { $0.id == clip.id }, "Delete bypassed confirmation")
        session.deletionRequest = nil
        require(session.clipRecords.contains { $0.id == clip.id }, "Cancel removed clip")
        session.removeSelected()
        guard let request = session.deletionRequest else { fail("missing second deletion request") }
        session.confirmDeletion(request)
        require(!session.clipRecords.contains { $0.id == clip.id } && session.shelf.item(id: sample.id) != nil, "clipboard delete removed material")
        let missing = MolisDropPaths.root.appendingPathComponent("missing.txt")
        if let draft = ClipDraft(kind: .files, title: "missing.txt", filePaths: [missing.path]) { session.clipHistory.record(draft) }
        session.refreshClips()
        guard let missingClip = session.clipRecords.first(where: { $0.title == "missing.txt" }) else { fail("missing clip not recorded") }
        session.selectClipboard(missingClip.id)
        let beforeMissing = session.items.count
        session.admitSelectedClips()
        require(session.items.count == beforeMissing && session.errorText != nil, "missing clipboard silently admitted")
        guard let validClip = session.clipRecords.first(where: { $0.kind == .text }) else { fail("valid clip missing") }
        session.selectClipboard(validClip.id, extending: true)
        session.errorText = nil
        let unchanged = session.clipboardBoard.changeCount
        session.copySelected()
        require(session.clipboardBoard.changeCount == unchanged && session.errorText != nil, "partial copy changed the clipboard")
        session.errorText = nil
        let partial = session.beginClipDrag(starting: validClip.id)
        require(partial.registeredTypeIdentifiers.isEmpty && !session.clipDragging && session.errorText != nil,
                "missing member caused an unannounced partial drag")
        session.errorText = nil
        session.admitSelectedClips()
        require(session.items.count == beforeMissing + 1 && session.errorText?.contains("missing.txt") == true,
                "partial clipboard admission discarded success or hid failure")
        guard let partialCopy = session.selectedItems.first?.parts.first?.url else { fail("partial clipboard admission missing copy") }
        require((try? String(contentsOf: partialCopy, encoding: .utf8)) == validClip.text, "partial clipboard admission copied wrong content")
        session.errorText = nil
        session.deleteClip(missingClip.id)
        let png = RuntimeE2E.pngWithText("DROP 2468")
        guard let image = ClipDraft(kind: .image, title: "valid image", imagePNG: png) else { fail("png fixture") }
        let savedImage = session.clipHistory.record(image)
        session.refreshClips()
        session.makeClipCurrent(savedImage.id, on: board)
        guard board.data(forType: .png) == png,
              let pasted = board.readObjects(forClasses: [NSImage.self])?.first as? NSImage,
              pasted.size == NSImage(data: png)?.size else { fail("clipboard image not received intact") }
        require(session.beginClipDrag(starting: savedImage.id).registeredTypeIdentifiers.isEmpty == false && session.clipDragging,
                "valid PNG drag rejected")
        session.endClipDrag()
        session.deleteClip(savedImage.id)
        guard let broken = ClipDraft(kind: .image, title: "broken image", imagePNG: Data("broken".utf8)) else { fail("image fixture") }
        let damaged = session.clipHistory.record(broken)
        session.refreshClips()
        board.clearContents()
        board.setString("keep my clipboard", forType: .string)
        let countBefore = board.changeCount
        session.makeClipCurrent(damaged.id, on: board)
        require(board.changeCount == countBefore && board.string(forType: .string) == "keep my clipboard" && session.errorText != nil,
                "damaged clip replaced the prior clipboard or failed silently")
        session.errorText = nil
        let damagedDrag = session.beginClipDrag(starting: damaged.id)
        require(damagedDrag.registeredTypeIdentifiers.isEmpty && !session.clipDragging && session.errorText != nil,
                "corrupt image was offered to a receiver")
        session.deleteClip(damaged.id)
        session.errorText = nil
        session.selectResult(result.id)
        session.copyItem(result.takeawayItem(), to: board)
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 180))
        editor.isRichText = false
        guard editor.readSelection(from: board), editor.string == body else {
            fail("AppKit text view received different text (\(editor.string.utf8.count)/\(body.utf8.count) bytes)")
        }
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        require(files == [output], "file recipient got different result URL")
        let copiedFiles = PasteboardService.fileURLs(for: [result.takeawayItem()])
        require(copiedFiles.contains(output), "result export missing output")
        session.importSelectedResults()
        guard let imported = session.selectedItems.first, let importedURL = imported.parts.first?.url else { fail("result import missing") }
        require(importedURL != output && (try? String(contentsOf: importedURL, encoding: .utf8)) == body, "result was not copied into materials")
        // Filtered-out materials must not take part in a copy, run or delete.
        session.selectMaterial(sample.id)
        session.selectMaterial(imported.id, extending: true)
        session.updateShelfQuery(imported.title)
        require(session.selectedItems.map(\.id) == [imported.id], "hidden material still actionable")
        session.submitShelfQuery()
        require(session.selectedItems.map(\.id) == [imported.id], "Return did not select the visible match")
        session.updateShelfQuery("")
        session.selectMaterial(sample.id)
        session.chooseRecipe(.pdfText)
        await session.confirmRun()
        guard let other = session.selectedResult, other.id != result.id, let otherURL = other.output else { fail("second extraction missing") }
        session.selectResult(result.id, extending: true)
        let group = session.resultItemsForDelivery
        require(group.count == 2 && PasteboardService.copy(group, to: board), "multi-result copy failed")
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        require(urls.count == 2 && Set(urls.map(\.lastPathComponent)) == ["pdf.md", "pdf 2.md"], "duplicate result names")
        require(urls.allSatisfy { (try? String(contentsOf: $0, encoding: .utf8)) == body }, "external file content")
        session.importSelectedResults()
        await waitForImports(session)
        let readmitted = session.selectedItems
        require(readmitted.count == 2 && readmitted.allSatisfy { $0.sourceChecksum == nil }, "result copies linked to discarded history")
        require(Set(readmitted.map(\.title)) == ["pdf.md", "pdf 2.md"], "reimport lost displayed names")
        session.selectResult(other.id)
        session.updateShelfQuery(other.title)
        require(session.visibleResults.map(\.id) == [other.id], "result filter fixture")
        session.deletionRequest = .result(other.id, other.title)
        session.deletionRequest = nil
        require(session.shelf.result(id: other.id) != nil, "cancel removed result")
        session.confirmDeletion(.result(other.id, other.title))
        session.removeSelected()
        require(readmitted.allSatisfy { session.shelf.item(id: $0.id) != nil }, "repeated Delete crossed into the material section")
        require(session.selectedResultID == nil && session.resultItemsForDelivery.isEmpty,
                "deleting the only match selected a hidden result")
        session.updateShelfQuery("")
        let a = session.shelf.addResult(ResultRecord(
            sourceItemIDs: [sample.id], recipe: "测试", title: "重试 A.md", kind: .markdown,
            jobDirectory: MolisDropPaths.jobs.appendingPathComponent(UUID().uuidString),
            status: .failed, failureReason: "上次处理已中断，请重新选择动作。"
        ))
        let b = session.shelf.addResult(ResultRecord(sourceItemIDs: [sample.id], recipe: "测试", title: "重试 B.md", kind: .markdown, status: .failed))
        session.refresh()
        session.selectResult(result.id)
        session.selectResult(a.id, extending: true)
        let dragSelection = PasteboardService.exportGroup(starting: result.takeawayItem(), selection: session.resultItemsForDelivery)
        require(session.selectedResults.count == 2 && PasteboardService.prepareDrag(dragSelection) == nil,
                "mixed failed and available results dragged only the available subset")
        let previousChange = session.clipboardBoard.changeCount
        session.copySelected()
        require(session.clipboardBoard.changeCount == previousChange && session.errorText != nil, "mixed results changed clipboard")
        session.errorText = nil
        session.selectResult(result.id)
        require(PasteboardService.prepareDrag(session.resultItemsForDelivery)?.urls == [output],
                "could not take the valid result separately")
        session.selectResult(a.id)
        await shot("04b-retry-no-file", host, out)
        verifyButton(host, "retry-result")
        verifyButton(host, "inspect-job")
        require(!contains(host, "import-result"), "failed result offered a missing file as material")
        session.selectResult(b.id, extending: true)
        session.updateShelfQuery("重试")
        require(session.selectedResults.count == 2, "multi-result filter fixture")
        session.removeSelected()
        require(session.selectedResultID == nil && session.results.map(\.id) == [result.id], "multi-delete selected a hidden result")
        session.updateShelfQuery("")
        require(!FileManager.default.fileExists(atPath: otherURL.path), "owned result not deleted")
        require(readmitted.allSatisfy { item in
            guard let url = item.parts.first?.url else { return false }
            return (try? String(contentsOf: url, encoding: .utf8)) == body
        }, "deleting a result broke imported material")
        let big = MolisDropPaths.root.appendingPathComponent("big #1.md")
        let largeText = Data(String(repeating: "a line · 示例\n", count: 120_000).utf8)
        try? largeText.write(to: big)
        session.admit(urls: [big])
        session.selectMaterial(sample.id)
        await waitForImports(session)
        require(session.selectedItems.first?.id == sample.id, "slow import stole focus")
        guard let bigRow = session.items.first(where: { $0.title == big.lastPathComponent }),
              let staged = bigRow.parts.first?.url, let preview = PreviewExcerpt.read(staged)
        else { fail("large file admission/preview") }
        require(preview.truncated && preview.text.utf8.count <= PreviewExcerpt.limit + 2, "unbounded preview")
        require((try? Data(contentsOf: staged)) == largeText, "bounded preview truncated the file")
        session.deleteItem(bigRow.id)
        let folder = MolisDropPaths.root.appendingPathComponent("项目资料", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let note = folder.appendingPathComponent("会议纪要.md")
        try? Data("# 工作台改版\n\n材料始终可见。指令固定在下方。\n\n- 选择文件即可预览\n- 结果按需对照原文\n- 剪贴板历史默认展开\n".utf8).write(to: note)
        session.admit(urls: [folder])
        await waitForImports(session)
        guard let folderItem = session.items.first(where: { $0.kind == .folder }), let folderRoot = folderItem.parts.first?.url else { fail("folder missing") }
        session.selectMaterial(folderItem.id)
        session.folderPreviewURL = FolderListing.firstFile(in: folderRoot, stayingInside: folderRoot)
        session.refreshPresence()
        await shot("07-folder", host, out)
        session.setAppearance(.dark)
        await shot("07-folder-dark", host, out)
        session.setAppearance(.light)
        session.selectMaterial(sample.id)
        try? session.shelf.patch(id: sample.id) { $0.status = .running; $0.event = "正在整理文字…" }
        session.refresh()
        require(session.stagedItem?.id == sample.id && !session.canRunSlot(.recipe(.pdfText)), "running state lost preview or accepted action")
        let currentEngine = session.agent.settings.tuiEngine
        let currentRoot = MolisDropPaths.jobs
        session.setWorkspaceFolder(.jobs, url: MolisDropPaths.root.appendingPathComponent("elsewhere"))
        session.setTUIPreference(currentEngine == .codex ? .codex : .codex)
        require(MolisDropPaths.jobs == currentRoot && session.agent.settings.tuiEngine == currentEngine, "switched workspace or runtime during active operation")
        session.dismissError()
        await shot("08-running", host, out)
        try? session.shelf.patch(id: sample.id) { $0.status = .failed; $0.failureReason = "处理被取消，可以重新运行。" }
        session.refresh()
        await shot("09-retry", host, out)
        session.presence = .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .tui)
        session.recipePresence = .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace)
        session.otherOpen = true
        session.aiTab = .tty
        session.tuiSessionDirectory = MolisDropPaths.tuiInbox
        session.selectResult(result.id)
        session.comparingResult = false
        await shot("10-chat", host, out)
        let terminal = findTerminal(host)
        session.otherOpen = false
        await settle(host)
        session.settingsOpen = true
        await settle(host)
        session.settingsOpen = false
        session.otherOpen = true
        await settle(host)
        require(terminal != nil && terminal === findTerminal(host), "terminal instance recreated")
        session.otherOpen = false
        session.setLanguage(.en)
        session.comparingResult = true
        window.setContentSize(NSSize(width: 800, height: session.panelHeight))
        host.frame.size = NSSize(width: 800, height: session.panelHeight)
        await shot("11-narrow-en", host, out)
        require(contains(host, "import-result") && contains(host, "compare-result") && !contains(host, "actions-overflow"),
                "comparison must show delivery controls instead of input recipes")
        session.selectMaterial(sample.id)
        await shot("11a-narrow-actions", host, out)
        require(contains(host, "actions-overflow"), "narrow toolbar has no menu for clipped actions")
        session.chooseRecipe(.summarize)
        require(session.canConfirmRun, "initial action disabled")
        guard let extra = session.items.first(where: { $0.kind == .clip || $0.kind == .markdown }) else { fail("second input") }
        let resultCount = session.results.count
        session.selectMaterial(extra.id, extending: true)
        require(session.selectedItems.count == 2 && !session.canConfirmRun && !session.showsRunConfirmation,
                "adding a material left just one file confirmed")
        await session.confirmRun()
        require(session.results.count == resultCount && session.selectedItems.allSatisfy { $0.status != .confirm },
                "ran on a subset without reconfirming")
        session.chooseRecipe(.brief)
        require(session.confirmedItems.count == 2 && session.canConfirmRun, "new combine confirmation missing")
        session.selectMaterial(sample.id)
        require(!session.showsRunConfirmation && !session.canConfirmRun && session.canRunSlot(.recipe(.pdfText)),
                "one input trapped in a two-input action")
        session.chooseRecipe(.summarize)
        session.setChoice("outline", for: .summarize)
        require(session.recipeNetworkFact == "Requested off" && session.recipeIsolationFact == "Workspace sandbox requested",
                "runtime request presented as enforced")
        await shot("11b-confirm-en", host, out)
        verifyButton(host, "confirm-run")
        verifyButton(host, "cancel-confirm")
        let minimum = NSSize(width: LivePanelChrome.panelMinWidth, height: LivePanelChrome.panelMinHeight)
        window.setContentSize(minimum)
        host.frame.size = minimum
        await shot("11c-minimum-en", host, out)
        verifyButton(host, "confirm-run")
        verifyButton(host, "cancel-confirm")
        require(session.canConfirmRun && session.recipeActorLine.contains("Codex"), "English confirmation lost its runtime")
        require(Copy.jobMessage("这份 PDF 有密码，抽不出文字").contains("password"), "stored failure did not follow language")
        session.cancelConfirm()
        session.openShortcutComposer()
        let initialShortcutCount = session.prefs.shortcuts.count
        session.saveShortcutDraft()
        await shot("11d-action-required", host, out)
        verifyButton(host, "shortcut-save")
        require(session.shortcutDraft?.missingField == "Enter an action name." &&
                session.shortcutDraft?.attemptedSave == true && session.prefs.shortcuts.count == initialShortcutCount,
                "empty custom action lost validation or was saved")
        session.shortcutDraft?.name = "  Plan  "
        require(session.shortcutDraft?.missingField == "Enter instructions for this action.", "stale validation")
        session.closeShortcutComposer()
        session.isCapturing = true
        await shot("11e-capture-en", host, out)
        session.isCapturing = false
        var denied = PageAdmitDecision.proceed
        denied.proceed = false
        denied.message = PageAdmitCopy.needAccessibility
        denied.offerPrivacySettings = true
        require(session.captureCopy(denied).contains("Accessibility"), "privacy recovery did not follow language")
        require(SettingsGuideCopy.accepts(pasteKey: "⌥8").contains("⌥8") &&
                SettingsGuideCopy.files(observing: false).contains("paused"), "stale settings guidance")
        window.setContentSize(size)
        host.frame.size = size
        session.setLanguage(.zh)
        session.selectResult(result.id)
        do { _ = try await session.job.start(itemIDs:[sample.id,folderItem.id],recipe:.brief) }
        catch { fail("two-input job failed: \(error)") }
        guard let combined = session.shelf.results().first(where: { $0.sourceItemIDs == [sample.id,folderItem.id] }) else {
            fail("no combined result")
        }
        session.refresh()
        session.selectResult(combined.id)
        session.comparisonSourceID = folderItem.id
        require(session.comparisonSource?.id == folderItem.id, "multiple source choice ignored")
        session.hideItem(sample.id)
        session.hideItem(folderItem.id)
        require(session.comparisonSources.map(\.id) == [sample.id,folderItem.id], "lost frozen comparisons")
        session.shelf.patchResult(id: combined.id) { $0.sourceItemIDs = [ItemID()] }
        session.refresh()
        require(session.comparisonSources.isEmpty, "mismatched snapshot must not expose other files")
        await shot("12-missing-source", host, out)
        session.hideResult(result.id)
        session.hideResult(combined.id)
        require(session.selectedResultID == nil && session.paneFocus == .input, "deleted result left dead selection")
        for item in session.items { session.hideItem(item.id) }
        let memo = MolisDropPaths.root.appendingPathComponent("周五工作备忘.md")
        try? Data("""
        # 周五工作备忘

        下周一把季度复盘发给团队。正文先讲清本季度完成的工作，再整理待决事项。

        ## 需要整理的材料

        把现有记录合成一页摘要，保留关键结论和下一步。截图里的信息另列，不直接混进正文。

        ## 交付要求

        请生成一份新的 Markdown 文件，方便继续编辑和分享。
        """.utf8).write(to: memo)
        session.admit(urls: [memo, folder])
        await waitForImports(session)
        guard let memoItem = session.items.first(where: { $0.title == memo.lastPathComponent }) else { fail("visual document not admitted") }
        session.selectMaterial(memoItem.id)
        session.refreshPresence()
        board.clearContents()
        board.setString("复盘里先写结论和下一步。\n\n下周一之前确认交付范围，再把访谈记录中的意见整理进正文。", forType: .string)
        session.notePasteboard(board, stageFiles: false)
        session.setAppearance(.dark)
        await shot("13-material-dark", host, out)
        session.setAppearance(.light)
        await shot("14-material-light", host, out)
        session.setAppearance(.dark)
        if let savedClip = session.clipRecords.first { session.selectClipboard(savedClip.id) }
        await shot("15-clipboard-dark", host, out)
        let previousClips = session.clipRecords.map(\.id)
        let complete = "  " + String(repeating: "中", count: 90_000) + " 尾部标记7319\n"
        board.clearContents()
        board.setString(complete, forType: .string)
        session.notePasteboard(board)
        require(session.oversizedClipboard && session.clipRecords.map(\.id) == previousClips,
                "partial oversized clip was archived")
        session.pasteFromClipboard(PasteboardClipboard(board))
        require(session.importsInProgress == 1, "large paste blocked the UI instead of loading in the background")
        await waitForImports(session)
        guard let pastedClip = session.selectedItems.first, pastedClip.kind == .clip,
              let url = pastedClip.parts.first?.url, (try? String(contentsOf: url, encoding: .utf8)) == complete else {
            fail("direct paste discarded part of an oversized note")
        }
        await verifyEditing(session, host: host, note: memoItem, original: memo,
                            next: pastedClip, expected: Data(complete.utf8))
        board.clearContents()
        board.setString("new", forType: .string)
        session.notePasteboard(board)
        require(!session.oversizedClipboard && session.clipRecords.first?.text == "new", "oversize hint was stale")
        await verifyWatch(session, material: memoItem)
        for dark in [false, true] {
            Palette.isDark = dark
            let wheel = EdgeDropView()
            wheel.apply(slices: WheelLayout.slices(hasAgent: true, hasRecipe: true), hot: 2)
            wheel.layoutSubtreeIfNeeded()
            save(wheel, out.appendingPathComponent(dark ? "wheel-dark.png" : "wheel-light.png"))
        }
        WheelE2E.run()
        fputs("e2e: workbench ok — PDF extraction/export, selection, clipboard admission/focus/missing, comparison, stable window, terminal identity, wheel regression\n", stdout)
        fputs("screenshots: \(out.path)\n", stdout)
    }

    private static func verifyEditing(_ session: AppSession, host: NSView, note: Item, original: URL,
                                      next: Item, expected: Data) async {
        func editor(_ view: NSView) -> StageTextView? {
            if let text = view as? StageTextView { return text }
            for child in view.subviews {
                if let text = editor(child) { return text }
            }
            return nil
        }
        guard let copy = note.parts.first?.url, let before = try? Data(contentsOf: original), copy != original,
              let nextURL = next.parts.first?.url else { fail("edit fixtures") }
        session.selectMaterial(note.id)
        await settle(host)
        session.beginStageEdit()
        for _ in 0..<20 where editor(host) == nil { await settle(host) }
        guard let control = editor(host), Data(control.string.utf8) == before else { fail("wrong text in copy editor") }
        let typed = String(repeating: "A full record 7319. A second line has the approved amount 4620.\n", count: 7_500) + "最后一行 7319"
        control.string = typed
        control.didChangeText()
        session.selectMaterial(next.id)
        await settle(host)
        require(!session.stageEditing && (try? Data(contentsOf: copy)) == Data(typed.utf8)
                && (try? Data(contentsOf: original)) == before && (try? Data(contentsOf: nextURL)) == expected,
                "switch during editing changed the original, dropped the draft or wrote into the next item")
        fputs("e2e: text editor saved the full draft on selection change, source and next copy unchanged\n", stdout)
    }

    private static func verifyWatch(_ session: AppSession, material: Item) async {
        let board = session.clipboardBoard
        guard board.name != .general else { fail("test requires a private clipboard") }
        let file = MolisDropPaths.root.appendingPathComponent("external notes 7319.txt")
        let original = Data("FINCH 7319".utf8)
        do { try original.write(to: file, options: .withoutOverwriting) } catch { fail("file for watch test") }
        board.clearContents()
        board.writeObjects([file as NSURL])
        let start = session.items.count
        session.prefs.observeClipboard = true
        session.prefs.stageCopiedFiles = true
        session.startClipWatch()
        defer { session.clipWatchTask?.cancel(); session.clipWatchTask = nil }
        try? await Task.sleep(for: .milliseconds(700))
        require(session.items.count == start && session.autoStaged == nil, "watch imported an old clipboard on launch")

        func copyText(_ text: String) {
            board.clearContents()
            board.setString(text, forType: .string)
            session.notePasteboard()
        }
        copyText("第一条 7319")
        guard let first = session.clipRecords.first else { fail("history not collected") }
        copyText("第二条 4620")
        guard let second = session.clipRecords.first else { fail("history not collected") }
        session.selectClipboard(first.id)
        session.selectClipboard(second.id, extending: true)
        session.copySelected()
        require(board.string(forType: .string) == "第二条 4620\n\n第一条 7319", "multi-copy did not use both clips in displayed order")
        let historyCount = session.clipRecords.count
        board.clearContents()
        board.setString("synthetic private text", forType: .string)
        board.setString("1", forType: .init("org.nspasteboard.ConcealedType"))
        session.notePasteboard()
        session.pasteFromClipboard()
        require(session.items.count == start && session.clipRecords.count == historyCount && session.errorText != nil,
                "private clip leaked into the history or shelf")
        session.errorText = nil
        board.clearContents()
        board.writeObjects([file as NSURL])
        for _ in 0..<100 where session.items.count == start { try? await Task.sleep(for: .milliseconds(50)) }
        require(session.items.count == start + 1 && session.paneFocus == .clipboard,
                "automatic import missing or took over an active clipboard preview")
        session.pasteFromClipboard()
        guard session.items.count == start + 1, let added = session.selectedItems.first,
              let staged = added.parts.first?.url, staged != file, (try? Data(contentsOf: staged)) == original,
              (try? Data(contentsOf: file)) == original else { fail("paste duplicated an automatic import or did not select its copy") }
        session.copyItem(added)
        session.notePasteboard()
        require(session.items.count == start + 1 && session.clipRecords.first?.kind == .files, "own copy was re-imported")
        guard let own = session.clipRecords.first else { fail("no copied file") }
        session.selectClipboard(own.id)
        session.selectClipboard(first.id, extending: true)
        session.copySelected()
        let files = ClipboardPayload.fileURLs(from: board)
        let bytes = files.compactMap { try? Data(contentsOf: $0) }
        require(files.count == 2 && bytes.contains(original) && bytes.contains(Data("第一条 7319".utf8)),
                "mixed clip selection did not produce two complete files")
        fputs("e2e: private watch, no stale import, sensitive type, multi-copy, automatic paste deduplication ok\n", stdout)
        if CommandLine.arguments.contains("--idle-sample") {
            await sampleWatch(session, material: material, board: board)
        }
    }

    private static func sampleWatch(_ session: AppSession, material: Item, board: NSPasteboard) async {
        for batch in 1...3 {
            for i in 1...40 {
                board.clearContents()
                board.setString("sample \(batch)/\(i) 7319", forType: .string)
                session.notePasteboard()
                guard let clip = session.clipRecords.first else { fail("watch lost text") }
                session.selectClipboard(clip.id)
                session.selectMaterial(material.id)
                if i % 4 == 0 { try? await Task.sleep(for: .milliseconds(50)) }
            }
            try? await Task.sleep(for: .seconds(1))
            require(session.clipRecords.count == ClipHistoryStore.limit &&
                    session.clipRecords.first?.text == "sample \(batch)/40 7319" &&
                    session.selectedItems.first?.id == material.id, "clipboard churn lost focus or exceeded the limit")
            fputs("sample: \(batch * 40) updates, \(session.clipRecords.count) clips\n", stdout)
            fflush(stdout)
        }
        session.copySelected()
        require(session.copiedID == material.id, "failed to copy the edited material")
        // Let an independent, non-activating AppKit receiver validate the real board.
        fputs("sample-board: \(board.name.rawValue)\n", stdout)
        fflush(stdout)
        let change = board.changeCount
        let start = ProcessInfo.processInfo.systemUptime
        let cpu = clock()
        try? await Task.sleep(for: .seconds(20))
        let seconds = Double(clock() - cpu) / Double(CLOCKS_PER_SEC)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        require(board.changeCount == change && session.clipWatchTask?.isCancelled == false, "watch stopped or modified clipboard")
        fputs("sample: idle \(elapsed) wall seconds, \(seconds) process CPU seconds\n", stdout)
        fflush(stdout)
    }

    private static func waitForImports(_ session: AppSession) async {
        for _ in 0..<250 {
            if session.importsInProgress == 0 { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        fail("background admission timed out")
    }

    private static func shot(_ name: String, _ host: NSView, _ out: URL) async {
        await settle(host)
        save(host, out.appendingPathComponent("\(name).png"))
    }
    private static func settle(_ host: NSView) async {
        host.layoutSubtreeIfNeeded()
        host.window?.displayIfNeeded()
        try? await Task.sleep(for: .milliseconds(250))
        host.layoutSubtreeIfNeeded()
        host.window?.displayIfNeeded()
    }
    private static func save(_ view: NSView, _ url: URL) {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fail("snapshot unavailable") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        do { try bitmap.representation(using: .png, properties: [:])?.write(to: url) }
        catch { fail("snapshot write: \(error)") }
    }
    /// cacheDisplay of an unordered window can omit PDFKit's tiled page layer.
    /// Verify the actual attached reader and keep a separate render of its page.
    private static func verifyPDF(_ host: NSView, sample: Item, pageImage: URL) async {
        func mountedReader(_ view: NSView) -> PDFView? {
            if let pdf = view as? PDFView { return pdf }
            for child in view.subviews {
                if let reader = mountedReader(child) { return reader }
            }
            return nil
        }
        for _ in 0..<160 {
            host.layoutSubtreeIfNeeded()
            if let reader = mountedReader(host), !reader.isHiddenOrHasHiddenAncestor,
               let document = reader.document, let page = document.page(at: 0),
               let file = document.documentURL, let staged = sample.parts.first?.url,
               file.resolvingSymlinksInPath() == staged.resolvingSymlinksInPath() {
                reader.layoutDocumentView()
                let area = reader.convert(page.bounds(for: reader.displayBox), from: page)
                    .intersection(reader.visibleRect).intersection(reader.bounds)
                if area.width >= 45 && area.height >= 45 && reader.visiblePages.contains(page) {
                    require(page.string?.contains("客户反馈") == true, "PDF reader lost sample content")
                    let thumb = page.thumbnail(of: NSSize(width: 650, height: 850), for: reader.displayBox)
                    guard let data = thumb.tiffRepresentation, let rep = NSBitmapImageRep(data: data),
                          let png = rep.representation(using: .png, properties: [:]) else { fail("cannot render mounted PDF") }
                    do { try png.write(to: pageImage) } catch { fail("cannot save the rendered PDF page") }
                    return
                }
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        fail("no visible page in the mounted PDF reader for \(pageImage.lastPathComponent)")
    }

    private static func verifyButton(_ host: NSView, _ id: String) {
        func marker(_ view: NSView) -> NSView? {
            if view.accessibilityIdentifier() == "visible-" + id { return view }
            for child in view.subviews {
                if let match = marker(child) { return match }
            }
            return nil
        }
        guard let target = marker(host), !target.isHiddenOrHasHiddenAncestor else { fail("missing control \(id)") }
        let frame = target.convert(target.bounds, to: host)
        let visible = target.visibleRect
        // Review actions replace the toolbar. Keep them entirely below the title bar and above the shadow.
        var pane = host.bounds.insetBy(dx: LivePanelChrome.dockShadowPad, dy: LivePanelChrome.dockShadowPad + 8)
        if host.isFlipped { pane.origin.y += 40 }
        pane.size.height -= 40
        require(frame.width >= 44 && frame.height >= 28 && visible.height >= frame.height - 1 && pane.contains(frame),
                "control \(id) clipped: \(frame), visible \(visible), pane \(pane)")
    }

    private static func findTerminal(_ view: NSView) -> LocalProcessTerminalView? {
        if let terminal = view as? LocalProcessTerminalView { return terminal }
        return view.subviews.lazy.compactMap { findTerminal($0) }.first
    }
    private static func verifyMenu(_ host: NSView, _ id: String, actions: [String]) -> NSMenu {
        func find(_ view: NSView) -> NSPopUpButton? {
            if let button = view as? NSPopUpButton, button.accessibilityIdentifier() == id { return button }
            return view.subviews.lazy.compactMap { find($0) }.first
        }
        guard let button = find(host), !button.isHiddenOrHasHiddenAncestor,
              button.visibleRect.width >= 18, let menu = button.menu else { fail("missing row menu \(id)") }
        let items = menu.items.dropFirst().filter { !$0.isSeparatorItem }
        let details = items.map { "\($0.identifier?.rawValue ?? "?") action=\($0.action != nil) target=\($0.target != nil) enabled=\($0.isEnabled)" }
        require(items.compactMap { $0.identifier?.rawValue } == actions &&
                items.allSatisfy { $0.action != nil && $0.target != nil && $0.isEnabled },
                "row menu \(id) expected \(actions), got \(details)")
        return menu
    }

    private static func contains(_ view: NSView, _ needle: String) -> Bool {
        if view.accessibilityIdentifier().contains(needle) { return true }
        if (view.accessibilityLabel() ?? "").contains(needle) { return true }
        return view.subviews.contains { contains($0, needle) }
    }
    private static func require(_ condition: Bool, _ message: String) { if !condition { fail(message) } }
    private static func fail(_ message: String) -> Never { fputs("e2e: fail \(message)\n", stderr); exit(1) }
}
