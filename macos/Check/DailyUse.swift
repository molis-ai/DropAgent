import AppKit
import MolisDropRuntime
import MolisDropIngest
import MolisDropJob
import MolisDropPasteboard
import MolisDropShelf
import MolisDropTUI
import Foundation
import os

func dailyUse() async throws {
    let root = try tempDir()
    let index = root.appendingPathComponent("shelf.json")
    let shelf = ShelfStore(fileURL: index)
    let inbox = root.appendingPathComponent("Inbox")
    let jobs = root.appendingPathComponent("Jobs")
    let ingest = IngestService(shelf: shelf, inboxRoot: inbox)
    let note = root.appendingPathComponent("same.md")
    try Data("quotation 730".utf8).write(to: note)
    let a = ingest.admit(urls: [note]).admitted[0]
    try Data("quotation 912".utf8).write(to: note)
    let b = ingest.admit(urls: [note]).admitted[0]
    try shelf.patch(id: a.id) { $0.status = .running; $0.recipe = "总结文件" }
    try shelf.patch(id: b.id) { $0.status = .confirm; $0.recipe = "翻译并保留格式" }
    let transitions = OSAllocatedUnfairLock(initialState: 0)
    shelf.onChange = { transitions.withLock { $0 += 1 } }
    shelf.updateConfirmations([a.id, b.id], recipe: "批量确认")
    expectEqual(shelf.item(id: a.id)?.status, .running, "changing a draft touched a running task")
    expectEqual(shelf.item(id: b.id)?.recipe, "批量确认")
    expectEqual(transitions.withLock { $0 }, 1)
    shelf.onChange = nil
    let restarted = ShelfStore(fileURL: index)
    restarted.load()
    expect(!restarted.items().contains { $0.status == .running || $0.status == .confirm }, "restart releases stale jobs and drafts")
    expect(restarted.item(id: a.id)?.failureReason != nil, "interrupted material explains recovery")
    try shelf.patch(id: a.id) { $0.status = .idle }
    try shelf.patch(id: b.id) { $0.status = .idle }

    transitions.withLock { $0 = 0 }
    shelf.onChange = { transitions.withLock { $0 += 1 } }
    shelf.updateConfirmations([a.id, b.id], recipe: "first")
    expectEqual(shelf.items().filter { $0.recipe == "first" && $0.status == .confirm }.count, 2)
    shelf.updateConfirmations([a.id], recipe: "second")
    expectEqual(shelf.item(id: a.id)?.recipe, "second")
    expectEqual(shelf.item(id: b.id)?.status, .idle)
    shelf.updateConfirmations([a.id])
    shelf.updateConfirmations([])
    expect(shelf.items().allSatisfy { $0.status == .idle && $0.recipe == nil }, "stale confirmation")
    expectEqual(transitions.withLock { $0 }, 3, "one change per draft transition")
    shelf.onChange = nil
    let agent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    let job = JobService(shelf: shelf, agent: agent, jobsRoot: jobs)
    for option in ["points", "todos", "quotes", "json"] {
        let prompt = RecipeCatalog.prompt(for: .extract, choiceID: option)
        expect(prompt.contains("JSON") && !prompt.contains("写成 Markdown"), "extract \(option) must request JSON")
    }
    agent.outputText = #"{"ok":true}"#
    do {
        _ = try await job.start(itemIDs: [b.id], recipe: .extract)
        fail("a CLI acknowledgement was accepted as a data record")
    } catch JobError.missingOutput {
        expect(shelf.results().first?.status == .failed && shelf.results().first?.output == nil,
               "acknowledgement exposed as a file")
    }
    agent.outputText = "incomplete data {"
    do {
        _ = try await job.start(itemIDs: [b.id], recipe: .extract)
        fail("malformed JSON returned success")
    } catch {
        expect(shelf.results().first?.status == .failed && shelf.results().first?.output == nil, "no bogus JSON offered")
    }
    agent.outputText = #"{"todos":[{"task":"提交"}]}"#
    do {
        _ = try await job.start(itemIDs: [b.id], recipe: .extract, optionID: "todos")
        fail("accepted incomplete task extraction")
    } catch JobError.invalidJSON {
        expect(shelf.results().first?.status == .failed && shelf.results().first?.output == nil, "wrong schema offered as a recovered file")
    }
    agent.outputText = #"{"todos":[{"task":"提交","owner":null,"due":"周四"}]}"#
    _ = try await job.start(itemIDs: [b.id], recipe: .extract, optionID: "todos")
    let tasks = try shelf.results().first?.output.map { try String(contentsOf: $0, encoding: .utf8) }
    expectEqual(tasks, agent.outputText, "valid todos lost in delivery")
    agent.skipOutputFile = true
    agent.extraWorkFileName = "debug.log"
    agent.extraWorkBody = "diagnostic 671"
    do {
        _ = try await job.start(itemIDs: [b.id], recipe: .summarize)
        fail("harvested unrelated diagnostic")
    } catch JobError.missingOutput {
        expectEqual(shelf.results().first?.output, nil)
    }
    let repeated = root.appendingPathComponent("summary.md")
    let initial = "Original 7319"
    try initial.write(to: repeated, atomically: true, encoding: .utf8)
    let earlier = ingest.admit(urls: [repeated]).admitted[0]
    let failing = FakeAgent(presence: agent.presence)
    failing.failCode = 7
    failing.extraWorkFileName = "summary.md"
    failing.extraWorkBody = "Second version 4620"
    do {
        _ = try await JobService(shelf: shelf, agent: failing, jobsRoot: jobs)
            .start(itemIDs: [earlier.id], recipe: .summarize)
        fail("a recovered file must not make a failed run successful")
    } catch AgentError.failed(7) {}
    let recovered = shelf.results().first
    expect(recovered?.status == .failed && recovered?.sourceItemIDs == [earlier.id], "missing failed run")
    let recoveredText = try recovered?.output.map { try String(contentsOf: $0, encoding: .utf8) }
    expectEqual(recoveredText, failing.extraWorkBody, "lost the recovered output with the same name as an earlier input")
    expectEqual(try String(contentsOf: repeated, encoding: .utf8), initial, "changed the original")
    expectEqual(try String(contentsOf: earlier.parts[0].url, encoding: .utf8), initial, "changed the earlier copy")
    let stub = ingest.admit(urls: [URL(string: "https://example.invalid/pending")!]).admitted[0]
    agent.skipOutputFile = false
    do {
        _ = try await job.start(itemIDs: [stub.id], recipe: .summarize)
        fail("processed an unfinished WEB stub")
    } catch {
        expectEqual(shelf.item(id: stub.id)?.event, IngestService.pageCapturePendingEvent)
    }

    let tui = TUIService(shelf: shelf, agent: agent, inboxRoot: root.appendingPathComponent("TUI"))
    let noParts = try ingest.admitPlainText("damaged record")
    try shelf.patch(id: noParts.id) { $0.parts = [] }
    let previousResults = shelf.results()
    do {
        _ = try await job.start(itemIDs: [noParts.id], recipe: .summarize)
        fail("attempted a job without input copies")
    } catch JobError.missingItem {}
    expect(shelf.results() == previousResults, "empty material must not generate a job record")
    do {
        _ = try tui.send(itemIDs: [noParts.id], text: "should not send")
        fail("empty material marked as sent")
    } catch TUIError.missingItem {}
    expectEqual(shelf.item(id: noParts.id)?.status, .idle)
    shelf.updateConfirmations([a.id], recipe: "pending")
    do {
        _ = try tui.send(itemIDs: [a.id], text: "should not replace a pending action")
        fail("terminal replaced pending action")
    } catch TUIError.missingItem {}
    expectEqual(shelf.item(id: a.id)?.status, .confirm)
    shelf.updateConfirmations([])
    let first = try tui.send(itemIDs: [a.id], text: "first")
    let second = try tui.send(itemIDs: [b.id], text: "second", sessionDirectory: first.cwd)
    let files = try FileManager.default.contentsOfDirectory(at: second.cwd, includingPropertiesForKeys: nil)
    let latest = files.first { (try? Data(contentsOf: $0)) == Data("quotation 912".utf8) }
    expect(latest.map { second.injection.contains($0.lastPathComponent) } == true, "second turn references the latest same-name file")
    expectEqual(try Data(contentsOf: first.cwd.appendingPathComponent("same.md")), Data("quotation 730".utf8))
    let next = try ingest.admitPlainText("Batch without a missing part")
    try FileManager.default.removeItem(at: b.parts[0].url)
    do {
        _ = try tui.send(itemIDs: [next.id, b.id], text: "read both", sessionDirectory: second.cwd)
        fail("silently skipped missing terminal input")
    } catch {
        expectEqual(shelf.item(id: next.id)?.status, .idle, "no partial sent state")
    }
    expectEqual(try Data(contentsOf: note), Data("quotation 912".utf8))
    do {
        _ = try tui.send(itemIDs: [a.id], text: "not a session", sessionDirectory: root)
        fail("accepted a terminal directory outside the inbox")
    } catch TUIError.launchFailed {}
    expect(!RecipeOutput.looksLikeDeliverable("[summary.md](./summary.md)"), "a delivery link alone is not a document")
    for message in [#"{"status":"completed"}"#, #"{"success":true,"message":"Done."}"#,
                    #"{"status":"running","progress":80}"#, #"{"message":"正在处理…"}"#, "Processing…", "Analyzing files...", "Waiting for approval", "Task completed successfully.",
                    "已完成，结果已保存到 `summary.md`。", "Task completed. Saved the summary to summary.md.",
                    "✅ Done — [summary.md](./summary.md)", "处理完成，已生成文件。",
                    "已把三份材料整合完成。", "已将两份资料整合为一份文稿。",
                    "I've combined the three documents.", "The summary has been saved.",
                    "已写入文件。", "完成，文件已保存。", "已生成摘要。", "正在处理…\n已完成", "✅ 已完成", "summary.md", "```\n```",
                    #"{"type":"turn.completed","usage":{}}"#, #"{"is_error":true,"result":"login required"}"#] {
        expect(!RecipeOutput.looksLikeDeliverable(message), "accepted CLI status as document: \(message)")
    }
    for message in ["已将评审整合到周四议程。", "The summary has been saved with the updated budget of 4620.",
                    "Casey created the file on Thursday.", "已完成文件上传", "文件已于周四归档",
                    "# 项目总结\n已完成文件上传，仍需确认 7319。", "已完成评审，周四确认预算 4620 元。",
                    "Task completed successfully. Casey reviews the file on Thursday.", "识别 7319 对应的设备型号。"] {
        expect(RecipeOutput.looksLikeDeliverable(message), "discarded a real summary: \(message)")
    }
    let checkedJSON = root.appendingPathComponent("extracted.json")
    for raw in [#"{"ok":true}"#, #"{"status":"completed"}"#, #"{"message":"done"}"#,
                #"{"points":["Task completed.","Processing…"]}"#, #"{"points":[null," ",{}]}"#] {
        try Data(raw.utf8).write(to: checkedJSON)
        expect(!RecipeOutput.hasDeliverable(checkedJSON, extraction: raw.contains("points") ? "points" : "json"),
               "empty JSON acknowledgement accepted: \(raw)")
    }
    for raw in [#"{"status":"completed","owner":"Lina","date":"Thursday"}"#,
                #"{"points":["Confirm 7319 on Thursday"]}"#, #"{"message":"评审已完成，预算是 4620 元。"}"#] {
        try Data(raw.utf8).write(to: checkedJSON)
        expect(RecipeOutput.hasDeliverable(checkedJSON, extraction: raw.contains("points") ? "points" : "json"),
               "useful structured data rejected: \(raw)")
    }
    for (raw, valid) in [
        (#"{"quotes":[],"data":[]}"#, true),
        (#"{"quotes":["明天提交"],"data":[{"value":7319,"source":"page 3"}]}"#, true),
        (#"{"quotes":[null],"data":[""]}"#, false),
        (#"{"quotes":["合计"],"data":[{}]}"#, false)
    ] {
        try Data(raw.utf8).write(to: checkedJSON)
        expectEqual(RecipeOutput.hasDeliverable(checkedJSON, extraction: "quotes"), valid)
    }
    try await agentMaterialCopies(in: root)
    try fileDelivery(root: root, missing: b)
    try saveRecovery(in: root, inbox: inbox, jobs: jobs, item: a)
}

private func agentMaterialCopies(in root: URL) async throws {
    let fm = FileManager.default
    let samples = root.appendingPathComponent("names")
    let folder = samples.appendingPathComponent("project")
    let a = samples.appendingPathComponent("A")
    let b = samples.appendingPathComponent("B")
    for dir in [a, b, folder] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    let longName = String(repeating: "a", count: 252) + ".md"
    let files = [
        (samples.appendingPathComponent("AGENTS.md"), "policy as data"),
        (samples.appendingPathComponent("note\nsecond line \"quoted\".md"), "one line item"),
        (a.appendingPathComponent(longName), "one"),
        (b.appendingPathComponent(longName), "two"),
        (folder.appendingPathComponent("CLAUDE.md"), "nested file"),
        (folder.appendingPathComponent("material-CLAUDE.md"), "existing alias"),
        (folder.appendingPathComponent(".mcp.json"), "{}")
    ]
    for (file, body) in files { try Data(body.utf8).write(to: file) }
    let shelf = ShelfStore(fileURL: samples.appendingPathComponent("shelf.json"))
    let service = IngestService(shelf: shelf, inboxRoot: samples.appendingPathComponent("inbox"))
    let admitted = service.admit(urls: files.prefix(4).map { $0.0 } + [folder])
    guard admitted.admitted.count == 5, admitted.failures.isEmpty else { fail("special filename admission"); return }
    let ids = admitted.admitted.map(\.id)
    let agent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    let jobs = JobService(shelf: shelf, agent: agent, jobsRoot: samples.appendingPathComponent("jobs"))
    _ = try await jobs.start(itemIDs: ids, recipe: .summarize)
    guard let work = agent.lastRequest?.workdir else { fail("no agent work directory"); return }
    let terminal = try TUIService(shelf: shelf, agent: agent, inboxRoot: samples.appendingPathComponent("terminal"))
        .send(itemIDs: ids, text: "read the materials")
    for (dir, prompt) in [(work, agent.lastPrompt), (terminal.cwd, terminal.injection)] {
        let inputs = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        expectEqual(inputs.count, 5, "colliding names disappeared")
        expect(!fm.fileExists(atPath: dir.appendingPathComponent("AGENTS.md").path), "active agent rules loaded")
        let children = try fm.contentsOfDirectory(at: dir.appendingPathComponent("project"), includingPropertiesForKeys: nil)
        expect(children.allSatisfy { !["CLAUDE.md", ".mcp.json"].contains($0.lastPathComponent) }, "active nested configuration")
        expectEqual(Set(try children.map { try String(contentsOf: $0, encoding: .utf8) }), ["existing alias", "nested file", "{}"])
        let regular = inputs.filter { $0.lastPathComponent != "project" }
        expectEqual(Set(try regular.map { try String(contentsOf: $0, encoding: .utf8) }), ["one", "two", "one line item", "policy as data"])
        expect(!prompt.contains(samples.path) && !prompt.contains("\nsecond line") && prompt.contains("\\\"quoted\\\""),
               "path or unescaped name in prompt")
    }
    for (file, body) in files { expectEqual(try String(contentsOf: file, encoding: .utf8), body) }
    let title = JobOutputName.markdown(originalTitle: String(repeating: "验", count: 64) + ".txt",
                                       action: String(repeating: "稿", count: 64))
    expect(title.utf8.count <= 255 && title.hasSuffix(".md"), "custom action filename exceeded filesystem limits")
}

private func fileDelivery(root: URL, missing: Item) throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.setString("existing clipboard", forType: .string)
    let change = board.changeCount
    expect(!PasteboardService.copy(missing, to: board), "missing file announced as copied")
    expectEqual(board.changeCount, change, "missing file cleared clipboard")
    let fm = FileManager.default
    let destination = root.appendingPathComponent("receiver")
    try fm.createDirectory(at: destination, withIntermediateDirectories: true)
    let title = "中文 #1.md"
    let original = destination.appendingPathComponent(title)
    try Data("untouched".utf8).write(to: original)
    let records = try ["North 640", "South 7319"].enumerated().map { index, text -> ResultRecord in
        let folder = root.appendingPathComponent("output-\(index)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("summary.md")
        try Data(text.utf8).write(to: file)
        return ResultRecord(sourceItemIDs: [], recipe: "summarize", title: title, kind: .markdown, output: file)
    }
    let rows = records.map { $0.takeawayItem() }
    let scratch = try PasteboardService.temporaryFolder()
    let pool = scratch.deletingLastPathComponent()
    expectEqual(pool.deletingLastPathComponent().resolvingSymlinksInPath().path,
                root.deletingLastPathComponent().resolvingSymlinksInPath().path,
                "transfer cache leaked outside the test workspace")
    let beforeFailure = try Set(fm.contentsOfDirectory(atPath: pool.path))
    expect(!PasteboardService.copy([rows[0], missing], to: board), "partial file selection changed clipboard")
    expectEqual(board.string(forType: .string), "existing clipboard")
    expectEqual(try Set(fm.contentsOfDirectory(atPath: pool.path)), beforeFailure, "partial selection left a transfer")
    let drag = PasteboardService.prepareDrag(rows)
    expectEqual(drag?.urls.map(\.lastPathComponent), [title, "中文 #1 2.md"])
    expectEqual(try drag?.urls.map { try String(contentsOf: $0, encoding: .utf8) }, ["North 640", "South 7319"])
    let files = try PasteboardService.saveResults(records, to: destination)
    expectEqual(files.map(\.lastPathComponent), ["中文 #1 2.md", "中文 #1 3.md"])
    expectEqual(try files.map { try String(contentsOf: $0, encoding: .utf8) }, ["North 640", "South 7319"])
    expectEqual(try String(contentsOf: original, encoding: .utf8), "untouched")
    let page = root.appendingPathComponent("page.md")
    try Data("first version".utf8).write(to: page)
    let web = Item(kind: .web, title: "网页", sourceURL: URL(string: "https://example.invalid/")!,
                   parts: [ItemPart(name: "page.md", url: page)])
    var damaged = web
    damaged.parts += web.parts
    let previous = try Set(fm.contentsOfDirectory(atPath: pool.path))
    expect(PasteboardService.fileURLs(for: [rows[0], damaged]).isEmpty, "broken web bundle delivered a partial selection")
    expectEqual(try Set(fm.contentsOfDirectory(atPath: pool.path)), previous, "failed packing left temporary files")
    let first = PasteboardService.fileURLs(for: [web])
    try Data("second version".utf8).write(to: page)
    let second = PasteboardService.fileURLs(for: [web])
    guard let one = first.first, let two = second.first else { fail("web drag missing"); return }
    expectEqual(try fm.contentsOfDirectory(atPath: one.path), ["page.md"], "unrelated siblings escaped with page")
    expectEqual(try String(contentsOf: one.appendingPathComponent("page.md"), encoding: .utf8), "first version")
    expectEqual(try String(contentsOf: two.appendingPathComponent("page.md"), encoding: .utf8), "second version")
}

private func saveRecovery(in root: URL, inbox: URL, jobs: URL, item: Item) throws {
    let blocker = root.appendingPathComponent("temporarily-not-a-folder")
    try Data("untouched".utf8).write(to: blocker)
    let file = blocker.appendingPathComponent("shelf.json")
    let store = ShelfStore(fileURL: file)
    try store.add(item)
    expect(store.hasUnsavedChanges, "shelf reports a failed write")
    let directory = blocker.appendingPathComponent("Clipboard")
    let clips = ClipHistoryStore(directory: directory)
    let png = Data([137, 80, 78, 71])
    let draft = ClipDraft(kind: .image, title: "lost and found", imagePNG: png)!
    let image = clips.record(draft)
    expect(clips.hasUnsavedChanges, "image write error is visible")
    expectEqual(clips.imageData(for: image.id), png, "failed image is still available")
    expectEqual(try Data(contentsOf: blocker), Data("untouched".utf8))
    try FileManager.default.removeItem(at: blocker)
    store.retrySave()
    let restored = ShelfStore(fileURL: file)
    restored.load()
    expectEqual(restored.items(), [item])
    clips.retrySave()
    let reloaded = ClipHistoryStore(directory: directory)
    expectEqual(reloaded.imageData(for: image.id), png, "retry restored image")
    if let blob = reloaded.imageURL(for: image.id) { try FileManager.default.removeItem(at: blob) }
    reloaded.record(draft)
    expectEqual(reloaded.imageData(for: image.id), png, "duplicate repairs a missing image")
    expect(!ClipDraft.isHTTPURL("https://example.com notes"), "url with notes is ordinary text")
    expectEqual(ClipDraft(kind: .text, title: "indent", text: "  code\n")?.text, "  code\n")
    let url = item.parts[0].url
    let second = inbox.appendingPathComponent("editing")
    try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
    let other = second.appendingPathComponent("other.md")
    try Data("old".utf8).write(to: other)
    let moved = url.appendingPathExtension("saved")
    try FileManager.default.moveItem(at: url, to: moved)
    StageEdit.schedule("first draft", to: url, inboxRoot: inbox, jobsRoot: jobs)
    StageEdit.schedule("second draft", to: other, inboxRoot: inbox, jobsRoot: jobs)
    expect(!StageEdit.flush(), "a missing file must not be silently recreated")
    expectEqual(StageEdit.read(url), "first draft", "failed draft remains available")
    expectEqual(try String(contentsOf: other, encoding: .utf8), "second draft")
    try FileManager.default.moveItem(at: moved, to: url)
    expect(StageEdit.flush(), "retry saved draft")
    expectEqual(try String(contentsOf: url, encoding: .utf8), "first draft")
    try FileManager.default.moveItem(at: url, to: moved)
    StageEdit.schedule("rescued edits", to: url, inboxRoot: inbox, jobsRoot: jobs)
    expect(!StageEdit.flush(), "draft should still be unsaved")
    do {
        _ = try StageEdit.rescueDrafts(in: moved)
        fail("file used as rescue folder")
    } catch {}
    try Data("replacement".utf8).write(to: url)
    expect(!StageEdit.flush(), "unrelated replacement was overwritten")
    expectEqual(try String(contentsOf: url, encoding: .utf8), "replacement")
    try FileManager.default.removeItem(at: url)
    expectEqual(StageEdit.read(url), "rescued edits", "failed rescue dropped the only draft")
    guard let folder = try StageEdit.rescueDrafts(in: root),
          let rescue = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first
    else { fail("rescue missing"); return }
    expectEqual(try String(contentsOf: rescue, encoding: .utf8), "rescued edits")
    expect(StageEdit.flush() && !FileManager.default.fileExists(atPath: url.path), "recovery recreated a missing file")
    expectEqual(try String(contentsOf: moved, encoding: .utf8), "first draft")
    try FileManager.default.moveItem(at: moved, to: url)
}
