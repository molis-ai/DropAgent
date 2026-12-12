import DropAgentCapture
import DropAgentShelf
import Foundation

struct PageAdmitOutcome {
    var item: Item
    var needsPageCapture: Bool
}

extension IngestService {
    public func captureDroppedPages(ids: [ItemID]) async {
        for id in ids {
            await fillDroppedPage(id: id)
        }
    }

    public func admitCurrentPage(token: PageAdmitToken? = nil, selecting: Bool = true) async throws -> Item {
        let captured: PageCapture
        do {
            captured = try await capture.captureFrontBrowser(target: token?.browser)
        } catch CaptureError.unsupportedBrowser {
            throw IngestError.captureFailed
        } catch {
            throw IngestError.captureFailed
        }
        let id = ItemID()
        let folder = inboxRoot.appendingPathComponent(id.rawValue, isDirectory: true)
        let parts = try writeCapturedPage(folder: folder, captured: captured)
        let item = Item(
            id: id,
            kind: .web,
            title: captured.title,
            sourceURL: captured.url,
            parts: parts,
            event: captured.failures.map(\.rawValue).joined(separator: " · ")
        )
        try shelf.add(contentsOf: [item], selecting: selecting)
        return item
    }

    func preparePageStub(url: URL) throws -> Item {
        let id = ItemID()
        let folder = inboxRoot.appendingPathComponent(id.rawValue, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent("url.txt")
        try writeTextFile(dest, url.absoluteString)
        let item = Item(
            id: id,
            kind: .web,
            title: url.host ?? url.absoluteString,
            sourceURL: url,
            parts: [ItemPart(name: "url.txt", url: dest)],
            event: Self.pageCapturePendingEvent
        )
        return item
    }

    func fillDroppedPage(id: ItemID) async {
        guard let item = shelf.item(id: id), item.isAwaitingPage, Self.isHTTP(item.sourceURL) else { return }
        let hasText = item.parts.contains { $0.name == "page.md" }
        let hasImage = item.parts.contains { $0.name == "snapshot.png" }
        let captured: PageCapture
        if hasText {
            // The Markdown may already have been edited. Do not reload it, even
            // into memory, when the user asks for the missing screenshot.
            let png = hasImage ? nil : await capture.capturePageImage(item.sourceURL)
            captured = PageCapture(url: item.sourceURL, title: item.title, markdown: nil, snapshotPNG: png,
                                   failures: hasImage || png != nil ? [] : [.snapshotMissing])
        } else {
            captured = await capture.captureURL(item.sourceURL, includingSnapshot: !hasImage)
        }
        guard let live = shelf.item(id: id), live.isAwaitingPage, live.parts == item.parts else { return }
        let folder = inboxRoot.appendingPathComponent(id.rawValue, isDirectory: true)
        do {
            try Task.checkCancellation()
            guard UUID(uuidString: id.rawValue) != nil, OwnedCopy.isInside(folder, root: inboxRoot),
                  (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                  item.parts.allSatisfy({ OwnedCopy.isInside($0.url, root: folder) }) else { throw IngestError.copyFailed }
            let parts = try writeCapturedPage(folder: folder, captured: captured, keeping: item.parts)
            try shelf.patch(id: id) { live in
                guard live.isAwaitingPage else { return }
                live.title = captured.title
                live.parts = parts
                live.event = captured.failures.map(\.rawValue).joined(separator: " · ")
            }
        } catch {
            try? shelf.patch(id: id) { live in
                if live.isAwaitingPage {
                    live.event = error is CancellationError ? "抓取已中断" : "无法保存网页，请检查目录权限和可用空间"
                }
            }
        }
    }

    func writeCapturedPage(folder: URL, captured: PageCapture, keeping previous: [ItemPart] = []) throws -> [ItemPart] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var parts: [ItemPart] = []
        for name in ["url.txt", "page.md", "snapshot.png"] {
            if let existing = previous.first(where: { $0.name == name }) {
                parts.append(existing)
                continue
            }
            let file = folder.appendingPathComponent(name)
            switch name {
            case "url.txt":
                try writeTextFile(file, captured.url.absoluteString)
            case "page.md":
                guard let markdown = captured.markdown else { continue }
                try writeTextFile(file, markdown)
            default:
                guard let png = captured.snapshotPNG else { continue }
                try png.write(to: file, options: .atomic)
            }
            parts.append(ItemPart(name: name, url: file))
        }
        return parts
    }

    func writeTextFile(_ url: URL, _ text: String) throws {
        try writeTextFile(url, Data(text.utf8))
    }

    func writeTextFile(_ url: URL, _ data: Data) throws {
        var data = data
        if data.isEmpty == false, data.last != 0x0A {
            data.append(0x0A)
        }
        try data.write(to: url, options: .atomic)
    }
}
