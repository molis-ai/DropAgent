import Foundation
import PDFKit
import AppKit

public enum PDFTextError: Error, Equatable, Sendable {
    case unreadable
    case locked
    case noText
}

public enum PDFText: Sendable {
    public static let emptyCopy = "这份 PDF 没有可选中的文字。"

    public static func pages(url: URL) async throws -> [String] {
        // This document belongs only to the extraction task, never the displayed PDFView.
        try Task.checkCancellation()
        return try pagesSync(url: url)
    }

    public static func markdown(files: [(name: String, pages: [String])]) -> String {
        guard files.isEmpty == false else { return emptyCopy + "\n" }
        let named = files.count > 1
        var blocks: [String] = []
        var anyText = false
        for file in files {
            if file.pages.isEmpty {
                if named {
                    blocks.append("## \(file.name)\n\n\(emptyCopy)")
                }
                continue
            }
            anyText = true
            var lines: [String] = []
            if named {
                lines.append("## \(file.name)")
                lines.append("")
            }
            let pageHeads = file.pages.count > 1
            for (index, text) in file.pages.enumerated() {
                if pageHeads {
                    lines.append(named ? "### 第 \(index + 1) 页" : "## 第 \(index + 1) 页")
                    lines.append("")
                }
                lines.append(text.isEmpty ? "本页没有可选中的文字。" : text)
                if index < file.pages.count - 1 {
                    lines.append("")
                }
            }
            blocks.append(lines.joined(separator: "\n"))
        }
        if anyText == false {
            return emptyCopy + "\n"
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    private static func pagesSync(url: URL) throws -> [String] {
        guard let document = PDFDocument(url: url) else { throw PDFTextError.unreadable }
        if document.isLocked { throw PDFTextError.locked }
        var pages: [String] = []
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { throw PDFTextError.unreadable }
            let text = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { pages.append(text); continue }
            let recognized: String = try autoreleasepool {
                let bounds = page.bounds(for: .mediaBox)
                guard bounds.width > 0, bounds.height > 0 else { throw PDFTextError.unreadable }
                let scale = min(3, 2200 / max(bounds.width, bounds.height))
                let image = page.thumbnail(of: NSSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)
                guard let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw PDFTextError.unreadable }
                return try ImageText.recognize(pixels, languages: ImageText.languages(choiceID: "auto"))
                    .map(\.text).joined(separator: "\n")
            }
            try Task.checkCancellation()
            pages.append(recognized.isEmpty ? "" : "（本机 OCR）\n" + recognized)
        }
        return pages.allSatisfy(\.isEmpty) ? [] : pages
    }
}
