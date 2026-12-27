import AppKit
import MolisDropCapture
import MolisDropShelf
import Foundation
import UniformTypeIdentifiers

public struct IngestService: Sendable {
    let shelf: ShelfStore
    let inboxRoot: URL
    let capture: CaptureService

    public init(shelf: ShelfStore, inboxRoot: URL, capture: CaptureService? = nil) {
        self.shelf = shelf
        self.inboxRoot = inboxRoot
        self.capture = capture ?? CaptureService(
            browser: AppleScriptBrowser(),
            fetcher: URLSessionFetcher(),
            snapshot: FrontWindowSnapshot(),
            pageSnapshot: URLPageSnapshot()
        )
    }

    public static let pageCapturePendingEvent = Item.pendingPageEvent

    public func admit(urls: [URL], capturePages: Bool = true, selecting: Bool = true) -> AdmitResult {
        admitFiles(urls, capturePages: capturePages, selecting: selecting)
    }

    public func admitResults(_ files: [URL], titles: [String] = [], selecting: Bool = true) -> AdmitResult {
        admitFiles(files, capturePages: false, selecting: selecting, independent: Set(files), titles: titles)
    }

    func admitFiles(_ urls: [URL], capturePages: Bool, selecting: Bool, independent: Set<URL> = [], titles: [String] = []) -> AdmitResult {
        var admitted: [Item] = []
        var failures: [AdmitFailure] = []
        var pageCaptureIDs: [ItemID] = []
        for (index, url) in urls.enumerated() {
            do {
                let title = titles.indices.contains(index) ? titles[index] : nil
                let outcome = try admitOne(url: url, capturePages: capturePages, title: title)
                var item = outcome.item
                if independent.contains(url), item.sourceURL.isFileURL, let copy = item.parts.first?.url {
                    // Results and promised files may disappear immediately after intake.
                    item.sourceURL = copy
                    item.sourceChecksum = nil
                }
                admitted.append(item)
                if outcome.needsPageCapture {
                    pageCaptureIDs.append(outcome.item.id)
                }
            } catch let error as IngestError {
                failures.append(AdmitFailure(url: url, error: error))
            } catch {
                failures.append(AdmitFailure(url: url, error: .copyFailed))
            }
        }
        do {
            try shelf.add(contentsOf: admitted, selecting: selecting)
        } catch {
            failures.append(contentsOf: admitted.map { AdmitFailure(url: $0.sourceURL, error: .copyFailed) })
            return AdmitResult(admitted: [], failures: failures)
        }
        return AdmitResult(admitted: admitted, failures: failures, pageCaptureIDs: pageCaptureIDs)
    }

    public func admitClipboard(_ clipboard: ClipboardReading, capturePages: Bool = true) throws -> [Item] {
        let payload = clipboard.read()
        if case .empty = payload { throw IngestError.emptyClipboard }
        let result = admitPayload(payload, capturePages: capturePages)
        if result.admitted.isEmpty { throw result.failures.first?.error ?? .unsupported }
        return result.admitted
    }

    public func admitPasteboard(_ pasteboard: NSPasteboard, capturePages: Bool = true) -> AdmitResult {
        admitPayload(ClipboardPayload.from(pasteboard: pasteboard), capturePages: capturePages)
    }

    public func admitPayload(_ payload: ClipboardPayload, capturePages: Bool = true, selecting: Bool = true) -> AdmitResult {
        switch payload {
        case .empty:
            return AdmitResult(admitted: [], failures: [])
        case .files(let urls):
            return admit(urls: urls, capturePages: capturePages, selecting: selecting)
        case .image(let data):
            do {
                return AdmitResult(admitted: [try admitImageData(data, selecting: selecting)], failures: [])
            } catch let error as IngestError {
                return AdmitResult(admitted: [], failures: [AdmitFailure(url: URL(fileURLWithPath: "/clipboard.png"), error: error)])
            } catch {
                return AdmitResult(admitted: [], failures: [AdmitFailure(url: URL(fileURLWithPath: "/clipboard.png"), error: .copyFailed)])
            }
        case .text(let text):
            do {
                let outcome = try admitTextPayload(text, capturePages: capturePages, selecting: selecting)
                return AdmitResult(
                    admitted: [outcome.item],
                    failures: [],
                    pageCaptureIDs: outcome.needsPageCapture ? [outcome.item.id] : []
                )
            } catch let error as IngestError {
                return AdmitResult(admitted: [], failures: [AdmitFailure(url: URL(fileURLWithPath: "/clip.txt"), error: error)])
            } catch {
                return AdmitResult(admitted: [], failures: [AdmitFailure(url: URL(fileURLWithPath: "/clip.txt"), error: .copyFailed)])
            }
        }
    }

    public func deleteOwnedCopy(_ item: Item) throws {
        try shelf.remove(ids: [item.id]) {
            try OwnedCopy.deleteInboxCopy(item, inboxRoot: inboxRoot)
        }
    }

