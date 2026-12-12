import AppKit
import PDFKit
import ApplicationServices
import CryptoKit
import os
import DropAgentAgent
import DropAgentCapture
import DropAgentIngest
import DropAgentJob
import DropAgentPasteboard
import DropAgentShelf
import DropAgentTUI
import Foundation
import CoreText
import UniformTypeIdentifiers

enum DropAgentCheck {
    static func main() async {
        await MainActor.run { _ = NSApplication.shared.setActivationPolicy(.prohibited) }
        // Fixture TUIs must never import the developer's sign-in state.
        let fixtureHome = fixtureRoot.appendingPathComponent("FixtureHome", isDirectory: true)
        setenv("DROPAGENT_ROOT", fixtureRoot.path, 1)
        setenv("CODEX_HOME", fixtureHome.path, 1)
        setenv("GROK_HOME", fixtureHome.path, 1)
        do {
            try shelf()
            try await dailyUse()
            try htmlMarkdown()
            try readableHTML()
            try browserFront()
            try captureRecovery()
            try await frontFiles()
            try await automationAccess()
            try capturePermissions()
            try await captureService()
            try await liveWebAdmit()
            try ingest()
            try folderListing()
            try stageEdit()
            try await ingestDropURLCapture()
            try ingestPasteboard()
            try await ingestDropProvider()
            try await architectureAcceptance()
            try await captureDoesNotInvent()
            try appDoesNotImportCapture()
            try agent()
            try await job()
            try await imageText()
            try await pdfText()
            try await printCLIOutput()
            try await hideAndDelete()
            try tui()
            try pasteboard()
            try clipHistory()
            try clipboardStaging()
            try await pasteboardDragLandsFile()
            try await pasteboardMultiDrag()
            try await pasteboardWebFolderLands()
            try await pasteboardFolderLands()
            try await pasteboardClipLands()
            try await liveGrok()
            if checkFrontBrowser {
                try await liveCapture()
            } else {
                fputs("live front browser: not requested (use --live-browser with a test browser)\n", stdout)
            }
        } catch {
            fail("uncaught \(error)")
        }
        if FileManager.default.fileExists(atPath: fixtureRoot.path) {
            do {
                try cleanupFixtures()
            }
            catch { fail("test workspace cleanup: \(error)") }
        }
        if failures.value == 0 {
            fputs("DropAgentCheck: all passed\n", stdout)
        } else {
            fputs("DropAgentCheck: \(failures.value) failed\n", stderr)
            exit(1)
        }
    }
}

private final class FailureCounter: @unchecked Sendable {
    var value = 0
}

private let failures = FailureCounter()
private let checkFrontBrowser = CommandLine.arguments.contains("--live-browser")

// Discovery fixtures must not accidentally find the developer's installed CLI binaries.
private final class FixtureFileManager: FileManager, @unchecked Sendable {
    override func isExecutableFile(atPath path: String) -> Bool {
        guard !path.hasPrefix("/opt/homebrew/"), !path.hasPrefix("/usr/local/") else { return false }
        return super.isExecutableFile(atPath: path)
    }
}

private func raster(_ format: NSBitmapImageRep.FileType) -> Data {
    let image = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
        NSColor.red.setFill()
        rect.fill()
        return true
    }
    let tiff = image.tiffRepresentation!
    let rep = NSBitmapImageRep(data: tiff)!
    return rep.representation(using: format, properties: [:])!
}

private func pngWithText(_ text: String) -> Data {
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
    let tiff = image.tiffRepresentation!
    let rep = NSBitmapImageRep(data: tiff)!
    return rep.representation(using: .png, properties: [:])!
}

private func pdfWithText(_ text: String, pages: Int = 1) -> Data {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    guard let consumer = CGDataConsumer(data: data as CFMutableData),
          let ctx = CGContext(consumer: consumer, mediaBox: &box, nil)
    else { return Data() }
    for index in 0..<max(pages, 1) {
        ctx.beginPDFPage(nil)
        let lineText = pages > 1 ? "\(text) page-\(index + 1)" : text
        let drawn = NSAttributedString(
            string: lineText,
            attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 18, weight: .bold),
                .foregroundColor: NSColor.black,
            ]
        )
        ctx.textPosition = CGPoint(x: 72, y: 720)
        CTLineDraw(CTLineCreateWithAttributedString(drawn), ctx)
        ctx.endPDFPage()
    }
    ctx.closePDF()
    return data as Data
}

private func emptyPDF() -> Data {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    guard let consumer = CGDataConsumer(data: data as CFMutableData),
          let ctx = CGContext(consumer: consumer, mediaBox: &box, nil)
    else { return Data() }
    ctx.beginPDFPage(nil)
    ctx.endPDFPage()
    ctx.closePDF()
    return data as Data
}

func fail(_ message: String, file: String = #fileID, line: Int = #line) {
    failures.value += 1
    fputs("FAIL \(file):\(line) \(message)\n", stderr)
}

func expect(_ condition: Bool, _ message: String, file: String = #fileID, line: Int = #line) {
    if !condition { fail(message, file: file, line: line) }
}

func expectEqual<T: Equatable>(_ a: T, _ b: T, _ message: String = "", file: String = #fileID, line: Int = #line) {
    if a != b { fail("\(message) \(String(describing: a)) != \(String(describing: b))", file: file, line: line) }
}

private let fixtureRoot = (ProcessInfo.processInfo.environment["DROPAGENT_ROOT"].map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.temporaryDirectory).appendingPathComponent("dropagent-check-\(UUID().uuidString)", isDirectory: true)

private func cleanupFixtures() throws {
    let fm = FileManager.default
    if let entries = fm.enumerator(at: fixtureRoot, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey]) {
        for case let dir as URL in entries {
            let values = try dir.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            if values.isSymbolicLink == true { entries.skipDescendants(); continue }
            if values.isDirectory == true {
                try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            }
        }
    }
    try fm.removeItem(at: fixtureRoot)
}

