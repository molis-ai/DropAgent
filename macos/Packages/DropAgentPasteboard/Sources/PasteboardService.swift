import AppKit
import DropAgentShelf
import Foundation
import UniformTypeIdentifiers

public struct PasteboardRepresentation: Equatable, Sendable {
    public var fileURLs: [URL]
    public var plainText: String?
    public var pngData: Data?
    public var webURL: URL?

    public var utis: [String] {
        var values: [String] = []
        if !fileURLs.isEmpty { values.append(UTType.fileURL.identifier) }
        if plainText != nil { values.append(UTType.utf8PlainText.identifier) }
        if pngData != nil { values.append(UTType.png.identifier) }
        if webURL != nil { values.append(UTType.url.identifier) }
        return values
    }
}

public enum PasteboardService {
    private static let empty = PasteboardRepresentation(fileURLs: [], plainText: nil, pngData: nil, webURL: nil)

    public static func representation(for item: Item) -> PasteboardRepresentation {
        guard isAvailable(item) else { return empty }
        if item.status == .done || item.status == .failed, let output = item.output {
            return representation(forOutput: output, fallback: item)
        }
        return representation(forStaged: item)
    }

    public static func promisedUTIs(for item: Item) -> [String] {
        representation(for: item).utis
    }

    @discardableResult
    public static func copy(_ item: Item, to pasteboard: NSPasteboard = .general) -> Bool {
        copy([item], to: pasteboard)
    }

    @discardableResult
    public static func copy(_ items: [Item], to pasteboard: NSPasteboard = .general) -> Bool {
        guard !items.isEmpty, items.allSatisfy({ $0.status != .running }) else { return false }
        if items.count == 1 {
            let values = writers(for: representation(for: items[0]))
            guard !values.isEmpty else { return false }
            pasteboard.clearContents()
            return pasteboard.writeObjects(values)
        }
        return copyFiles(fileURLs(for: items), to: pasteboard)
    }

    public static func copyFiles(_ files: [URL], to pasteboard: NSPasteboard) -> Bool {
        guard !files.isEmpty, files.allSatisfy({ $0.isFileURL && FileManager.default.isReadableFile(atPath: $0.path) })
        else { return false }
        pasteboard.clearContents()
        guard pasteboard.writeObjects(files as [NSURL]) else { return false }
        if files.count > 1 {
            pasteboard.setPropertyList(files.map(\.path), forType: NSPasteboard.PasteboardType(FileListWriter.filenamesType))
        }
        return true
    }

    public static func export(_ item: Item) -> [NSPasteboardWriting] {
        writers(for: representation(for: item))
    }

    public static func exportGroup(starting item: Item, selection: [Item]) -> [Item] {
        guard item.status != .running, !item.parts.isEmpty || item.output != nil else { return [] }
        let selected = selection.filter { $0.status != .running }
        if selected.contains(where: { $0.id == item.id }), selected.count > 1 {
            return selected
        }
        return [item]
    }

    public static func fileURLs(for items: [Item]) -> [URL] {
        let ready = items.filter { $0.status != .running }
        guard !ready.isEmpty, ready.allSatisfy(isAvailable) else { return [] }
        var files: [URL] = []
        var names: [String] = []
        var pending: [URL] = []
        defer { for folder in pending { try? FileManager.default.removeItem(at: folder) } }
        for item in ready {
            let urls: [URL]
            if let output = item.output, item.status == .done || item.status == .failed { urls = [output] }
            else if item.kind == .web {
                guard let folder = namedWebFolder(for: item, among: names) else { return [] }
                pending.append(folder.deletingLastPathComponent())
                urls = [folder]
            } else { urls = item.parts.map(\.url) }
            for url in urls {
                let preferred = item.output == url && item.sourceURL == url ? item.title : url.lastPathComponent
                let name = uniqueName(preferred, among: names)
                guard safeName(name) else { return [] }
                if name != url.lastPathComponent {
                    guard let copy = try? copyToTemporaryFolder(url, name: name) else { return [] }
                    pending.append(copy.deletingLastPathComponent())
                    files.append(copy)
                } else { files.append(url) }
                names.append(name)
            }
        }
        pending.removeAll()  // The receiver can now read these even after the drag ends.
        return files
    }