    public func admitImageData(_ data: Data, selecting: Bool = true) throws -> Item {
        let id = ItemID()
        let folder = inboxRoot.appendingPathComponent(id.rawValue, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent("clipboard.png")
        try data.write(to: dest)
        let item = Item(
            id: id,
            kind: .image,
            title: "剪贴板图片",
            sourceURL: dest,
            parts: [ItemPart(name: "clipboard.png", url: dest)],
            sourceChecksum: FileDigest.sha256(of: data)
        )
        try shelf.add(contentsOf: [item], selecting: selecting)
        return item
    }

    public func admitPlainText(_ text: String) throws -> Item {
        try admitTextPayload(text, capturePages: true).item
    }

    func admitTextPayload(_ text: String, capturePages: Bool, selecting: Bool = true) throws -> PageAdmitOutcome {
        let url = capturePages ? Self.httpURL(from: text.trimmingCharacters(in: .whitespacesAndNewlines)) : nil
        let item = try url.map { try preparePageStub(url: $0) } ?? prepareText(text)
        try shelf.add(contentsOf: [item], selecting: selecting)
        return PageAdmitOutcome(item: item, needsPageCapture: url != nil)
    }

    private func admitOne(url: URL, capturePages: Bool, title: String? = nil) throws -> PageAdmitOutcome {
        if Self.isHTTP(url) {
            if capturePages {
                return PageAdmitOutcome(item: try preparePageStub(url: url), needsPageCapture: true)
            }
            return PageAdmitOutcome(
                item: try prepareText(url.absoluteString, forcedKind: .url, title: url.host ?? url.absoluteString, source: url),
                needsPageCapture: false
            )
        }
        guard url.isFileURL else { throw IngestError.unsupported }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw IngestError.missingSource
        }
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        if values.isSymbolicLink == true {
            throw IngestError.symlinkRejected
        }
        if isDir.boolValue {
            let root = inboxRoot.resolvingSymlinksInPath().standardizedFileURL
            guard root.path != url.resolvingSymlinksInPath().standardizedFileURL.path,
                  !OwnedCopy.isInside(root, root: url) else { throw IngestError.recursiveCopy }
        } else if values.isRegularFile != true {
            throw IngestError.unsupported
        }
        if isDir.boolValue == false,
           url.pathExtension.lowercased() == "webloc",
           let link = WeblocURL.read(url)
        {
            if capturePages {
                return PageAdmitOutcome(item: try preparePageStub(url: link), needsPageCapture: true)
            }
            return PageAdmitOutcome(
                item: try prepareText(link.absoluteString, forcedKind: .url, title: link.host ?? link.absoluteString, source: link),
                needsPageCapture: false
            )
        }
        let id = ItemID()
        let folder = inboxRoot.appendingPathComponent(id.rawValue, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name: String
        if let title, !["", ".", ".."].contains(title), !title.contains("/"), !title.utf8.contains(0),
           (title as NSString).pathExtension == url.pathExtension {
            name = title
        } else {
            name = url.lastPathComponent
        }
        let dest = folder.appendingPathComponent(name)
        var ready = false
        defer { if !ready { try? FileManager.default.removeItem(at: folder) } }
        try FileManager.default.copyItem(at: url, to: dest)
        try MaterialCopy.stripSymlinks(at: dest)
        let kind = Self.kind(for: url, isDirectory: isDir.boolValue)
        let checksum: String?
        if !isDir.boolValue {
            // Compare the eventual source against the bytes we actually staged.
            checksum = try FileDigest.sha256(of: dest)
        } else {
            checksum = nil
        }
        let item = Item(
            id: id,
            kind: kind,
            title: name,
            sourceURL: url,
            parts: [ItemPart(name: name, url: dest)],
            sourceChecksum: checksum
        )
        ready = true
        return PageAdmitOutcome(item: item, needsPageCapture: false)
    }

    private func prepareText(_ text: String, forcedKind: ItemKind? = nil, title: String? = nil, source: URL? = nil) throws -> Item {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw IngestError.emptyClipboard }
        let isURL = Self.httpURL(from: trimmed) != nil
        let kind = forcedKind ?? (isURL ? .url : .clip)
        let id = ItemID()
        let folder = inboxRoot.appendingPathComponent(id.rawValue, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let filename = kind == .url ? "link.txt" : "clip.txt"
        let dest = folder.appendingPathComponent(filename)
        try Data((kind == .url ? trimmed : text).utf8).write(to: dest, options: .atomic)
        let item = Item(
            id: id,
            kind: kind,
            title: title ?? (kind == .url ? (URL(string: trimmed)?.host ?? "链接") : Self.clipTitle(from: trimmed)),
            sourceURL: source ?? (kind == .url ? URL(string: trimmed) : nil) ?? dest,
            parts: [ItemPart(name: filename, url: dest)]
        )
        return item
    }

    public static func clipTitle(from text: String) -> String {
        let first = text.drop(while: \.isWhitespace).prefix(161).prefix(while: { !$0.isNewline })
        let title = String(first.prefix(160)).trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "剪贴板" : title + (first.count > 160 ? "…" : "")
    }

    public static func kind(for url: URL, isDirectory: Bool) -> ItemKind {
        if isDirectory { return .folder }
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" { return .pdf }
        if ["png", "jpg", "jpeg", "webp", "gif", "tif", "tiff", "heic"].contains(ext) { return .image }
        if ext == "md" || ext == "txt" || ext == "markdown" { return .markdown }
        if ext == "rtf" || ext == "rtfd" { return .file }
        if ext == "html" || ext == "htm" { return .file }
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .pdf) { return .pdf }
            if type.conforms(to: .image) { return .image }
            if type.conforms(to: .plainText) || type.conforms(to: .text) { return .markdown }
        }
        return .file
    }

    static func isHTTP(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased()
        return (scheme == "http" || scheme == "https") && url.host?.isEmpty == false
    }

    static func httpURL(from text: String) -> URL? {
        // URL(string:) would percent-encode the rest of a copied note into the request.
        let prefix = text.prefix(8).lowercased()
        guard prefix.hasPrefix("http://") || prefix.hasPrefix("https://"),
              text.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let url = URL(string: text) else { return nil }
        return isHTTP(url) ? url : nil
    }
}
