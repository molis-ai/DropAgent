import AppKit
import DropAgentAgent
import DropAgentJob
import DropAgentIngest
import DropAgentShelf

/// Exercises the shipped SDK and actual WebKit bridge without a key or network.
@MainActor enum ModelE2E {
    private actor Capture {
        var state: Data?
        var requests: [Data] = []
        func add(_ data: Data) { requests.append(data) }
        func save(_ data: Data) { state = data }
    }

    static func run() async throws {
        #if DEBUG
        if CommandLine.arguments.contains("--live-deepseek") {
            try await live()
            return
        }
        #endif
        try await renderPanels()
        let capture = Capture()
        let connection = ModelConnection(endpoint: "https://example.org/v1/chat/completions", model: "test")
        guard connection.valid, !ModelConnection(endpoint: "http://127.0.0.1/", model: "test").valid else {
            throw ModelFailure.invalid
        }
        var progress = ""
        func bridge(_ answer: String? = "山雀 7319") -> PrologueBridge {
            let transport = ModelTransport { request, model, frame in
                guard let body = request.httpBody, request.httpMethod == "POST", model == connection,
                      request.value(forHTTPHeaderField:"Authorization") == nil else { throw ModelFailure.invalid }
                await capture.add(body)
                guard let answer else { try await Task.sleep(for: .seconds(45)); throw ModelFailure.timeout }
                let data = try JSONSerialization.data(withJSONObject: [
                    "choices": [["delta": ["content": answer], "finish_reason":"stop"]],
                    "usage": ["prompt_tokens": 7, "completion_tokens": 4, "total_tokens": 11]
                ] as [String:Any])
                try await frame("data: \(String(decoding: data, as: UTF8.self))\n")
                try await frame("\n")
                try await frame("data: [DONE]\n\n")
            }
            return PrologueBridge(connection: connection, transport: transport,
                checkpoint: { await capture.save($0) }, progress: { progress += $0 })
        }
        let first = [ModelMessage(.user, "first-material")]
        _ = try await bridge().perform(messages: [], probe: true)
        print("Probe passed")
        let one = try await bridge().perform(messages: first)
        guard one.text == "山雀 7319", progress == one.text, one.total == 11,
              let state = await capture.state else { throw ModelFailure.invalidOutput }
        let two = try await bridge("second").perform(messages: first + [.init(.assistant,one.text), .init(.user,"next")], previous:state)
        guard two.session == one.session, two.run != one.run, two.text == "second" else { throw ModelFailure.storage }
        let extracted = try await bridge(#"{"todos":[]}"#).perform(messages:first,extraction:"todos")
        guard extracted.text == #"{"todos":[]}"# else { throw ModelFailure.invalidOutput }
        do {
            _ = try await bridge("bad").perform(messages:first,extraction:"todos")
            throw ModelFailure.refused
        } catch ModelFailure.invalidOutput {}
        let requests = await capture.requests
        guard requests.count == 5, !String(decoding:requests[0],as:UTF8.self).contains("first-material"),
              let json = try JSONSerialization.jsonObject(with:requests[2]) as? [String:Any],
              (json["messages"] as? [Any])?.count == 3 else { throw ModelFailure.invalid }
        let task = Task { try await bridge(nil).perform(messages:first) }
        for _ in 0..<400 {
            if await capture.requests.count == 6 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        task.cancel()
        do { _ = try await task.value; throw ModelFailure.invalidOutput }
        catch is CancellationError {}
        guard await capture.requests.count == 6 else { throw ModelFailure.timeout }
        print("Reopen, usage, progress, extraction, rejection and cancellation passed")
        try await verifyImages(bridge: bridge("left"), capture: capture)
    }
    private static func renderPanels() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let old = Data(#"{"tuiEngine":"codex","selectedCustomID":"retired","customRuntimes":[{"id":"retired"}]}"#.utf8)
        let legacyPrefs = Data(#"{"language":"zh","observeClipboard":true,"stageCopiedFiles":true}"#.utf8)
        try old.write(to:DropAgentPaths.settingsFile, options:.withoutOverwriting)
        try legacyPrefs.write(to:DropAgentPaths.prefsFile, options:.withoutOverwriting)
        // A crash after making the backup must allow an idempotent restart.
        let backup = DropAgentPaths.settingsFile.appendingPathExtension("before-prologue")
        try old.write(to:backup, options:.withoutOverwriting)
        for _ in 0..<2 {
            let migrated = AppSession(jobRunner:RecipeStubAgent(),dragBoard:board,clipboardBoard:board)
            guard !migrated.hasAgent, migrated.settings.tuiEngine == .unselected,
                  migrated.wheelSlices.count == 6, migrated.wheelSlices.allSatisfy(\.enabled),
                  !migrated.prefs.observeClipboard, !migrated.prefs.stageCopiedFiles,
                  migrated.prefs.language == .zh, migrated.protectedFiles.isEmpty,
                  try Data(contentsOf:backup) == old,
                  try Data(contentsOf:DropAgentPaths.prefsFile.appendingPathExtension("before-prologue")) == legacyPrefs,
                  try !String(contentsOf:DropAgentPaths.settingsFile,encoding:.utf8).contains("retired")
            else { throw ModelFailure.storage }
        }
        let session = AppSession(jobRunner:RecipeStubAgent(),dragBoard:board,clipboardBoard:board)
        session.setLanguage(.zh)
        session.dismissOnboarding()
        session.dismissFirstActionHint()
        let target = ModelConnection(name:"日常整理",endpoint:"https://api.deepseek.com/chat/completions",model:"deepseek-flash")
        session.models = [target]
        session.settings.connectionID = target.id
        let sample = DropAgentPaths.root.appendingPathComponent("青松项目.md")
        try Data("青松计划  ·  评审记录\n\n批次 7319，验收预算为 4620 元。张三负责提交验收报告。".utf8).write(to:sample)
        guard let item = session.ingest.admit(urls:[sample]).admitted.first else { throw ModelFailure.storage }
        session.refresh()
        session.selectMaterial(item.id)
        let window = DiagnosticWindow(contentRect:NSRect(x:0,y:0,width:session.panelWidth,height:session.panelHeight),
            styleMask:LivePanelChrome.styleMask,backing:.buffered,defer:false)
        let host = PaperHostView(rootView:PanelRootView(session:session,onClose:{},onMinimize:{}))
        host.dropSession = session
        host.frame = NSRect(x:0,y:0,width:session.panelWidth,height:session.panelHeight)
        window.contentView = host
        Palette.applyPaperChrome(to:window,host:host)
        func capture(_ title:String) async throws {
            try await Task.sleep(for:.milliseconds(350))
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { throw ModelFailure.invalidOutput }
            host.cacheDisplay(in:host.bounds,to:bitmap)
            guard let bytes = bitmap.representation(using:.png,properties:[:]) else { throw ModelFailure.invalidOutput }
            try bytes.write(to:DropAgentPaths.root.appendingPathComponent("ui/" + title + ".png"))
        }
        let regularSize = host.frame.size
        func compactCapture(_ name:String) async throws {
            window.setContentSize(NSSize(width:800,height:480))
            try await capture(name + "-compact")
            window.setContentSize(regularSize)
        }
        session.configureAI()
        try await capture("models")
        try await compactCapture("models")
        session.settingsOpen = false
        session.chooseRecipe(.summarize)
        guard session.canConfirmRun else { throw ModelFailure.invalid }
        try await capture("confirm-model")
        try await compactCapture("confirm-model")
        session.cancelConfirm()
        session.toggleOther()
        session.conversation = ModelConversation(id:UUID(),revision:target.revision,target:session.modelTarget,
            turns:[.init(question:"谁负责提交报告？",attachments:[item.title],message:.init(.user,"谁负责提交报告？"),
                         answer:ModelReply(text:"张三负责提交青松计划的验收报告。"))])
        session.excludedAttachments.insert(item.id)
        try await capture("model-chat")
        try await compactCapture("model-chat")
        session.resetModelContext()
        window.contentView = nil
    }

    private static func imageExamples() throws -> [Item] {
        let root = DropAgentPaths.root
        let ingest = IngestService(shelf: ShelfStore(fileURL:root.appendingPathComponent("photos.json")),
                                   inboxRoot:root.appendingPathComponent("Pictures"))
        var items: [Item] = []
        for side in [0,1] {
            let canvas = NSImage(size:NSSize(width:420,height:180))
            canvas.lockFocus()
            NSColor.white.setFill()
            NSBezierPath(rect:NSRect(x:0,y:0,width:420,height:180)).fill()
            NSColor.red.setFill()
            NSBezierPath(ovalIn:NSRect(x:30 + 300 * side,y:25,width:45,height:45)).fill()
            ("NOTE 7319" as NSString).draw(at:NSPoint(x:90,y:88),withAttributes:[.font:NSFont.systemFont(ofSize:42)])
            canvas.unlockFocus()
            guard let tiff = canvas.tiffRepresentation, let bytes = NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:])
            else { throw ModelFailure.invalid }
            let url = root.appendingPathComponent("photo-\(side).png")
            try bytes.write(to:url)
            guard let item = ingest.admit(urls:[url]).admitted.first else { throw ModelFailure.invalid }
            items.append(item)
        }
        return items
    }

    private static func verifyImages(bridge: PrologueBridge, capture: Capture) async throws {
        let root = DropAgentPaths.root
        let items = try imageExamples()
        let selected = try await ModelMaterial.prepare([items[0]],includeImages:true)
        let other = try await ModelMaterial.prepare([items[1]],includeImages:true)
        let ocr = try await ModelMaterial.prepare([items[0]],includeImages:false)
        guard let left = selected.images.first, let right = other.images.first, left != right,
              ocr.images.isEmpty, ocr.text.contains("7319"), !selected.text.contains(root.path)
        else { throw ModelFailure.invalidOutput }
        let answer = try await bridge.perform(messages:[.init(.user, "Where is the dot? " + selected.text)], images:selected.images)
        guard let body = await capture.requests.last, answer.text == "left",
              let json = try JSONSerialization.jsonObject(with:body) as? [String:Any],
              let rows = json["messages"] as? [[String:Any]], let parts = rows.last?["content"] as? [[String:Any]],
              let url = (parts.first?["image_url"] as? [String:String])?["url"],
              url == "data:image/png;base64," + left.base64EncodedString(), !url.contains(right.base64EncodedString())
        else { throw ModelFailure.refused }
        let now = Date()
        var grants = ModelImageGrants([left], now:now)
        let ticket = grants.tickets[0]
        guard (try? grants.claim("unrelated")) == nil, (try? grants.claim(ticket,now:now.addingTimeInterval(181))) == nil,
              let stage = try grants.claim(ticket)["stageId"] as? String, (try? grants.claim(ticket)) == nil
        else { throw ModelFailure.invalidOutput }
        grants.revoke(stage)
        guard (try? grants.consume([],body:"{}")) == nil else { throw ModelFailure.refused }
        print("Image attachment, OCR only, expiry, reuse and revocation passed")
    }

}

#if DEBUG
extension ModelE2E {
    /// A separate, opt-in diagnostic. Input is a pipe, never an argument or WebKit value.
    private static func live() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let app = AppSession(jobRunner: RecipeStubAgent(), dragBoard:board, clipboardBoard:board)
        guard app.models.isEmpty, app.shelf.items().isEmpty, isatty(STDIN_FILENO) == 0,
              let key = readLine(), !key.isEmpty else { throw ModelFailure.invalid }
        let target = ModelConnection(name:"DeepSeek test", endpoint:"https://api.deepseek.com/chat/completions", model:"deepseek-flash")
        try await app.saveModel(target, key:key)
        do {
            guard let initial = app.currentModel, app.settings.tuiEngine == .unselected else { throw ModelFailure.invalid }
            let other = ModelConnection(name:target.name,endpoint:"https://example.org/v1/chat/completions",model:target.model)
            try await app.saveModel(other,key:"synthetic-only")
            guard let before = app.currentModel, before.id != initial.id else { throw ModelFailure.invalid }
            try await app.saveModel(before,key:"synthetic-rotated")
            guard let updated = app.currentModel, updated.revision != before.revision, updated.credential != before.credential
            else { throw ModelFailure.keychain }
            var changed = updated
            changed.endpoint = target.endpoint
            do { try await app.saveModel(changed,key:""); throw ModelFailure.refused }
            catch ModelFailure.invalid {}
            try await app.removeModel(updated)
            app.chooseModel(initial)
            guard app.currentModel == initial else { throw ModelFailure.invalid }
            func report(_ line: String) { print(line); fflush(stdout) }
            let src = DropAgentPaths.root.appendingPathComponent("sample.md")
            try Data("青松计划，批次 7319。张三须在 2027 年 1 月 4 日提交验收报告。联系电话 13800138000。".utf8).write(to:src)
            guard let item = app.ingest.admit(urls:[src]).admitted.first else { throw ModelFailure.invalid }
            let src2 = DropAgentPaths.root.appendingPathComponent("sample2.md")
            try Data("青松计划，确认预算 4620 元。李四说：“要先验收，再交付。”".utf8).write(to:src2)
            guard let second = app.ingest.admit(urls:[src2]).admitted.first else { throw ModelFailure.invalid }
            let flags = Set(CommandLine.arguments)
            if flags.contains("--vision-only") {
                let examples = try imageExamples()
                for (i, example) in examples.enumerated() {
                    let payload = try await ModelMaterial.prepare([example],includeImages:true)
                    let reply = try await app.invoke(initial,messages:[.init(.user,"Which half of the image contains the red circle? Say only left or right.")],
                        extraction:nil,sessionID:UUID(),images:payload.images) { _ in }
                    guard reply.text.lowercased().trimmingCharacters(in:.whitespacesAndNewlines) == (i == 0 ? "left" : "right")
                    else { throw ModelFailure.invalidOutput }
                    report("Live vision sample \(i+1) passed")
                }
            } else if !flags.contains("--actions-only") {
                app.checkModel(initial)
                await app.modelTask?.value
                guard app.currentModel?.checked != nil else { throw ModelFailure.refused }
                report("Live probe passed")
                func ask(_ material: Item, text:String) async throws -> ModelReply {
                    app.refresh()
                    app.selectMaterial(material.id)
                    app.promptText = text
                    app.requestChatSend()
                    guard let question = app.pendingQuestion, question.items.map(\.id) == [material.id] else { throw ModelFailure.invalid }
                    app.pendingQuestion = nil
                    app.sendChat(question)
                    await app.modelTask?.value
                    guard let answer = app.conversation?.turns.last?.answer else { throw ModelFailure.invalidOutput }
                    return answer
                }
                let one = try await ask(item,text:"只回复批次数字。")
                guard one.text.contains("7319"), let history = app.conversation?.id else { throw ModelFailure.invalidOutput }
                app.resetModelContext()
                app.openChat(app.chatFolder.appendingPathComponent(history.uuidString + ".sealed"))
                await app.modelTask?.value
                guard app.conversation?.id == history, app.conversation?.turns.count == 1 else { throw ModelFailure.storage }
                let two = try await ask(second,text:"根据上次材料和本次材料，仅回复批次数字和预算数字。")
                app.saveAnswer(two)
                guard one.session == two.session, one.run != two.run, two.text.contains("7319"), two.text.contains("4620"),
                      let file = app.selectedResult?.output, try String(contentsOf:file,encoding:.utf8).contains("7319")
                else { throw ModelFailure.invalidOutput }
                report("Live two turns, encrypted reopen and local save passed")
                app.resetModelContext()
                app.shelf.setSelection([item.id])
                app.paneFocus = .input
                app.refresh()
                app.chooseRecipe(.summarize)
                guard app.canConfirmRun, app.confirmedItems.map(\.id) == [item.id] else { throw ModelFailure.invalid }
                await app.confirmRun()
                guard let file = app.selectedResult?.output, try String(contentsOf:file,encoding:.utf8).contains("7319")
                else { throw ModelFailure.invalidOutput }
                report("Live confirmation and result selection passed")
            }
            guard let execute = app.modelExecutor else { throw ModelFailure.invalid }
            let actions: [RecipeID] = [.summarize,.extract,.translate,.redact,.toMarkdown,.brief,.shortcut]
            // Explicit diagnostic selection for a fresh workspace after a failed
            // network run. Never resume or retry a user job automatically.
            var start = CommandLine.arguments.first { $0.hasPrefix("--from-option=") }?.dropFirst("--from-option=".count)
            for action in actions {
                if flags.contains("--vision-only") { break }
                if flags.contains("--redaction-only") && action != .redact { continue }
                let all = RecipeCatalog.choices(for:action)
                let custom: CustomJobSpec? = action == .shortcut ?
                    .init(title:"自定义清单",prompt:"以 Markdown 清单列出批次和预算，保留数字。",outputFileName:"list.md",acceptedKinds:[item.kind]) : nil
                let options = flags.contains("--all-options") && !all.choices.isEmpty ? all.choices.map(\.id) : [action == .extract ? "todos" : all.defaultID]
                for option in options {
                    if let optionID = start {
                        guard optionID == "\(action.rawValue).\(option)" else { continue }
                        start = nil
                    }
                    report("Testing \(action.rawValue) \(option)")
                    let id = try await app.job.start(itemIDs:[item.id,second.id],recipe:action,optionID:option,custom:custom,model:execute)
                    guard let result = app.shelf.results().first(where: { $0.output?.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == id.rawValue }),
                          let url = result.output, result.status == .done else { throw ModelFailure.invalidOutput }
                    let text = try String(contentsOf:url,encoding:.utf8)
                    guard !text.isEmpty, !text.contains(DropAgentPaths.root.path),
                          (action != .brief && action != .shortcut || text.contains("7319") && text.contains("4620")),
                          (option != "todos" || text.contains("张三") && text.contains("报告")),
                          (option != "quotes" || text.contains("要先验收，再交付")),
                          (action != .redact || (text.contains("[REDACTED]") &&
                            text.contains("13800138000") == (option == "ids") &&
                            text.contains("4620") == (option == "contact") &&
                            text.contains("张三") == (option != "all")))
                    else { throw ModelFailure.invalidOutput }
                    report("Delivered \(action.rawValue) \(option)")
                }
            }
            guard start == nil else { throw ModelFailure.invalid }
        } catch {
            for model in app.models { try await app.removeModel(model) }
            try await ModelVault.shared.clearDiagnosticHistoryKey()
            throw error
        }
        guard let model = app.currentModel else { throw ModelFailure.invalid }
        try await app.removeModel(model)
        try await ModelVault.shared.clearDiagnosticHistoryKey()
        guard app.models.isEmpty, app.currentModel == nil else { throw ModelFailure.keychain }
    }
}
#endif
