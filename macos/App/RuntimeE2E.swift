import AppKit
import MolisDropRuntime
import MolisDropJob
import MolisDropIngest
import MolisDropPasteboard
import MolisDropShelf

/// Only invoked with --e2e --live-runtime <engine>. No stub or fallback.
/// The real CLI may use its existing sign-in. Inputs here are entirely synthetic.
@MainActor
enum RuntimeE2E {
    static func pngWithText(_ text: String) -> Data {
        let image = NSImage(size: NSSize(width: 920, height: 240), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            let drawn = NSAttributedString(
                string: text,
                attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 42, weight: .bold),
                    .foregroundColor: NSColor.black,
                ]
            )
            let size = drawn.size()
            drawn.draw(at: NSPoint(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2))
            return true
        }
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:])
        else {
            fail("text png")
        }
        return png
    }

    private static func option(_ flag: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    private static func log(_ line: String) {
        fputs("runtime: \(line)\n", stdout)
        fflush(stdout)
    }

    private static var activeSession: AppSession?
    private static var diagnosticEngine: AgentEngine?

    private static func finish() {
        activeSession?.resetTUISession()
        activeSession = nil
        if let engine = diagnosticEngine {
            let home = MolisDropPaths.tuiInbox.appendingPathComponent(engine.rawValue + "-home")
            try? FileManager.default.removeItem(at: home)
            diagnosticEngine = nil
        }
    }

    private static func fail(_ reason: String) -> Never {
        finish()
        fputs("runtime: FAIL \(reason)\n", stderr)
        exit(1)
    }

    static func run(_ session: AppSession) async {
        guard session.jobRunner == nil,
              let name = option("--live-runtime"), let engine = AgentEngine(rawValue: name),
              let choice = TUIEnginePreference(rawValue: name) else { fail("Specify a preset runtime") }
        session.setLanguage(.zh)
        session.setTUIPreference(choice)
        // exit(1) bypasses defers, so failures call the same cleanup explicitly.
        activeSession = session
        diagnosticEngine = engine
        defer { finish() }
        log("installed \(session.installedEngines.compactMap(\.engine?.rawValue).joined(separator: ", "))")
        guard session.presence.engine == engine else { fail("Missing \(name)") }
        log("\(name) headless=\(session.hasRecipe) isolation=\(session.recipePresence.isolation)")
        let cases = (option("--actions") ?? "summarize").split(separator: ",").map(String.init)
        do {
            let dir = MolisDropPaths.root.appendingPathComponent("fixtures", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let primary = dir.appendingPathComponent("山雀 计划 #1.md")
            let second = dir.appendingPathComponent("评审结论.txt")
            let a = Data("# 山雀项目\n唯一验收编号为 7319。周四前完成原型评审，林夏负责复验。测试邮箱 bird@example.invalid。\n".utf8)
            let b = Data("山雀评审通过。试运行预算 4620 元，下周一由夏然同步交付进度。".utf8)
            try a.write(to: primary)
            try b.write(to: second)
            let input = session.ingest.admit(urls: [primary, second])
            session.follow(input)
            guard input.admitted.count == 2 else { fail("admission") }
            let first = input.admitted[0], other = input.admitted[1]
            var failed: [String] = []
            for key in cases {
                if key == "probe" { continue }
                if ["pdf", "ocr", "clipboard"].contains(key) {
                    try await workflow(key, session: session, in: dir)
                    continue
                }
                if key == "web" {
                    try await web(session, in: dir)
                    continue
                }
                if key == "terminal" {
                    guard !MolisDropPaths.offscreen else { fail("Use a foreground session for the terminal UI") }
                    await terminal(session, first, other)
                    continue
                }
                let extraction = ["points", "todos", "quotes"].contains(key) ? key : nil
                guard let recipe = RecipeID(rawValue: extraction == nil ? key : "extract"), session.hasRecipe
                else { fail("Unavailable action \(key)") }
                session.selectMaterial(first.id)
                if recipe == .brief { session.selectMaterial(other.id, extending: true) }
                let originalResults = Set(session.results.map(\.id))
                if recipe == .shortcut {
                    session.openShortcutComposer()
                    session.shortcutDraft?.name = "行动清单"
                    session.shortcutDraft?.prompt = "输出 Markdown 核对表，每项使用 - [ ]。保留验收编号和负责人。"
                    session.saveShortcutDraft()
                    guard let action = session.prefs.shortcuts.first else { fail("shortcut") }
                    session.chooseShortcut(id: action.id)
                } else {
                    if recipe == .translate { session.setChoice("en", for: recipe) }
                    if recipe == .extract { session.setChoice(extraction ?? "json", for: recipe) }
                    session.chooseRecipe(recipe)
                }
                guard session.canConfirmRun else { fail("disabled \(key)") }
                log("\(key) started")
                await session.confirmRun()
                guard let record = session.results.first, !originalResults.contains(record.id),
                      record.status == .done, let target = record.output,
                      let text = try? String(contentsOf: target, encoding: .utf8), !text.isEmpty else {
                    log("\(key) failed to deliver. \(session.results.first?.failureReason ?? session.errorText ?? "No result")")
                    failed.append(key)
                    continue
                }
                let passed: Bool
                switch recipe {
                case .extract:
                    let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
                    switch extraction {
                    case "points":
                        let body = (object?["points"] as? [String])?.joined() ?? ""
                        passed = body.contains("7319") && body.contains("周四") && body.contains("评审")
                    case "todos":
                        let tasks = (object?["todos"] as? [[String: Any]]) ?? []
                        passed = tasks.contains { ($0["task"] as? String)?.contains("评审") == true &&
                            ($0["due"] as? String)?.contains("周四") == true } &&
                            tasks.contains { ($0["owner"] as? String)?.contains("林夏") == true }
                    case "quotes":
                        let values = object?["data"] as? [Any] ?? []
                        passed = object?["quotes"] is [Any] && String(describing: values).contains("7319")
                    default:
                        passed = object != nil && text.contains("7319") && text.contains("林夏")
                    }
                case .brief: passed = text.contains("7319") && (text.contains("4620") || text.contains("4,620"))
                case .translate: passed = text.localizedCaseInsensitiveContains("Thursday") && text.contains("7319")
                case .redact: passed = !text.contains("bird@example.invalid") && !text.contains("林夏") &&
                    text.contains("[REDACTED]") && text.contains("评审")
                case .shortcut: passed = text.contains("[ ]") && text.contains("7319")
                default: passed = text.contains("7319") && text.contains("山雀")
                }
                log("\(key) \(passed ? "ok" : "check content") \(record.title) \(text.utf8.count) bytes")
                if !passed { failed.append(key) }
                guard try Data(contentsOf: primary) == a, try Data(contentsOf: second) == b else { fail("original modified") }
            }
            if !failed.isEmpty { fail("unverified actions \(failed.joined(separator: ", "))") }
            log("ok \(name) \(cases.joined(separator: ", "))")
        } catch { fail("fixture or file access failed") }
    }

    private static func workflow(_ key: String, session: AppSession, in dir: URL) async throws {
        guard session.hasRecipe else { fail("Missing \(key) executor") }
        log("\(key) workflow started")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let source: URL
        let expected: [String]
        if key == "clipboard" {
            let text = "山雀评审需要在周四完成。唯一验收编号为 7319。"
            board.setString(text, forType: .string)
            session.notePasteboard(board, stageFiles: false)
            guard let clip = session.clipRecords.first(where: { $0.text == text }) else { fail("no clip") }
            session.selectClipboard(clip.id)
            session.admitSelectedClips()
            guard let copy = session.selectedItems.first?.parts.first?.url else { fail("clip admission") }
            source = copy
            expected = ["7319"]
        } else {
            source = dir.appendingPathComponent(key == "pdf" ? "周五备忘录.pdf" : "Finch #1.png")
            if key == "pdf" {
                try OnboardingSample.write(to: source)
                expected = ["报告", "截图"]
            } else {
                try pngWithText("FINCH 7319 THURSDAY").write(to: source)
                expected = ["7319", "4620"]
            }
            let result = session.ingest.admit(urls: [source])
            session.follow(result)
            guard result.admitted.count == 1 else { fail("\(key) admission") }
        }
        let original = try Data(contentsOf: source)
        guard let input = session.selectedItems.first, let copy = input.parts.first?.url,
              try Data(contentsOf: copy) == original else { fail("wrong material") }
        if key == "ocr" {
            session.chooseRecipe(.imageText)
            await session.confirmRun()
            guard let result = session.selectedResult, result.status == .done, let file = result.output,
                  let text = try? String(contentsOf: file, encoding: .utf8), text.contains("7319") else { fail("Vision output") }
            session.beginStageEdit()
            guard session.stageEditing else { fail("cannot edit OCR result") }
            StageEdit.schedule(text + "\n试运行预算是 4620 元，保留编号。\n", to: file,
                               inboxRoot: MolisDropPaths.inbox, jobsRoot: MolisDropPaths.jobs)
            session.importSelectedResults()
            guard session.selectedItems.first?.id != input.id,
                  let next = session.selectedItems.first?.parts.first?.url,
                  next != file, try String(contentsOf: next, encoding: .utf8).contains("4620")
            else { fail("OCR edits not saved before admission") }
        }
        let current = session.selectedItems.first?.id
        let prior = Set(session.results.map(\.id))
        session.chooseRecipe(.summarize)
        guard session.canConfirmRun else { fail("\(key) confirmation") }
        await session.confirmRun()
        guard let result = session.selectedResult, !prior.contains(result.id), result.status == .done,
              let output = result.output, let body = try? String(contentsOf: output, encoding: .utf8),
              expected.allSatisfy({ body.replacingOccurrences(of: ",", with: "").contains($0) }) else {
            fail("\(key) output missing facts. \(session.selectedResult?.failureReason ?? session.errorText ?? "")")
        }
        session.toggleComparison()
        guard session.comparisonSource?.id == current else { fail("comparison pointed at a different input") }
        session.toggleComparison()
        session.copyItem(result.takeawayItem(), to: board)
        guard board.string(forType: .string) == body else { fail("\(key) copied text does not match output") }
        let folder = dir.appendingPathComponent("received-\(key)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let landed = try PasteboardService.saveResults([result], to: folder)
        guard let url = landed.first, try String(contentsOf: url, encoding: .utf8) == body,
              try Data(contentsOf: source) == original, try Data(contentsOf: copy) == original
        else { fail("\(key) delivery or original changed") }
        log("\(key) verified original, copy, output, comparison and delivery")
    }

    private static func web(_ session: AppSession, in dir: URL) async throws {
        guard let value = ProcessInfo.processInfo.environment["MOLIS_DROP_TEST_PAGE"],
              let url = URL(string: value), url.scheme == "http", url.host == "127.0.0.1",
              url.path == "/article", url.user == nil, url.password == nil, url.query == nil,
              session.hasRecipe else { fail("Use the local test article and a working runtime") }
        let before = session.results.count
        let login = url.deletingLastPathComponent().appendingPathComponent("login")
        let partial = session.ingest.admit(urls: [login])
        session.follow(partial)
        guard let restricted = partial.admitted.first else { fail("login page intake") }
        await session.startWheelRecipe(ids: [restricted.id], recipe: .summarize)
        guard session.results.count == before, !session.jobInFlight,
              let incomplete = session.shelf.item(id: restricted.id), !incomplete.isAwaitingPage,
              incomplete.parts.contains(where: { $0.name == "url.txt" }),
              !incomplete.parts.contains(where: { $0.name == "page.md" }), session.errorText != nil else {
            fail("automatic action ran without an article")
        }
        let admitted = session.ingest.admit(urls: [url])
        session.follow(admitted)
        guard let page = admitted.admitted.first, page.isAwaitingPage else { fail("no pending article") }
        let first = Task { await session.startWheelRecipe(ids: [page.id], recipe: .toMarkdown) }
        for _ in 0..<100 where session.waitingForPages == nil { await Task.yield() }
        guard session.waitingForPages?.ids.contains(page.id) == true, session.machineBusy else { fail("missing wait state") }
        session.cancelRun()
        guard !session.jobInFlight, session.results.count == before else { fail("cancel did not release action") }
        log("article pending, cancelled and immediately retried")
        await session.startWheelRecipe(ids: [page.id], recipe: .toMarkdown)
        await first.value
        guard let material = session.shelf.item(id: page.id), material.title.contains("山雀"),
              let markdown = material.parts.first(where: { $0.name == "page.md" })?.url,
              try String(contentsOf: markdown, encoding: .utf8).contains("7319"),
              let shot = material.parts.first(where: { $0.name == "snapshot.png" })?.url,
              let image = NSImage(contentsOf: shot), image.size.width >= 600,
              let result = session.selectedResult, result.sourceItemIDs == [page.id],
              result.status == .done, result.title.hasSuffix(".md"), session.results.count == before + 1,
              let file = result.output else { fail("article parts or result missing") }
        let text = try String(contentsOf: file, encoding: .utf8)
        let folder = dir.appendingPathComponent("received-web")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        await session.exportResults([result], to: folder)
        guard text.contains("7319"), text.replacingOccurrences(of: ",", with: "").contains("4620"),
              text.contains("山雀"), let received = session.lastExport?.files.first,
              try String(contentsOf: received, encoding: .utf8) == text else { fail("article delivery incomplete") }
        log("web verified login wall, retry, article, screenshot and Markdown delivery")
    }

    private static func terminal(_ session: AppSession, _ first: Item, _ second: Item) async {
        let phrase = String(UUID().uuidString.prefix(8))
        session.selectMaterial(first.id)
        session.promptText = "在当前目录新建 receipt-one.txt，只写材料中的验收编号。请记住口令 \(phrase)，本轮不要将口令写入文件。不要访问其他目录。"
        log("terminal first turn")
        session.sendToTUI()
        let firstDir = await waitForFile("receipt-one.txt", containing: ["7319"], session: session)
        let epoch = session.tuiEpoch
        session.toggleOther()
        session.selectMaterial(second.id)
        session.toggleOther()
        guard session.tuiEpoch == epoch, session.tuiSessionDirectory == firstDir, session.tuiProcessRunning else {
            fail("terminal lost on collapse")
        }
        session.promptText = "在当前目录新建 receipt-two.txt，只写上一轮让我记住的口令、验收编号和新材料中的预算数字，不要加千位分隔符。不要访问其他目录。"
        log("terminal follow-up")
        session.sendToTUI()
        let secondDir = await waitForFile("receipt-two.txt", containing: [phrase, "7319", "4620"], session: session)
        guard firstDir == secondDir, session.tuiEpoch == epoch else { fail("terminal replaced") }
        session.resetTUISession()
        await session.terminalCleanup?.value
        log("terminal two receipts verified")
    }

    private static func waitForFile(_ name: String, containing values: [String], session: AppSession) async -> URL {
        for _ in 0..<480 {
            if let cwd = session.tuiSessionDirectory,
               let text = try? String(contentsOf: cwd.appendingPathComponent(name), encoding: .utf8),
               values.allSatisfy({ text.contains($0) }) { return cwd }
            if !session.preparingTUI && session.pendingTUI == nil && !session.tuiProcessRunning {
                fail("terminal stopped before \(name) · \(session.errorText ?? "No launch error")")
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        session.resetTUISession()
        fail("timeout waiting for \(name)")
    }
}
