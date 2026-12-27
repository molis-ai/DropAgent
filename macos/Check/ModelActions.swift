import Foundation
import MolisDropRuntime
import MolisDropIngest
import MolisDropJob
import MolisDropShelf
import os

func modelActions() async throws {
    let root = try tempDir()
    let index = root.appendingPathComponent("models-shelf.json")
    let shelf = ShelfStore(fileURL:index)
    let ingest = IngestService(shelf:shelf,inboxRoot:root.appendingPathComponent("models-inbox"))
    let agent = FakeAgent(presence:.none)
    let jobs = root.appendingPathComponent("models-jobs")
    let job = JobService(shelf:shelf,agent:agent,jobsRoot:jobs)
    let linkFile = root.appendingPathComponent("link.txt")
    let link = "https://example.org/article"
    try Data(link.utf8).write(to: linkFile)
    let linkItem = Item(id: ItemID(), kind: .url, title: "example.org", sourceURL: URL(string:link)!,
                        parts: [.init(name:"link.txt", url:linkFile)])
    do {
        _ = try await ModelMaterial.text([linkItem])
        fail("link accepted as page content")
    } catch ModelMaterial.Problem.linkOnly {}
    let linkPayload = try await ModelMaterial.prepare([linkItem], includeImages:false, allowLinks:true)
    let data = try JSONDecoder().decode([[String:String]].self, from:Data(linkPayload.text.utf8))
    expect(data.count == 1 && data[0]["content"] == link && linkPayload.images.isEmpty, "wrong link content in chat")
    let file = root.appendingPathComponent("same.md")
    let other = root.appendingPathComponent("other/same.md")
    try FileManager.default.createDirectory(at:other.deletingLastPathComponent(), withIntermediateDirectories:true)
    try Data("批次 7319".utf8).write(to:other)
    let one = ingest.admit(urls:[other]).admitted[0]
    try Data("预算 4620 元".utf8).write(to:file)
    let two = ingest.admit(urls:[file]).admitted[0]
    let requests = OSAllocatedUnfairLock(initialState:0)
    let saved = OSAllocatedUnfairLock<Data?>(initialState:nil)
    let output = "批次 7319，预算 4620 元。"
    let model = ModelExecution(connection:UUID(),revision:UUID(),name:"fixture") { messages, option, _, images in
        requests.withLock { $0 += 1 }
        guard images.isEmpty, messages.map(\.role) == [.system,.user], messages.last?.text.contains("7319") == true,
              messages.last?.text.contains("4620") == true, !messages.contains(where:{ $0.text.contains(root.path) })
        else { throw JobError.missingItem }
        return ModelReply(text:option == nil ? output : #"{"todos":[]}"#)
    }
    let ids = [one.id,two.id]
    var first: ResultRecord?
    for action: RecipeID in [.summarize,.extract,.translate,.redact,.toMarkdown,.brief,.shortcut] {
        let custom: CustomJobSpec? = action == .shortcut
            ? .init(title:"清单",prompt:"列出金额",outputFileName:"list.md",acceptedKinds:[.markdown]) : nil
        let id = try await job.start(itemIDs:ids,recipe:action,optionID:action == .extract ? "todos" : nil,custom:custom,model:model)
        let result = shelf.results().first { $0.output?.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == id.rawValue }
        guard let result, result.status == .done, let url = result.output else { fail("missing BYOK result"); return }
        let text = try String(contentsOf:url,encoding:.utf8)
        expect(text.contains(action == .extract ? "todos" : "7319"),"wrong deliverable for \(action)")
        if first == nil { first = result }
    }
    let answer = try job.saveReply(output)
    expect(answer.status == .done && requests.withLock { $0 } == 7, "save invoked model again")
    expect(agent.lastRequest == nil,"model-only job invoked a CLI")
    guard let first else { fail("no snapshot"); return }
    try Data("已修改 9001".utf8).write(to:one.parts[0].url)
    let files = job.inputSnapshots(for:first)
    expectEqual(files.map(\.id),ids)
    let text = try await ModelMaterial.text(files)
    expect(text.contains("7319") && text.contains("4620") && !text.contains("9001"),"original snapshot lost")
    expectEqual(try String(contentsOf:file,encoding:.utf8),"预算 4620 元")

    // Simulate losing the writer immediately after the authenticated receipt
    // has reached durable storage. Repair must work after a cold restart.
    let interrupted = ModelExecution(connection:UUID(), revision:UUID(), name:"interrupted",
        persistReply:{ _,bytes in
            saved.withLock { $0 = bytes }
            throw CocoaError(.fileWriteOutOfSpace)
        }) { _,_,_,_ in
            requests.withLock { $0 += 1 }
            return ModelReply(text:output)
        }
    do { _ = try await job.start(itemIDs:[two.id],recipe:.summarize,model:interrupted); fail("false delivery success") }
    catch {}
    let next = ShelfStore(fileURL:index)
    next.load()
    let restarted = JobService(shelf:next,agent:agent,jobsRoot:jobs)
    guard let broken = next.results().first(where:{ $0.status == .failed && $0.output == nil }),
          let receipt = saved.withLock({ $0 }), let path = broken.jobDirectory else { fail("lost attempt on restart"); return }
    let collision = path.appendingPathComponent("output/summary.md")
    try Data("someone else".utf8).write(to:collision)
    do { try restarted.restoreDelivery(broken,authenticatedReceipt:receipt); fail("overwrote collision") }
    catch {}
    expectEqual(try String(contentsOf:collision,encoding:.utf8),"someone else")
    try FileManager.default.removeItem(at:collision)
    try restarted.restoreDelivery(broken,authenticatedReceipt:receipt)
    do { try restarted.restoreDelivery(broken,authenticatedReceipt:receipt); fail("duplicate restore") }
    catch {}
    let again = ShelfStore(fileURL:index)
    again.load()
    expectEqual(again.result(id:broken.id)?.status,.done)
    expectEqual(again.results().filter { $0.id == broken.id }.count,1)
    expect(try String(contentsOf:collision,encoding:.utf8).contains("7319"),"repair lost reply")
    expectEqual(requests.withLock { $0 },8)
    expect(agent.lastRequest == nil,"repair launched process")
    var sites: [ItemID] = []
    for (index, content) in ["批次 7319", "预算 4620 元"].enumerated() {
        let dir = root.appendingPathComponent("site-\(index)")
        try FileManager.default.createDirectory(at:dir, withIntermediateDirectories:true)
        let page = dir.appendingPathComponent("page.md")
        let link = dir.appendingPathComponent("url.txt")
        try Data(content.utf8).write(to:page)
        try Data("omitted-link".utf8).write(to:link)
        let web = Item(id:ItemID(),kind:.web,title:"site",sourceURL:page,
                       parts:[.init(name:"page.md",url:page),.init(name:"url.txt",url:link)])
        _ = try next.add(web)
        sites.append(web.id)
    }
    let combined = try await restarted.start(itemIDs:sites,recipe:.summarize,model:model)
    guard let result = next.results().first(where:{ $0.output?.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == combined.rawValue }) else {
        fail("missing multi-page result"); return
    }
    let article = try await ModelMaterial.text(restarted.inputSnapshots(for:result))
    expect(article.contains("7319") && article.contains("4620") && !article.contains("omitted-link"), "duplicate page role lost")
}