    public static func prepareDrag(_ items: [Item]) -> (provider: NSItemProvider, urls: [URL])? {
        guard let first = items.first else { return nil }
        if items.count == 1 {
            let rep = representation(for: first)
            guard !rep.utis.isEmpty else { return nil }
            return (provider(for: rep), rep.fileURLs)
        }
        let urls = fileURLs(for: items)
        guard !urls.isEmpty else { return nil }
        return (NSItemProvider(object: FileListWriter(urls: urls)), urls)
    }

    public static let shelfDragType = NSPasteboard.PasteboardType("local.dropagent.internal-shelf")

    public static func markShelfDrag(on pasteboard: NSPasteboard = .init(name: .drag)) {
        pasteboard.setString("1", forType: shelfDragType)
    }

    public static func isShelfDrag(_ pasteboard: NSPasteboard = .init(name: .drag)) -> Bool {
        guard let value = pasteboard.string(forType: shelfDragType) else { return false }
        return value.isEmpty == false
    }

    public static func clearShelfDrag(on pasteboard: NSPasteboard = .init(name: .drag)) {
        guard isShelfDrag(pasteboard) else { return }
        pasteboard.setString("", forType: shelfDragType)
    }

    public static func attachFileListToDragPasteboard(_ urls: [URL], to pb: NSPasteboard = .init(name: .drag)) {
        guard urls.count > 1 else { return }
        pb.setPropertyList(
            urls.map(\.path),
            forType: NSPasteboard.PasteboardType(FileListWriter.filenamesType)
        )
        let already = Set(
            ((pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? [])
                .map { $0.standardizedFileURL.path }
        )
        let extra = urls.filter { already.contains($0.standardizedFileURL.path) == false }
        if extra.isEmpty == false {
            pb.writeObjects(extra as [NSURL])
        }
    }

    public static func itemProvider(for items: [Item]) -> NSItemProvider {
        prepareDrag(items.filter { $0.status != .running })?.provider ?? NSItemProvider()
    }

    public static func itemProvider(forClipFiles urls: [URL]) -> NSItemProvider {
        guard urls.allSatisfy({ FileManager.default.isReadableFile(atPath: $0.path) }) else { return NSItemProvider() }
        if urls.count > 1 {
            return NSItemProvider(object: FileListWriter(urls: urls))
        }
        if let url = urls.first {
            let provider = NSItemProvider()
            provider.suggestedName = url.lastPathComponent
            provider.registerObject(url as NSURL, visibility: .all)
            return provider
        }
        return NSItemProvider()
    }

    public static func itemProvider(forClip record: ClipRecord, imageURL: URL?) -> NSItemProvider {
        switch record.kind {
        case .text:
            let provider = NSItemProvider()
            if let text = record.text {
                provider.registerDataRepresentation(
                    forTypeIdentifier: UTType.utf8PlainText.identifier,
                    visibility: .all
                ) { completion in
                    completion(Data(text.utf8), nil)
                    return nil
                }
            }
            return provider
        case .url:
            let provider = NSItemProvider()
            if let text = record.text, let url = URL(string: text) {
                provider.registerDataRepresentation(
                    forTypeIdentifier: UTType.url.identifier,
                    visibility: .all
                ) { completion in
                    completion(Data(text.utf8), nil)
                    return nil
                }
                provider.registerObject(url as NSURL, visibility: .all)
                if provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier) == false {
                    provider.registerDataRepresentation(
                        forTypeIdentifier: UTType.utf8PlainText.identifier,
                        visibility: .all
                    ) { completion in
                        completion(Data(text.utf8), nil)
                        return nil
                    }
                }
            }
            return provider
        case .image:
            guard let url = imageURL, FileManager.default.fileExists(atPath: url.path) else {
                return NSItemProvider()
            }
            let provider = NSItemProvider()
            provider.suggestedName = url.lastPathComponent
            provider.registerFileRepresentation(
                forTypeIdentifier: UTType.png.identifier,
                fileOptions: [],
                visibility: .all
            ) { completion in
                completion(url, false, nil)
                return nil
            }
            return provider
        case .files:
            let urls = record.filePaths.map { URL(fileURLWithPath: $0) }
            guard urls.allSatisfy({ FileManager.default.isReadableFile(atPath: $0.path) }) else { return NSItemProvider() }
            if urls.count > 1 {
                return NSItemProvider(object: FileListWriter(urls: urls))
            }
            if let url = urls.first {
                let provider = NSItemProvider()
                provider.suggestedName = url.lastPathComponent
                provider.registerFileRepresentation(
                    forTypeIdentifier: UTType.fileURL.identifier,
                    fileOptions: [],
                    visibility: .all
                ) { completion in
                    completion(url, false, nil)
                    return nil
                }
                provider.registerObject(url as NSURL, visibility: .all)
                return provider
            }
            return NSItemProvider()
        }
    }