func tempDir() throws -> URL {
    let url = fixtureRoot.appendingPathComponent("da-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func digest(_ url: URL) -> String {
    SHA256.hash(data: try! Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
}

private func plantHelpBinary(in directory: URL, name: String, help: String) throws -> URL {
    let url = directory.appendingPathComponent(name)
    let script = """
    #!/bin/sh
    if [ "$1" = "--help" ] || [ "$1" = "exec" ]; then
    cat <<'EOF'
    \(help)
    EOF
    fi
    """
    try Data(script.utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
}

private func shelfItem(title: String, status: ItemStatus = .idle) -> Item {
    Item(
        kind: .pdf,
        title: title,
        sourceURL: URL(fileURLWithPath: "/tmp/\(title)"),
        parts: [ItemPart(name: title, url: URL(fileURLWithPath: "/tmp/inbox/\(title)"))],
        status: status
    )
}

private func shelf() throws {
    let root = try tempDir()
    let store = ShelfStore(fileURL: root.appendingPathComponent("shelf.json"))
    var empty = shelfItem(title: "a.pdf")
    empty.parts = []
    do {
        _ = try store.add(empty)
        fail("empty parts should throw")
    } catch let error as ShelfError {
        expectEqual(error, .emptyParts)
    }

    _ = try store.add(shelfItem(title: "one.pdf"))
    let second = try store.add(shelfItem(title: "two.pdf"))
    expectEqual(store.items().map(\.title), ["two.pdf", "one.pdf"])
    expectEqual(store.selection, [second.id])

    let a = ShelfStore(fileURL: root.appendingPathComponent("s2.json"))
    let one = try a.add(shelfItem(title: "a.pdf"))
    let two = try a.add(shelfItem(title: "b.pdf"))
    a.toggleSelect(id: one.id, command: false)
    a.toggleSelect(id: two.id, command: true)
    expectEqual(a.selection, [one.id, two.id])
    a.setSelection([one.id])
    a.toggleSelect(id: one.id, command: false)
    expectEqual(a.selection, [])
    a.toggleSelect(id: one.id, command: false)
    expectEqual(a.selection, [one.id])

    let runningStore = ShelfStore(fileURL: root.appendingPathComponent("s3.json"))
    let running = try runningStore.add(shelfItem(title: "run.pdf", status: .running))
    do {
        try runningStore.remove(ids: [running.id])
        fail("running remove should throw")
    } catch let error as ShelfError {
        expectEqual(error, .runningLocked)
    }

    let persist = ShelfStore(fileURL: root.appendingPathComponent("keep.json"))
    let added = try persist.add(shelfItem(title: "keep.pdf"))
    persist.load()
    expectEqual(persist.items().map(\.id), [added.id])
    expectEqual(persist.results().count, 0)

    let legacyURL = root.appendingPathComponent("legacy.json")
    try JSONEncoder().encode([shelfItem(title: "old.pdf")]).write(to: legacyURL)
    let legacy = ShelfStore(fileURL: legacyURL)
    legacy.load()
    expectEqual(legacy.items().map(\.title), ["old.pdf"])
    expectEqual(legacy.results().count, 0)

    let withResult = ShelfStore(fileURL: root.appendingPathComponent("results.json"))
    let source = try withResult.add(shelfItem(title: "keep.pdf"))
    _ = withResult.addResult(
        ResultRecord(
            sourceItemIDs: [source.id],
            recipe: "总结文件",
            title: "summary.md",
            kind: .markdown,
            output: URL(fileURLWithPath: "/tmp/summary.md")
        )
    )
    withResult.load()
    expectEqual(withResult.items().map(\.title), ["keep.pdf"])
    expectEqual(withResult.results().map(\.title), ["summary.md"])

    let webIdle = Item(
        kind: .web,
        title: "Example Domain",
        sourceURL: URL(string: "https://example.com")!,
        parts: [ItemPart(name: "url.txt", url: URL(fileURLWithPath: "/tmp/url.txt"))],
        event: "正文未抓到"
    )
    expectEqual(webIdle.metaLine, "网站 · 正文未抓到")
    let webReady = Item(
        kind: .web,
        title: "Example Domain",
        sourceURL: URL(string: "https://example.com")!,
        parts: [ItemPart(name: "url.txt", url: URL(fileURLWithPath: "/tmp/url.txt"))]
    )
    expectEqual(webReady.metaLine, "网站 · 待处理")
    let runningLine = Item(
        kind: .pdf,
        title: "source.pdf",
        sourceURL: URL(fileURLWithPath: "/tmp/source.pdf"),
        parts: [ItemPart(name: "source.pdf", url: URL(fileURLWithPath: "/tmp/source.pdf"))],
        status: .running,
        event: "工具调用"
    )
    expectEqual(runningLine.metaLine, "工具调用")
    expectEqual(runningLine.displayTag, "PDF")
    let extracted = Item(
        kind: .markdown,
        title: "extracted.json",
        sourceURL: URL(fileURLWithPath: "/tmp/source.pdf"),
        parts: [ItemPart(name: "extracted.json", url: URL(fileURLWithPath: "/tmp/extracted.json"))],
        status: .done,
        output: URL(fileURLWithPath: "/tmp/extracted.json")
    )
    expectEqual(extracted.displayTag, "JSON")
    let jpegTag = Item(
        kind: .image,
        title: "shot.jpg",
        sourceURL: URL(fileURLWithPath: "/tmp/shot.jpg"),
        parts: [ItemPart(name: "shot.jpg", url: URL(fileURLWithPath: "/tmp/shot.jpg"))]
    )
    expectEqual(jpegTag.displayTag, "JPG")
    let heicTag = Item(
        kind: .image,
        title: "photo.heic",
        sourceURL: URL(fileURLWithPath: "/tmp/photo.heic"),
        parts: [ItemPart(name: "photo.heic", url: URL(fileURLWithPath: "/tmp/photo.heic"))]
    )
    expectEqual(heicTag.displayTag, "HEIC")

    let keys = ShelfStore(fileURL: root.appendingPathComponent("keys.json"))
    let first = try keys.add(shelfItem(title: "a.pdf"))
    let newer = try keys.add(shelfItem(title: "b.pdf"))
    expectEqual(keys.selectedItems().map(\.id), [newer.id])
    keys.moveSelection(offset: 1)
    expectEqual(keys.selectedItems().map(\.id), [first.id])
    keys.moveSelection(offset: 1)
    expectEqual(keys.selectedItems().map(\.id), [first.id], "clamp end")
    keys.moveSelection(offset: -1)
    expectEqual(keys.selectedItems().map(\.id), [newer.id])
}

private struct FailBrowser: FrontBrowserReading {
    func frontPage(of target: BrowserFront?) throws -> (url: URL, title: String) { throw CaptureError.unsupportedBrowser }
}
private struct FailFetch: PageFetching {
    func fetchHTML(url: URL) async throws -> Data { throw CaptureError.noURL }
}
private struct FailSnap: WindowSnapshotting {
    func snapshotFrontWindow(of pid: pid_t) async throws -> Data? { nil }
}
private struct StubBrowser: FrontBrowserReading {
    var result: Result<(url: URL, title: String), CaptureError>
    func frontPage(of target: BrowserFront?) throws -> (url: URL, title: String) { try result.get() }
}
private struct StubFetcher: PageFetching {
    var result: Result<Data, Error>
    func fetchHTML(url: URL) async throws -> Data { try result.get() }
}
private struct StubSnapshot: WindowSnapshotting {
    var data: Data?
    func snapshotFrontWindow(of pid: pid_t) async throws -> Data? { data }
}
private struct StubPageSnapshot: PageSnapshotting {
    var data: Data?
    func snapshotPage(url: URL) async -> Data? { data }
}
private struct MemoryClipboard: ClipboardReading {
    var payload: ClipboardPayload
    func read() -> ClipboardPayload { payload }
}

private func htmlMarkdown() throws {
    let md = HTMLMarkdown.convert("<html><h1>Hi</h1><script>alert(1)</script><p>Body &amp; more</p></html>")
    expect(md.contains("# Hi"), "heading")
    expect(md.contains("Body & more"), "entity")
    expect(!md.contains("alert"), "script stripped")

    let article = HTMLMarkdown.convert(
        "<nav>Skip me</nav><article><h1>Keep</h1><p>Hi <a href=\"https://example.com/x\">there</a> &mdash; <strong>bold</strong></p></article>"
    )
    expect(article.contains("# Keep"), "article heading")
    expect(article.contains("[there](https://example.com/x)"), "markdown link")
    expect(article.contains("—"), "mdash")
    expect(article.contains("**bold**"), "strong")
    expect(!article.contains("Skip me"), "nav dropped")

    let relative = HTMLMarkdown.convert(
        "<article><p><a href=\"/x\">go</a> <a href=\"javascript:alert(1)\">no</a> <a href=\"data:text/html,hi\">blob</a></p></article>",
        baseURL: URL(string: "https://example.com/page")
    )
    expect(relative.contains("[go](https://example.com/x)"), "relative href")
    expect(!relative.contains("javascript:"), "drop javascript href")
    expect(relative.contains("no"), "javascript label remains")
    expect(relative.contains("blob"), "data label remains")
    expect(!relative.contains("data:"), "drop data href")

    let main = HTMLMarkdown.convert("<main><p>Only <em>this</em></p></main><footer>foot</footer>")
    expect(main.contains("*this*"), "emphasis")
    expect(!main.contains("foot"), "footer dropped when main exists")

    let fenced = HTMLMarkdown.convert("<article><p>Run</p><pre><code>npm i</code></pre></article>")
    expect(fenced.contains("```"), "fenced fence")
    expect(fenced.contains("npm i"), "pre body")
    expect(!fenced.contains("`npm i`"), "pre is not also inline")

    let inline = HTMLMarkdown.convert("<p>set <code>PATH</code></p>")
    expect(inline.contains("`PATH`"), "inline code")

    let table = HTMLMarkdown.convert(
        "<article><table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td><a href=\"/x\">go</a></td></tr></table></article>",
        baseURL: URL(string: "https://example.com/page")
    )
    expect(table.contains("| A | B |"), "table header")
    expect(table.contains("| --- | --- |"), "table rule")
    expect(table.contains("| 1 |"), "table cell")
    expect(table.contains("[go](https://example.com/x)"), "table link")

    let quote = HTMLMarkdown.convert("<blockquote><p>Note</p></blockquote>")
    expect(quote.contains("> Note"), "blockquote")

    let image = HTMLMarkdown.convert(
        "<article><p>See <img src=\"/x.png\" alt=\"Logo\"></p></article>",
        baseURL: URL(string: "https://example.com/page")
    )
    expect(image.contains("![Logo](https://example.com/x.png)"), "img markdown")

    let blocked = HTMLMarkdown.convert(
        "<article><img src=\"javascript:alert(1)\" alt=\"no\"><img src=\"data:image/png,xx\" alt=\"blob\"><img alt=\"empty\"></article>"
    )
    expect(blocked.contains("no"), "javascript alt remains")
    expect(blocked.contains("blob"), "data alt remains")
    expect(!blocked.contains("javascript:"), "drop javascript img")
    expect(!blocked.contains("data:"), "drop data img")
    expect(blocked.contains("empty"), "src-less img keeps alt")

    expectEqual(
        HTMLMarkdown.documentTitle("<html><head><title>  Example\n Domain  </title></head></html>"),
        "Example Domain"
    )
    expect(HTMLMarkdown.documentTitle("<html><p>no title</p></html>") == nil, "missing title")

    let examplePage = HTMLMarkdown.convert(
        """
        <!doctype html><html lang="en"><head><title>Example Domain</title>\
        <link rel="icon" href="data:,"><style>body{background:#eee}</style></head>\
        <body><div><h1>Example Domain</h1>\
        <p>This domain is for use in documentation examples without needing permission. Avoid use in operations.</p>\
        <p><a href="https://iana.org/domains/example">Learn more</a></p></div></body></html>
        """,
        baseURL: URL(string: "https://example.com/")
    )
    expect(examplePage.hasPrefix("# Example Domain"), "example starts at heading")
    expect(examplePage.contains("[Learn more](https://iana.org/domains/example)"), "example link")
    expect(!examplePage.split(whereSeparator: \.isNewline).contains(where: { $0 == "-" }), "link tag is not a list item")
    expect(!examplePage.contains("data:,"), "icon data url dropped")
    expectEqual(
        examplePage.split(whereSeparator: \.isNewline).filter { $0 == "Example Domain" }.count,
        0,
        "title not copied into body"
    )

    let realList = HTMLMarkdown.convert("<article><ul><li>One</li><li>Two</li></ul></article>")
    expect(realList.contains("- One"), "real li one")
    expect(realList.contains("- Two"), "real li two")

    let bodyOnly = HTMLMarkdown.convert("<body><p>Hi</p></body>")
    expectEqual(bodyOnly, "Hi")
    expect(!bodyOnly.contains("**"), "body is not bold")
}

private func readableHTML() throws {
    let md = ReadableHTML.markdown(
        from: "<html><h1>Hi</h1><script>alert(1)</script><p>Body &amp; more</p></html>"
    )
    expect(md.contains("# Hi"), "readable heading")
    expect(md.contains("Body & more"), "readable entity")
    expect(!md.contains("alert"), "readable script stripped")
    expect(
        ReadableHTML.isHTMLFile(URL(fileURLWithPath: "/tmp/page.html")),
        "html file"
    )
    expect(
        ReadableHTML.isHTMLFile(URL(fileURLWithPath: "/tmp/page.HTM")),
        "htm file"
    )
    expect(
        ReadableHTML.isHTMLFile(URL(fileURLWithPath: "/tmp/page.md")) == false,
        "md is not html"
    )
}

private func browserFront() throws {
    let safari = BrowserFront.resolve(
        frontmostBundle: "com.apple.Safari",
        frontmostPID: 11,
        selfBundle: "local.dropagent",
        windows: []
    )
    expect(safari?.kind == .safari, "safari kind")
    expect(safari?.pid == 11, "safari pid")

    let finder = BrowserFront.resolve(
        frontmostBundle: "com.apple.finder",
        frontmostPID: 22,
        selfBundle: "local.dropagent",
        windows: [BrowserWindowOwner(bundleID: "com.apple.Safari", pid: 99, layer: 0)]
    )
    expect(finder == nil, "finder does not steal safari")

    let selfApp = BrowserFront.resolve(
        frontmostBundle: "local.dropagent",
        frontmostPID: 33,
        selfBundle: "local.dropagent",
        windows: [
            BrowserWindowOwner(bundleID: "local.dropagent", pid: 33, layer: 0),
            BrowserWindowOwner(bundleID: "com.google.Chrome", pid: 44, layer: 0),
        ]
    )
    expect(selfApp?.kind == .chrome, "self app falls back to chrome")
    expect(selfApp?.pid == 44, "chrome pid")

    let owners = BrowserFront.owners(from: [
        [
            kCGWindowOwnerPID as String: NSNumber(value: 99),
            kCGWindowLayer as String: 25,
        ],
        [
            kCGWindowOwnerPID as String: NSNumber(value: 99),
            kCGWindowLayer as String: 0,
        ],
        [
            kCGWindowOwnerPID as String: NSNumber(value: 33),
            kCGWindowLayer as String: 0,
        ],
    ])
    expectEqual(owners.count, 2, "one owner per pid")
    expectEqual(owners[0].pid, 99)
    expectEqual(owners[0].layer, 0, "prefer standard window over status layer")
    expectEqual(owners[1].pid, 33)
    expect(BrowserFront.Kind.from(bundleID: "com.apple.SafariTechnologyPreview") == nil, "STP not v1 safari")
    expectEqual(BrowserFront.Kind.safari.primaryBundleIdentifier, "com.apple.Safari")
    expectEqual(BrowserFront.Kind.chrome.primaryBundleIdentifier, "com.google.Chrome")
    expectEqual(BrowserFront.Kind.edge.primaryBundleIdentifier, "com.microsoft.edgemac")
    expect(BrowserFront.Kind.from(bundleID: "com.brave.Browser") == .brave, "brave kind")
    expectEqual(BrowserFront.Kind.brave.appleScriptName, "Brave Browser")
    expect(BrowserFront.Kind.brave.usesAppleScript, "brave uses applescript")
    expect(BrowserFront.Kind.arc.usesAppleScript == false, "arc ax only")
    expect(BrowserFront.Kind.appleScriptCases.contains(.safari), "safari in applescript cases")
    expect(BrowserFront.Kind.appleScriptCases.contains(.arc) == false, "arc not in applescript cases")
    expect(BrowserFront.Kind.chrome.knownBundleIdentifiers.contains("com.google.Chrome.canary"), "chrome includes canary")
    expect(
        AppleScriptBrowser.shouldUseAppleScript(
            kind: .chrome,
            targetPID: 10,
            runningBundleIDs: [10: "com.google.chrome"]
        ),
        "single chrome may applescript"
    )
    expect(
        AppleScriptBrowser.shouldUseAppleScript(
            kind: .chrome,
            targetPID: 10,
            runningBundleIDs: [10: "com.google.chrome", 11: "com.google.chrome"]
        ) == false,
        "two chrome processes skip applescript"
    )
    expect(
        AppleScriptBrowser.shouldUseAppleScript(
            kind: .chrome,
            targetPID: 10,
            runningBundleIDs: [10: "com.google.chrome", 11: "com.google.chrome.canary"]
        ),
        "chrome plus canary still scripts chrome"
    )
    expect(
        AppleScriptBrowser.shouldUseAppleScript(
            kind: .arc,
            targetPID: 12,
            runningBundleIDs: [12: "company.thebrowser.Browser"]
        ) == false,
        "arc never applescript"
    )
    expectEqual(
        BrowserFront.pinned(environmentPID: "44", bundleIDForPID: { _ in "com.google.chrome" })?.pid,
        44
    )
    expectEqual(
        BrowserFront.pinned(environmentPID: "44", bundleIDForPID: { _ in "com.google.chrome" })?.kind,
        .chrome
    )
    expect(BrowserFront.pinned(environmentPID: "abc", bundleIDForPID: { _ in "com.google.chrome" }) == nil, "junk pid")
    expect(BrowserFront.pinned(environmentPID: "44", bundleIDForPID: { _ in "com.apple.finder" }) == nil, "non browser pid")
    expect(BrowserFront.pinned(environmentPID: nil, bundleIDForPID: { _ in "com.google.chrome" }) == nil, "no pin")
    expect(URLSessionFetcher.userAgent.contains("Safari"), "browser user agent")
    expect(BrowserFront.Kind.from(bundleID: "org.mozilla.firefox") == .firefox, "firefox kind")
    let arc = BrowserFront.resolve(
        frontmostBundle: "company.thebrowser.Browser",
        frontmostPID: 55,
        selfBundle: "local.dropagent",
        windows: []
    )
    expect(arc?.kind == .arc, "arc kind")
    expectEqual(BrowserFront.Kind.arc.primaryBundleIdentifier, "company.thebrowser.Browser")
    expectEqual(AccessibilityPage.httpURL(from: "https://example.com")?.host, "example.com")
    expectEqual(AccessibilityPage.httpURL(from: "http://localhost/a")?.scheme, "http")
    expect(AccessibilityPage.httpURL(from: "file:///tmp/x") == nil, "reject file url")
    expect(AccessibilityPage.existingFileURL(from: "https://example.com") == nil, "http is not a local file")
    expect(AccessibilityPage.httpURL(from: "not a url") == nil, "reject junk")
    expectEqual(AccessibilityPage.httpURL(from: URL(string: "https://example.org")!)?.host, "example.org")
    expectEqual(AccessibilityPage.httpURL(from: "Example Domain — https://example.com/page")?.host, "example.com")
    expect(AccessibilityPage.windowScore(subrole: "AXStandardWindow") > AccessibilityPage.windowScore(subrole: "AXUnknown"), "standard chrome window before sheets")
    expect(AccessibilityPage.windowScore(subrole: "AXStandardWindow") > AccessibilityPage.windowScore(subrole: "AXDialog"), "standard before dialog")
    expect(AccessibilityPage.roleRank("AXWebArea") > AccessibilityPage.roleRank("AXGroup"), "web area before group")
    expect(AccessibilityPage.roleRank("AXWebArea") > AccessibilityPage.roleRank("AXButton"), "web area before button")
    expectEqual(AccessibilityPage.childVisitOrder(roles: ["AXButton", "AXWebArea", "AXGroup"]), [1, 2, 0])
    expect(AccessibilityPage.resolveTrusted(processFlag: true, apiEnabled: false), "process flag is enough")
    expect(AccessibilityPage.resolveTrusted(processFlag: false, apiEnabled: true), "live AX read is enough when the process flag lags")
    expect(AccessibilityPage.resolveTrusted(processFlag: false, apiEnabled: false) == false, "do not fake accessibility trust")
    let axStart = Date()
    _ = AccessibilityPage.read(pid: ProcessInfo.processInfo.processIdentifier)
    expect(Date().timeIntervalSince(axStart) < 3, "AX read of self does not hang")
}

private func frontFiles() async throws {
    expectEqual(FrontFiles.classify(bundleID: "com.apple.finder", selfBundle: "local.dropagent"), .finder)
    expectEqual(FrontFiles.classify(bundleID: "com.apple.Safari", selfBundle: "local.dropagent"), .browser)
    expectEqual(FrontFiles.classify(bundleID: "com.google.chrome", selfBundle: "local.dropagent"), .browser)
    expectEqual(FrontFiles.classify(bundleID: "local.dropagent", selfBundle: "local.dropagent"), .self)
    expectEqual(FrontFiles.classify(bundleID: "com.microsoft.VSCode", selfBundle: "local.dropagent"), .other)

    func expectFail(_ result: Result<Void, FrontFileFailure>, _ expected: FrontFileFailure) {
        if case .failure(let actual) = result {
            expectEqual(actual, expected)
        } else {
            fail("expected \(expected)")
        }
    }
    func expectOK(_ result: Result<Void, FrontFileFailure>) {
        if case .failure(let actual) = result {
            fail("expected success, got \(actual)")
        }
    }
    expectFail(FrontFiles.decide(kind: .browser, axTrusted: true, finderAllowed: true), .browser)
    expectFail(FrontFiles.decide(kind: .self, axTrusted: true, finderAllowed: true), .selfApp)
    expectFail(FrontFiles.decide(kind: .finder, axTrusted: true, finderAllowed: false), .needFinderAutomation)
    expectFail(FrontFiles.decide(kind: .other, axTrusted: false, finderAllowed: true), .needAccessibility)
    expectOK(FrontFiles.decide(kind: .other, axTrusted: true, finderAllowed: false))
    expectOK(FrontFiles.decide(kind: .finder, axTrusted: false, finderAllowed: true))

    let root = try tempDir()
    let first = root.appendingPathComponent("a.pdf")
    let second = root.appendingPathComponent("b.md")
    try Data("a".utf8).write(to: first)
    try Data("b".utf8).write(to: second)
    let firstURL = first.standardizedFileURL
    let secondURL = second.standardizedFileURL

    expectEqual(FrontFiles.paths(fromText: first.path), [firstURL])
    expectEqual(FrontFiles.paths(fromText: "\(first.path)\n\(second.path)"), [firstURL, secondURL])
    expectEqual(FrontFiles.paths(fromText: "\"\(first.path)\""), [firstURL])
    expect(FrontFiles.paths(fromText: "\(first.path)\nnot-a-file").isEmpty, "mixed text is not files")
    expect(FrontFiles.paths(fromText: "vscode-remote://host\(first.path)").isEmpty, "reject remote")
    expect(FrontFiles.paths(fromText: "relative.pdf").isEmpty, "reject relative")
    expectEqual(FrontFiles.paths(fromText: firstURL.absoluteString), [firstURL])
    expectEqual(AccessibilityPage.existingFileURL(from: firstURL.absoluteString), firstURL)

    let finder = await FrontFiles.resolve(
        kind: .finder,
        axTrusted: true,
        finderAllowed: true,
        finderURLs: { [firstURL] },
        copiedURLs: { [secondURL] },
        documentURLs: { [secondURL] }
    )
    expectEqual(finder, .success(FrontFileRead(urls: [firstURL], source: .finder)))

    let emptyFinder = await FrontFiles.resolve(
        kind: .finder,
        axTrusted: true,
        finderAllowed: true,
        finderURLs: { [] },
        copiedURLs: { [secondURL] },
        documentURLs: { [secondURL] }
    )
    expectEqual(emptyFinder, .failure(.emptyFinder))

    let copied = await FrontFiles.resolve(
        kind: .other,
        axTrusted: true,
        finderAllowed: true,
        finderURLs: { [firstURL] },
        copiedURLs: { [firstURL, secondURL] },
        documentURLs: { [secondURL] }
    )
    expectEqual(copied, .success(FrontFileRead(urls: [firstURL, secondURL], source: .copy)))

    let document = await FrontFiles.resolve(
        kind: .other,
        axTrusted: true,
        finderAllowed: true,
        finderURLs: { [] },
        copiedURLs: { [] },
        documentURLs: { [firstURL] }
    )
    expectEqual(document, .success(FrontFileRead(urls: [firstURL], source: .document)))

    let emptyOther = await FrontFiles.resolve(
        kind: .other,
        axTrusted: true,
        finderAllowed: true,
        finderURLs: { [] },
        copiedURLs: { [] },
        documentURLs: { [] }
    )
    expectEqual(emptyOther, .failure(.empty))

    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.clearContents()
    board.setString("keep-me", forType: .string)
    let copiedPaths = await FrontFiles.copyFileURLs(pid: 0, pasteboard: board, postCopy: { _ in
        board.clearContents()
        board.setString(first.path, forType: .string)
    })
    expectEqual(copiedPaths, [firstURL])
    expectEqual(board.string(forType: .string), "keep-me")
}

private func captureRecovery() throws {
    let safari = BrowserFront(kind: .safari, pid: 9)
    expectEqual(CaptureRecovery.decision(target: nil, axTrusted: false, automationAllowed: false), .stop(message: CaptureRecovery.noBrowser, offerPrivacySettings: false))
    expectEqual(CaptureRecovery.decision(target: safari, axTrusted: false, automationAllowed: false), .stop(message: CaptureRecovery.needAccessibility, offerPrivacySettings: true))
    expectEqual(CaptureRecovery.decision(target: safari, axTrusted: true, automationAllowed: false), .proceed)
    expectEqual(CaptureRecovery.decision(target: safari, axTrusted: false, automationAllowed: true), .proceed)

    let noPage = CaptureRecovery.failure(target: nil, axTrusted: false, automationAllowed: false)
    expectEqual(noPage.message, CaptureRecovery.noBrowser)
    expect(noPage.offerPrivacySettings == false, "no browser does not send user to privacy")
    expect(CaptureRecovery.noBrowser.contains("Edge"), "edge in no-browser copy")
    expect(CaptureRecovery.noBrowserHotKey.contains("⌃⌥W"), "hotkey variant names capture key")
    expect(CaptureRecovery.noBrowserHotKey.contains("Edge"), "hotkey variant names edge")
    expect(!CaptureRecovery.noBrowser.contains("⌃⌥W"), "kernel capture copy does not assume hotkey")
    expect(!CaptureRecovery.noBrowser.contains("⌃⌥D"), "kernel capture copy does not assume toggle hotkey")

    let ax = CaptureRecovery.failure(target: safari, axTrusted: false, automationAllowed: false)
    expectEqual(ax.message, CaptureRecovery.needAccessibilityRetry)
    expect(ax.offerPrivacySettings, "ax retry offers privacy")

    let auto = CaptureRecovery.failure(target: safari, axTrusted: true, automationAllowed: false)
    expect(auto.message.contains("Safari"), "automation names safari")
    expect(auto.offerPrivacySettings, "automation offers privacy")

    let brave = CaptureRecovery.failure(target: BrowserFront(kind: .brave, pid: 8), axTrusted: true, automationAllowed: false)
    expect(brave.message.contains("Brave"), "brave copy")
    expect(brave.offerPrivacySettings, "brave automation offers privacy")

    let arc = CaptureRecovery.failure(target: BrowserFront(kind: .arc, pid: 3), axTrusted: true, automationAllowed: false)
    expect(arc.message.contains("Arc"), "arc copy")
    expect(arc.offerPrivacySettings == false, "arc does not send user to automation")

    let none = PageAdmit.decide(token: .none)
    expect(none.proceed == false, "explicit none does not proceed")
    expectEqual(none.message, PageAdmitCopy.noBrowser)
    expect(none.offerPrivacySettings == false, "explicit none does not send user to privacy")
    expectEqual(PageAdmitCopy.needAccessibility, CaptureRecovery.needAccessibility)
}

private func automationAccess() async throws {
    // Exercise the production worker from MainActor with an actual blocking operation.
    // A watchdog releases the gate if a regression blocks MainActor, so the test fails rather than hangs.
    let gate = DispatchSemaphore(value: 0)
    let started = DispatchSemaphore(value: 0)
    let watchdog = DispatchWorkItem { gate.signal() }
    DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: watchdog)
    let operation = Task { @MainActor in
        await PermissionWork.run {
            let offMain = !Thread.isMainThread
            started.signal()
            gate.wait()
            return offMain
        }
    }
    let began = await withCheckedContinuation { continuation in
        DispatchQueue.global().async {
            continuation.resume(returning: started.wait(timeout: .now() + 4) == .success)
        }
    }
    let heartbeatStart = Date()
    await MainActor.run { _ = gate.signal() }
    let elapsed = Date().timeIntervalSince(heartbeatStart)
    let offMain = await operation.value
    watchdog.cancel()
    expect(began && offMain, "permission request executes off main thread")
    expect(elapsed < 1, "main actor remains responsive while permission request blocks")

    let missing = "local.dropagent.missing.\(UUID().uuidString)"
    let start = Date()
    let allowed = AutomationAccess.isAllowed(bundleIdentifier: missing)
    expect(allowed == false, "unknown bundle is not automatable")
    expect(Date().timeIntervalSince(start) < 2, "automation probe does not hang")

    let requestStart = Date()
    let requested = await AutomationAccess.requestIfNeededOffMain(bundleIdentifier: missing)
    expect(requested != .allowed, "missing bundle is not allowed after request")
    expect(Date().timeIntervalSince(requestStart) < 2, "automation request of missing bundle does not hang")

    expectEqual(AutomationAccess.state(from: noErr), .allowed)
    expectEqual(AutomationAccess.state(from: OSStatus(errAEEventNotPermitted)), .denied)
    expectEqual(AutomationAccess.state(from: OSStatus(errAEEventWouldRequireUserConsent)), .notDetermined)
    expectEqual(AutomationAccess.state(from: OSStatus(-600)), .unavailable)
    expectEqual(AutomationAccess.silentState(.denied), .denied)
    expectEqual(AutomationAccess.silentState(.notDetermined), .notDetermined)
    expectEqual(AutomationAccess.silentState(.allowed), .allowed)
    expectEqual(AutomationAccess.silentState(.unavailable), .unavailable)

    let chromeRunning = NSWorkspace.shared.runningApplications.contains {
        $0.activationPolicy == .regular && $0.bundleIdentifier == "com.google.Chrome"
    }
    if chromeRunning {
        expectEqual(
            AutomationAccess.resolvedBundleIdentifier("com.google.chrome"),
            "com.google.Chrome"
        )
    }

    guard checkFrontBrowser else { return }
    let scriptStart = Date()
    do {
        _ = try AppleScriptBrowser(allowAppleScript: true).frontPage(of: nil)
    } catch {
        expect(error is CaptureError, "frontPage fails with CaptureError when it cannot read")
    }
    expect(Date().timeIntervalSince(scriptStart) < 8, "AppleScript frontPage does not hang")
}

private func capturePermissions() throws {
    let safariOnly = CapturePermissions.status(
        accessibilityTrusted: true,
        installedBundleIDs: ["com.apple.Safari"],
        runningBundleIDs: ["com.apple.Safari"],
        stateForBundle: { _ in .notDetermined }
    )
    expectEqual(safariOnly.browsers.map(\.kind), [.safari])
    expect(safariOnly.browsers.contains { $0.kind == .chrome } == false, "uninstalled chrome is omitted")
    expect(safariOnly.captureReady == false, "undetermined safari is not capture ready")

    let mixed = CapturePermissions.status(
        accessibilityTrusted: true,
        installedBundleIDs: ["com.apple.Safari", "com.google.chrome"],
        runningBundleIDs: ["com.apple.Safari", "com.google.chrome"],
        stateForBundle: { id in
            id.lowercased().contains("safari") ? .allowed : .notDetermined
        }
    )
    expect(mixed.captureReady, "one allowed browser is enough")
    expect(mixed.browsers.contains { $0.kind == .chrome && $0.allowed == false }, "chrome still listed")

    let withArc = CapturePermissions.status(
        accessibilityTrusted: true,
        installedBundleIDs: ["com.apple.Safari", "company.thebrowser.Browser"],
        runningBundleIDs: ["company.thebrowser.Browser"],
        stateForBundle: { _ in .allowed }
    )
    expect(withArc.browsers.contains { $0.kind == .arc } == false, "arc is not an automation row")
    expect(withArc.browsers.contains { $0.kind == .safari }, "safari still listed")

    let ready = CapturePermissions.status(
        accessibilityTrusted: true,
        installedBundleIDs: ["com.apple.Safari", "com.google.chrome"],
        runningBundleIDs: ["com.google.chrome"],
        stateForBundle: { _ in .allowed }
    )
    expectEqual(ready.browsers.map(\.kind), [.safari, .chrome])
    expect(ready.captureReady, "trusted ax and allowed browsers are capture ready")

    let canary = CapturePermissions.status(
        accessibilityTrusted: true,
        installedBundleIDs: ["com.google.chrome.canary"],
        runningBundleIDs: ["com.google.chrome.canary"],
        stateForBundle: { $0 == "com.google.chrome.canary" ? .denied : .unavailable }
    )
    expectEqual(canary.browsers.count, 1)
    expectEqual(canary.browsers[0].kind, .chrome)
    expectEqual(canary.browsers[0].bundleIdentifier, "com.google.chrome.canary")
    expectEqual(canary.browsers[0].state, .denied)

    let closedDenied = CapturePermissions.status(
        accessibilityTrusted: true,
        installedBundleIDs: ["com.google.chrome"],
        runningBundleIDs: [],
        stateForBundle: { _ in .denied }
    )
    expectEqual(closedDenied.browsers.count, 1)
    expectEqual(closedDenied.browsers[0].running, false)
    expectEqual(closedDenied.browsers[0].state, .unavailable)
    expect(closedDenied.browsers[0].allowed == false, "closed chrome is not capture ready")

    let liveCase = CapturePermissions.status(
        accessibilityTrusted: true,
        installedBundleIDs: ["com.google.chrome"],
        runningBundleIDs: ["com.google.Chrome"],
        stateForBundle: { $0 == "com.google.Chrome" ? .denied : .unavailable }
    )
    expectEqual(liveCase.browsers.count, 1)
    expectEqual(liveCase.browsers[0].bundleIdentifier, "com.google.Chrome")
    expect(liveCase.browsers[0].running, "live chrome stays running")
    expectEqual(liveCase.browsers[0].state, .denied)
    expectEqual(
        CapturePermissions.pickBundle(
            kind: .chrome,
            preferred: ["com.google.Chrome"],
            fallback: ["com.google.chrome"]
        ),
        "com.google.Chrome"
    )

    let wrapped = PageAdmit.setupStatus(ready)
    expect(wrapped.captureReady, "page admit setup mirrors capture ready")
    expectEqual(wrapped.browsers.map(\.displayName), ["Safari", "Google Chrome"])

    let noneTarget = PageAdmit.privacyTarget(token: .none)
    expect(noneTarget == nil, "explicit none has no privacy target")
}

private func ingest() throws {
    let root = try tempDir()
    let shelf = ShelfStore(fileURL: root.appendingPathComponent("shelf.json"))
    let capture = CaptureService(browser: FailBrowser(), fetcher: FailFetch(), snapshot: FailSnap())
    let ingest = IngestService(shelf: shelf, inboxRoot: root.appendingPathComponent("Inbox"), capture: capture)

    let original = root.appendingPathComponent("doc.pdf")
    let bytes = Data("pdf-bytes".utf8)
    try bytes.write(to: original)
    let result = ingest.admit(urls: [original])
    expect(result.failures.isEmpty, "pdf admit failures")
    let item = result.admitted[0]
    expectEqual(item.kind, .pdf)
    expectEqual(item.sourceURL.path, original.path)
    expect(item.parts[0].url.path != original.path, "inbox copy")
    expectEqual(try Data(contentsOf: item.parts[0].url), bytes)
    expect(item.sourceChecksum != nil, "checksum")
    expectEqual(item.status, .idle)

    let missing = ingest.admit(urls: [URL(fileURLWithPath: "/tmp/dropagent-missing-\(UUID().uuidString).pdf")])
    expect(missing.admitted.isEmpty, "missing admitted")
    expectEqual(missing.failures.first?.error, .missingSource)

    let md = root.appendingPathComponent("note.md")
    try Data("# hi".utf8).write(to: md)
    let partial = ingest.admit(urls: [md, URL(fileURLWithPath: "/tmp/missing-\(UUID().uuidString).pdf")])
    expectEqual(partial.admitted.count, 1)
    expectEqual(partial.failures.count, 1)

    let url = URL(string: "https://example.com/a")!
    let urlAdmit = ingest.admit(urls: [url])
    expectEqual(urlAdmit.admitted.first?.kind, .web)
    expectEqual(urlAdmit.admitted.first?.parts.first?.name, "url.txt")
    expectEqual(urlAdmit.admitted.first?.event, IngestService.pageCapturePendingEvent)
    expectEqual(urlAdmit.admitted.first?.status, .idle)
    expectEqual(urlAdmit.pageCaptureIDs, urlAdmit.admitted.map(\.id))
    let quietURL = ingest.admit(urls: [url], capturePages: false)
    expectEqual(quietURL.admitted.first?.kind, .url)
    expectEqual(quietURL.admitted.first?.parts.first?.name, "link.txt")
    expect(quietURL.pageCaptureIDs.isEmpty, "tui url is not captured")

    let clip = try ingest.admitClipboard(MemoryClipboard(payload: .text("渠道折扣收到 9%")))
    expectEqual(clip.first?.kind, .clip)

    let clipURL = try ingest.admitClipboard(MemoryClipboard(payload: .text("https://dropoverapp.com")))
    expectEqual(clipURL.first?.kind, .web)
    expectEqual(clipURL.first?.parts.first?.name, "url.txt")
    let quietClip = try ingest.admitClipboard(MemoryClipboard(payload: .text("https://dropoverapp.com")), capturePages: false)
    expectEqual(quietClip.first?.kind, .url)
    expectEqual(quietClip.first?.parts.first?.name, "link.txt")

    do {
        _ = try ingest.admitClipboard(MemoryClipboard(payload: .empty))
        fail("empty clipboard")
    } catch let error as IngestError {
        expectEqual(error, .emptyClipboard)
    }

    let real = root.appendingPathComponent("real.txt")
    try Data("x".utf8).write(to: real)
    let link = root.appendingPathComponent("link.txt")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
    expectEqual(ingest.admit(urls: [link]).failures.first?.error, .symlinkRejected)

    let webloc = root.appendingPathComponent("Example.webloc")
    let plist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <plist version="1.0">
    <dict>
      <key>URL</key>
      <string>https://example.com/page</string>
    </dict>
    </plist>
    """
    try Data(plist.utf8).write(to: webloc)
    let fromWebloc = ingest.admit(urls: [webloc]).admitted.first
    expectEqual(fromWebloc?.kind, .web)
    expectEqual(fromWebloc?.sourceURL.absoluteString, "https://example.com/page")
    expectEqual(fromWebloc?.parts.first?.name, "url.txt")
    expectEqual(
        try String(contentsOf: fromWebloc!.parts[0].url, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
        "https://example.com/page"
    )
    expectEqual(fromWebloc?.event, IngestService.pageCapturePendingEvent)
    let quietWebloc = ingest.admit(urls: [webloc], capturePages: false).admitted.first
    expectEqual(quietWebloc?.kind, .url)
    expectEqual(quietWebloc?.parts.first?.name, "link.txt")

    let junkWebloc = root.appendingPathComponent("bad.webloc")
    try Data("not a plist".utf8).write(to: junkWebloc)
    let junk = ingest.admit(urls: [junkWebloc]).admitted.first
    expectEqual(junk?.kind, .file)
    expectEqual(junk?.title, "bad.webloc")
    expectEqual(junk?.displayTag, "FILE")

    let png = try ingest.admitImageData(Data([0x89, 0x50, 0x4E, 0x47]))
    expectEqual(png.kind, .image)
    expectEqual(png.parts[0].name, "clipboard.png")
    expectEqual(png.displayTag, "PNG")

    let jpegFile = root.appendingPathComponent("shot.jpg")
    try Data("jpeg-bytes".utf8).write(to: jpegFile)
    let jpegItem = ingest.admit(urls: [jpegFile]).admitted.first
    expectEqual(jpegItem?.kind, .image)
    expectEqual(jpegItem?.displayTag, "JPG")

    let heicFile = root.appendingPathComponent("photo.heic")
    try Data("heic-bytes".utf8).write(to: heicFile)
    let heicItem = ingest.admit(urls: [heicFile]).admitted.first
    expectEqual(heicItem?.kind, .image)
    expectEqual(heicItem?.displayTag, "HEIC")

    let bundle = root.appendingPathComponent("bundle", isDirectory: true)
    try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
    try Data("inside".utf8).write(to: bundle.appendingPathComponent("a.txt"))
    let folderItem = ingest.admit(urls: [bundle]).admitted.first
    expectEqual(folderItem?.kind, .folder)
    expectEqual(folderItem?.status, .idle)
    expect(folderItem?.parts.first?.url.path != bundle.path, "folder copied")

    let zipFile = root.appendingPathComponent("archive.zip")
    try Data("PK".utf8).write(to: zipFile)
    let zipItem = ingest.admit(urls: [zipFile]).admitted.first
    expectEqual(zipItem?.kind, .file)
    expectEqual(zipItem?.displayTag, "ZIP")
    expectEqual(zipItem?.kind.word, "文件")
    expect(!RecipeCatalog.spec(.summarize).acceptedKinds.contains(.file), "summarize no generic file")
    expect(!RecipeCatalog.spec(.translate).acceptedKinds.contains(.file), "translate no generic file")
    expect(RecipeCatalog.spec(.brief).acceptedKinds.contains(.file), "brief takes files")
    expectEqual(RecipeCatalog.spec(.imageText).acceptedKinds, [.image])
    expectEqual(RecipeCatalog.spec(.imageText).outputFileName, "ocr.md")
    expectEqual(RecipeCatalog.spec(.imageText).requiresAgent, false)
    expectEqual(RecipeCatalog.spec(.imageText).needsNetwork, false)
    expectEqual(RecipeCatalog.spec(.pdfText).acceptedKinds, [.pdf])
    expectEqual(RecipeCatalog.spec(.pdfText).outputFileName, "pdf.md")
    expectEqual(RecipeCatalog.spec(.pdfText).requiresAgent, false)
    expectEqual(RecipeCatalog.spec(.pdfText).needsNetwork, false)
    expectEqual(JobOutputName.markdown(originalTitle: "报价.pdf", action: "抽付款日"), "报价-抽付款日.md")
    expectEqual(JobOutputName.markdown(originalTitle: "a/b:c.md", action: "总结"), "b-c-总结.md")
    expectEqual(RecipeID.fromStored("shortcut:abc"), .shortcut)
    expectEqual(RecipeID.shortcutStoredID("shortcut:abc"), "abc")
    expectEqual(RecipeCatalog.spec(.shortcut).requiresAgent, true)

    let rtfFile = root.appendingPathComponent("note.rtf")
    try Data("{\\rtf1 hello}".utf8).write(to: rtfFile)
    let rtfItem = ingest.admit(urls: [rtfFile]).admitted.first
    expectEqual(rtfItem?.kind, .file)
    expectEqual(rtfItem?.displayTag, "RTF")
    expectEqual(rtfItem?.kind.word, "文件")

    let htmlFile = root.appendingPathComponent("page.html")
    try Data("<html><p>Hi</p></html>".utf8).write(to: htmlFile)
    let htmlItem = ingest.admit(urls: [htmlFile]).admitted.first
    expectEqual(htmlItem?.kind, .file)
    expectEqual(htmlItem?.displayTag, "HTML")
    expectEqual(htmlItem?.kind.word, "文件")

    let swiftFile = root.appendingPathComponent("main.swift")
    try Data("let x = *star*\n".utf8).write(to: swiftFile)
    let swiftItem = ingest.admit(urls: [swiftFile]).admitted.first
    expectEqual(swiftItem?.kind, .markdown)
    expectEqual(swiftItem?.displayTag, "SWIFT")
    expectEqual(swiftItem?.kind.word, "文稿")

    let yamlFile = root.appendingPathComponent("config.yaml")
    try Data("name: drop\n".utf8).write(to: yamlFile)
    let yamlItem = ingest.admit(urls: [yamlFile]).admitted.first
    expectEqual(yamlItem?.kind, .markdown)
    expectEqual(yamlItem?.displayTag, "YAML")

    let noteFile = root.appendingPathComponent("note.md")
    try Data("# Hi\n".utf8).write(to: noteFile)
    let noteItem = ingest.admit(urls: [noteFile]).admitted.first
    expectEqual(noteItem?.kind, .markdown)
    expectEqual(noteItem?.displayTag, "MD")
}

private func folderListing() throws {
    let root = try tempDir()
    let folder = root.appendingPathComponent("pack", isDirectory: true)
    let nested = folder.appendingPathComponent("sub", isDirectory: true)
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    try Data("# notes\n".utf8).write(to: folder.appendingPathComponent("notes.md"))
    try Data("inner\n".utf8).write(to: nested.appendingPathComponent("inner.txt"))
    let outside = root.appendingPathComponent("secret.txt")
    try Data("nope\n".utf8).write(to: outside)
    let link = folder.appendingPathComponent("escape.txt")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

    let kids = FolderListing.children(of: folder, stayingInside: folder)
    expectEqual(kids.map(\.name), ["sub", "notes.md"])
    expect(kids[0].isDirectory, "sub is directory")
    expect(kids[1].isDirectory == false, "notes is file")
    expectEqual(FolderListing.firstFile(in: folder, stayingInside: folder)?.lastPathComponent ?? "", "notes.md")
    expect(FolderListing.contains(folder, root: folder), "folder contains itself")
    expect(FolderListing.contains(nested, root: folder), "nested inside")
    expect(FolderListing.contains(outside, root: folder) == false, "outside stays out")
    expect(FolderListing.children(of: outside, stayingInside: folder).isEmpty, "do not list outside")
}

private func stageEdit() throws {
    let root = try tempDir()
    let inbox = root.appendingPathComponent("Inbox")
    let jobs = root.appendingPathComponent("Jobs")
    let shelf = ShelfStore(fileURL: root.appendingPathComponent("shelf.json"))
    let ingest = IngestService(
        shelf: shelf,
        inboxRoot: inbox,
        capture: CaptureService(browser: FailBrowser(), fetcher: FailFetch(), snapshot: FailSnap())
    )

    let original = root.appendingPathComponent("note.md")
    try Data("# keep\n".utf8).write(to: original)
    let note = ingest.admit(urls: [original]).admitted[0]
    let copy = StageEdit.editableURL(note, inboxRoot: inbox, jobsRoot: jobs)
    expect(copy != nil, "markdown copy is editable")
    expect(copy?.path != original.path, "editable url is not the original")
    try StageEdit.write("# edited\n", to: copy!, inboxRoot: inbox, jobsRoot: jobs)
    expectEqual(try String(contentsOf: original, encoding: .utf8), "# keep\n")
    expectEqual(try String(contentsOf: copy!, encoding: .utf8), "# edited\n")
    do {
        try StageEdit.write("nope", to: original, inboxRoot: inbox, jobsRoot: jobs)
        fail("write original")
    } catch let error as StageEditError {
        expectEqual(error, .notOwned)
    }

    let emptyFile = root.appendingPathComponent("empty.md")
    try Data().write(to: emptyFile)
    let empty = ingest.admit(urls: [emptyFile]).admitted[0]
    let emptyCopy = StageEdit.editableURL(empty, inboxRoot: inbox, jobsRoot: jobs)
    expect(emptyCopy != nil, "empty markdown is editable")
    try StageEdit.write("now it has words", to: emptyCopy!, inboxRoot: inbox, jobsRoot: jobs)
    expectEqual(try String(contentsOf: emptyCopy!, encoding: .utf8), "now it has words")
    expectEqual(try Data(contentsOf: emptyFile), Data())

    let clip = try ingest.admitClipboard(MemoryClipboard(payload: .text("剪贴板原文")))
    let clipURL = StageEdit.editableURL(clip[0], inboxRoot: inbox, jobsRoot: jobs)
    expect(clipURL != nil, "clip is editable")
    try StageEdit.write("剪贴板改过", to: clipURL!, inboxRoot: inbox, jobsRoot: jobs)
    expectEqual(try String(contentsOf: clipURL!, encoding: .utf8), "剪贴板改过")

    let jsonFile = root.appendingPathComponent("data.json")
    try Data("{\"a\":1}".utf8).write(to: jsonFile)
    let json = ingest.admit(urls: [jsonFile]).admitted[0]
    expect(StageEdit.editableURL(json, inboxRoot: inbox, jobsRoot: jobs) != nil, "json is editable")

    let swiftFile = root.appendingPathComponent("Main.swift")
    try Data("let x = 1\n".utf8).write(to: swiftFile)
    let swift = ingest.admit(urls: [swiftFile]).admitted[0]
    expect(StageEdit.editableURL(swift, inboxRoot: inbox, jobsRoot: jobs) != nil, "swift is editable")

    var running = note
    running.status = .running
    expect(StageEdit.editableURL(running, inboxRoot: inbox, jobsRoot: jobs) == nil, "running locked")
    var confirm = note
    confirm.status = .confirm
    expect(StageEdit.editableURL(confirm, inboxRoot: inbox, jobsRoot: jobs) == nil, "confirm locked")

    let pdf = root.appendingPathComponent("doc.pdf")
    try Data("pdf-bytes".utf8).write(to: pdf)
    let pdfItem = ingest.admit(urls: [pdf]).admitted[0]
    expect(StageEdit.editableURL(pdfItem, inboxRoot: inbox, jobsRoot: jobs) == nil, "pdf read-only")

    let png = try ingest.admitImageData(Data([0x89, 0x50, 0x4E, 0x47]))
    expect(StageEdit.editableURL(png, inboxRoot: inbox, jobsRoot: jobs) == nil, "image read-only")

    let folder = root.appendingPathComponent("bundle", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("inside".utf8).write(to: folder.appendingPathComponent("a.txt"))
    let folderItem = ingest.admit(urls: [folder]).admitted[0]
    expect(StageEdit.editableURL(folderItem, inboxRoot: inbox, jobsRoot: jobs) == nil, "folder read-only")

    let htmlFile = root.appendingPathComponent("page.html")
    try Data("<p>hi</p>".utf8).write(to: htmlFile)
    let html = ingest.admit(urls: [htmlFile]).admitted[0]
    expect(StageEdit.editableURL(html, inboxRoot: inbox, jobsRoot: jobs) == nil, "html read-only")
    if let htmlPart = html.parts.first {
        do {
            try StageEdit.write("x", to: htmlPart.url, inboxRoot: inbox, jobsRoot: jobs)
            fail("write html")
        } catch let error as StageEditError {
            expectEqual(error, .notText)
        }
    }

    let link = ingest.admit(urls: [URL(string: "https://example.com/a")!], capturePages: false).admitted[0]
    expect(StageEdit.editableURL(link, inboxRoot: inbox, jobsRoot: jobs) == nil, "url read-only")

    let web = ingest.admit(urls: [URL(string: "https://example.com/b")!]).admitted[0]
    expect(StageEdit.editableURL(web, inboxRoot: inbox, jobsRoot: jobs) == nil, "web stub without page.md")
    let webFolder = web.parts[0].url.deletingLastPathComponent()
    let page = webFolder.appendingPathComponent("page.md")
    try Data("page body".utf8).write(to: page)
    var withPage = web
    withPage.parts.append(ItemPart(name: "page.md", url: page))
    let pageURL = StageEdit.editableURL(withPage, inboxRoot: inbox, jobsRoot: jobs)
    expectEqual(pageURL?.lastPathComponent, "page.md")
    expect(StageEdit.editableURL(withPage, inboxRoot: inbox, jobsRoot: jobs)?.lastPathComponent != "url.txt", "do not edit url.txt")

    let outputDir = jobs.appendingPathComponent("job-1/output", isDirectory: true)
    try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
    let summary = outputDir.appendingPathComponent("summary.md")
    try Data("old summary".utf8).write(to: summary)
    let result = ResultRecord(
        sourceItemIDs: [note.id],
        recipe: "总结文件",
        title: "summary.md",
        kind: .markdown,
        output: summary
    ).takeawayItem()
    expectEqual(StageEdit.editableURL(result, inboxRoot: inbox, jobsRoot: jobs), summary)
    try StageEdit.write("new summary", to: summary, inboxRoot: inbox, jobsRoot: jobs)
    expectEqual(try String(contentsOf: summary, encoding: .utf8), "new summary")

    let outside = root.appendingPathComponent("outside.md")
    try Data("secret".utf8).write(to: outside)
    let planted = Item(
        kind: .markdown,
        title: "outside.md",
        sourceURL: outside,
        parts: [ItemPart(name: "outside.md", url: outside)],
        output: outside
    )
    expect(StageEdit.editableURL(planted, inboxRoot: inbox, jobsRoot: jobs) == nil, "output outside jobs is not editable")

    let nul = root.appendingPathComponent("binary.txt")
    try Data([0x61, 0x00, 0x62]).write(to: nul)
    let binary = ingest.admit(urls: [nul]).admitted[0]
    expect(StageEdit.editableURL(binary, inboxRoot: inbox, jobsRoot: jobs) == nil, "nul text is not editable")

    StageEdit.schedule("from debounce", to: copy!, inboxRoot: inbox, jobsRoot: jobs)
    StageEdit.flush()
    expectEqual(try String(contentsOf: copy!, encoding: .utf8), "from debounce")
    expectEqual(try String(contentsOf: original, encoding: .utf8), "# keep\n")
}

private func ingestDropURLCapture() async throws {
    let root = try tempDir()
    let failedShelf = ShelfStore(fileURL: root.appendingPathComponent("fail-shelf.json"))
    let failed = IngestService(
        shelf: failedShelf,
        inboxRoot: root.appendingPathComponent("FailInbox"),
        capture: CaptureService(
            browser: FailBrowser(),
            fetcher: FailFetch(),
            snapshot: FailSnap(),
            pageSnapshot: NullPageSnapshot()
        )
    )
    let url = URL(string: "https://example.com/dropped")!
    let stub = failed.admit(urls: [url])
    expectEqual(stub.admitted.first?.kind, .web)
    expectEqual(stub.admitted.first?.event, IngestService.pageCapturePendingEvent)
    expectEqual(stub.admitted.first?.parts.map(\.name), ["url.txt"])
    expectEqual(stub.admitted.first?.status, .idle)
    expectEqual(stub.pageCaptureIDs.count, 1)
    await failed.captureDroppedPages(ids: stub.pageCaptureIDs)
    let afterFail = failedShelf.item(id: stub.admitted[0].id)
    expectEqual(afterFail?.kind, .web)
    expect(afterFail?.event.contains("正文没拉下来") == true, "network failure labeled")
    expect(afterFail?.parts.contains { $0.name == "page.md" } == false, "no fake markdown")
    expect(afterFail?.parts.contains { $0.name == "url.txt" } == true, "url kept")

    let okRoot = try tempDir()
    let okShelf = ShelfStore(fileURL: okRoot.appendingPathComponent("ok-shelf.json"))
    let ok = IngestService(
        shelf: okShelf,
        inboxRoot: okRoot.appendingPathComponent("OkInbox"),
        capture: CaptureService(
            browser: FailBrowser(),
            fetcher: StubFetcher(result: .success(Data(
                "<html><head><title>Example Domain</title></head><p>Hi from drop</p></html>".utf8
            ))),
            snapshot: FailSnap(),
            pageSnapshot: StubPageSnapshot(data: Data([0x89, 0x50, 0x4E, 0x47]))
        )
    )
    let admitted = ok.admit(urls: [url])
    await ok.captureDroppedPages(ids: admitted.pageCaptureIDs)
    let filled = okShelf.item(id: admitted.admitted[0].id)
    expectEqual(filled?.kind, .web)
    expectEqual(filled?.title, "Example Domain")
    expectEqual(filled?.event, "")
    expect(filled?.parts.contains { $0.name == "page.md" } == true, "page.md written")
    expect(filled?.parts.contains { $0.name == "snapshot.png" } == true, "snapshot written")
    let md = filled?.parts.first { $0.name == "page.md" }.flatMap { try? String(contentsOf: $0.url, encoding: .utf8) } ?? ""
    expect(md.contains("Hi from drop"), "markdown body")
    guard let page = filled,
          let body = page.parts.first(where: { $0.name == "page.md" })?.url,
          let photo = page.parts.first(where: { $0.name == "snapshot.png" })?.url else {
        fail("missing retry fixtures")
        return
    }
    let edited = Data("Edited in the workbench 437".utf8)
    try edited.write(to: body)
    try FileManager.default.removeItem(at: photo)
    try okShelf.patch(id: page.id) { draft in
        draft.title = "Edited title"
        draft.event = IngestService.pageCapturePendingEvent
        draft.parts.removeAll { $0.name == "snapshot.png" }
    }
    await ok.captureDroppedPages(ids: [page.id])
    let repaired = okShelf.item(id: page.id)
    expectEqual(repaired?.title, "Edited title", "screenshot retry changed page title")
    expectEqual(repaired?.parts.map(\.name), ["url.txt", "page.md", "snapshot.png"])
    expectEqual(try Data(contentsOf: body), edited, "screenshot retry overwrote edited Markdown")
    expectEqual(try Data(contentsOf: photo), Data([0x89, 0x50, 0x4E, 0x47]))
    let firstShot = Data("initial browser snapshot".utf8)
    try firstShot.write(to: photo)
    try FileManager.default.removeItem(at: body)
    try okShelf.patch(id: page.id) { draft in
        draft.event = IngestService.pageCapturePendingEvent
        draft.parts.removeAll { $0.name == "page.md" }
    }
    await ok.captureDroppedPages(ids: [page.id])
    expectEqual(try Data(contentsOf: photo), firstShot, "body retry overwrote the original snapshot")
    expectEqual(try String(contentsOf: body, encoding: .utf8), md)
    expectEqual(okShelf.items().count, 1, "retry created duplicate materials")
    try edited.write(to: body)
    await ok.captureDroppedPages(ids: [page.id])
    expectEqual(try Data(contentsOf: body), edited, "stale capture replay rewrote the page")
}

private func ingestPasteboard() throws {
    let root = try tempDir()
    let shelf = ShelfStore(fileURL: root.appendingPathComponent("shelf.json"))
    let ingest = IngestService(
        shelf: shelf,
        inboxRoot: root.appendingPathComponent("Inbox"),
        capture: CaptureService(browser: FailBrowser(), fetcher: FailFetch(), snapshot: FailSnap())
    )
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.clearContents()
    expectEqual(ClipboardPayload.from(pasteboard: board), .empty)
    expect(ingest.admitPasteboard(board).admitted.isEmpty, "empty pasteboard drop")
    expect(ingest.admitPasteboard(board).failures.isEmpty, "empty pasteboard drop has no failure")

    let original = root.appendingPathComponent("doc.pdf")
    let bytes = Data("pdf-bytes".utf8)
    try bytes.write(to: original)
    expect(board.writeObjects([original as NSURL]), "write file")
    guard case .files(let urls) = ClipboardPayload.from(pasteboard: board) else {
        fail("file pasteboard")
        return
    }
    expectEqual(urls.map { $0.resolvingSymlinksInPath().path }, [original.resolvingSymlinksInPath().path])
    let namesBoard = NSPasteboard.withUniqueName()
    defer { namesBoard.releaseGlobally() }
    namesBoard.clearContents()
    namesBoard.setPropertyList([original.path], forType: NSPasteboard.PasteboardType("NSFilenamesPboardType"))
    guard case .files(let named) = ClipboardPayload.from(pasteboard: namesBoard) else {
        fail("filenames pasteboard")
        return
    }
    expectEqual(named.map { $0.resolvingSymlinksInPath().path }, [original.resolvingSymlinksInPath().path])
    let admitted = ingest.admit(urls: urls)
    expectEqual(admitted.admitted.first?.kind, .pdf)
    expectEqual(try Data(contentsOf: original), bytes)

    board.clearContents()
    let link = URL(string: "https://example.com/a")!
    expect(board.writeObjects([link as NSURL]), "write url")
    guard case .text(let text) = ClipboardPayload.from(pasteboard: board) else {
        fail("url pasteboard")
        return
    }
    expectEqual(text, "https://example.com/a")
    let fromBoard = try ingest.admitClipboard(PasteboardClipboard(board))
    expectEqual(fromBoard.first?.kind, .web)
    expectEqual(fromBoard.first?.sourceURL.absoluteString, "https://example.com/a")
    expectEqual(fromBoard.first?.parts.first?.name, "url.txt")

    board.clearContents()
    let multiline = "  https://example.invalid/review\nPrivate notes stay in the material  \n"
    board.setString(multiline, forType: .string)
    expectEqual(ClipboardPayload.from(pasteboard: board), .text(multiline), "a link and body must not become a network request")
    let staged = ingest.admitPayload(ClipboardPayload.from(pasteboard: board))
    expect(staged.pageCaptureIDs.isEmpty, "queued a request for a clipboard note")
    let note = staged.admitted
    expectEqual(note.first?.kind, .clip)
    expectEqual(try note.first?.parts.first.map { try Data(contentsOf: $0.url) }, Data(multiline.utf8), "plain text whitespace changed")
    board.clearContents()
    let long = "  " + String(repeating: "很", count: ClipDraft.maxTextBytes / 3 + 1) + " tail-739\n"
    board.setString(long, forType: .string)
    let direct = try ingest.admitClipboard(PasteboardClipboard(board))
    expect(ClipDraft(kind: .text, title: "oversize", text: long) == nil, "truncated text archived as if complete")
    expect(ClipDraft(kind: .text, title: "boundary", text: String(repeating: "x", count: ClipDraft.maxTextBytes)) != nil,
           "exact clipboard limit must still fit")
    expect((direct.first?.title.utf8.count ?? .max) < 1024, "entire long note persisted as title")
    expect(try direct.first?.parts.first.map { try Data(contentsOf: $0.url) } == Data(long.utf8), "direct long paste changed the body")
    board.clearContents()
    board.setString("渠道折扣收到 9%", forType: .string)
    expectEqual(ClipboardPayload.from(pasteboard: board), .text("渠道折扣收到 9%"))
    let clip = try ingest.admitClipboard(PasteboardClipboard(board))
    expectEqual(clip.first?.kind, .clip)
    expectEqual(clip.first?.title, "渠道折扣收到 9%")
    expectEqual(IngestService.clipTitle(from: "标题行\n正文第二行"), "标题行")
    expectEqual(IngestService.clipTitle(from: "   \n正文"), "正文")

    board.clearContents()
    expectEqual(PasteboardClipboard(board).read(), .empty)

    let rich = NSAttributedString(string: "从备忘录来的口径")
    let rtf = try rich.data(
        from: NSRange(location: 0, length: rich.length),
        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
    )
    expectEqual(ClipboardPayload.plainText(fromRTF: rtf), Optional("从备忘录来的口径"))
    board.declareTypes([.rtf], owner: nil)
    board.setData(rtf, forType: .rtf)
    board.setString("", forType: .string)
    guard case .text(let rtfText) = ClipboardPayload.from(pasteboard: board) else {
        fail("rtf pasteboard")
        return
    }
    expectEqual(rtfText, "从备忘录来的口径")
    let fromRTF = try ingest.admitClipboard(PasteboardClipboard(board))
    expectEqual(fromRTF.first?.kind, .clip)

    board.clearContents()
    let picture = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
        NSColor.red.setFill()
        rect.fill()
        return true
    }
    expect(board.writeObjects([picture]), "write image")
    guard case .image(let png) = ClipboardPayload.from(pasteboard: board) else {
        fail("image pasteboard")
        return
    }
    expect(png.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), "image is png")
    let shot = try ingest.admitClipboard(PasteboardClipboard(board))
    expectEqual(shot.first?.kind, .image)
    expectEqual(shot.first?.parts.first?.name, "clipboard.png")

    board.clearContents()
    let titlesType = NSPasteboard.PasteboardType("WebURLsWithTitlesPboardType")
    board.declareTypes([titlesType], owner: nil)
    board.setPropertyList(
        [["https://example.com/tab"], ["Example Domain"]],
        forType: titlesType
    )
    guard case .text(let tabText) = ClipboardPayload.from(pasteboard: board) else {
        fail("web titles pasteboard")
        return
    }
    expectEqual(tabText, "https://example.com/tab")
    let fromTab = try ingest.admitClipboard(PasteboardClipboard(board))
    expectEqual(fromTab.first?.kind, .web)
    expectEqual(fromTab.first?.sourceURL.absoluteString, "https://example.com/tab")

    board.clearContents()
    let missing = URL(fileURLWithPath: "/tmp/dropagent-no-such-\(UUID().uuidString).webloc")
    let tab = URL(string: "https://example.com/tab")!
    expect(board.writeObjects([missing as NSURL, tab as NSURL]), "write phantom webloc plus url")
    guard case .text(let mixed) = ClipboardPayload.from(pasteboard: board) else {
        fail("tab pasteboard prefers http")
        return
    }
    expectEqual(mixed, "https://example.com/tab")

    board.clearContents()
    expect(board.writeObjects([missing as NSURL]), "write missing file")
    expectEqual(ClipboardPayload.from(pasteboard: board), .empty)

    board.clearContents()
    board.declareTypes([.URL], owner: nil)
    board.setData(Data("https://example.com/data".utf8), forType: .URL)
    guard case .text(let fromData) = ClipboardPayload.from(pasteboard: board) else {
        fail("url data pasteboard")
        return
    }
    expectEqual(fromData, "https://example.com/data")

    board.clearContents()
    let bookmarkType = NSPasteboard.PasteboardType("org.chromium.bookmark-dictionary-list")
    board.declareTypes([bookmarkType], owner: nil)
    board.setPropertyList(
        [["URL": "https://example.com/bookmark", "Title": "Bookmark"]],
        forType: bookmarkType
    )
    guard case .text(let fromBookmark) = ClipboardPayload.from(pasteboard: board) else {
        fail("chromium bookmark pasteboard")
        return
    }
    expectEqual(fromBookmark, "https://example.com/bookmark")

    board.clearContents()
    expect(ClipboardPayload.hasDragCargo(board) == false, "empty board is not drag cargo")
    board.setString("hello", forType: .string)
    expect(ClipboardPayload.hasDragCargo(board), "text is drag cargo")
    board.clearContents()
    let dummy = NSPasteboard.PasteboardType("org.chromium.drag-dummy-type")
    board.declareTypes([dummy, NSPasteboard.PasteboardType("public.item")], owner: nil)
    board.setString("", forType: dummy)
    expect(ClipboardPayload.hasDragCargo(board) == false, "dummy item types are not drag cargo")
    board.clearContents()
    let promised = NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-url")
    board.declareTypes([promised], owner: nil)
    expect(ClipboardPayload.hasDragCargo(board), "promised file is drag cargo")
}

private func ingestDropProvider() async throws {
    let root = try tempDir()
    let shelf = ShelfStore(fileURL: root.appendingPathComponent("shelf.json"))
    let ingest = IngestService(
        shelf: shelf,
        inboxRoot: root.appendingPathComponent("Inbox"),
        capture: CaptureService(browser: FailBrowser(), fetcher: FailFetch(), snapshot: FailSnap())
    )
    let note = "  https://example.invalid/report\nDo not upload these comments.  \n"
    let textDrop = await ingest.admitProviders([NSItemProvider(object: note as NSString)])
    expect(textDrop.pageCaptureIDs.isEmpty, "queued a request for dropped text")
    expectEqual(textDrop.admitted.first?.kind, .clip)
    expectEqual(try textDrop.admitted.first?.parts.first.map { try Data(contentsOf: $0.url) }, Data(note.utf8))
    let original = root.appendingPathComponent("drop.pdf")
    let bytes = Data("%PDF-1.4 dropped".utf8)
    try bytes.write(to: original)
    let before = digest(original)
    guard let provider = NSItemProvider(contentsOf: original) else {
        fail("NSItemProvider for pdf")
        return
    }
    let result = await ingest.admitProviders([provider])
    expect(result.failures.isEmpty, "drop failures")
    guard let item = result.admitted.first else {
        fail("drop admitted none")
        return
    }
    expectEqual(item.kind, .pdf)
    expectEqual(item.status, .idle)
    expectEqual(digest(original), before, "drop left original")
    expect(item.parts[0].url.path != original.path, "drop copied to inbox")
    expectEqual(try Data(contentsOf: item.parts[0].url), bytes)

    let promised = NSItemProvider()
    promised.registerFileRepresentation(forTypeIdentifier: UTType.pdf.identifier, fileOptions: [], visibility: .all) { completion in
        completion(original, false, nil)
        return nil
    }
    let multi = await ingest.admitProviders([promised, NSItemProvider(object: "meeting notes" as NSString)], selecting: false)
    expectEqual(multi.admitted.count, 2, "file promise and text both arrived")
    expectEqual(shelf.selection, [item.id], "a slow provider changed a newer selection")
    if let file = multi.admitted.first(where: { $0.kind == .pdf }), let url = file.parts.first?.url {
        expectEqual(try Data(contentsOf: url), bytes, "receiver lost promised file after callback")
        expect(file.sourceURL == url && file.sourceChecksum == nil, "promised file depends on temporary provider path")
    } else { fail("missing promised PDF") }

    let heicProvider = NSItemProvider()
    let heicBytes = Data("not-a-real-heic".utf8)
    heicProvider.registerDataRepresentation(forTypeIdentifier: UTType.heic.identifier, visibility: .all) { completion in
        completion(heicBytes, nil)
        return nil
    }
    let heicDrop = await ingest.admitProviders([heicProvider])
    expectEqual(heicDrop.admitted.first?.kind, .image)
    let linkRoot = try tempDir()
    let linkShelf = ShelfStore(fileURL: linkRoot.appendingPathComponent("shelf.json"))
    let links = IngestService(shelf: linkShelf, inboxRoot: linkRoot.appendingPathComponent("Inbox"))
    let urls = [URL(string: "https://one.example/report?id=1")!, URL(string: "https://two.example/report?id=2")!]
    let multiple = await links.admitProviders(urls.map { NSItemProvider(object: $0 as NSURL) }, capturePages: false)
    expectEqual(multiple.admitted.count, 2, "URLs sharing a path must not be deduplicated across hosts")

}

private func architectureAcceptance() async throws {
    let root = try tempDir()
    let original = root.appendingPathComponent("keep.pdf")
    try Data("pdf-bytes".utf8).write(to: original)
    let shelf = ShelfStore(fileURL: root.appendingPathComponent("shelf.json"))
    let ingest = IngestService(
        shelf: shelf,
        inboxRoot: root.appendingPathComponent("Inbox"),
        capture: CaptureService(browser: FailBrowser(), fetcher: FailFetch(), snapshot: FailSnap())
    )
    let admitted = ingest.admit(urls: [original])
    expectEqual(admitted.admitted.first?.status, .idle)
    expectEqual(try Data(contentsOf: original), Data("pdf-bytes".utf8))

    let none = FakeAgent(presence: .none)
    do {
        _ = try TUIService(shelf: shelf, agent: none, inboxRoot: root.appendingPathComponent("TUIInbox"))
            .send(itemIDs: [admitted.admitted[0].id], text: "hi")
        fail("tui should require agent")
    } catch let error as TUIError {
        expectEqual(error, .noAgent)
    }
    expectEqual(shelf.items().first?.status, .idle)

    do {
        _ = try await JobService(shelf: shelf, agent: none, jobsRoot: root.appendingPathComponent("Jobs"))
            .start(itemIDs: [admitted.admitted[0].id], recipe: .summarize)
        fail("job should require agent")
    } catch let error as JobError {
        expectEqual(error, .noAgent)
    }
    expectEqual(shelf.items().first?.status, .idle)
    expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Jobs").path), "no job dir")
}

private struct StubExecutor: CodexExecuting {
    var sandbox = true
    func supportsWorkspaceSandbox(at executable: URL) -> Bool { sandbox }
    func exec(executable: URL, request: AgentRunRequest, onEvent: (@Sendable (AgentEvent) -> Void)?) async throws -> AgentRunResult {
        try "ok".write(to: request.outputFile, atomically: true, encoding: .utf8)
        return AgentRunResult(exitCode: 0, events: [], lastMessage: "ok")
    }
    func cancel() {}
}

private func agent() throws {
    let service = AgentService(runner: StubExecutor())
    let unknown = AgentPresence.codex(path: URL(fileURLWithPath: "/opt/homebrew/bin/codex"), isolation: .unknown)
    expectEqual(service.isolationCopy(for: unknown), "未确认工作区限制，仍在副本目录跑")
    expectEqual(IsolationShown.unconfirmed.spokenFact, service.isolationCopy(for: unknown))
    expectEqual(service.isolationCopy(for: AgentPresence.none), "未发现 Agent")
    let workspace = AgentPresence.codex(path: URL(fileURLWithPath: "/opt/homebrew/bin/codex"), isolation: .workspace)
    expect(service.isolationCopy(for: workspace).contains("Workspace Sandbox"), "workspace copy")
    expectEqual(IsolationShown.workspace.spokenFact, service.isolationCopy(for: workspace))
    expect(!service.isolationCopy(for: workspace).contains("完全看不到"), "no overclaim")

    let grokUnknown = AgentPresence.grok(path: URL(fileURLWithPath: "/opt/homebrew/bin/grok"), isolation: .unknown)
    expectEqual(service.isolationCopy(for: grokUnknown), "未确认工作区限制，仍在副本目录跑")
    expect(!service.isolationCopy(for: grokUnknown).contains("Workspace"), "grok no workspace")
    let grokTUI = AgentPresence.grok(path: URL(fileURLWithPath: "/opt/homebrew/bin/grok"), isolation: .tui)
    expectEqual(service.isolationCopy(for: grokTUI), "在终端执行，不是副本沙箱")
    expectEqual(IsolationShown.tui.spokenFact, service.isolationCopy(for: grokTUI))
    expectEqual(IsolationGrade.tui.spokenFact, service.isolationCopy(for: grokTUI))
    expectEqual(IsolationShown.none.spokenFact, nil)

    let request = AgentRunRequest(
        workdir: URL(fileURLWithPath: "/tmp/work"),
        promptFile: URL(fileURLWithPath: "/tmp/prompt.txt"),
        outputFile: URL(fileURLWithPath: "/tmp/out.md"),
        isolation: .workspace
    )
    let grokHelp = """
      --cwd <CWD>
      --prompt-file <PATH>
      --output-format <OUTPUT_FORMAT>
  -p, --single <PROMPT>
      --always-approve
      --permission-mode bypassPermissions
"""
    expect(HeadlessCLI.canRunJob(engine: .grok, help: grokHelp), "grok job")
    expect(!HeadlessCLI.canRunJob(engine: .grok, help: "Grok Build TUI"), "grok tui only")
    expect(HeadlessCLI.canRunJob(engine: .claude, help: "use -p/--print for non-interactive"), "claude job")
    expect(HeadlessCLI.canRunJob(engine: .codex, help: "Commands:\n  exec              Run Codex non-interactively"), "codex job")
    expect(!HeadlessCLI.canRunJob(engine: .codex, help: "Auto-approve all tool executions"), "executions is not exec")
    expect(HeadlessCLI.canRunJob(engine: .gemini, help: "  --prompt <prompt>"), "gemini job")
    let grokArgs = HeadlessCLI.arguments(engine: .grok, help: grokHelp, request: request, prompt: "hello")
    expect(grokArgs.contains("--prompt-file"), "grok prompt file")
    expect(grokArgs.contains("--cwd"), "grok cwd")
    expect(!grokArgs.contains("--always-approve"), "grok no always-approve")
    expect(!grokArgs.contains("bypassPermissions"), "grok no bypass")
    let claudeArgs = HeadlessCLI.arguments(
        engine: .claude,
        help: "-p, --print\n--output-format\n--add-dir\n--dangerously-skip-permissions",
        request: request,
        prompt: "hello"
    )
    expect(claudeArgs.contains("--print"), "claude print")
    expect(claudeArgs.last == "hello" && !claudeArgs.contains("--add-dir"), "variadic directory option swallowed the Claude prompt")
    expect(!claudeArgs.contains("--dangerously-skip-permissions"), "claude no skip")
    let geminiArgs = HeadlessCLI.arguments(engine: .gemini, help: "--prompt <prompt>", request: request, prompt: "hello")
    expect(geminiArgs.contains("--prompt"), "gemini prompt flag")
    expect(!HeadlessCLI.canRunJob(engine: .gemini, help: ""), "gemini empty")

    let root = try tempDir()
    let binary = try plantHelpBinary(in: root, name: "codex", help: "Commands:\n  exec              Run Codex non-interactively\n")
    let found = AgentService(
        runner: StubExecutor(sandbox: true),
        settings: AgentSettings(executableOverride: binary.path),
        fileManager: FixtureFileManager(),
        pathEnvironment: "/does/not/exist",
        home: root
    )
    expectEqual(found.discover(settings: AgentSettings(executableOverride: binary.path)), .codex(path: binary, isolation: .workspace))

    let missing = AgentService(runner: StubExecutor(), fileManager: FixtureFileManager(), pathEnvironment: "/empty", home: URL(fileURLWithPath: "/tmp/no-home-\(UUID().uuidString)"))
    expectEqual(missing.discover(settings: AgentSettings()), AgentPresence.none)

    let args = CodexCLI.execArguments(request: request, prompt: "hello")
    expect(args.contains("--ephemeral"), "ephemeral")
    expect(args.contains("--ignore-user-config"), "ignore config")
    expect(args.contains("workspace-write"), "sandbox")
    expectEqual(args.last, "hello")
    expect(!args.contains("--dangerously-bypass-approvals-and-sandbox"), "no bypass")
    expect(!args.contains("--always-approve"), "exec no always-approve")
    expect(!args.contains("bypassPermissions"), "exec no bypassPermissions")
    expect(!args.contains("--dangerously-skip-permissions"), "exec no skip permissions")
    expect(!args.contains("sandbox_workspace_write.network_access=true"), "summarize stays offline")
    let networked = AgentRunRequest(
        workdir: URL(fileURLWithPath: "/tmp/work"),
        promptFile: URL(fileURLWithPath: "/tmp/prompt.txt"),
        outputFile: URL(fileURLWithPath: "/tmp/out.md"),
        isolation: .workspace,
        network: true
    )
    let netArgs = CodexCLI.execArguments(request: networked, prompt: "hello")
    expect(netArgs.contains("-c"), "network config flag")
    expect(netArgs.contains("sandbox_workspace_write.network_access=true"), "translate may use network")
    expect(!netArgs.contains("--dangerously-bypass-approvals-and-sandbox"), "network still sandboxed")
    let recipeEnv = CodexCLI.recipeEnvironment(executable: URL(fileURLWithPath: "/usr/local/bin/codex"))
    expect(recipeEnv["CODEX_HOME"] == nil, "recipe does not inherit CODEX_HOME")
    expectEqual(recipeEnv["HOME"], FileManager.default.homeDirectoryForCurrentUser.path)
    let printEnv = InteractiveLaunch.processEnvironmentMap(
        executable: URL(fileURLWithPath: "/usr/local/bin/grok")
    )
    expect(printEnv["PATH"]?.contains("/usr/local/bin") == true, "printcli path has binary dir")
    expect(printEnv["PATH"]?.contains(".local/bin") == true, "printcli path has local bin")
    expect(printEnv["TERM"] == "xterm-256color", "printcli term")

    let session = try found.ensureInteractiveSession()
    expectEqual(session.executable, binary)
    expect(session.environment.contains { $0.hasPrefix("PATH=") && $0.contains(binary.deletingLastPathComponent().path) }, "tui path")
    expect(session.environment.contains { $0.hasPrefix("TERM=") }, "tui term")

    let decoded = try JSONDecoder().decode(AgentSettings.self, from: Data(#"{"executableOverride":"/opt/codex"}"#.utf8))
    expectEqual(decoded.executableOverride, "/opt/codex")
    expectEqual(decoded.tuiEngine, .auto)
    let oldCLI = try JSONDecoder().decode(AgentSettings.self, from: Data(#"{"tuiEngine":"llm"}"#.utf8))
    expectEqual(oldCLI.tuiEngine, .auto)
    let oldChat = try JSONDecoder().decode(AgentSettings.self, from: Data(#"{"tuiEngine":"aichat"}"#.utf8))
    expectEqual(oldChat.tuiEngine, .auto)

    let bothRoot = try tempDir()
    let grokBin = try plantHelpBinary(
        in: bothRoot,
        name: "grok",
        help: "      --cwd <CWD>\n      --prompt-file <PATH>\n  -p, --single <PROMPT>\n      --output-format\n"
    )
    let claudeBin = try plantHelpBinary(
        in: bothRoot,
        name: "claude",
        help: "Claude Code - use -p/--print for non-interactive output\n"
    )
    _ = try plantHelpBinary(
        in: bothRoot,
        name: "codex",
        help: "Commands:\n  exec              Run Codex non-interactively\n"
    )
    let mixed = AgentService(
        runner: StubExecutor(sandbox: true),
        settings: AgentSettings(),
        fileManager: FixtureFileManager(),
        pathEnvironment: bothRoot.path,
        home: bothRoot
    )
    let autoTUI = mixed.tuiPresence(settings: AgentSettings(tuiEngine: .auto))
    expectEqual(autoTUI.engine, .grok)
    expectEqual(autoTUI.executable, grokBin)
    expectEqual(mixed.recipePresence(settings: AgentSettings()).engine, .grok)
    let forced = mixed.tuiPresence(settings: AgentSettings(tuiEngine: .codex))
    expectEqual(forced.engine, .codex)
    let claudeTUI = mixed.tuiPresence(settings: AgentSettings(tuiEngine: .claude))
    expectEqual(claudeTUI.executable, claudeBin)
    let missingGemini = mixed.tuiPresence(settings: AgentSettings(tuiEngine: .gemini))
    expectEqual(missingGemini, AgentPresence.none)
    let names = mixed.installedEngines(settings: AgentSettings()).compactMap(\.engine)
    expect(names.contains(.grok) && names.contains(.claude) && names.contains(.codex), "installed three")
    expect(!names.contains(.gemini), "gemini absent")

    let grokOnlyRoot = try tempDir()
    let grokOnlyBin = grokOnlyRoot.appendingPathComponent("grok")
    try Data("#!/bin/sh\n".utf8).write(to: grokOnlyBin)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: grokOnlyBin.path)
    let grokOnly = AgentService(
        runner: StubExecutor(sandbox: true),
        settings: AgentSettings(),
        fileManager: FixtureFileManager(),
        pathEnvironment: grokOnlyRoot.path,
        home: grokOnlyRoot
    )
    expectEqual(grokOnly.tuiPresence(settings: AgentSettings()).engine, .grok)
    expectEqual(grokOnly.recipePresence(settings: AgentSettings()), .none)

    let grokJobRoot = try tempDir()
    let grokJobBin = try plantHelpBinary(
        in: grokJobRoot,
        name: "grok",
        help: "      --prompt-file <PATH>\n  -p, --single <PROMPT>\n"
    )
    let grokJobAgent = AgentService(
        runner: StubExecutor(sandbox: true),
        settings: AgentSettings(),
        fileManager: FixtureFileManager(),
        pathEnvironment: grokJobRoot.path,
        home: grokJobRoot
    )
    expectEqual(grokJobAgent.tuiPresence(settings: AgentSettings()).engine, .grok)
    expectEqual(grokJobAgent.recipePresence(settings: AgentSettings()), .grok(path: grokJobBin, isolation: .unknown))
    expectEqual(grokJobAgent.tuiPresence(settings: AgentSettings(tuiEngine: .claude)), .none)

    let claudeForced = mixed.recipePresence(settings: AgentSettings(tuiEngine: .claude))
    expectEqual(claudeForced.engine, .claude)
    expectEqual(claudeForced.isolation, .unknown)

    expectEqual(AgentEngine.identified(binaryName: "agent", help: "Grok Build TUI", path: "/Users/me/.grok/bin/agent"), .grok)
    expectEqual(AgentEngine.identified(binaryName: "cursor-agent", help: "Cursor Agent\n  -p, --print", path: "/usr/local/bin/cursor-agent"), .cursor)
    expectEqual(AgentEngine.identified(binaryName: "agent", help: "Grok Build TUI", path: "/opt/bin/agent"), .grok)
    expectEqual(AgentEngine.identified(binaryName: "agent", help: "Cursor CLI --print", path: "/Users/me/.local/bin/agent"), .cursor)
    expectEqual(AgentEngine.identified(binaryName: "kimi", help: ""), .kimi)
    expectEqual(AgentEngine.identified(binaryName: "kimi-code", help: ""), .kimi)
    expectEqual(AgentEngine.identified(binaryName: "codebuddy", help: ""), .codebuddy)
    expectEqual(AgentEngine.identified(binaryName: "cbc", help: ""), .codebuddy)
    expectEqual(AgentEngine.identified(binaryName: "qwen", help: "Qwen Code\nConnect Kimi as a provider"), .qwen)
    expectEqual(CLICommand.posixQuote("it's"), "'it'\\''s'")

    let extraRoot = try tempDir()
    let extraHome = extraRoot.appendingPathComponent("home", isDirectory: true)
    let grokAgentDir = extraHome.appendingPathComponent(".grok/bin", isDirectory: true)
    try FileManager.default.createDirectory(at: grokAgentDir, withIntermediateDirectories: true)
    _ = try plantHelpBinary(in: grokAgentDir, name: "agent", help: "Grok Build TUI\n")
    let grokInExtra = try plantHelpBinary(
        in: extraRoot,
        name: "grok",
        help: "      --prompt-file <PATH>\n  -p, --single <PROMPT>\n"
    )
    let opencodeBin = try plantHelpBinary(
        in: extraRoot,
        name: "opencode",
        help: """
        opencode [project]
              --prompt
              --auto
        Commands:
          run [message..]
              --dir
        """
    )
    let cursorBin = try plantHelpBinary(
        in: extraRoot,
        name: "cursor-agent",
        help: "Cursor Agent\n  -p, --print\n  --force\n  --yolo\n"
    )
    let extra = AgentService(
        runner: StubExecutor(sandbox: true),
        settings: AgentSettings(),
        fileManager: FixtureFileManager(),
        pathEnvironment: extraRoot.path,
        home: extraHome
    )
    expectEqual(extra.tuiPresence(settings: AgentSettings()).engine, .grok)
    expectEqual(extra.tuiPresence(settings: AgentSettings(tuiEngine: .opencode)).executable, opencodeBin)
    expectEqual(extra.recipePresence(settings: AgentSettings(tuiEngine: .opencode)).engine, .opencode)
    expectEqual(extra.tuiPresence(settings: AgentSettings(tuiEngine: .cursor)).executable, cursorBin)
    expectEqual(extra.recipePresence(settings: AgentSettings(tuiEngine: .cursor)).engine, .cursor)
    expectEqual(extra.tuiPresence(settings: AgentSettings(tuiEngine: .grok)).executable, grokInExtra)
    let opencodeArgs = HeadlessCLI.arguments(
        engine: .opencode,
        help: "run [message..]\n--dir\n--auto",
        request: request,
        prompt: "hello"
    )
    expectEqual(opencodeArgs.first, "run")
    expect(opencodeArgs.contains("--dir"), "opencode dir")
    expect(opencodeArgs.contains("hello"), "opencode prompt")
    expect(!opencodeArgs.contains("--auto"), "opencode no auto")
    let cursorArgs = HeadlessCLI.arguments(
        engine: .cursor,
        help: "-p, --print\n--yolo\n--force",
        request: request,
        prompt: "hello"
    )
    expect(cursorArgs.contains("--print") || cursorArgs.contains("-p"), "cursor print")
    expect(!cursorArgs.contains("--yolo"), "cursor no yolo")
    expect(!cursorArgs.contains("--force"), "cursor no force")

    let customBin = try plantHelpBinary(in: extraRoot, name: "my-agent", help: "just a tui\n")
    let custom = CustomRuntime(id: "c1", title: "Mine", executable: customBin.path, kind: .tui)
    let customSettings = AgentSettings(customRuntimes: [custom], selectedCustomID: "c1")
    let customPresence = extra.tuiPresence(settings: customSettings)
    expectEqual(customPresence.runtimeKey, "custom:c1")
    expectEqual(customPresence.shortTitle, "Mine")
    expectEqual(customPresence.executable, customBin)
    expect(extra.installedEngines(settings: customSettings).contains { $0.runtimeKey == "custom:c1" }, "custom listed")

    let kimiBin = try plantHelpBinary(in: extraRoot, name: "kimi", help: "  -p, --prompt <prompt>\n")
    let codebuddyBin = try plantHelpBinary(in: extraRoot, name: "codebuddy", help: "  -p, --print\n  --dangerously-skip-permissions\n")
    let qwenBin = try plantHelpBinary(in: extraRoot, name: "qwen", help: "  -p, --prompt <prompt>\n  --yolo\n")
    expectEqual(extra.tuiPresence(settings: AgentSettings()).engine, .grok)
    expectEqual(extra.tuiPresence(settings: AgentSettings(tuiEngine: .kimi)).executable, kimiBin)
    expectEqual(extra.recipePresence(settings: AgentSettings(tuiEngine: .kimi)).engine, .kimi)
    expectEqual(extra.tuiPresence(settings: AgentSettings(tuiEngine: .codebuddy)).executable, codebuddyBin)
    expectEqual(extra.recipePresence(settings: AgentSettings(tuiEngine: .codebuddy)).engine, .codebuddy)
    expectEqual(extra.tuiPresence(settings: AgentSettings(tuiEngine: .qwen)).executable, qwenBin)
    expectEqual(extra.recipePresence(settings: AgentSettings(tuiEngine: .qwen)).engine, .qwen)
    let kimiJob = HeadlessCLI.arguments(
        engine: .kimi,
        help: "  -p, --prompt <prompt>\n  --yolo\n",
        request: request,
        prompt: "hello"
    )
    expect(kimiJob.contains("--prompt") || kimiJob.contains("-p"), "kimi prompt")
    expect(!kimiJob.contains("--yolo"), "kimi no yolo")
    let codebuddyJob = HeadlessCLI.arguments(
        engine: .codebuddy,
        help: "  -p, --print\n  --dangerously-skip-permissions\n",
        request: request,
        prompt: "hello"
    )
    expect(codebuddyJob.contains("--print") || codebuddyJob.contains("-p"), "codebuddy print")
    expect(!codebuddyJob.contains("--dangerously-skip-permissions"), "codebuddy no skip")
    let qwenJob = HeadlessCLI.arguments(
        engine: .qwen,
        help: "  -p, --prompt <prompt>\n  --yolo\n",
        request: request,
        prompt: "hello"
    )
    expect(qwenJob.contains("--prompt") || qwenJob.contains("-p"), "qwen prompt")
    expect(!qwenJob.contains("--yolo"), "qwen no yolo")
    expectEqual(
        HeadlessCLI.arguments(
            presence: .custom(id: "cli", title: "LLM", path: customBin, kind: .cli, isolation: .tui),
            help: "",
            request: request,
            prompt: "hello"
        ),
        ["hello"]
    )

    expectEqual(RuntimeCommand.parse("  "), .failure(.empty))
    expectEqual(RuntimeCommand.parse("kimi -p hi"), .failure(.hasArguments))
    expectEqual(RuntimeCommand.parse("  kimi  "), .success("kimi"))
    expectEqual(
        RuntimeCommand.resolve(
            command: "kimi",
            pathEnvironment: extraRoot.path,
            home: extraHome,
            fileManager: FixtureFileManager()
        ),
        kimiBin
    )
    expect(
        RuntimeCommand.resolve(
            command: "missing-runtime",
            pathEnvironment: extraRoot.path,
            home: extraHome,
            fileManager: FixtureFileManager()
        ) == nil,
        "missing command"
    )

    func event(_ json: String) -> String? {
        CodexJSONL.event(from: Data(json.utf8))?.message
    }
    expectEqual(event(#"{"type":"item.started","item":{"type":"command_execution"}}"#), "工具调用")
    expectEqual(event(#"{"type":"thread.started"}"#), "开始运行")
    expectEqual(event(#"{"type":"error"}"#), "失败")
    expectEqual(event(#"{"type":"exec_approval"}"#), "等待授权")
    expectEqual(event(#"{"message":"复制到 input/ 与 work/"}"#), "复制到 input/ 与 work/")
    expect(event(#"{"type":"token_count","count":1}"#) == nil, "skip token noise")
    expect(event(#"{"type":"item.completed","item":{"type":"reasoning"}}"#) == nil, "skip empty completed")
    expectEqual(event(#"{"type":"item.started","item":{"type":"web_search"}}"#), "联网")
    expectEqual(event(#"{"type":"item.started"}"#), "进行中")
    expectEqual(event(#"{"type":"item.completed","item":{"type":"command_execution"}}"#), "工具调用完成")
}

final class FakeAgent: AgentRunning, @unchecked Sendable {
    var settings = AgentSettings()
    var presence: AgentPresence
    var lastRequest: AgentRunRequest?
    var lastPrompt = ""
    var outputText = "这是总结"
    var mutateWorkCopy = false
    var skipOutputFile = false
    var extraWorkFileName: String?
    var extraWorkBody: String?
    var lastMessageOverride: String?
    var failCode: Int32?
    var failEvent: String?
    init(presence: AgentPresence) { self.presence = presence }
    func discover(settings: AgentSettings) -> AgentPresence { presence }
    func isolationCopy(for presence: AgentPresence) -> String { "已请求 Workspace Sandbox，实际限制由执行器提供" }
    func run(_ request: AgentRunRequest, onEvent: (@Sendable (AgentEvent) -> Void)?) async throws -> AgentRunResult {
        lastRequest = request
        lastPrompt = String(decoding: try Data(contentsOf: request.promptFile), as: UTF8.self)
        if mutateWorkCopy {
            let files = try FileManager.default.contentsOfDirectory(at: request.workdir, includingPropertiesForKeys: nil)
            if let first = files.first(where: { !$0.lastPathComponent.hasPrefix(".") }) {
                try Data("mutated-copy".utf8).write(to: first)
            }
        }
        if let failEvent {
            onEvent?(AgentEvent(message: failEvent))
        }
        if let name = extraWorkFileName, let body = extraWorkBody {
            try body.write(to: request.workdir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        if let failCode {
            throw AgentError.failed(failCode)
        }
        if skipOutputFile {
            let message = lastMessageOverride ?? "工具调用完成"
            onEvent?(AgentEvent(message: message))
            return AgentRunResult(exitCode: 0, events: [AgentEvent(message: message)], lastMessage: message)
        }
        try FileManager.default.createDirectory(at: request.outputFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try outputText.write(to: request.outputFile, atomically: true, encoding: .utf8)
        onEvent?(AgentEvent(message: "写入 output/"))
        return AgentRunResult(exitCode: 0, events: [AgentEvent(message: "写入 output/")], lastMessage: outputText)
    }
    func ensureInteractiveSession() throws -> SessionHandle {
        guard let url = presence.executable else { throw AgentError.notFound }
        return SessionHandle(executable: url)
    }
    func cancelCurrent() {}
}

private func printCLIOutput() async throws {
    let root = try tempDir()
    let prompt = root.appendingPathComponent("prompt.txt")
    try Data("test".utf8).write(to: prompt)
    let output = root.appendingPathComponent("answer.md")
    let request = AgentRunRequest(workdir: root, promptFile: prompt, outputFile: output, isolation: .unknown, network: false)
    func script(_ name: String, _ body: String) throws -> URL {
        let file = root.appendingPathComponent(name)
        try Data(("#!/bin/sh\n" + body).utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file
    }
    let cli = PrintCLI()
    do {
        _ = try await cli.run(executable: root.appendingPathComponent("missing-cli"), arguments: ["test"], request: request, onEvent: nil)
        fail("missing CLI must fail launch")
    } catch {
        expect(!FileManager.default.fileExists(atPath: output.path), "launch failure creates no artifact")
    }
    let large = try script("large-output", "head -c 262144 /dev/zero | tr '\\000' x\nhead -c 262144 /dev/zero | tr '\\000' e >&2\n")
    let largeResult = try await cli.run(executable: large, arguments: ["test"], request: request, onEvent: nil)
    expectEqual(largeResult.lastMessage.count, 262144, "stdout and stderr drain without deadlock")
    try FileManager.default.removeItem(at: output)
    let json = try script("json-output", ##"printf '%s' '{"text":"# Finished\nOnly the deliverable.","thought":"private reasoning","usage":{}}'"##)
    let final = try await cli.run(executable: json, arguments: ["--output-format", "json"], request: request, onEvent: nil)
    expectEqual(final.lastMessage, "# Finished\nOnly the deliverable.", "only final text becomes the artifact")
    try FileManager.default.removeItem(at: output)
    let stream = try script("stream-output", ##"printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"Let me read the file."}]}}' '{"type":"result","subtype":"success","is_error":false,"result":"# Final\nThe finished translation."}'"##)
    let streamed = try await cli.run(executable: stream, arguments: ["--output-format", "streaming-messages-json"], request: request, onEvent: nil)
    expectEqual(streamed.lastMessage, "# Final\nThe finished translation.", "stream extracts final result without tool preambles")
    try FileManager.default.removeItem(at: output)
    let failed = try script("failed-output", "printf 'partial output'\nexit 7\n")
    do {
        _ = try await cli.run(executable: failed, arguments: ["test"], request: request, onEvent: nil)
        fail("nonzero CLI exit with stdout must not succeed")
    } catch AgentError.failed(let code) {
        expectEqual(code, 7)
    }
    expect(!FileManager.default.fileExists(atPath: output.path), "failed stdout is not a finished artifact")
    expect(!HeadlessCLI.containsFlag("--prompt-file <path>", "--prompt"), "flags must be whole tokens")
    expect(!HeadlessCLI.containsFlag("--print", "-p"), "long option is not a short flag")
    expectEqual(HeadlessCLI.arguments(engine: .claude, help: "-p <text>", request: request, prompt: "run"),
                ["-p", "run"], "short print mode must pass the actual flag")
    let probe = try script("big-help", "head -c 262144 /dev/zero | tr '\\000' x\nprintf '\\n--prompt-file <FILE>'\n")
    expect(HeadlessCLI.readHelp(at: probe).contains("--prompt-file"), "large help drains before exit")
    // A delayed help reply must not turn a working CLI into a terminal-only entry.
    let cold = try script("cold-start", "sleep 3.3\nprintf '%s\\n' '--print'\n")
    expect(HeadlessCLI.readHelp(at: cold).contains("--print"), "cold capability probe")
    let failedHelp = try script("failed-help", "printf 'error: unsupported --print' >&2\nexit 3\n")
    expect(HeadlessCLI.readHelp(at: failedHelp).isEmpty, "failure text counted as CLI capabilities")
    let warnings = try script("warning", "printf 'Usage: fixture start\\n'\nprintf 'ignoring --print' >&2\n")
    let help = HeadlessCLI.readHelp(at: warnings)
    expect(help.contains("fixture start") && !help.contains("--print"), "stderr warning advertised a disabled flag")
    let tools = try script("sometimes", """
        if [ -f "$0.ready" ]; then
            sleep 9
            printf '%s\\n' '--print'
        fi
        """)
    let fixture = CustomRuntime(id: "temporary", title: "Fixture", executable: tools.path, kind: .tui)
    let selection = AgentSettings(customRuntimes: [fixture], selectedCustomID: fixture.id)
    let detector = AgentService(runner: StubExecutor(), fileManager: FixtureFileManager(), pathEnvironment: root.path, home: root)
    let firstProbe = detector.probe(settings: selection)
    expect(firstProbe.tui.executable == tools && firstProbe.recipe == .none && firstProbe.helpUnavailable,
           "inconclusive probe is not terminal-only confirmation")
    try Data().write(to: tools.appendingPathExtension("ready"))
    let retryProbe = detector.probe(settings: selection, refreshHelp: true)
    expect(retryProbe.tui.executable == tools && retryProbe.recipe.executable == tools && !retryProbe.helpUnavailable,
           "manual retry did not refresh the same binary")
    let noisy = try script("noisy", ##"""
    head -c 262144 /dev/zero | tr '\000' e >&2
    printf '%s\n' '{"type":"turn.completed"}'
    """##)
    let codex = CodexCLI(timeout: 2)
    let noAnswer = try await codex.exec(executable: noisy, request: request, onEvent: nil)
    expect(noAnswer.lastMessage.isEmpty && !FileManager.default.fileExists(atPath: output.path), "Codex progress is never output")
    let noisyFailure = try script("codex-failure", "printf 'partial' > answer.md\nexit 9\n")
    do {
        _ = try await codex.exec(executable: noisyFailure, request: request, onEvent: nil)
        fail("nonzero with output was accepted")
    } catch AgentError.failed(9) {}
    try FileManager.default.removeItem(at: output)
    let stuck = try script("wait-for-input", "exec /bin/sleep 15\n")
    do {
        _ = try await PrintCLI(timeout: 0.25).run(executable: stuck, arguments: ["run"], request: request, onEvent: nil)
        fail("timeout not reported")
    } catch AgentError.timedOut {}
    let task = Task { try await cli.run(executable: stuck, arguments: ["run"], request: request, onEvent: nil) }
    try await Task.sleep(for: .milliseconds(120))
    cli.cancel()
    do {
        _ = try await task.value
        fail("cancellation must not report success")
    } catch AgentError.cancelled {}
    // The launcher may shut down immediately, leaving its worker holding the pipes.
    // The fixture is self-limiting even if cancellation regresses.
    let nested = try script("nested-wait", """
        /bin/sh -c 'trap "" TERM; echo "$$" > worker.pid; exec /bin/sleep 6' &
        wait
        """)
    let worker = root.appendingPathComponent("worker.pid")
    let parent = Task { try await cli.run(executable: nested, arguments: ["run"], request: request, onEvent: nil) }
    var workerPID: Int32?
    for _ in 0..<150 {
        if let raw = try? String(contentsOf: worker, encoding: .utf8),
           let pid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 {
            workerPID = pid
            break
        }
        try await Task.sleep(for: .milliseconds(20))
    }
    cli.cancel()
    do {
        _ = try await parent.value
        fail("cancelled launcher returned success")
    } catch AgentError.cancelled {}
    if let workerPID {
        for _ in 0..<25 where kill(workerPID, 0) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        expect(kill(workerPID, 0) != 0 && errno == ESRCH, "cancelled launcher left a worker alive")
    } else { fail("nested cancellation did not start") }
    let retry = try await cli.run(executable: json, arguments: ["--output-format", "json"], request: request, onEvent: nil)
    expectEqual(retry.lastMessage, final.lastMessage, "the cancelled runner is reusable")
}

private func job() async throws {
    func setup() throws -> (ShelfStore, URL, URL, Item) {
        let root = try tempDir()
        let original = root.appendingPathComponent("source.pdf")
        try Data("original-bytes".utf8).write(to: original)
        let inbox = root.appendingPathComponent("Inbox/item1", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let copy = inbox.appendingPathComponent("source.pdf")
        try FileManager.default.copyItem(at: original, to: copy)
        let shelf = ShelfStore(fileURL: root.appendingPathComponent("shelf.json"))
        let item = try shelf.add(Item(
            kind: .pdf,
            title: "source.pdf",
            sourceURL: original,
            parts: [ItemPart(name: "source.pdf", url: copy)],
            sourceChecksum: digest(original)
        ))
        return (shelf, root.appendingPathComponent("Jobs"), original, item)
    }

    // A failure halfway through preparing a batch must restore every input and permit a retry.
    let preparation = try setup()
    let absent = try preparation.0.add(Item(
        kind: .pdf, title: "missing.pdf", sourceURL: preparation.2,
        parts: [ItemPart(name: "missing.pdf", url: preparation.1.appendingPathComponent("absent.pdf"))]
    ))
    let preparingJob = JobService(shelf: preparation.0, agent: FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace)), jobsRoot: preparation.1)
    do {
        _ = try await preparingJob.start(itemIDs: [preparation.3.id, absent.id], recipe: .summarize)
        fail("missing second material should fail preparation")
    } catch {
        expectEqual(preparation.0.item(id: preparation.3.id)?.status, .idle, "first input restored after preparation failure")
        expectEqual(preparation.0.item(id: absent.id)?.status, .idle, "second input restored after preparation failure")
        expectEqual(preparation.0.results().first?.status, .failed)
        expect(preparation.0.results().first?.output == nil, "preparation failure must not invent output")
        let unfinished = try FileManager.default.contentsOfDirectory(atPath: preparation.1.path)
        expect(unfinished.isEmpty, "partial preparation left a job directory with duplicate inputs")
        expectEqual(try Data(contentsOf: preparation.3.parts[0].url), Data("original-bytes".utf8), "inbox copy survives")
    }
    _ = try await preparingJob.start(itemIDs: [preparation.3.id], recipe: .summarize)
    expectEqual(preparation.0.results().first?.status, .done, "retry works after preparation failure")
    expectEqual(try Data(contentsOf: preparation.2), Data("original-bytes".utf8), "preparation failure preserves original")

    let noneEnv = try setup()
    let noneJob = JobService(shelf: noneEnv.0, agent: FakeAgent(presence: .none), jobsRoot: noneEnv.1)
    do {
        _ = try await noneJob.start(itemIDs: [noneEnv.3.id], recipe: .summarize)
        fail("no agent should throw")
    } catch let error as JobError {
        expectEqual(error, .noAgent)
    }
    expectEqual(noneEnv.0.item(id: noneEnv.3.id)?.status, .idle)

    let grokEnv = try setup()
    let grokAgent = FakeAgent(presence: .grok(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .unknown))
    let grokJob = JobService(shelf: grokEnv.0, agent: grokAgent, jobsRoot: grokEnv.1)
    _ = try await grokJob.start(itemIDs: [grokEnv.3.id], recipe: .summarize)
    expectEqual(try Data(contentsOf: grokEnv.2), Data("original-bytes".utf8))
    expectEqual(grokEnv.0.item(id: grokEnv.3.id)?.status, .idle)
    expectEqual(grokEnv.0.item(id: grokEnv.3.id)?.title, "source.pdf")
    expectEqual(grokEnv.0.results().first?.title, "summary.md")
    expectEqual(grokEnv.0.results().first?.status, .done)
    let grokDirs = try FileManager.default.contentsOfDirectory(at: grokEnv.1, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
    let grokManifest = try JSONSerialization.jsonObject(with: Data(contentsOf: grokDirs[0].appendingPathComponent("manifest.json"))) as? [String: Any]
    expectEqual(grokManifest?["agent"] as? String, "grok")
    expectEqual(grokManifest?["isolation"] as? String, "unknown")

    let env = try setup()
    let agent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    agent.mutateWorkCopy = true
    let job = JobService(shelf: env.0, agent: agent, jobsRoot: env.1)
    let jobID = try await job.start(itemIDs: [env.3.id], recipe: .summarize)
    expectEqual(try Data(contentsOf: env.2), Data("original-bytes".utf8))
    let finished = env.0.item(id: env.3.id)!
    expectEqual(finished.status, .idle)
    expectEqual(finished.title, "source.pdf")
    expectEqual(finished.kind, .pdf)
    expectEqual(finished.isolationShown, .none)
    expectEqual(env.0.results().first?.title, "summary.md")
    expectEqual(env.0.results().first?.isolationShown, .workspace)
    expectEqual(env.0.results().first?.sourceItemIDs, [env.3.id])
    expect(!agent.lastPrompt.contains(env.2.path), "prompt has original path")
    expect(agent.lastPrompt.contains("source.pdf"), "relative name")
    expect(agent.lastPrompt.contains("写成文件：summary.md"), "prompt asks for output file")
    let workFile = agent.lastRequest!.workdir.appendingPathComponent("source.pdf")
    expect(try workFile.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true, "symlink")
    expectEqual(try String(contentsOf: workFile, encoding: .utf8), "mutated-copy")
    let jobDirs = try FileManager.default.contentsOfDirectory(at: env.1, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
    expectEqual(jobDirs.count, 1, "one job dir")
    let manifestObject = try JSONSerialization.jsonObject(with: Data(contentsOf: jobDirs[0].appendingPathComponent("manifest.json"))) as? [String: Any]
    expectEqual(manifestObject?["recipe"] as? String, "summarize")
    expectEqual(manifestObject?["agent"] as? String, "codex")
    expectEqual(manifestObject?["isolation"] as? String, "workspace")
    let listed = manifestObject?["items"] as? [[String: Any]]
    expectEqual(listed?.first?["checksum"] as? String, finished.sourceChecksum)
    expect(FileManager.default.fileExists(atPath: jobDirs[0].appendingPathComponent("events.jsonl").path), "events.jsonl")
    let eventLog = try String(contentsOf: jobDirs[0].appendingPathComponent("events.jsonl"), encoding: .utf8)
    expect(eventLog.contains("复制到 input/ 与 work/"), "copy event logged")
    expect(eventLog.contains("写入 output/"), "agent event logged")
    let record = job.job(id: jobID)
    expectEqual(record?.recipe, .summarize)
    expectEqual(record?.itemIDs, [env.3.id])
    expectEqual(record?.outputFile.lastPathComponent, "summary.md")
    expectEqual(listed?.first?["id"] as? String, env.3.id.rawValue)
    let inputFile = jobDirs[0].appendingPathComponent("input/source.pdf")
    expectEqual(try Data(contentsOf: inputFile), Data("original-bytes".utf8))
    do {
        try Data("overwrite-input".utf8).write(to: inputFile)
        fail("input should be read-only")
    } catch {
        expectEqual(try Data(contentsOf: inputFile), Data("original-bytes".utf8), "input unchanged")
    }

    let changed = try setup()
    try Data("changed".utf8).write(to: changed.2)
    let changedAgent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    _ = try await JobService(shelf: changed.0, agent: changedAgent, jobsRoot: changed.1)
        .start(itemIDs: [changed.3.id], recipe: .summarize)
    expectEqual(changed.0.item(id: changed.3.id)?.status, .idle)
    expectEqual(changed.0.item(id: changed.3.id)?.title, "source.pdf")
    expectEqual(changed.0.results().first?.status, .failed)
    expectEqual(changed.0.results().first?.failureReason, "原件中途变了，结果按副本做的")
    expect(changed.0.results().first?.output != nil, "hash mismatch keeps output")

    let unknownEnv = try setup()
    _ = try await JobService(
        shelf: unknownEnv.0,
        agent: FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .unknown)),
        jobsRoot: unknownEnv.1
    ).start(itemIDs: [unknownEnv.3.id], recipe: .summarize)
    expectEqual(unknownEnv.0.item(id: unknownEnv.3.id)?.status, .idle)
    expectEqual(unknownEnv.0.results().first?.isolationShown, .unconfirmed)
    expect(unknownEnv.0.results().first?.isolationShown != .safeCopy, "unknown is not Safe Copy")

    let failEnv = try setup()
    let failAgent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    failAgent.failEvent = "失败"
    failAgent.failCode = 1
    do {
        _ = try await JobService(shelf: failEnv.0, agent: failAgent, jobsRoot: failEnv.1)
            .start(itemIDs: [failEnv.3.id], recipe: .summarize)
        fail("agent failure should throw")
    } catch let error as AgentError {
        expectEqual(error, .failed(1))
    }
    expectEqual(failEnv.0.item(id: failEnv.3.id)?.status, .idle)
    expectEqual(failEnv.0.item(id: failEnv.3.id)?.title, "source.pdf")
    expectEqual(failEnv.0.results().first?.status, .failed)
    expectEqual(failEnv.0.results().first?.failureReason, "失败")
    expectEqual(try Data(contentsOf: failEnv.2), Data("original-bytes".utf8))

    let blankFail = try setup()
    let blankAgent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    blankAgent.failCode = 2
    do {
        _ = try await JobService(shelf: blankFail.0, agent: blankAgent, jobsRoot: blankFail.1)
            .start(itemIDs: [blankFail.3.id], recipe: .summarize)
        fail("blank agent failure should throw")
    } catch let error as AgentError {
        expectEqual(error, .failed(2))
    }
    expectEqual(blankFail.0.item(id: blankFail.3.id)?.status, .idle)
    expectEqual(blankFail.0.results().first?.failureReason, "任务失败")

    let extractEnv = try setup()
    let extractAgent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    extractAgent.outputText = "{\"owner\":\"Lina\",\"due\":\"Thursday\",\"amount\":4620}"
    let extractJob = JobService(shelf: extractEnv.0, agent: extractAgent, jobsRoot: extractEnv.1)
    let extractID = try await extractJob.start(itemIDs: [extractEnv.3.id], recipe: .extract)
    expectEqual(extractEnv.0.item(id: extractEnv.3.id)?.title, "source.pdf")
    expectEqual(extractEnv.0.item(id: extractEnv.3.id)?.kind, .pdf)
    expectEqual(extractEnv.0.item(id: extractEnv.3.id)?.status, .idle)
    expectEqual(extractEnv.0.results().first?.title, "extracted.json")
    expectEqual(extractEnv.0.results().first?.kind, .markdown)
    expectEqual(extractEnv.0.results().first?.takeawayItem().displayTag, "JSON")
    expectEqual(RecipeCatalog.spec(.extract).outputKind, .markdown)
    expectEqual(try String(contentsOf: extractEnv.0.results().first!.output!, encoding: .utf8), "{\"owner\":\"Lina\",\"due\":\"Thursday\",\"amount\":4620}")
    expectEqual(extractJob.job(id: extractID)?.recipe, .extract)
    expectEqual(extractJob.job(id: extractID)?.outputFile.lastPathComponent, "extracted.json")
    expect(extractJob.job(id: JobID(rawValue: "missing")) == nil, "missing job")

    let fenced = try setup()
    let fencedAgent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    fencedAgent.outputText = "```json\n{\"owner\":\"Lina\",\"due\":\"Thursday\",\"amount\":4620}\n```"
    _ = try await JobService(shelf: fenced.0, agent: fencedAgent, jobsRoot: fenced.1)
        .start(itemIDs: [fenced.3.id], recipe: .extract)
    expectEqual(try String(contentsOf: fenced.0.results().first!.output!, encoding: .utf8), "{\"owner\":\"Lina\",\"due\":\"Thursday\",\"amount\":4620}")
    expectEqual(RecipeOutput.finalize("```json\n{\"a\":1}\n```", fileName: "extracted.json"), "{\"a\":1}")
    expectEqual(RecipeOutput.finalize("hello", fileName: "summary.md"), "hello")
    expectEqual(RecipeOutput.finalize("{\"a\":1}", fileName: "extracted.json"), "{\"a\":1}")
    expect(RecipeOutput.looksLikeDeliverable("这是总结"), "stdout summary is a deliverable")
    expect(RecipeOutput.looksLikeDeliverable("工具调用完成") == false, "progress is not a deliverable")
    expect(RecipeOutput.looksLikeDeliverable("在写结果") == false, "codex progress is not a deliverable")
    expect(
        RecipeOutput.looksLikeDeliverable("已把三份材料整合成 brief.md。") == false,
        "completion report is not a deliverable"
    )
    expect(
        RecipeOutput.looksLikeDeliverable("I've written the result to brief.md") == false,
        "english completion report is not a deliverable"
    )
    expect(
        RecipeOutput.looksLikeDeliverable("已整合三份材料。") == false,
        "completion report without a filename is not a deliverable"
    )
    expectEqual(ResultRecord.uniqueTitle("brief.md", among: []), "brief.md")
    expectEqual(ResultRecord.uniqueTitle("brief.md", among: ["brief.md"]), "brief 2.md")
    expectEqual(ResultRecord.uniqueTitle("brief.md", among: ["brief.md", "brief 2.md"]), "brief 3.md")

    let reportRoot = try tempDir()
    let reportInput = reportRoot.appendingPathComponent("input", isDirectory: true)
    let reportWork = reportRoot.appendingPathComponent("work", isDirectory: true)
    let reportOutDir = reportRoot.appendingPathComponent("output", isDirectory: true)
    try FileManager.default.createDirectory(at: reportInput, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: reportWork, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: reportOutDir, withIntermediateDirectories: true)
    try Data("notes".utf8).write(to: reportInput.appendingPathComponent("a.md"))
    try Data("notes".utf8).write(to: reportWork.appendingPathComponent("a.md"))
    let reportOutput = reportOutDir.appendingPathComponent("brief.md")
    let reportTalk = "已把三份材料整合成 brief.md。"
    let reportBody = "# 合成稿\n调价从下周一开始。\n"
    try Data(reportTalk.utf8).write(to: reportOutput)
    try Data(reportBody.utf8).write(to: reportWork.appendingPathComponent("brief.md"))
    try RecipeOutput.collect(
        into: reportOutput,
        work: reportWork,
        lastMessage: reportTalk,
        inputNames: ["a.md"],
        input: reportInput
    )
    expectEqual(try String(contentsOf: reportOutput, encoding: .utf8), reportBody)

    let talkOnly = try tempDir()
    let talkInput = talkOnly.appendingPathComponent("input", isDirectory: true)
    let talkWork = talkOnly.appendingPathComponent("work", isDirectory: true)
    let talkOutDir = talkOnly.appendingPathComponent("output", isDirectory: true)
    try FileManager.default.createDirectory(at: talkInput, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: talkWork, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: talkOutDir, withIntermediateDirectories: true)
    try Data("notes".utf8).write(to: talkInput.appendingPathComponent("a.md"))
    try Data("notes".utf8).write(to: talkWork.appendingPathComponent("a.md"))
    let talkOutput = talkOutDir.appendingPathComponent("brief.md")
    try Data(reportTalk.utf8).write(to: talkOutput)
    do {
        try RecipeOutput.collect(
            into: talkOutput,
            work: talkWork,
            lastMessage: reportTalk,
            inputNames: ["a.md"],
            input: talkInput
        )
        fail("completion-only output must fail")
    } catch let error as JobError {
        expectEqual(error, .missingOutput)
    }
    expect(FileManager.default.fileExists(atPath: talkOutput.path) == false, "completion report is not kept as output")

    let harvestEnv = try setup()
    let harvestAgent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    harvestAgent.skipOutputFile = true
    harvestAgent.extraWorkFileName = "summary.md"
    harvestAgent.extraWorkBody = "work里的总结"
    _ = try await JobService(shelf: harvestEnv.0, agent: harvestAgent, jobsRoot: harvestEnv.1)
        .start(itemIDs: [harvestEnv.3.id], recipe: .summarize)
    expectEqual(harvestEnv.0.results().first?.status, .done)
    expectEqual(harvestEnv.0.results().first?.title, "summary.md")
    expectEqual(try String(contentsOf: harvestEnv.0.results().first!.output!, encoding: .utf8), "work里的总结")

    let missEnv = try setup()
    let missAgent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    missAgent.skipOutputFile = true
    do {
        _ = try await JobService(shelf: missEnv.0, agent: missAgent, jobsRoot: missEnv.1)
            .start(itemIDs: [missEnv.3.id], recipe: .summarize)
        fail("progress-only agent must fail without a file")
    } catch let error as JobError {
        expectEqual(error, .missingOutput)
    }
    expectEqual(missEnv.0.results().first?.status, .failed)
    expect(missEnv.0.results().first?.output == nil, "missing output is not an empty file")
    expectEqual(missEnv.0.results().first?.failureReason, "这次没有生成文件")

    let stdoutEnv = try setup()
    let stdoutAgent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    stdoutAgent.skipOutputFile = true
    stdoutAgent.lastMessageOverride = "翻译后的 Markdown"
    _ = try await JobService(shelf: stdoutEnv.0, agent: stdoutAgent, jobsRoot: stdoutEnv.1)
        .start(itemIDs: [stdoutEnv.3.id], recipe: .summarize)
    expectEqual(stdoutEnv.0.results().first?.status, .done)
    expectEqual(try String(contentsOf: stdoutEnv.0.results().first!.output!, encoding: .utf8), "翻译后的 Markdown")

    for recipe in RecipeID.allCases
        where recipe != .summarize && recipe != .extract && recipe != .brief && recipe != .imageText && recipe != .pdfText && recipe != .shortcut
    {
        let env = try setup()
        let agent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
        _ = try await JobService(shelf: env.0, agent: agent, jobsRoot: env.1)
            .start(itemIDs: [env.3.id], recipe: recipe)
        let spec = RecipeCatalog.spec(recipe)
        let item = env.0.item(id: env.3.id)!
        expectEqual(item.status, .idle, recipe.rawValue)
        expectEqual(item.title, "source.pdf", recipe.rawValue)
        expectEqual(env.0.results().first?.title, spec.outputFileName, recipe.rawValue)
        expect(FileManager.default.fileExists(atPath: env.0.results().first?.output?.path ?? ""), "\(recipe.rawValue) output")
        expectEqual(try Data(contentsOf: env.2), Data("original-bytes".utf8), recipe.rawValue)
        expect(!agent.lastPrompt.contains(env.2.path), "\(recipe.rawValue) original path")
    }

    let translateDefault = RecipeCatalog.prompt(for: .translate)
    expect(translateDefault.contains("中文"), "translate default 中文")
    expect(translateDefault.contains("自动识别"), "translate auto-detect")
    let translateEN = RecipeCatalog.prompt(for: .translate, choiceID: "en")
    expect(translateEN.contains("English"), "translate English")
    expect(!translateEN.contains("翻译成中文"), "translate en not 中文 target")
    let outline = RecipeCatalog.prompt(for: .summarize, choiceID: "outline")
    expect(outline.contains("提纲"), "summarize outline")
    let briefFull = RecipeCatalog.prompt(for: .brief)
    expect(briefFull.contains("brief.md"), "brief names output")
    expect(briefFull.contains("合成稿"), "brief asks for a draft")
    expect(briefFull.contains("已生成 brief.md"), "brief forbids completion report")
    expect(briefFull.contains("完整一份"), "brief default length")
    let briefPage = RecipeCatalog.prompt(for: .brief, choiceID: "page")
    expect(briefPage.contains("一页"), "brief page length")
    expectEqual(RecipeCatalog.resolvedChoiceID(.translate, optionID: "nope"), "zh")

    let optEnv = try setup()
    let optAgent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    _ = try await JobService(shelf: optEnv.0, agent: optAgent, jobsRoot: optEnv.1)
        .start(itemIDs: [optEnv.3.id], recipe: .translate, optionID: "en")
    expect(optAgent.lastPrompt.contains("English"), "job option in prompt")
    expect(optAgent.lastPrompt.contains("自动识别"), "job option auto-detect")
    expect(!optAgent.lastPrompt.contains(optEnv.2.path), "option job original path")
    expect(optAgent.lastPrompt.contains("source.pdf"), "option job relative name")
    expectEqual(optEnv.0.item(id: optEnv.3.id)?.status, .idle)
    expectEqual(optEnv.0.results().first?.title, "translated.md")

    let folderEnv = try setup()
    let folder = folderEnv.1.deletingLastPathComponent().appendingPathComponent("folder", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let folderItem = try folderEnv.0.add(Item(
        kind: .folder,
        title: "folder",
        sourceURL: folder,
        parts: [ItemPart(name: "folder", url: folder)]
    ))
    do {
        _ = try await JobService(
            shelf: folderEnv.0,
            agent: FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace)),
            jobsRoot: folderEnv.1
        ).start(itemIDs: [folderItem.id], recipe: .extract)
        fail("folder extract should be rejected")
    } catch let error as JobError {
        expectEqual(error, .notStartable)
    }
    expectEqual(folderEnv.0.item(id: folderItem.id)?.status, .idle)

    let folderRoot = try tempDir()
    let originalFolder = folderRoot.appendingPathComponent("bundle", isDirectory: true)
    try FileManager.default.createDirectory(at: originalFolder, withIntermediateDirectories: true)
    let notes = originalFolder.appendingPathComponent("notes.md")
    try Data("folder-notes".utf8).write(to: notes)
    let folderShelf = ShelfStore(fileURL: folderRoot.appendingPathComponent("shelf.json"))
    let folderIngest = IngestService(
        shelf: folderShelf,
        inboxRoot: folderRoot.appendingPathComponent("Inbox"),
        capture: CaptureService(browser: FailBrowser(), fetcher: FailFetch(), snapshot: FailSnap())
    )
    if let admittedFolder = folderIngest.admit(urls: [originalFolder]).admitted.first {
        expectEqual(admittedFolder.kind, .folder)
        let folderAgent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
        _ = try await JobService(
            shelf: folderShelf,
            agent: folderAgent,
            jobsRoot: folderRoot.appendingPathComponent("Jobs")
        ).start(itemIDs: [admittedFolder.id], recipe: .summarize)
        expectEqual(try String(contentsOf: notes, encoding: .utf8), "folder-notes")
        let finishedFolder = folderShelf.item(id: admittedFolder.id)!
        expectEqual(finishedFolder.status, .idle)
        expectEqual(finishedFolder.title, "bundle")
        expectEqual(folderShelf.results().first?.title, "summary.md")
        expect(!folderAgent.lastPrompt.contains(originalFolder.path), "folder prompt original path")
        expect(folderAgent.lastPrompt.contains("bundle"), "folder relative name")
        let workBundle = folderAgent.lastRequest!.workdir.appendingPathComponent("bundle")
        var workIsDir: ObjCBool = false
        expect(FileManager.default.fileExists(atPath: workBundle.path, isDirectory: &workIsDir), "work has folder")
        expect(workIsDir.boolValue, "work copy is directory")
        expectEqual(try String(contentsOf: workBundle.appendingPathComponent("notes.md"), encoding: .utf8), "folder-notes")
        expect(try workBundle.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true, "folder work not symlink")
        let folderSkip = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
        folderSkip.skipOutputFile = true
        do {
            _ = try await JobService(
                shelf: folderShelf,
                agent: folderSkip,
                jobsRoot: folderRoot.appendingPathComponent("Jobs-skip")
            ).start(itemIDs: [admittedFolder.id], recipe: .summarize)
            fail("folder original notes must not count as the deliverable")
        } catch let error as JobError {
            expectEqual(error, .missingOutput)
        }
        expectEqual(folderShelf.results().count, 2)
        expectEqual(folderShelf.results().first?.status, .failed)
        expect(folderShelf.results().first?.output == nil, "folder material copy is not harvested")
        expectEqual(folderShelf.results().last?.status, .done)
        expectEqual(folderShelf.results().last?.title, "summary.md")
    } else {
        fail("folder admit for summarize")
    }

    let briefOne = try setup()
    do {
        _ = try await JobService(
            shelf: briefOne.0,
            agent: FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace)),
            jobsRoot: briefOne.1
        ).start(itemIDs: [briefOne.3.id], recipe: .brief)
        fail("brief needs two items")
    } catch let error as JobError {
        expectEqual(error, .notStartable)
    }
    expectEqual(briefOne.0.item(id: briefOne.3.id)?.status, .idle)
    expectEqual(RecipeID.brief.minimumCount, 2)
    expectEqual(RecipeID.fromStored("新交付"), .brief)
    expectEqual(RecipeID.fromStored("根据多份材料生成一个新交付"), .brief)
    expectEqual(RecipeID.fromStored("把几份材料整合成一份"), .brief)
    expectEqual(RecipeID.fromStored("OCR"), .imageText)
    expectEqual(RecipeID.fromStored("文字提取"), .imageText)
    expectEqual(RecipeID.fromStored("提取图片文字"), .imageText)
    expectEqual(RecipeID.fromStored("提取 PDF 文字"), .pdfText)
    expectEqual(RecipeID.fromStored("pdfText"), .pdfText)
    expectEqual(RecipeID.fromStored("shortcut:pay"), .shortcut)

    let customEnv = try setup()
    let customAgent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    customAgent.outputText = "付款日：下月 15 日"
    _ = try await JobService(shelf: customEnv.0, agent: customAgent, jobsRoot: customEnv.1)
        .start(
            itemIDs: [customEnv.3.id],
            recipe: .shortcut,
            custom: CustomJobSpec(
                title: "抽付款日",
                prompt: "抽出付款节点",
                outputFileName: JobOutputName.markdown(originalTitle: "source.pdf", action: "抽付款日"),
                acceptedKinds: [.pdf]
            )
        )
    expectEqual(customEnv.0.results().first?.title, "source-抽付款日.md")
    expectEqual(customEnv.0.results().first?.recipe, "抽付款日")
    expect(customAgent.lastPrompt.contains("抽出付款节点"), "custom prompt \(customAgent.lastPrompt)")
    expect(customAgent.lastPrompt.contains("写成文件：source-抽付款日.md"), "custom prompt asks for file")
    expect(!customAgent.lastPrompt.contains(customEnv.2.path), "custom prompt original path")
    expect(customAgent.lastRequest?.network == false, "shortcut network off")
    expectEqual(try Data(contentsOf: customEnv.2), Data("original-bytes".utf8))
    do {
        _ = try await JobService(
            shelf: customEnv.0,
            agent: customAgent,
            jobsRoot: customEnv.1
        ).start(itemIDs: [customEnv.3.id], recipe: .shortcut)
        fail("shortcut without custom spec")
    } catch let error as JobError {
        expectEqual(error, .notStartable)
    }

    let briefRoot = try tempDir()
    let originalA = briefRoot.appendingPathComponent("a.md")
    let originalB = briefRoot.appendingPathComponent("b.md")
    try Data("alpha-source".utf8).write(to: originalA)
    try Data("beta-source".utf8).write(to: originalB)
    let briefShelf = ShelfStore(fileURL: briefRoot.appendingPathComponent("shelf.json"))
    let inboxA = briefRoot.appendingPathComponent("Inbox/a", isDirectory: true)
    let inboxB = briefRoot.appendingPathComponent("Inbox/b", isDirectory: true)
    try FileManager.default.createDirectory(at: inboxA, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: inboxB, withIntermediateDirectories: true)
    try Data("alpha-source".utf8).write(to: inboxA.appendingPathComponent("a.md"))
    try Data("beta-source".utf8).write(to: inboxB.appendingPathComponent("b.md"))
    let itemA = try briefShelf.add(Item(
        kind: .markdown,
        title: "a.md",
        sourceURL: originalA,
        parts: [ItemPart(name: "a.md", url: inboxA.appendingPathComponent("a.md"))],
        sourceChecksum: digest(originalA)
    ))
    let itemB = try briefShelf.add(Item(
        kind: .markdown,
        title: "b.md",
        sourceURL: originalB,
        parts: [ItemPart(name: "b.md", url: inboxB.appendingPathComponent("b.md"))],
        sourceChecksum: digest(originalB)
    ))
    let briefAgent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    briefAgent.outputText = "两份材料合成的交付"
    _ = try await JobService(
        shelf: briefShelf,
        agent: briefAgent,
        jobsRoot: briefRoot.appendingPathComponent("Jobs")
    ).start(itemIDs: [itemA.id, itemB.id], recipe: .brief)
    expectEqual(briefAgent.lastRequest?.network, false)
    expect(briefAgent.lastPrompt.contains("a.md"), "brief lists first")
    expect(briefAgent.lastPrompt.contains("b.md"), "brief lists second")
    expect(briefAgent.lastPrompt.contains("合成稿"), "brief job prompt is a draft")
    expect(briefAgent.lastPrompt.contains("已生成 brief.md"), "brief job prompt forbids a completion report")
    expectEqual(try Data(contentsOf: originalA), Data("alpha-source".utf8))
    expectEqual(try Data(contentsOf: originalB), Data("beta-source".utf8))
    expectEqual(briefShelf.item(id: itemA.id)?.status, .idle)
    expectEqual(briefShelf.item(id: itemB.id)?.status, .idle)
    expectEqual(briefShelf.item(id: itemA.id)?.title, "a.md")
    expectEqual(briefShelf.item(id: itemB.id)?.title, "b.md")
    expectEqual(briefShelf.results().count, 1)
    expectEqual(briefShelf.results().first?.title, "brief.md")
    expectEqual(Set(briefShelf.results().first?.sourceItemIDs ?? []), [itemA.id, itemB.id])

    let translateEnv = try setup()
    let translateAgent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    _ = try await JobService(shelf: translateEnv.0, agent: translateAgent, jobsRoot: translateEnv.1)
        .start(itemIDs: [translateEnv.3.id], recipe: .translate)
    expectEqual(translateAgent.lastRequest?.network, true)
    expectEqual(translateEnv.0.item(id: translateEnv.3.id)?.title, "source.pdf")
    expectEqual(translateEnv.0.results().first?.title, "translated.md")

    let cancelEnv = try setup()
    let waiting = WaitingAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    let cancelJob = JobService(shelf: cancelEnv.0, agent: waiting, jobsRoot: cancelEnv.1)
    let cancelTask = Task {
        try await cancelJob.start(itemIDs: [cancelEnv.3.id], recipe: .summarize)
    }
    try await Task.sleep(nanoseconds: 80_000_000)
    cancelJob.cancel()
    do {
        _ = try await cancelTask.value
        fail("cancel should throw")
    } catch AgentError.cancelled {
        expectEqual(cancelEnv.0.item(id: cancelEnv.3.id)?.status, .idle)
        expectEqual(cancelEnv.0.results().count, 0)
    }

    let streamEnv = try setup()
    let streaming = StreamingAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    let streamJob = JobService(shelf: streamEnv.0, agent: streaming, jobsRoot: streamEnv.1)
    let streamTask = Task {
        try await streamJob.start(itemIDs: [streamEnv.3.id], recipe: .summarize)
    }
    try await Task.sleep(nanoseconds: 80_000_000)
    expectEqual(streamEnv.0.item(id: streamEnv.3.id)?.status, .running)
    expectEqual(streamEnv.0.item(id: streamEnv.3.id)?.event, "工具调用")
    _ = try await streamTask.value
    expectEqual(streamEnv.0.item(id: streamEnv.3.id)?.status, .idle)
    expectEqual(streamEnv.0.results().first?.status, .done)
}

private func imageText() async throws {
    expectEqual(
        ImageText.markdown(pages: [
            ("a.png", [
                ImageTextLine(text: "Hello", confidence: 1),
                ImageTextLine(text: "?", confidence: 0.2),
            ])
        ]),
        "Hello\n?（待确认）\n"
    )
    expectEqual(
        ImageText.markdown(pages: [
            ("a.png", [ImageTextLine(text: "A", confidence: 1)]),
            ("b.png", []),
        ]),
        "## a.png\n\nA\n\n## b.png\n\n没有识别到文字。\n"
    )
    expectEqual(ImageText.languages(choiceID: "zh-en"), ["zh-Hans", "en-US"])
    expectEqual(ImageText.languages(choiceID: "zh"), ["zh-Hans"])
    expectEqual(ImageText.languages(choiceID: "en"), ["en-US"])

    let root = try tempDir()
    let original = root.appendingPathComponent("shot.png")
    let marker = "DROPAGENT-OCR-OK"
    try pngWithText(marker).write(to: original)
    let before = try Data(contentsOf: original)
    let inbox = root.appendingPathComponent("Inbox/img", isDirectory: true)
    try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
    let copy = inbox.appendingPathComponent("shot.png")
    try FileManager.default.copyItem(at: original, to: copy)
    let shelf = ShelfStore(fileURL: root.appendingPathComponent("shelf.json"))
    let item = try shelf.add(Item(
        kind: .image,
        title: "shot.png",
        sourceURL: original,
        parts: [ItemPart(name: "shot.png", url: copy)],
        sourceChecksum: digest(original)
    ))
    let agent = FakeAgent(presence: .none)
    let job = JobService(shelf: shelf, agent: agent, jobsRoot: root.appendingPathComponent("Jobs"))
    let jobID = try await job.start(itemIDs: [item.id], recipe: .imageText)
    expect(agent.lastRequest == nil, "image text must not call agent")
    expectEqual(try Data(contentsOf: original), before, "ocr original bytes")
    expectEqual(shelf.item(id: item.id)?.status, .idle)
    expectEqual(shelf.results().first?.title, "ocr.md")
    expectEqual(shelf.results().first?.status, .done)
    expectEqual(shelf.results().first?.isolationShown, .safeCopy)
    expectEqual(job.job(id: jobID)?.recipe, .imageText)
    let body = try String(contentsOf: shelf.results().first!.output!, encoding: .utf8)
    expect(body.contains(marker), "ocr body \(body)")
    let dirs = try FileManager.default.contentsOfDirectory(
        at: root.appendingPathComponent("Jobs"),
        includingPropertiesForKeys: nil,
        options: [.skipsHiddenFiles]
    )
    let manifest = try JSONSerialization.jsonObject(
        with: Data(contentsOf: dirs[0].appendingPathComponent("manifest.json"))
    ) as? [String: Any]
    expectEqual(manifest?["agent"] as? String, "vision")
    expect(!FileManager.default.fileExists(atPath: dirs[0].appendingPathComponent("prompt.txt").path), "no prompt for local ocr")

    let pdfEnv = try tempDir()
    let pdf = pdfEnv.appendingPathComponent("source.pdf")
    try Data("original-bytes".utf8).write(to: pdf)
    let pdfInbox = pdfEnv.appendingPathComponent("Inbox/item1", isDirectory: true)
    try FileManager.default.createDirectory(at: pdfInbox, withIntermediateDirectories: true)
    let pdfCopy = pdfInbox.appendingPathComponent("source.pdf")
    try FileManager.default.copyItem(at: pdf, to: pdfCopy)
    let pdfShelf = ShelfStore(fileURL: pdfEnv.appendingPathComponent("shelf.json"))
    let pdfItem = try pdfShelf.add(Item(
        kind: .pdf,
        title: "source.pdf",
        sourceURL: pdf,
        parts: [ItemPart(name: "source.pdf", url: pdfCopy)],
        sourceChecksum: digest(pdf)
    ))
    do {
        _ = try await JobService(
            shelf: pdfShelf,
            agent: FakeAgent(presence: .none),
            jobsRoot: pdfEnv.appendingPathComponent("Jobs")
        ).start(itemIDs: [pdfItem.id], recipe: .imageText)
        fail("pdf image text should be rejected")
    } catch let error as JobError {
        expectEqual(error, .notStartable)
    }

    let badRoot = try tempDir()
    let badOriginal = badRoot.appendingPathComponent("broken.jpg")
    try Data("jpeg-bytes".utf8).write(to: badOriginal)
    let badInbox = badRoot.appendingPathComponent("Inbox/bad", isDirectory: true)
    try FileManager.default.createDirectory(at: badInbox, withIntermediateDirectories: true)
    let badCopy = badInbox.appendingPathComponent("broken.jpg")
    try FileManager.default.copyItem(at: badOriginal, to: badCopy)
    let badShelf = ShelfStore(fileURL: badRoot.appendingPathComponent("shelf.json"))
    let badItem = try badShelf.add(Item(
        kind: .image,
        title: "broken.jpg",
        sourceURL: badOriginal,
        parts: [ItemPart(name: "broken.jpg", url: badCopy)],
        sourceChecksum: digest(badOriginal)
    ))
    do {
        _ = try await JobService(
            shelf: badShelf,
            agent: FakeAgent(presence: .none),
            jobsRoot: badRoot.appendingPathComponent("Jobs")
        ).start(itemIDs: [badItem.id], recipe: .imageText)
        fail("unreadable image should fail")
    } catch ImageTextError.unreadable {
        expectEqual(badShelf.results().first?.failureReason, "打不开这张图")
        expectEqual(try Data(contentsOf: badOriginal), Data("jpeg-bytes".utf8))
    }
}

private func pdfText() async throws {
    expectEqual(
        PDFText.markdown(files: [("a.pdf", ["Hello"])]),
        "Hello\n"
    )
    expectEqual(
        PDFText.markdown(files: [("a.pdf", ["One", "Two"])]),
        "## 第 1 页\n\nOne\n\n## 第 2 页\n\nTwo\n"
    )
    expectEqual(
        PDFText.markdown(files: [
            ("a.pdf", ["A"]),
            ("b.pdf", []),
        ]),
        "## a.pdf\n\nA\n\n## b.pdf\n\n这份 PDF 没有可选中的文字。\n"
    )
    expectEqual(PDFText.markdown(files: [("blank.pdf", [])]), "这份 PDF 没有可选中的文字。\n")

    let root = try tempDir()
    let original = root.appendingPathComponent("note.pdf")
    let marker = "DROPAGENT-PDF-OK"
    let mixed = root.appendingPathComponent("mixed.pdf")
    let scan = root.appendingPathComponent("scan.pdf")
    let secure = root.appendingPathComponent("locked.pdf")
    let broken = root.appendingPathComponent("broken.pdf")
    guard let document = PDFDocument(data: pdfWithText(marker)),
          let image = NSImage(data: raster(.png)), let page = PDFPage(image: image) else {
        fail("could not prepare PDF fixtures")
        return
    }
    let scanned = PDFDocument()
    scanned.insert(page, at: 0)
    expect(scanned.write(to: scan), "image-only PDF fixture")
    guard let firstPage = PDFPage(image: image) else { fail("missing page"); return }
    document.insert(firstPage, at: 0)
    expect(document.write(to: mixed), "scanned and text PDF fixture")
    expect(document.write(to: secure, withOptions: [.ownerPasswordOption: "fixture-owner", .userPasswordOption: "fixture-open"]), "locked PDF fixture")
    try Data("broken PDF".utf8).write(to: broken)
    let mixedPages = try await PDFText.pages(url: mixed)
    expectEqual(mixedPages.count, 2, "blank page collapsed page numbers")
    expect(PDFText.markdown(files: [("mix", mixedPages)]).contains("## 第 2 页\n\n\(marker)"), "source page number preserved")
    let emptyScan = try await PDFText.pages(url: scan)
    expect(emptyScan.isEmpty, "unexpected scan OCR")
    do {
        _ = try await PDFText.pages(url: secure)
        fail("accepted encrypted PDF")
    } catch PDFTextError.locked {}
    do {
        _ = try await PDFText.pages(url: broken)
        fail("accepted broken PDF")
    } catch PDFTextError.unreadable {}
    try pdfWithText(marker).write(to: original)
    let before = try Data(contentsOf: original)
    let inbox = root.appendingPathComponent("Inbox/pdf", isDirectory: true)
    try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
    let copy = inbox.appendingPathComponent("note.pdf")
    try FileManager.default.copyItem(at: original, to: copy)
    let shelf = ShelfStore(fileURL: root.appendingPathComponent("shelf.json"))
    let item = try shelf.add(Item(
        kind: .pdf,
        title: "note.pdf",
        sourceURL: original,
        parts: [ItemPart(name: "note.pdf", url: copy)],
        sourceChecksum: digest(original)
    ))
    let agent = FakeAgent(presence: .none)
    let job = JobService(shelf: shelf, agent: agent, jobsRoot: root.appendingPathComponent("Jobs"))
    let jobID = try await job.start(itemIDs: [item.id], recipe: .pdfText)
    expect(agent.lastRequest == nil, "pdf text must not call agent")
    expectEqual(try Data(contentsOf: original), before, "pdf original bytes")
    expectEqual(shelf.item(id: item.id)?.status, .idle)
    expectEqual(shelf.results().first?.title, "pdf.md")
    expectEqual(shelf.results().first?.status, .done)
    expectEqual(shelf.results().first?.isolationShown, .safeCopy)
    expectEqual(job.job(id: jobID)?.recipe, .pdfText)
    let body = try String(contentsOf: shelf.results().first!.output!, encoding: .utf8)
    expect(body.contains(marker), "pdf body \(body)")
    let dirs = try FileManager.default.contentsOfDirectory(
        at: root.appendingPathComponent("Jobs"),
        includingPropertiesForKeys: nil,
        options: [.skipsHiddenFiles]
    )
    let manifest = try JSONSerialization.jsonObject(
        with: Data(contentsOf: dirs[0].appendingPathComponent("manifest.json"))
    ) as? [String: Any]
    expectEqual(manifest?["agent"] as? String, "pdfkit")
    expect(!FileManager.default.fileExists(atPath: dirs[0].appendingPathComponent("prompt.txt").path), "no prompt for pdf extract")

    let blankRoot = try tempDir()
    let blankOriginal = blankRoot.appendingPathComponent("blank.pdf")
    try emptyPDF().write(to: blankOriginal)
    let blankInbox = blankRoot.appendingPathComponent("Inbox/blank", isDirectory: true)
    try FileManager.default.createDirectory(at: blankInbox, withIntermediateDirectories: true)
    let blankCopy = blankInbox.appendingPathComponent("blank.pdf")
    try FileManager.default.copyItem(at: blankOriginal, to: blankCopy)
    let blankShelf = ShelfStore(fileURL: blankRoot.appendingPathComponent("shelf.json"))
    let blankItem = try blankShelf.add(Item(
        kind: .pdf,
        title: "blank.pdf",
        sourceURL: blankOriginal,
        parts: [ItemPart(name: "blank.pdf", url: blankCopy)],
        sourceChecksum: digest(blankOriginal)
    ))
    _ = try await JobService(
        shelf: blankShelf,
        agent: FakeAgent(presence: .none),
        jobsRoot: blankRoot.appendingPathComponent("Jobs")
    ).start(itemIDs: [blankItem.id], recipe: .pdfText)
    let blankBody = try String(contentsOf: blankShelf.results().first!.output!, encoding: .utf8)
    expectEqual(blankBody, "这份 PDF 没有可选中的文字。\n")
    expectEqual(blankShelf.results().first?.status, .done)

    let imageRoot = try tempDir()
    let png = imageRoot.appendingPathComponent("shot.png")
    try pngWithText("no").write(to: png)
    let imageInbox = imageRoot.appendingPathComponent("Inbox/img", isDirectory: true)
    try FileManager.default.createDirectory(at: imageInbox, withIntermediateDirectories: true)
    let imageCopy = imageInbox.appendingPathComponent("shot.png")
    try FileManager.default.copyItem(at: png, to: imageCopy)
    let imageShelf = ShelfStore(fileURL: imageRoot.appendingPathComponent("shelf.json"))
    let imageItem = try imageShelf.add(Item(
        kind: .image,
        title: "shot.png",
        sourceURL: png,
        parts: [ItemPart(name: "shot.png", url: imageCopy)],
        sourceChecksum: digest(png)
    ))
    do {
        _ = try await JobService(
            shelf: imageShelf,
            agent: FakeAgent(presence: .none),
            jobsRoot: imageRoot.appendingPathComponent("Jobs")
        ).start(itemIDs: [imageItem.id], recipe: .pdfText)
        fail("image pdf text should be rejected")
    } catch let error as JobError {
        expectEqual(error, .notStartable)
    }

    let badRoot = try tempDir()
    let badOriginal = badRoot.appendingPathComponent("broken.pdf")
    try Data("not-a-pdf".utf8).write(to: badOriginal)
    let badInbox = badRoot.appendingPathComponent("Inbox/bad", isDirectory: true)
    try FileManager.default.createDirectory(at: badInbox, withIntermediateDirectories: true)
    let badCopy = badInbox.appendingPathComponent("broken.pdf")
    try FileManager.default.copyItem(at: badOriginal, to: badCopy)
    let badShelf = ShelfStore(fileURL: badRoot.appendingPathComponent("shelf.json"))
    let badItem = try badShelf.add(Item(
        kind: .pdf,
        title: "broken.pdf",
        sourceURL: badOriginal,
        parts: [ItemPart(name: "broken.pdf", url: badCopy)],
        sourceChecksum: digest(badOriginal)
    ))
    do {
        _ = try await JobService(
            shelf: badShelf,
            agent: FakeAgent(presence: .none),
            jobsRoot: badRoot.appendingPathComponent("Jobs")
        ).start(itemIDs: [badItem.id], recipe: .pdfText)
        fail("unreadable pdf should fail")
    } catch PDFTextError.unreadable {
        expectEqual(badShelf.results().first?.failureReason, "打不开这份 PDF")
        expectEqual(try Data(contentsOf: badOriginal), Data("not-a-pdf".utf8))
    }
}

private func hideAndDelete() async throws {
    let root = try tempDir()
    let inbox = root.appendingPathComponent("Inbox")
    let original = root.appendingPathComponent("keep.pdf")
    let bytes = Data("pdf-bytes".utf8)
    try bytes.write(to: original)
    let shelf = ShelfStore(fileURL: root.appendingPathComponent("shelf.json"))
    let ingest = IngestService(
        shelf: shelf,
        inboxRoot: inbox,
        capture: CaptureService(browser: FailBrowser(), fetcher: FailFetch(), snapshot: FailSnap())
    )

    expect(OwnedCopy.isInside(inbox, root: inbox) == false, "inbox root is not inside itself")
    expect(OwnedCopy.isInside(original, root: inbox) == false, "source outside inbox")

    let hidden = ingest.admit(urls: [original]).admitted[0]
    let hiddenCopy = hidden.parts[0].url
    expect(OwnedCopy.isInside(hiddenCopy, root: inbox), "inbox copy is inside")
    try shelf.remove(ids: [hidden.id])
    expect(shelf.item(id: hidden.id) == nil, "hide removes from shelf")
    expect(FileManager.default.fileExists(atPath: hiddenCopy.path), "hide keeps inbox copy")
    expectEqual(try Data(contentsOf: original), bytes, "hide keeps original")

    let deleted = ingest.admit(urls: [original]).admitted[0]
    let deletedCopy = deleted.parts[0].url
    let otherOriginal = root.appendingPathComponent("other.pdf")
    try Data("other-bytes".utf8).write(to: otherOriginal)
    let other = ingest.admit(urls: [otherOriginal]).admitted[0]
    try ingest.deleteOwnedCopy(deleted)
    expect(shelf.item(id: deleted.id) == nil, "delete removes from shelf")
    expect(!FileManager.default.fileExists(atPath: deletedCopy.path), "inbox copy gone")
    expect(!FileManager.default.fileExists(atPath: deletedCopy.deletingLastPathComponent().path), "inbox item folder gone")
    expectEqual(try Data(contentsOf: original), bytes, "original survives delete")
    expect(FileManager.default.fileExists(atPath: other.parts[0].url.path), "other inbox copy stays")
    expectEqual(try Data(contentsOf: otherOriginal), Data("other-bytes".utf8), "other original stays")

    let outside = root.appendingPathComponent("outside.pdf")
    try Data("secret".utf8).write(to: outside)
    let planted = try shelf.add(Item(
        kind: .pdf,
        title: "outside.pdf",
        sourceURL: outside,
        parts: [ItemPart(name: "outside.pdf", url: outside)]
    ))
    try ingest.deleteOwnedCopy(planted)
    expect(shelf.item(id: planted.id) == nil, "planted item hidden")
    expect(FileManager.default.fileExists(atPath: outside.path), "sourceURL outside inbox is not deleted")

    let jobRoot = try tempDir()
    let jobOriginal = jobRoot.appendingPathComponent("source.pdf")
    try Data("original-bytes".utf8).write(to: jobOriginal)
    let jobInbox = jobRoot.appendingPathComponent("Inbox/item1", isDirectory: true)
    try FileManager.default.createDirectory(at: jobInbox, withIntermediateDirectories: true)
    let jobCopy = jobInbox.appendingPathComponent("source.pdf")
    try FileManager.default.copyItem(at: jobOriginal, to: jobCopy)
    let jobShelf = ShelfStore(fileURL: jobRoot.appendingPathComponent("shelf.json"))
    let jobItem = try jobShelf.add(Item(
        kind: .pdf,
        title: "source.pdf",
        sourceURL: jobOriginal,
        parts: [ItemPart(name: "source.pdf", url: jobCopy)],
        sourceChecksum: digest(jobOriginal)
    ))
    let jobs = jobRoot.appendingPathComponent("Jobs")
    let agent = FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .workspace))
    let job = JobService(shelf: jobShelf, agent: agent, jobsRoot: jobs)
    _ = try await job.start(itemIDs: [jobItem.id], recipe: .summarize)
    let record = jobShelf.results().first!
    let output = record.output!
    expect(FileManager.default.fileExists(atPath: output.path), "job output exists")
    let jobDir = output.deletingLastPathComponent().deletingLastPathComponent()

    jobShelf.removeResults(ids: [record.id])
    expect(jobShelf.results().isEmpty, "hide removes result")
    expect(FileManager.default.fileExists(atPath: output.path), "hide keeps job output")
    expect(FileManager.default.fileExists(atPath: jobDir.path), "hide keeps job dir")

    _ = jobShelf.addResult(record)
    job.deleteOwnedOutput(record)
    jobShelf.removeResults(ids: [record.id])
    expect(jobShelf.results().isEmpty, "delete removes result")
    expect(!FileManager.default.fileExists(atPath: output.path), "job output gone")
    expect(!FileManager.default.fileExists(atPath: jobDir.path), "job dir gone")
    expectEqual(try Data(contentsOf: jobOriginal), Data("original-bytes".utf8), "job original survives")
    expect(FileManager.default.fileExists(atPath: jobCopy.path), "input inbox copy survives result delete")

    // No valid output was produced. The user's explicit delete still owns the job after a restart.
    agent.outputText = "bad-json"
    do {
        _ = try await job.start(itemIDs: [jobItem.id], recipe: .extract)
        fail("accepted invalid JSON")
    } catch JobError.invalidJSON {}
    let reopened = ShelfStore(fileURL: jobRoot.appendingPathComponent("shelf.json"))
    _ = reopened.load()
    guard let failure = reopened.results().first, failure.status == .failed, failure.output == nil else {
        fail("missing failed record on restart")
        return
    }
    let retained = try FileManager.default.contentsOfDirectory(at: jobs, includingPropertiesForKeys: nil)
    expectEqual(retained.count, 1, "retain failed job until explicitly deleted")
    guard let failedDirectory = retained.first else { return }
    let elsewhere = JobService(shelf: reopened, agent: agent, jobsRoot: jobRoot.appendingPathComponent("Elsewhere"))
    expect(!elsewhere.deleteOwnedOutput(failure), "refuse to remove a failed job from another workspace")
    var wrongInput = failure
    wrongInput.sourceItemIDs = [ItemID()]
    expect(!job.deleteOwnedOutput(wrongInput), "refuse to delete a job with mismatched materials")
    expect(elsewhere.retainedDirectory(for: failure) == nil && job.retainedDirectory(for: wrongInput) == nil,
           "cannot inspect a job with invalid ownership")
    expectEqual(job.retainedDirectory(for: failure)?.path, failedDirectory.path, "inspect an owned failure")
    expect(FileManager.default.fileExists(atPath: failedDirectory.path), "wrong ownership preserved failed job")
    let relaunched = JobService(shelf: reopened, agent: agent, jobsRoot: jobs)
    expect(relaunched.deleteOwnedOutput(failure), "failed job delete after restart")
    expect(!FileManager.default.fileExists(atPath: failedDirectory.path), "no abandoned inputs after failed job delete")
    jobShelf.removeResults(ids: [failure.id])

    agent.outputText = "Project North has two pending documents."
    _ = try await job.start(itemIDs: [jobItem.id], recipe: .summarize)
    let movedRecord = jobShelf.results().first!
    let movedOutput = movedRecord.output!
    let movedDirectory = movedOutput.deletingLastPathComponent().deletingLastPathComponent()
    var wrongName = movedRecord
    wrongName.output = movedOutput.deletingLastPathComponent().appendingPathComponent("wrong-name.md")
    expect(!job.deleteOwnedOutput(wrongName), "wrong output name cannot claim a job")
    expect(FileManager.default.fileExists(atPath: movedOutput.path), "real deliverable preserved on mismatch")
    let recovered = jobRoot.appendingPathComponent("taken.md")
    try FileManager.default.moveItem(at: movedOutput, to: recovered)
    expect(job.deleteOwnedOutput(movedRecord), "delete after taking the result")
    expect(!FileManager.default.fileExists(atPath: movedDirectory.path), "no duplicate inputs after result moved")
    expect(job.deleteOwnedOutput(movedRecord), "delete remains possible if the job directory was already removed")
    expectEqual(try String(contentsOf: recovered, encoding: .utf8), agent.outputText, "taken file survives")
    expectEqual(try Data(contentsOf: jobOriginal), Data("original-bytes".utf8), "job original survives clean-up")
    expectEqual(try Data(contentsOf: jobCopy), Data("original-bytes".utf8), "inbox survives clean-up")
    jobShelf.removeResults(ids: [movedRecord.id])

    let sentinel = jobs.appendingPathComponent("keep.txt")
    try FileManager.default.createDirectory(at: jobs, withIntermediateDirectories: true)
    try Data("keep".utf8).write(to: sentinel)
    job.deleteOwnedOutput(ResultRecord(
        sourceItemIDs: [jobItem.id],
        recipe: "总结文件",
        title: "jobs-root",
        kind: .markdown,
        output: jobs
    ))
    expect(FileManager.default.fileExists(atPath: sentinel.path), "jobs root not deleted")

    let stolen = jobRoot.appendingPathComponent("stolen.md")
    try Data("leave-me".utf8).write(to: stolen)
    job.deleteOwnedOutput(ResultRecord(
        sourceItemIDs: [jobItem.id],
        recipe: "总结文件",
        title: "stolen.md",
        kind: .markdown,
        output: stolen
    ))
    expectEqual(try Data(contentsOf: stolen), Data("leave-me".utf8), "output outside Jobs is not deleted")
}

final class WaitingAgent: AgentRunning, @unchecked Sendable {
    var settings = AgentSettings()
    var presence: AgentPresence
    private let state = OSAllocatedUnfairLock<WaitingState>(initialState: WaitingState())
    init(presence: AgentPresence) { self.presence = presence }
    func discover(settings: AgentSettings) -> AgentPresence { presence }
    func isolationCopy(for presence: AgentPresence) -> String { "" }
    func ensureInteractiveSession() throws -> SessionHandle {
        SessionHandle(executable: URL(fileURLWithPath: "/usr/bin/true"))
    }
    func cancelCurrent() {
        let pending = state.withLock { current -> CheckedContinuation<AgentRunResult, Error>? in
            current.cancelled = true
            let pending = current.continuation
            current.continuation = nil
            return pending
        }
        pending?.resume(throwing: AgentError.cancelled)
    }
    func run(_ request: AgentRunRequest, onEvent: (@Sendable (AgentEvent) -> Void)?) async throws -> AgentRunResult {
        if state.withLock(\.cancelled) { throw AgentError.cancelled }
        return try await withCheckedThrowingContinuation { continuation in
            let alreadyCancelled = state.withLock { current -> Bool in
                if current.cancelled { return true }
                current.continuation = continuation
                return false
            }
            if alreadyCancelled {
                continuation.resume(throwing: AgentError.cancelled)
            }
        }
    }
}

private struct WaitingState {
    var continuation: CheckedContinuation<AgentRunResult, Error>?
    var cancelled = false
}

final class StreamingAgent: AgentRunning, @unchecked Sendable {
    var settings = AgentSettings()
    var presence: AgentPresence
    init(presence: AgentPresence) { self.presence = presence }
    func discover(settings: AgentSettings) -> AgentPresence { presence }
    func isolationCopy(for presence: AgentPresence) -> String { "" }
    func ensureInteractiveSession() throws -> SessionHandle {
        SessionHandle(executable: URL(fileURLWithPath: "/usr/bin/true"))
    }
    func cancelCurrent() {}
    func run(_ request: AgentRunRequest, onEvent: (@Sendable (AgentEvent) -> Void)?) async throws -> AgentRunResult {
        onEvent?(AgentEvent(message: "工具调用"))
        try await Task.sleep(nanoseconds: 200_000_000)
        try FileManager.default.createDirectory(at: request.outputFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "streamed".write(to: request.outputFile, atomically: true, encoding: .utf8)
        return AgentRunResult(exitCode: 0, events: [AgentEvent(message: "工具调用")], lastMessage: "streamed")
    }
}

private func tui() throws {
    let root = try tempDir()
    let shelf = ShelfStore(fileURL: root.appendingPathComponent("shelf.json"))
    let part = root.appendingPathComponent("a.pdf")
    try Data("x".utf8).write(to: part)
    let item = try shelf.add(Item(
        kind: .pdf,
        title: "a.pdf",
        sourceURL: URL(fileURLWithPath: "/secret/original.pdf"),
        parts: [ItemPart(name: "a.pdf", url: part)]
    ))
    let none = TUIService(shelf: shelf, agent: FakeAgent(presence: .none), inboxRoot: root.appendingPathComponent("TUIInbox"))
    do {
        _ = try none.send(itemIDs: [item.id], text: "hi")
        fail("tui no agent")
    } catch let error as TUIError {
        expectEqual(error, .noAgent)
    }
    expectEqual(shelf.item(id: item.id)?.status, .idle)

    let missing = URL(fileURLWithPath: root.appendingPathComponent("no-such-grok-\(UUID().uuidString)").path)
    do {
        _ = try TUIService(
            shelf: shelf,
            agent: FakeAgent(presence: .grok(path: missing, isolation: .tui)),
            inboxRoot: root.appendingPathComponent("MissingTUI")
        ).send(itemIDs: [item.id], text: "hi")
        fail("missing tui binary should throw")
    } catch let error as TUIError {
        expectEqual(error, .launchFailed)
    }
    expectEqual(shelf.item(id: item.id)?.status, .idle)

    let original = URL(fileURLWithPath: "/secret/original-\(UUID().uuidString).pdf")
    let copy = root.appendingPathComponent("copy.pdf")
    try Data("payload".utf8).write(to: copy)
    let item2 = try shelf.add(Item(kind: .pdf, title: "copy.pdf", sourceURL: original, parts: [ItemPart(name: "copy.pdf", url: copy)]))
    let prepared = try TUIService(
        shelf: shelf,
        agent: FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .tui)),
        inboxRoot: root.appendingPathComponent("TUIInbox")
    ).send(itemIDs: [item2.id], text: "哪几条不能对外说")
    expectEqual(shelf.item(id: item2.id)?.status, .sent)
    expect(!prepared.injection.contains(original.path), "tui original path")
    expect(prepared.injection.contains("copy.pdf"), "tui relative")
    expectEqual(try String(contentsOf: prepared.cwd.appendingPathComponent("copy.pdf"), encoding: .utf8), "payload")
    expectEqual(prepared.cwd.lastPathComponent, "session")
    expect(prepared.session.arguments.contains("-C"), "tui cd")
    expect(prepared.session.arguments.contains(prepared.cwd.path), "tui cd path")
    expect(prepared.session.arguments.contains("--no-alt-screen"), "tui no alt screen")
    expect(prepared.session.arguments.contains("--disable"), "tui disable features")
    expect(prepared.session.arguments.contains("apps"), "tui no bundled apps mcp")
    expect(prepared.session.arguments.contains("hooks"), "tui no hooks feature")
    expect(prepared.session.arguments.contains("--ask-for-approval"), "codex tui auto approve")
    expect(prepared.session.arguments.contains("never"), "codex tui never ask")
    expect(!prepared.session.arguments.contains("--dangerously-bypass-approvals-and-sandbox"), "tui no bypass")
    expect(prepared.session.environment.contains { $0 == "CODEX_HOME=\(prepared.isolatedHome.path)" }, "tui isolated home")
    expect(prepared.isolatedHome.lastPathComponent == "codex-home", "codex home dir")
    let isolatedConfig = try String(contentsOf: prepared.isolatedHome.appendingPathComponent("config.toml"), encoding: .utf8)
    expect(isolatedConfig.contains("trust_level"), "isolated trust")
    expect(isolatedConfig.contains(prepared.cwd.resolvingSymlinksInPath().path), "isolated trusts cwd")
    expect(!isolatedConfig.contains("mcp_servers"), "no user mcp")
    expect(!FileManager.default.fileExists(atPath: prepared.isolatedHome.appendingPathComponent("hooks.json").path), "no user hooks")

    let fakeUser = root.appendingPathComponent("fake-codex", isDirectory: true)
    try FileManager.default.createDirectory(at: fakeUser, withIntermediateDirectories: true)
    try Data("login-token".utf8).write(to: fakeUser.appendingPathComponent("auth.json"))
    try IsolatedCodexHome.copyLogin(from: fakeUser, into: prepared.isolatedHome)
    expectEqual(try String(contentsOf: prepared.isolatedHome.appendingPathComponent("auth.json"), encoding: .utf8), "login-token")
    let mode = (try FileManager.default.attributesOfItem(atPath: prepared.isolatedHome.appendingPathComponent("auth.json").path)[.posixPermissions] as? NSNumber)?.intValue ?? 0
    expect(mode & 0o777 == 0o600, "auth mode")

    let revertFile = root.appendingPathComponent("revert.pdf")
    try Data("revert".utf8).write(to: revertFile)
    let revertItem = try shelf.add(Item(kind: .pdf, title: "revert.pdf", sourceURL: revertFile, parts: [ItemPart(name: "revert.pdf", url: revertFile)]))
    let revertTUI = TUIService(
        shelf: shelf,
        agent: FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .tui)),
        inboxRoot: root.appendingPathComponent("RevertInbox")
    )
    _ = try revertTUI.send(itemIDs: [revertItem.id], text: "回滚")
    expectEqual(shelf.item(id: revertItem.id)?.status, .sent)
    revertTUI.revertSend(itemIDs: [revertItem.id])
    expectEqual(shelf.item(id: revertItem.id)?.status, .idle, "revert send")
    expectEqual(shelf.item(id: revertItem.id)?.isolationShown, IsolationShown.none, "revert isolation")

    let output = root.appendingPathComponent("summary.md")
    try Data("总结正文".utf8).write(to: output)
    try shelf.patch(id: item2.id) { live in
        live.status = .done
        live.output = output
        live.title = "summary.md"
    }
    let withOutput = try TUIService(
        shelf: shelf,
        agent: FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .tui)),
        inboxRoot: root.appendingPathComponent("TUIInbox")
    ).send(itemIDs: [item2.id], text: "看结果", sessionDirectory: prepared.cwd)
    expectEqual(shelf.item(id: item2.id)?.status, .done, "done stays drag-ready")
    expect(withOutput.injection.contains("summary.md"), "tui includes output")
    expect(!withOutput.injection.contains(original.path), "output send no original")
    expectEqual(try String(contentsOf: withOutput.cwd.appendingPathComponent("summary.md"), encoding: .utf8), "总结正文")

    let again = try TUIService(
        shelf: shelf,
        agent: FakeAgent(presence: .codex(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .tui)),
        inboxRoot: root.appendingPathComponent("TUIInbox")
    ).send(itemIDs: [item2.id], text: "第二句", sessionDirectory: prepared.cwd)
    expectEqual(again.cwd, prepared.cwd)
    expect(again.injection.contains("copy.pdf"), "reuse name")
    expect(again.injection.contains("第二句"), "second text")

    let grokPrepared = try TUIService(
        shelf: shelf,
        agent: FakeAgent(presence: .grok(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .tui)),
        inboxRoot: root.appendingPathComponent("GrokInbox")
    ).send(itemIDs: [item2.id], text: "用 Grok 看")
    expect(grokPrepared.session.arguments.contains("--cwd"), "grok cwd")
    expect(grokPrepared.session.arguments.contains("--no-alt-screen"), "grok no alt")
    expect(grokPrepared.session.arguments.contains("--always-approve"), "grok tui auto approve")
    expect(!grokPrepared.session.arguments.contains("bypassPermissions"), "grok no bypass")
    expect(grokPrepared.session.environment.contains { $0.hasPrefix("GROK_HOME=") }, "grok home")
    expectEqual(grokPrepared.isolatedHome.lastPathComponent, "grok-home")
    let grokConfig = try String(contentsOf: grokPrepared.isolatedHome.appendingPathComponent("config.toml"), encoding: .utf8)
    expect(!grokConfig.contains("mcp_servers"), "grok no mcp")
    let grokUser = root.appendingPathComponent("fake-grok", isDirectory: true)
    try FileManager.default.createDirectory(at: grokUser, withIntermediateDirectories: true)
    try Data("grok-login".utf8).write(to: grokUser.appendingPathComponent("auth.json"))
    try IsolatedGrokHome.copyLogin(from: grokUser, into: grokPrepared.isolatedHome)
    expectEqual(try String(contentsOf: grokPrepared.isolatedHome.appendingPathComponent("auth.json"), encoding: .utf8), "grok-login")

    let grokSeedUser = root.appendingPathComponent("grok-user-config", isDirectory: true)
    try FileManager.default.createDirectory(at: grokSeedUser, withIntermediateDirectories: true)
    try Data("""
    [ui]
    permission_mode = "always-approve"
    yolo = true

    [privacy]
    privacy_banner_acked = "2026-08-07T12:11:23Z"

    [mcp_servers.forklight]
    command = "/tmp/forklight"
    """.utf8).write(to: grokSeedUser.appendingPathComponent("config.toml"))
    let grokSeedHome = root.appendingPathComponent("grok-seed-home", isDirectory: true)
    try IsolatedGrokHome.prepare(at: grokSeedHome, userHome: grokSeedUser)
    let seeded = try String(contentsOf: grokSeedHome.appendingPathComponent("config.toml"), encoding: .utf8)
    expect(seeded.contains("privacy_banner_acked = \"2026-08-07T12:11:23Z\""), "copy privacy ack")
    expect(!seeded.contains("mcp_servers"), "seed has no mcp")
    expect(!seeded.contains("always-approve"), "seed has no always-approve")
    expect(!seeded.contains("yolo"), "seed has no yolo")
    try Data("keep-me\n".utf8).write(to: grokSeedHome.appendingPathComponent("config.toml"))
    try IsolatedGrokHome.prepare(at: grokSeedHome, userHome: grokSeedUser)
    expectEqual(
        try String(contentsOf: grokSeedHome.appendingPathComponent("config.toml"), encoding: .utf8),
        "keep-me\n",
        "second prepare does not overwrite"
    )

    let claudePrepared = try TUIService(
        shelf: shelf,
        agent: FakeAgent(presence: .claude(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .tui)),
        inboxRoot: root.appendingPathComponent("ClaudeInbox")
    ).send(itemIDs: [item2.id], text: "用 Claude 看")
    expect(claudePrepared.session.arguments.last == claudePrepared.injection &&
           !claudePrepared.session.arguments.contains("--add-dir"), "variadic extra directories captured the first terminal message")
    expect(claudePrepared.session.arguments.contains("--strict-mcp-config"), "claude strict mcp")
    expect(claudePrepared.session.arguments.contains("--setting-sources"), "claude skip user settings")
    expect(claudePrepared.session.arguments.contains("--permission-mode"), "claude tui permission mode")
    expect(claudePrepared.session.arguments.contains("bypassPermissions"), "claude tui auto approve")
    expect(!claudePrepared.session.arguments.contains("--dangerously-skip-permissions"), "claude uses permission-mode not skip flag")
    expect(!claudePrepared.session.arguments.contains("--bare"), "claude keeps auth")
    expect(claudePrepared.session.environment.contains { $0.hasPrefix("CLAUDE_CONFIG_DIR=") }, "claude config dir")

    let geminiPrepared = try TUIService(
        shelf: shelf,
        agent: FakeAgent(presence: .gemini(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .tui)),
        inboxRoot: root.appendingPathComponent("GeminiInbox")
    ).send(itemIDs: [item2.id], text: "用 Gemini 看")
    expect(geminiPrepared.session.arguments.contains("--prompt"), "gemini prompt")
    expect(geminiPrepared.session.arguments.contains("--yolo"), "gemini tui yolo")
    expect(geminiPrepared.session.environment.contains { $0.hasPrefix("GEMINI_CONFIG_DIR=") }, "gemini config dir")

    let opencodePrepared = try TUIService(
        shelf: shelf,
        agent: FakeAgent(presence: .opencode(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .tui)),
        inboxRoot: root.appendingPathComponent("OpenCodeInbox")
    ).send(itemIDs: [item2.id], text: "用 OpenCode 看")
    expect(opencodePrepared.session.arguments.contains("--prompt"), "opencode prompt")
    expect(opencodePrepared.session.arguments.contains(opencodePrepared.cwd.path), "opencode project")
    expect(opencodePrepared.session.arguments.contains("--auto"), "opencode tui auto")
    expect(opencodePrepared.session.environment.contains { $0.hasPrefix("OPENCODE_CONFIG_DIR=") }, "opencode config dir")
    expectEqual(opencodePrepared.isolatedHome.lastPathComponent, "opencode-home")
    expect(opencodePrepared.feedOnLaunch == false, "opencode is tui")

    let cursorPrepared = try TUIService(
        shelf: shelf,
        agent: FakeAgent(presence: .cursor(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .tui)),
        inboxRoot: root.appendingPathComponent("CursorInbox")
    ).send(itemIDs: [item2.id], text: "用 Cursor 看")
    expect(cursorPrepared.session.arguments.contains { $0.contains("用 Cursor 看") }, "cursor prompt")
    expect(cursorPrepared.session.arguments.contains("--yolo"), "cursor tui yolo")
    expect(!cursorPrepared.session.arguments.contains("--force"), "cursor tui no force")

    let kimiPrepared = try TUIService(
        shelf: shelf,
        agent: FakeAgent(presence: .kimi(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .tui)),
        inboxRoot: root.appendingPathComponent("KimiInbox")
    ).send(itemIDs: [item2.id], text: "用 Kimi 看")
    expect(kimiPrepared.session.arguments.contains { $0.contains("用 Kimi 看") }, "kimi prompt")
    expect(!kimiPrepared.session.arguments.contains("-p"), "kimi tui no -p")
    expect(!kimiPrepared.session.arguments.contains("--prompt"), "kimi tui no --prompt")
    expect(kimiPrepared.session.arguments.contains("--yolo"), "kimi tui yolo")
    expect(!kimiPrepared.session.environment.contains { $0.hasPrefix("KIMI_CODE_HOME=") }, "kimi no fake home")

    let codebuddyPrepared = try TUIService(
        shelf: shelf,
        agent: FakeAgent(presence: .codebuddy(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .tui)),
        inboxRoot: root.appendingPathComponent("CodeBuddyInbox")
    ).send(itemIDs: [item2.id], text: "用 CodeBuddy 看")
    expect(codebuddyPrepared.session.arguments.contains { $0.contains("用 CodeBuddy 看") }, "codebuddy prompt")
    expect(codebuddyPrepared.session.arguments.contains("--dangerously-skip-permissions"), "codebuddy tui skip")

    let qwenPrepared = try TUIService(
        shelf: shelf,
        agent: FakeAgent(presence: .qwen(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .tui)),
        inboxRoot: root.appendingPathComponent("QwenInbox")
    ).send(itemIDs: [item2.id], text: "用 Qwen 看")
    expect(qwenPrepared.session.arguments.contains("--prompt"), "qwen prompt")
    expect(qwenPrepared.session.arguments.contains("--yolo"), "qwen tui yolo")
    expect(!qwenPrepared.session.environment.contains { $0.hasPrefix("GEMINI_CONFIG_DIR=") }, "qwen no gemini home")

    let cliPrepared = try TUIService(
        shelf: shelf,
        agent: FakeAgent(presence: .custom(
            id: "cli",
            title: "LLM",
            path: URL(fileURLWithPath: "/usr/bin/true"),
            kind: .cli,
            isolation: .tui
        )),
        inboxRoot: root.appendingPathComponent("CLIInbox")
    ).send(itemIDs: [item2.id], text: "译成中文")
    expectEqual(cliPrepared.session.arguments, ["-l"])
    expectEqual(cliPrepared.session.executable, CLICommand.shellExecutable())
    expect(cliPrepared.feedOnLaunch, "cli feeds shell")
    expect(cliPrepared.injection.contains("/usr/bin/true"), "cli binary")
    expect(cliPrepared.injection.contains("译成中文"), "cli prompt")
    expect(!cliPrepared.injection.contains(original.path), "cli no original")

    let originalBundle = root.appendingPathComponent("bundle", isDirectory: true)
    try FileManager.default.createDirectory(at: originalBundle, withIntermediateDirectories: true)
    try Data("inside".utf8).write(to: originalBundle.appendingPathComponent("a.txt"))
    let inboxBundle = root.appendingPathComponent("inbox-bundle", isDirectory: true)
    try FileManager.default.copyItem(at: originalBundle, to: inboxBundle)
    let folderTUI = try shelf.add(Item(
        kind: .folder,
        title: "bundle",
        sourceURL: originalBundle,
        parts: [ItemPart(name: "bundle", url: inboxBundle)]
    ))
    let folderSend = try TUIService(
        shelf: shelf,
        agent: FakeAgent(presence: .grok(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .tui)),
        inboxRoot: root.appendingPathComponent("TUIFolder")
    ).send(itemIDs: [folderTUI.id], text: "看这个目录")
    expectEqual(try String(contentsOf: folderSend.cwd.appendingPathComponent("bundle/a.txt"), encoding: .utf8), "inside")
    expectEqual(try String(contentsOf: originalBundle.appendingPathComponent("a.txt"), encoding: .utf8), "inside")
    expect(!folderSend.injection.contains(originalBundle.path), "folder tui original path")
    expect(folderSend.injection.contains("bundle"), "folder tui relative")
    expectEqual(shelf.item(id: folderTUI.id)?.status, .sent)

    let extra = root.appendingPathComponent("from-result.md")
    try Data("result-body".utf8).write(to: extra)
    let keepIdleFile = root.appendingPathComponent("keep-idle.md")
    try Data("keep".utf8).write(to: keepIdleFile)
    let keepIdle = try shelf.add(Item(
        kind: .markdown,
        title: "keep-idle.md",
        sourceURL: keepIdleFile,
        parts: [ItemPart(name: "keep-idle.md", url: keepIdleFile)]
    ))
    let extraSend = try TUIService(
        shelf: shelf,
        agent: FakeAgent(presence: .grok(path: URL(fileURLWithPath: "/usr/bin/true"), isolation: .tui)),
        inboxRoot: root.appendingPathComponent("TUIResult")
    ).send(itemIDs: [], text: "看结果", extraFiles: [extra])
    expectEqual(try String(contentsOf: extraSend.cwd.appendingPathComponent("from-result.md"), encoding: .utf8), "result-body")
    expect(extraSend.injection.contains("from-result.md"), "result file listed")
    expectEqual(extraSend.itemIDs, [])
    expectEqual(shelf.item(id: keepIdle.id)?.status, .idle, "sending a result does not mark inputs sent")
    expectEqual(shelf.item(id: folderTUI.id)?.status, .sent, "extra files do not patch other items")
}

private func pasteboard() throws {
    let root = try tempDir()
    let file = root.appendingPathComponent("note.md")
    try Data("hello".utf8).write(to: file)
    let md = Item(kind: .markdown, title: "note.md", sourceURL: file, parts: [ItemPart(name: "note.md", url: file)])
    let mdRep = PasteboardService.representation(for: md)
    expectEqual(mdRep.plainText, "hello")
    expect(mdRep.utis.contains(UTType.fileURL.identifier), "file uti")
    expect(mdRep.utis.contains(UTType.utf8PlainText.identifier), "text uti")

    let zipPath = root.appendingPathComponent("archive.zip")
    try Data("PK".utf8).write(to: zipPath)
    let zipItem = Item(kind: .file, title: "archive.zip", sourceURL: zipPath, parts: [ItemPart(name: "archive.zip", url: zipPath)])
    let zipRep = PasteboardService.representation(for: zipItem)
    expectEqual(zipRep.fileURLs.map(\.lastPathComponent), ["archive.zip"])
    expect(zipRep.plainText == nil, "zip is not text")
    expect(zipRep.utis.contains(UTType.fileURL.identifier), "zip file uti")

    let link = URL(string: "https://example.com")!
    let linkFile = root.appendingPathComponent("link.txt")
    try Data(link.absoluteString.utf8).write(to: linkFile)
    let urlItem = Item(kind: .url, title: "example.com", sourceURL: link, parts: [ItemPart(name: "link.txt", url: linkFile)])
    let urlRep = PasteboardService.representation(for: urlItem)
    expect(urlRep.fileURLs.isEmpty, "url has no staged file")
    expectEqual(urlRep.plainText, link.absoluteString)
    expectEqual(urlRep.webURL, Optional(link))
    expect(PasteboardService.promisedUTIs(for: urlItem).contains(UTType.url.identifier), "url uti")
    expect(!PasteboardService.promisedUTIs(for: urlItem).contains(UTType.fileURL.identifier), "url no file uti")
    let urlBoard = NSPasteboard.withUniqueName()
    defer { urlBoard.releaseGlobally() }
    PasteboardService.copy(urlItem, to: urlBoard)
    let urlFiles = urlBoard.readObjects(forClasses: [NSURL.self], options: [
        .urlReadingFileURLsOnly: true
    ]) as? [URL] ?? []
    expect(urlFiles.isEmpty, "url copy has no file")
    expectEqual(urlBoard.string(forType: .string), link.absoluteString)

    let folder = root.appendingPathComponent("web", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let page = folder.appendingPathComponent("page.md")
    try Data("# page".utf8).write(to: page)
    let png = folder.appendingPathComponent("snapshot.png")
    try raster(.png).write(to: png)
    let urlFile = folder.appendingPathComponent("url.txt")
    try Data("https://example.com".utf8).write(to: urlFile)
    let web = Item(
        kind: .web,
        title: "Example",
        sourceURL: URL(string: "https://example.com")!,
        parts: [
            ItemPart(name: "url.txt", url: urlFile),
            ItemPart(name: "page.md", url: page),
            ItemPart(name: "snapshot.png", url: png),
        ]
    )
    let webRep = PasteboardService.representation(for: web)
    expectEqual(webRep.fileURLs.first?.lastPathComponent, "Example")
    expect(webRep.fileURLs.first != folder, "web drag is a named copy")
    expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("page.md").path), "inbox web folder stays")
    expect(FileManager.default.fileExists(atPath: webRep.fileURLs[0].appendingPathComponent("page.md").path), "named web folder has page.md")
    expectEqual(webRep.plainText, "# page")
    expect(webRep.pngData?.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) == true, "web png flavor")

    let slashWeb = Item(
        kind: .web,
        title: "Foo/Bar:Baz",
        sourceURL: URL(string: "https://example.com/x")!,
        parts: web.parts
    )
    expectEqual(PasteboardService.representation(for: slashWeb).fileURLs.first?.lastPathComponent, "Foo-Bar-Baz")
    let blankWeb = Item(
        kind: .web,
        title: "  ",
        sourceURL: URL(string: "https://example.com/y")!,
        parts: web.parts
    )
    expectEqual(PasteboardService.representation(for: blankWeb).fileURLs.first?.lastPathComponent, "网站")

    let output = root.appendingPathComponent("summary.md")
    try Data("result".utf8).write(to: output)
    let done = Item(
        kind: .markdown,
        title: "summary.md",
        sourceURL: URL(fileURLWithPath: "/tmp/source.pdf"),
        parts: [ItemPart(name: "source.pdf", url: URL(fileURLWithPath: "/tmp/source.pdf"))],
        status: .done,
        output: output
    )
    expectEqual(PasteboardService.representation(for: done).fileURLs, [output])
    expectEqual(PasteboardService.representation(for: done).plainText, "result")
    expect(!PasteboardService.export(done).isEmpty, "export writers")

    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    PasteboardService.copy(done, to: pasteboard)
    let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [
        .urlReadingFileURLsOnly: true
    ]) as? [URL] ?? []
    expectEqual(urls.first?.path, output.path)
    let desktop = root.appendingPathComponent("Desktop", isDirectory: true)
    try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
    let landed = desktop.appendingPathComponent("summary.md")
    guard let fromBoard = urls.first else {
        fail("pasteboard missing file url")
        return
    }
    try FileManager.default.copyItem(at: fromBoard, to: landed)
    expectEqual(try String(contentsOf: landed, encoding: .utf8), "result")

    let jpegFile = root.appendingPathComponent("photo.jpg")
    try raster(.jpeg).write(to: jpegFile)
    let jpegItem = Item(
        kind: .image,
        title: "photo.jpg",
        sourceURL: jpegFile,
        parts: [ItemPart(name: "photo.jpg", url: jpegFile)]
    )
    let jpegRep = PasteboardService.representation(for: jpegItem)
    expectEqual(jpegRep.fileURLs, [jpegFile])
    let jpegPNG = jpegRep.pngData ?? Data()
    expect(jpegPNG.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), "jpeg exports png magic")
    expect(!jpegPNG.starts(with: [0xFF, 0xD8]), "jpeg flavor is not jpeg bytes")

    let pngFile = root.appendingPathComponent("shot.png")
    let pngBytes = raster(.png)
    try pngBytes.write(to: pngFile)
    let pngItem = Item(
        kind: .image,
        title: "shot.png",
        sourceURL: pngFile,
        parts: [ItemPart(name: "shot.png", url: pngFile)]
    )
    expectEqual(PasteboardService.representation(for: pngItem).pngData, pngBytes)

    let oneFile = root.appendingPathComponent("one.md")
    let twoFile = root.appendingPathComponent("two.md")
    try Data("one-body".utf8).write(to: oneFile)
    try Data("two-body".utf8).write(to: twoFile)
    let one = Item(kind: .markdown, title: "one.md", sourceURL: oneFile, parts: [ItemPart(name: "one.md", url: oneFile)])
    let two = Item(kind: .markdown, title: "two.md", sourceURL: twoFile, parts: [ItemPart(name: "two.md", url: twoFile)])
    let running = Item(
        kind: .markdown,
        title: "run.md",
        sourceURL: oneFile,
        parts: [ItemPart(name: "run.md", url: oneFile)],
        status: .running
    )
    expectEqual(PasteboardService.exportGroup(starting: one, selection: [one, two]).map(\.title), ["one.md", "two.md"])
    expectEqual(PasteboardService.exportGroup(starting: two, selection: [one]).map(\.title), ["two.md"])
    expect(PasteboardService.exportGroup(starting: running, selection: [running, one]).isEmpty, "running start does not drag")
    expectEqual(PasteboardService.exportGroup(starting: one, selection: [running, one, two]).map(\.title), ["one.md", "two.md"])
    let shelfBoard = NSPasteboard.withUniqueName()
    defer { shelfBoard.releaseGlobally() }
    shelfBoard.clearContents()
    expect(PasteboardService.isShelfDrag(shelfBoard) == false, "empty board is not shelf drag")
    PasteboardService.markShelfDrag(on: shelfBoard)
    expect(PasteboardService.isShelfDrag(shelfBoard), "marked board is shelf drag")
    PasteboardService.clearShelfDrag(on: shelfBoard)
    expect(PasteboardService.isShelfDrag(shelfBoard) == false, "cleared board is still shelf drag")
    expectEqual(
        Set(PasteboardService.fileURLs(for: [one, two]).map(\.lastPathComponent)),
        ["one.md", "two.md"]
    )

    let multiBoard = NSPasteboard.withUniqueName()
    defer { multiBoard.releaseGlobally() }
    PasteboardService.copy([one, two], to: multiBoard)
    let copied = (multiBoard.readObjects(forClasses: [NSURL.self], options: [
        .urlReadingFileURLsOnly: true
    ]) as? [URL] ?? []).map(\.lastPathComponent)
    expectEqual(Set(copied), ["one.md", "two.md"])
    expectEqual(try String(contentsOf: oneFile, encoding: .utf8), "one-body")
    expectEqual(try String(contentsOf: twoFile, encoding: .utf8), "two-body")

    let singleStill = PasteboardService.representation(for: one)
    expectEqual(singleStill.plainText, "one-body")
    expect(singleStill.utis.contains(UTType.fileURL.identifier), "single file uti")
    expect(singleStill.utis.contains(UTType.utf8PlainText.identifier), "single text uti")
}

private func pasteboardMultiDrag() async throws {
    let root = try tempDir()
    let oneFile = root.appendingPathComponent("alpha.md")
    let twoFile = root.appendingPathComponent("beta.md")
    try Data("alpha".utf8).write(to: oneFile)
    try Data("beta".utf8).write(to: twoFile)
    let one = Item(kind: .markdown, title: "alpha.md", sourceURL: oneFile, parts: [ItemPart(name: "alpha.md", url: oneFile)])
    let two = Item(kind: .markdown, title: "beta.md", sourceURL: twoFile, parts: [ItemPart(name: "beta.md", url: twoFile)])
    let provider = PasteboardService.itemProvider(for: [one, two])
    let filenamesType = "NSFilenamesPboardType"
    let receiver = NSPasteboard.withUniqueName()
    defer { receiver.releaseGlobally() }
    receiver.clearContents()
    expect(receiver.writeObjects([oneFile as NSURL]), "write first drag URL")
    PasteboardService.markShelfDrag(on: receiver)
    PasteboardService.attachFileListToDragPasteboard([oneFile, twoFile], to: receiver)
    let actual = receiver.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    expectEqual(actual?.map(\.path), [oneFile.path, twoFile.path], "file receiver lost the first URL or reordered the pair")
    expectEqual(receiver.propertyList(forType: .init(filenamesType)) as? [String], [oneFile.path, twoFile.path])
    PasteboardService.clearShelfDrag(on: receiver)
    expectEqual(try actual?.map { try String(contentsOf: $0, encoding: .utf8) }, ["alpha", "beta"])
    expect(
        provider.hasItemConformingToTypeIdentifier(filenamesType)
            || provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
        "multi drag advertises files"
    )
    var paths: [String] = []
    if provider.hasItemConformingToTypeIdentifier(filenamesType) {
        let data = try await loadProviderData(provider, filenamesType)
        let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        paths = object as? [String] ?? []
    }
    if paths.count < 2, provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
        let data = try await loadProviderData(provider, UTType.fileURL.identifier)
        if let url = URL(dataRepresentation: data, relativeTo: nil) {
            paths.append(url.path)
        }
    }
    expectEqual(Set(paths.map { URL(fileURLWithPath: $0).lastPathComponent }), ["alpha.md", "beta.md"])
}

private func loadProviderData(_ provider: NSItemProvider, _ type: String) async throws -> Data {
    try await withCheckedThrowingContinuation { continuation in
        _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, error in
            if let data {
                continuation.resume(returning: data)
            } else {
                continuation.resume(throwing: error ?? NSError(domain: "DropAgentCheck", code: 20))
            }
        }
    }
}

private func pasteboardDragLandsFile() async throws {
    let root = try tempDir()
    let output = root.appendingPathComponent("summary.md")
    try Data("result-from-drag\n".utf8).write(to: output)
    let done = Item(
        kind: .markdown,
        title: "summary.md",
        sourceURL: URL(fileURLWithPath: "/tmp/source.pdf"),
        parts: [ItemPart(name: "source.pdf", url: URL(fileURLWithPath: "/tmp/source.pdf"))],
        status: .done,
        output: output
    )
    let provider = PasteboardService.itemProvider(for: done)
    expect(!provider.registeredTypeIdentifiers.isEmpty, "drag types")
    expect(provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier), "drag advertises file url")
    let desktop = root.appendingPathComponent("Desktop", isDirectory: true)
    try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
    let source = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "DropAgentCheck", code: 1))
                }
            }
            return
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
            if let url = item as? URL {
                continuation.resume(returning: url)
            } else if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                continuation.resume(returning: url)
            } else {
                continuation.resume(throwing: error ?? NSError(domain: "DropAgentCheck", code: 2))
            }
        }
    }
    expectEqual(source.lastPathComponent, "summary.md")
    let landed = desktop.appendingPathComponent(source.lastPathComponent)
    try FileManager.default.copyItem(at: source, to: landed)
    expectEqual(try String(contentsOf: landed, encoding: .utf8), "result-from-drag\n")
}

private func pasteboardWebFolderLands() async throws {
    let root = try tempDir()
    let folder = root.appendingPathComponent("site", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let page = folder.appendingPathComponent("page.md")
    let shot = folder.appendingPathComponent("snapshot.png")
    let link = folder.appendingPathComponent("url.txt")
    try Data("# page body".utf8).write(to: page)
    try Data([0x89, 0x50, 0x4E, 0x47]).write(to: shot)
    try Data("https://example.com".utf8).write(to: link)
    let web = Item(
        kind: .web,
        title: "Example",
        sourceURL: URL(string: "https://example.com")!,
        parts: [
            ItemPart(name: "url.txt", url: link),
            ItemPart(name: "page.md", url: page),
            ItemPart(name: "snapshot.png", url: shot),
        ]
    )
    let provider = PasteboardService.itemProvider(for: web)
    let source = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: error ?? NSError(domain: "DropAgentCheck", code: 3)) }
            }
            return
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
            if let url = item as? URL {
                continuation.resume(returning: url)
            } else if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                continuation.resume(returning: url)
            } else {
                continuation.resume(throwing: error ?? NSError(domain: "DropAgentCheck", code: 4))
            }
        }
    }
    var isDir: ObjCBool = false
    expect(FileManager.default.fileExists(atPath: source.path, isDirectory: &isDir), "web folder exists")
    expect(isDir.boolValue, "web drag is a folder")
    expectEqual(source.lastPathComponent, "Example")
    expect(FileManager.default.fileExists(atPath: source.appendingPathComponent("page.md").path), "folder has page.md")
    expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("page.md").path), "inbox site folder stays")
    let desktop = root.appendingPathComponent("Desktop", isDirectory: true)
    try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
    let landed = desktop.appendingPathComponent(source.lastPathComponent)
    try FileManager.default.copyItem(at: source, to: landed)
    expectEqual(try String(contentsOf: landed.appendingPathComponent("page.md"), encoding: .utf8), "# page body")
}

private func pasteboardFolderLands() async throws {
    let root = try tempDir()
    let original = root.appendingPathComponent("bundle", isDirectory: true)
    try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
    try Data("folder-notes".utf8).write(to: original.appendingPathComponent("notes.md"))
    let shelf = ShelfStore(fileURL: root.appendingPathComponent("shelf.json"))
    let ingest = IngestService(
        shelf: shelf,
        inboxRoot: root.appendingPathComponent("Inbox"),
        capture: CaptureService(browser: FailBrowser(), fetcher: FailFetch(), snapshot: FailSnap())
    )
    guard let item = ingest.admit(urls: [original]).admitted.first else {
        fail("folder admit for drag")
        return
    }
    expectEqual(item.kind, .folder)
    expect(item.parts.first?.url.path.hasSuffix("/") == false, "inbox folder has no trailing slash")
    let provider = PasteboardService.itemProvider(for: item)
    expect(
        provider.registeredTypeIdentifiers.contains { identifier in
            identifier == UTType.folder.identifier || identifier == UTType.fileURL.identifier
        },
        "folder drag types"
    )
    let source = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: error ?? NSError(domain: "DropAgentCheck", code: 5)) }
            }
            return
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
            if let url = item as? URL {
                continuation.resume(returning: url)
            } else if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                continuation.resume(returning: url)
            } else {
                continuation.resume(throwing: error ?? NSError(domain: "DropAgentCheck", code: 6))
            }
        }
    }
    var isDir: ObjCBool = false
    expect(FileManager.default.fileExists(atPath: source.path, isDirectory: &isDir), "dir drag exists")
    expect(isDir.boolValue, "dir drag is a folder")
    expectEqual(try String(contentsOf: source.appendingPathComponent("notes.md"), encoding: .utf8), "folder-notes")
    let desktop = root.appendingPathComponent("Desktop", isDirectory: true)
    try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
    let landed = desktop.appendingPathComponent(source.lastPathComponent)
    try FileManager.default.copyItem(at: source, to: landed)
    expectEqual(try String(contentsOf: landed.appendingPathComponent("notes.md"), encoding: .utf8), "folder-notes")
    expectEqual(try String(contentsOf: original.appendingPathComponent("notes.md"), encoding: .utf8), "folder-notes")
}

private func pasteboardClipLands() async throws {
    let root = try tempDir()
    let clipFile = root.appendingPathComponent("clip.txt")
    try Data("渠道折扣从 14% 收到 9%。".utf8).write(to: clipFile)
    let clip = Item(
        kind: .clip,
        title: "剪贴板",
        sourceURL: clipFile,
        parts: [ItemPart(name: "clip.txt", url: clipFile)]
    )
    let rep = PasteboardService.representation(for: clip)
    expectEqual(rep.plainText, "渠道折扣从 14% 收到 9%。")
    expectEqual(rep.fileURLs.map(\.lastPathComponent), ["clip.txt"])
    let provider = PasteboardService.itemProvider(for: clip)
    let source = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: error ?? NSError(domain: "DropAgentCheck", code: 7)) }
            }
            return
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
            if let url = item as? URL {
                continuation.resume(returning: url)
            } else if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                continuation.resume(returning: url)
            } else {
                continuation.resume(throwing: error ?? NSError(domain: "DropAgentCheck", code: 8))
            }
        }
    }
    expectEqual(source.lastPathComponent, "clip.txt")
    expectEqual(try String(contentsOf: source, encoding: .utf8), "渠道折扣从 14% 收到 9%。")
    let desktop = root.appendingPathComponent("Desktop", isDirectory: true)
    try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
    let landed = desktop.appendingPathComponent(source.lastPathComponent)
    try FileManager.default.copyItem(at: source, to: landed)
    expectEqual(try String(contentsOf: landed, encoding: .utf8), "渠道折扣从 14% 收到 9%。")
}

private func clipHistory() throws {
    let root = try tempDir()
    let directory = root.appendingPathComponent("Clipboard", isDirectory: true)
    let store = ClipHistoryStore(directory: directory)
    guard let hello = ClipDraft(kind: .text, title: "Hello", text: "hello") else {
        fail("text draft")
        return
    }
    store.record(hello)
    expectEqual(store.records().count, 1)
    store.record(ClipDraft(kind: .text, title: "Hello again", text: "hello")!)
    expectEqual(store.records().count, 1, "duplicate should bump")
    expectEqual(store.records()[0].title, "Hello again")

    for index in 1...10 {
        store.record(ClipDraft(kind: .text, title: "\(index)", text: "body-\(index)")!)
    }
    expectEqual(store.records().count, ClipHistoryStore.limit)
    expectEqual(store.records()[0].title, "10")
    expect(store.records().contains { $0.text == "hello" } == false, "fifo dropped oldest")

    let reloaded = ClipHistoryStore(directory: directory)
    expectEqual(reloaded.records().count, ClipHistoryStore.limit)
    expectEqual(reloaded.records()[0].title, "10")

    let first = reloaded.records()[0]
    reloaded.remove(id: first.id)
    expectEqual(reloaded.records().count, ClipHistoryStore.limit - 1)
    expect(reloaded.records().contains { $0.id == first.id } == false, "deleted row remains")

    let png = raster(.png)
    store.record(ClipDraft(kind: .image, title: "pic", imagePNG: png)!)
    let imageID = store.records()[0].id
    expect(store.imageData(for: imageID)?.isEmpty == false, "image blob missing")

    let missing = store.record(
        ClipDraft(kind: .files, title: "gone", filePaths: ["/tmp/dropagent-missing-clip.pdf"])!
    )
    expect(missing.filesMissing, "missing file should flag")

    let huge = Data(repeating: 1, count: ClipDraft.maxImageBytes + 1)
    expect(ClipDraft(kind: .image, title: "big", imagePNG: huge) == nil, "huge image should skip")

    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.clearContents()
    board.setString("secret", forType: .string)
    board.setString("1", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
    expect(ClipPasteboard.isIgnored(board), "concealed clipboard should be ignored")

    let urlDraft = ClipDraft(kind: .url, title: "example.com", text: "https://example.com/x")
    expectEqual(urlDraft?.fingerprint.hasPrefix("u:"), Optional(true))
}

private func clipboardStaging() throws {
    let root = try tempDir()
    let inbox = root.appendingPathComponent("Inbox", isDirectory: true)
    let jobs = root.appendingPathComponent("Jobs", isDirectory: true)
    let outside = root.appendingPathComponent("quote.pdf")
    try Data("quote".utf8).write(to: outside)
    let owned = inbox.appendingPathComponent("owned.pdf")
    try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
    try Data("owned".utf8).write(to: owned)
    let jobFile = jobs.appendingPathComponent("out.md")
    try FileManager.default.createDirectory(at: jobs, withIntermediateDirectories: true)
    try Data("job".utf8).write(to: jobFile)

    expectEqual(
        ClipboardStaging.filesToAdmit(
            payload: .files([outside]),
            inboxRoot: inbox,
            jobsRoot: jobs,
            suppress: false
        ),
        [outside]
    )
    expect(
        ClipboardStaging.filesToAdmit(
            payload: .files([owned, jobFile]),
            inboxRoot: inbox,
            jobsRoot: jobs,
            suppress: false
        ).isEmpty,
        "owned copies should not stage"
    )
    expectEqual(
        ClipboardStaging.filesToAdmit(
            payload: .files([owned, outside]),
            inboxRoot: inbox,
            jobsRoot: jobs,
            suppress: false
        ),
        [outside]
    )
    expect(
        ClipboardStaging.filesToAdmit(
            payload: .files([outside]),
            inboxRoot: inbox,
            jobsRoot: jobs,
            suppress: true
        ).isEmpty,
        "suppress skips staging"
    )
    expect(
        ClipboardStaging.filesToAdmit(
            payload: .text("hello"),
            inboxRoot: inbox,
            jobsRoot: jobs,
            suppress: false
        ).isEmpty,
        "text stays on clipboard"
    )
    expect(
        ClipboardStaging.filesToAdmit(
            payload: .image(Data([0x89, 0x50, 0x4E, 0x47])),
            inboxRoot: inbox,
            jobsRoot: jobs,
            suppress: false
        ).isEmpty,
        "image stays on clipboard"
    )
}

private func captureService() async throws {
    let service = CaptureService(
        browser: StubBrowser(result: .failure(.unsupportedBrowser)),
        fetcher: StubFetcher(result: .success(Data())),
        snapshot: StubSnapshot(data: nil)
    )
    do {
        _ = try await service.captureFrontBrowser()
        fail("unsupported should throw")
    } catch let error as CaptureError {
        expectEqual(error, .unsupportedBrowser)
    }

    let url = URL(string: "https://example.com/page")!
    let page = try await CaptureService(
        browser: StubBrowser(result: .success((url, "Example"))),
        fetcher: StubFetcher(result: .failure(CaptureError.noURL)),
        snapshot: StubSnapshot(data: Data([0x89, 0x50, 0x4E, 0x47]))
    ).captureFrontBrowser()
    expectEqual(page.url, url)
    expect(page.markdown == nil, "markdown nil")
    expect(page.failures.contains(.network), "network failure")

    let login = await CaptureService(
        browser: FailBrowser(),
        fetcher: StubFetcher(result: .success(Data(#"<title>Sign in</title><form><input type="password">Log in to continue</form>"#.utf8))),
        snapshot: FailSnap(),
        pageSnapshot: StubPageSnapshot(data: Data([1, 2, 3]))
    ).captureURL(url)
    expect(login.failures.contains(.accessRequired) && login.markdown == nil, "login prompt offered as page content")
    expectEqual(login.snapshotPNG, Data([1, 2, 3]), "login wall lost partial screenshot")
    let timeout = await CaptureService(
        browser: FailBrowser(), fetcher: StubFetcher(result: .failure(URLError(.timedOut))),
        snapshot: FailSnap(), pageSnapshot: NullPageSnapshot()
    ).captureURL(url)
    expect(timeout.failures.contains(.timeout) && timeout.failures.contains(.snapshotMissing), "timeout or missing snapshot unreported")
    let restricted = await CaptureService(
        browser: FailBrowser(), fetcher: StubFetcher(result: .failure(CaptureError.accessRequired)),
        snapshot: FailSnap()
    ).captureURL(url)
    expect(restricted.failures.contains(.accessRequired) && restricted.markdown == nil, "access-required page offered as success")

    let linked = try await CaptureService(
        browser: StubBrowser(result: .success((url, "Example"))),
        fetcher: StubFetcher(result: .success(Data("<article><p><a href=\"/x\">go</a></p></article>".utf8))),
        snapshot: StubSnapshot(data: Data([0x89, 0x50, 0x4E, 0x47]))
    ).captureFrontBrowser()
    let linkedText = String(decoding: linked.markdown ?? Data(), as: UTF8.self)
    expect(linkedText.contains("[go](https://example.com/x)"), "capture resolves relative links")

    let fallback = try await CaptureService(
        browser: StubBrowser(result: .success((url, "Example"))),
        fetcher: StubFetcher(result: .success(Data("<html><p>Hi</p></html>".utf8))),
        snapshot: StubSnapshot(data: nil),
        pageSnapshot: StubPageSnapshot(data: Data([0x89, 0x50, 0x4E, 0x47]))
    ).captureFrontBrowser()
    expect(fallback.snapshotPNG != nil, "page snapshot fallback")
    expect(!fallback.failures.contains(.snapshotMissing), "fallback not labeled missing")

    let missingShot = try await CaptureService(
        browser: StubBrowser(result: .success((url, "Example"))),
        fetcher: StubFetcher(result: .success(Data("<html><p>Hi</p></html>".utf8))),
        snapshot: StubSnapshot(data: nil),
        pageSnapshot: NullPageSnapshot()
    ).captureFrontBrowser()
    expect(missingShot.snapshotPNG == nil, "nil png")
    expect(missingShot.failures.contains(.snapshotMissing), "snapshot missing labeled")

    let linkedBare = try await CaptureService(
        browser: StubBrowser(result: .success((url, "Example"))),
        fetcher: StubFetcher(result: .success(Data("<html><p><a href=\"/docs\">Docs</a></p></html>".utf8))),
        snapshot: StubSnapshot(data: Data([0x89, 0x50, 0x4E, 0x47]))
    ).captureFrontBrowser()
    let body = String(data: linkedBare.markdown ?? Data(), encoding: .utf8) ?? ""
    expect(body.contains("[Docs](https://example.com/docs)"), "capture resolves relative links without article")

    let recorder = RecordingBrowser()
    let pinned = BrowserFront(kind: .safari, pid: 4242)
    _ = try await CaptureService(
        browser: recorder,
        fetcher: StubFetcher(result: .failure(CaptureError.noURL)),
        snapshot: StubSnapshot(data: nil),
        pageSnapshot: StubPageSnapshot(data: Data([0x89]))
    ).captureFrontBrowser(target: pinned)
    expectEqual(recorder.seen, 4242)

    let snap = RecordingSnap()
    _ = try await CaptureService(
        browser: StubBrowser(result: .success((url, "Example"))),
        fetcher: StubFetcher(result: .failure(CaptureError.noURL)),
        snapshot: snap
    ).captureFrontBrowser(target: pinned)
    expectEqual(snap.pid, 4242)

    let untitled = try await CaptureService(
        browser: StubBrowser(result: .success((url, "未命名 — Safari"))),
        fetcher: StubFetcher(result: .success(Data(
            "<html><head><title>Example Domain</title></head><p>Hi</p></html>".utf8
        ))),
        snapshot: StubSnapshot(data: Data([0x89, 0x50, 0x4E, 0x47]))
    ).captureFrontBrowser()
    expectEqual(untitled.title, "Example Domain")

    let kept = try await CaptureService(
        browser: StubBrowser(result: .success((url, "Keep Me"))),
        fetcher: StubFetcher(result: .success(Data(
            "<html><head><title>Other</title></head><p>Hi</p></html>".utf8
        ))),
        snapshot: StubSnapshot(data: Data([0x89, 0x50, 0x4E, 0x47]))
    ).captureFrontBrowser()
    expectEqual(kept.title, "Keep Me")

    let hostFallback = try await CaptureService(
        browser: StubBrowser(result: .success((url, "Untitled"))),
        fetcher: StubFetcher(result: .failure(CaptureError.noURL)),
        snapshot: StubSnapshot(data: Data([0x89, 0x50, 0x4E, 0x47]))
    ).captureFrontBrowser()
    expectEqual(hostFallback.title, "example.com")

    let dropSnap = RecordingSnap()
    let dropped = await CaptureService(
        browser: FailBrowser(),
        fetcher: StubFetcher(result: .success(Data(
            "<html><head><title>Dropped Title</title></head><p>Hi</p></html>".utf8
        ))),
        snapshot: dropSnap,
        pageSnapshot: StubPageSnapshot(data: Data([0x89, 0x50, 0x4E, 0x47]))
    ).captureURL(URL(string: "https://example.com/drop")!)
    expectEqual(dropped.title, "Dropped Title")
    expect(dropped.markdown != nil, "drop capture has markdown")
    expect(dropped.snapshotPNG != nil, "drop capture uses page snapshot")
    expectEqual(dropSnap.pid, -1)
    expect(dropped.failures.isEmpty, "drop capture no failures")

    let sheet: [String: Any] = [
        kCGWindowOwnerPID as String: pid_t(99),
        kCGWindowLayer as String: 0,
        kCGWindowNumber as String: CGWindowID(1),
        kCGWindowBounds as String: ["Width": 420, "Height": 160],
    ]
    let mainWindow: [String: Any] = [
        kCGWindowOwnerPID as String: pid_t(99),
        kCGWindowLayer as String: 0,
        kCGWindowNumber as String: CGWindowID(7),
        kCGWindowBounds as String: ["Width": 1440, "Height": 900],
    ]
    expectEqual(FrontWindowSnapshot.preferredWindowNumber(from: [sheet, mainWindow], pid: 99), CGWindowID(7))
    expect(FrontWindowSnapshot.preferredWindowNumber(from: [sheet], pid: 12) == nil, "other pid ignored")
}

private final class RecordingBrowser: FrontBrowserReading, @unchecked Sendable {
    var seen: pid_t = 0
    func frontPage(of target: BrowserFront?) throws -> (url: URL, title: String) {
        seen = target?.pid ?? 0
        return (URL(string: "https://example.com")!, "Example")
    }
}

private final class RecordingSnap: WindowSnapshotting, @unchecked Sendable {
    var pid: pid_t = -1
    func snapshotFrontWindow(of pid: pid_t) async throws -> Data? {
        self.pid = pid
        return Data([0x89, 0x50, 0x4E, 0x47])
    }
}

private func liveWebAdmit() async throws {
    let (url, server) = try await TestArticle.start()
    defer { server.cancel() }
    let root = try tempDir()
    let shelf = ShelfStore(fileURL: root.appendingPathComponent("shelf.json"))
    let ingest = IngestService(
        shelf: shelf,
        inboxRoot: root.appendingPathComponent("Inbox"),
        capture: CaptureService(
            browser: StubBrowser(result: .success((url, "山雀周报"))),
            fetcher: URLSessionFetcher(),
            snapshot: StubSnapshot(data: nil),
            pageSnapshot: URLPageSnapshot()
        )
    )
    let item = try await ingest.admitCurrentPage()
    expectEqual(item.kind, .web)
    expectEqual(item.status, .idle)
    expectEqual(item.title, "山雀周报")
    expectEqual(item.sourceURL, url)
    expect(item.parts.contains { $0.name == "url.txt" }, "url.txt")
    expect(item.parts.contains { $0.name == "page.md" }, "page.md")
    expect(item.parts.contains { $0.name == "snapshot.png" }, "snapshot.png")
    expectEqual(shelf.items().count, 1)
    let urlText = item.parts.first { $0.name == "url.txt" }.flatMap { try? String(contentsOf: $0.url, encoding: .utf8) }
    expectEqual(urlText, url.absoluteString + "\n")
    let png = item.parts.first { $0.name == "snapshot.png" }.flatMap { try? Data(contentsOf: $0.url) }
    expect((png?.count ?? 0) > 32, "live web png")
    if let png, let image = NSBitmapImageRep(data: png) {
        let colors = Set(stride(from: 0, to: image.pixelsHigh, by: 9).flatMap { y in
            stride(from: 0, to: image.pixelsWide, by: 9).compactMap { x in image.colorAt(x: x, y: y) }
        })
        expect(image.pixelsWide >= 600 && image.pixelsHigh >= 400 && colors.count > 3, "live web snapshot empty")
    } else { fail("web snapshot is not an image") }
    let md = item.parts.first { $0.name == "page.md" }.flatMap { try? String(contentsOf: $0.url, encoding: .utf8) }
    expect(md?.contains("7319") == true && md?.contains("周四") == true, "live web markdown")
    expect(md?.hasSuffix("\n") == true, "page.md newline")
    expect(!(md?.split(whereSeparator: \.isNewline).contains(where: { $0 == "-" }) ?? true), "live article.md no empty list")
    fputs("live web admit: WEB \(item.title) png=\(png?.count ?? 0) md=\(md?.count ?? 0)\n", stdout)
}

private func captureDoesNotInvent() async throws {
    let root = try tempDir()
    let shelf = ShelfStore(fileURL: root.appendingPathComponent("shelf.json"))
    let ingest = IngestService(
        shelf: shelf,
        inboxRoot: root.appendingPathComponent("Inbox"),
        capture: CaptureService(browser: FailBrowser(), fetcher: FailFetch(), snapshot: FailSnap())
    )
    do {
        _ = try await ingest.admitCurrentPage()
        fail("capture should fail")
    } catch let error as IngestError {
        expectEqual(error, .captureFailed)
    }
    expect(shelf.items().isEmpty, "no fake web item")
}

private func appDoesNotImportCapture() throws {
    let macos = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let appDir = macos.appendingPathComponent("App")
    let files = try FileManager.default.contentsOfDirectory(at: appDir, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "swift" }
    expect(files.isEmpty == false, "app sources exist")
    for file in files {
        let text = try String(contentsOf: file, encoding: .utf8)
        expect(text.contains("import DropAgentCapture") == false, "\(file.lastPathComponent) imports Capture")
    }
    let manifest = try String(contentsOf: macos.appendingPathComponent("Package.swift"), encoding: .utf8)
    let appTargets = manifest.components(separatedBy: ".executableTarget(").dropFirst().filter {
        $0.contains("name: \"DropAgent\"") && $0.contains("path: \"App\"")
    }
    expect(appTargets.isEmpty == false, "DropAgent App target missing")
    for block in appTargets {
        expect(block.contains("DropAgentCapture") == false, "App target depends on Capture")
        expect(block.contains("ScreenCaptureKit") == false, "App target links ScreenCaptureKit")
    }
}

private func liveCapture() async throws {
    if try await captureFrontPageIntoShelf() == false {
        fail("requested live browser capture did not produce a WEB item")
    }
}

private func captureFrontPageIntoShelf() async throws -> Bool {
    let root = try tempDir()
    let shelf = ShelfStore(fileURL: root.appendingPathComponent("shelf.json"))
    let ingest = IngestService(
        shelf: shelf,
        inboxRoot: root.appendingPathComponent("Inbox"),
        capture: CaptureService(
            browser: AppleScriptBrowser(allowAppleScript: false),
            fetcher: URLSessionFetcher(),
            snapshot: FrontWindowSnapshot(),
            pageSnapshot: URLPageSnapshot()
        )
    )
    do {
        let item = try await ingest.admitCurrentPage()
        expectEqual(item.kind, .web, "live web kind")
        expect(item.sourceURL.scheme == "http" || item.sourceURL.scheme == "https", "live web url")
        expect(shelf.items().count == 1, "live web on shelf")
        expect(item.parts.contains { $0.name == "url.txt" }, "live url.txt")
        fputs("live capture: WEB added\n", stdout)
        return true
    } catch {
        fputs("live capture: \(error)\n", stdout)
        return false
    }
}

private func liveGrok() async throws {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? ""
    var settings = AgentSettings()
    settings.tuiEngine = .grok
    let agent = AgentService(runner: StubExecutor(), settings: settings, pathEnvironment: pathEnv, home: home)
    let presence = agent.tuiPresence(settings: settings)
    guard case .grok(let path, _) = presence else {
        fputs("live Grok: skipped (not installed)\n", stdout)
        return
    }
    fputs("live Grok: \(path.path)\n", stdout)
    fflush(stdout)

    let root = try tempDir()
    let original = root.appendingPathComponent("note.md")
    let body = "渠道折扣收到 9%。这是给 DropAgent 验收用的短材料。"
    try Data(body.utf8).write(to: original)
    let before = digest(original)

    let shelf = ShelfStore(fileURL: root.appendingPathComponent("shelf.json"))
    let ingest = IngestService(
        shelf: shelf,
        inboxRoot: root.appendingPathComponent("Inbox"),
        capture: CaptureService(browser: FailBrowser(), fetcher: FailFetch(), snapshot: FailSnap())
    )
    let admitted = ingest.admit(urls: [original])
    expect(admitted.failures.isEmpty, "live grok admit")
    guard let item = admitted.admitted.first else {
        fail("live grok admit produced no item")
        return
    }
    expectEqual(item.status, .idle)

    let prepared = try TUIService(
        shelf: shelf,
        agent: agent,
        inboxRoot: root.appendingPathComponent("TUIInbox")
    ).send(itemIDs: [item.id], text: "读一下这份材料")

    expectEqual(digest(original), before, "grok original hash")
    expectEqual(try String(contentsOf: original, encoding: .utf8), body)
    expectEqual(shelf.item(id: item.id)?.status, .sent)
    expectEqual(prepared.session.executable, path)
    expect(prepared.session.arguments.contains("--cwd"), "grok cwd")
    expect(prepared.session.arguments.contains("--no-alt-screen"), "grok no alt")
    expect(prepared.session.arguments.contains("--always-approve"), "grok tui auto approve")
    expect(prepared.session.environment.contains { $0.hasPrefix("GROK_HOME=") }, "grok home")
    expect(!prepared.injection.contains(original.path), "grok prompt original path")
    expect(prepared.injection.contains("note.md"), "grok relative")
    expectEqual(try String(contentsOf: prepared.cwd.appendingPathComponent("note.md"), encoding: .utf8), body)
    expect(try prepared.cwd.appendingPathComponent("note.md").resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true, "grok symlink")
    fputs("live Grok send: cwd=\(prepared.cwd.path)\n", stdout)
    fflush(stdout)
}

await DropAgentCheck.main()