    public static func itemProvider(for item: Item) -> NSItemProvider {
        provider(for: representation(for: item))
    }

    private static func provider(for rep: PasteboardRepresentation) -> NSItemProvider {
        let provider = NSItemProvider()
        if let url = rep.fileURLs.first, FileManager.default.fileExists(atPath: url.path) {
            let type = contentType(for: url)
            provider.suggestedName = url.lastPathComponent
            provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { completion in
                completion(url.dataRepresentation, nil)
                return nil
            }
            provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all) { completion in
                completion(url, false, nil)
                return nil
            }
            provider.registerObject(url as NSURL, visibility: .all)
        }
        if let text = rep.plainText, !provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier) {
            provider.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .all) { completion in
                completion(Data(text.utf8), nil)
                return nil
            }
        }
        if let png = rep.pngData, !provider.hasItemConformingToTypeIdentifier(UTType.png.identifier) {
            provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
                completion(png, nil)
                return nil
            }
        }
        if let web = rep.webURL, !provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            provider.registerDataRepresentation(forTypeIdentifier: UTType.url.identifier, visibility: .all) { completion in
                completion(Data(web.absoluteString.utf8), nil)
                return nil
            }
        }
        return provider
    }

    private static func contentType(for url: URL) -> UTType {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return .folder
        }
        if url.hasDirectoryPath { return .folder }
        if let type = UTType(filenameExtension: url.pathExtension), !type.identifier.isEmpty {
            return type
        }
        return .data
    }

    public static func writers(for representation: PasteboardRepresentation) -> [NSPasteboardWriting] {
        var objects: [NSPasteboardWriting] = []
        objects.append(contentsOf: representation.fileURLs as [NSURL])
        if let text = representation.plainText {
            objects.append(text as NSString)
        }
        if let url = representation.webURL {
            objects.append(url as NSURL)
        }
        if let png = representation.pngData {
            objects.append(NSImage(data: png) ?? NSImage())
        }
        return objects
    }

    private static func representation(forOutput output: URL, fallback: Item) -> PasteboardRepresentation {
        let text = inlineText(output)
        let target: URL
        if fallback.sourceURL == output && fallback.title != output.lastPathComponent {
            guard safeName(fallback.title), let copy = try? copyToTemporaryFolder(output, name: fallback.title) else { return empty }
            target = copy
        } else { target = output }
        let png = output.pathExtension.lowercased() == "png" ? pngData(from: output) : nil
        return PasteboardRepresentation(fileURLs: [target], plainText: text, pngData: png, webURL: fallback.kind == .url ? fallback.sourceURL : nil)
    }

    private static func pngData(from url: URL) -> Data? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 24 * 1024 * 1024 else { return nil }
        if let data = try? Data(contentsOf: url), isPNG(data) {
            return data
        }
        guard let image = NSImage(contentsOf: url),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff)
        else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    private static func isPNG(_ data: Data) -> Bool {
        data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    }

    private static func inlineText(_ url: URL) -> String? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 4 * 1024 * 1024 else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    private static func namedWebFolder(for item: Item, among names: [String] = []) -> URL? {
        guard let parent = try? temporaryFolder() else { return nil }
        do {
            let name = uniqueName(webFolderName(item.title), among: names)
            let dest = parent.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false)
            for part in item.parts {
                guard safeName(part.name), (try? part.url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                    throw CocoaError(.fileReadInvalidFileName)
                }
                try FileManager.default.copyItem(at: part.url, to: dest.appendingPathComponent(part.name))
            }
            return dest
        } catch {
            try? FileManager.default.removeItem(at: parent)
            return nil
        }
    }

    private static func webFolderName(_ title: String) -> String {
        let cleaned = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: "\0", with: "")
        let collapsed = cleaned
            .replacingOccurrences(of: "-{2,}", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "- "))
        if collapsed.isEmpty || collapsed == "." || collapsed == ".." {
            return "网站"
        }
        var result = String(collapsed.prefix(120))
        while result.utf8.count > 232 { result.removeLast() }
        return result.isEmpty ? "网站" : result
    }

    private static func representation(forStaged item: Item) -> PasteboardRepresentation {
        switch item.kind {
        case .pdf, .folder, .file:
            return PasteboardRepresentation(fileURLs: item.parts.map(\.url), plainText: nil, pngData: nil, webURL: nil)
        case .markdown, .clip:
            let text = item.parts.first.flatMap { inlineText($0.url) }
            return PasteboardRepresentation(fileURLs: item.parts.map(\.url), plainText: text, pngData: nil, webURL: nil)
        case .image:
            let png = item.parts.first.flatMap { pngData(from: $0.url) }
            return PasteboardRepresentation(fileURLs: item.parts.map(\.url), plainText: nil, pngData: png, webURL: nil)
        case .url:
            let text = item.sourceURL.absoluteString
            return PasteboardRepresentation(fileURLs: [], plainText: text, pngData: nil, webURL: item.sourceURL)
        case .web:
            guard let folder = namedWebFolder(for: item) else { return empty }
            let md = item.parts.first { $0.name.hasSuffix(".md") }.flatMap { inlineText($0.url) }
            let png = item.parts.first { $0.name.hasSuffix(".png") }.flatMap { pngData(from: $0.url) }
            return PasteboardRepresentation(
                fileURLs: [folder],
                plainText: md,
                pngData: png,
                webURL: item.sourceURL
            )
        }
    }
}

final class FileListWriter: NSObject, NSItemProviderWriting {
    static let filenamesType = "NSFilenamesPboardType"

    let urls: [URL]

    init(urls: [URL]) {
        self.urls = urls
        super.init()
    }

    static var writableTypeIdentifiersForItemProvider: [String] {
        [filenamesType, UTType.fileURL.identifier]
    }

    func loadData(
        withTypeIdentifier typeIdentifier: String,
        forItemProviderCompletionHandler completionHandler: @escaping @Sendable (Data?, (any Error)?) -> Void
    ) -> Progress? {
        if typeIdentifier == Self.filenamesType {
            do {
                let data = try PropertyListSerialization.data(
                    fromPropertyList: urls.map(\.path),
                    format: .xml,
                    options: 0
                )
                completionHandler(data, nil)
            } catch {
                completionHandler(nil, error)
            }
            return nil
        }
        if typeIdentifier == UTType.fileURL.identifier, let first = urls.first {
            completionHandler(first.dataRepresentation, nil)
            return nil
        }
        completionHandler(nil, nil)
        return nil
    }
}
