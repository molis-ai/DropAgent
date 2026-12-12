import AppKit
import ImageIO
import SwiftUI

/// Only the preview is bounded. The editor, copy operation and job always
/// receive the original bytes of the staged file, never this excerpt.
struct PreviewExcerpt: Sendable {
    static let limit = 64 * 1024
    let text: String
    let truncated: Bool

    static func read(_ url: URL) -> PreviewExcerpt? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        let rtf = url.pathExtension.lowercased() == "rtf"
        let bound = rtf ? 2 * 1024 * 1024 : limit
        do {
            let data = try file.read(upToCount: bound + 1) ?? Data()
            if rtf {
                guard data.count <= bound, let body = NSAttributedString(rtf: data, documentAttributes: nil)?.string else { return nil }
                return PreviewExcerpt(text: String(body.prefix(limit)), truncated: body.count > limit)
            }
            let prefix = data.prefix(bound)
            let text: String
            if prefix.starts(with: [0xff, 0xfe]) || prefix.starts(with: [0xfe, 0xff]) {
                guard let utf16 = String(data: prefix, encoding: .utf16) else { return nil }
                text = utf16
            } else {
                guard !prefix.contains(0) else { return nil }
                if let utf8 = String(data: prefix, encoding: .utf8) { text = utf8 }
                else if data.count > bound { text = String(decoding: prefix, as: UTF8.self) }
                else { return nil }
            }
            return PreviewExcerpt(text: text, truncated: data.count > bound)
        } catch { return nil }
    }
}

struct FileVersion: Equatable {
    let url: URL
    let modified: Date?
    init(_ url: URL) {
        self.url = url
        self.modified = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}

struct FileTextPreview<Content: View>: View {
    let url: URL
    @ViewBuilder let render: (String) -> Content
    @State private var loaded: FileVersion?
    @State private var excerpt: PreviewExcerpt?

    var body: some View {
        let version = FileVersion(url)
        VStack(alignment: .leading, spacing: 8) {
            if loaded != version {
                ProgressView().controlSize(.small)
            } else if let excerpt {
                if excerpt.truncated {
                    Text(Copy.t("只预览文件开头，处理和导出仍使用完整文件。", "Previewing the beginning. Processing and export use the full file."))
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    ResultBodyView.code(excerpt.text)
                } else if excerpt.text.isEmpty {
                    Text(Copy.t("文件内容为空", "This file is empty")).foregroundStyle(Palette.muted)
                } else { render(excerpt.text) }
            } else {
                Text(Copy.t("无法预览这份文件。请检查副本是否可读，或拖出到其他应用打开。", "No preview. Check that the copy is readable or drag it to another app."))
                    .font(.system(size: 12)).foregroundStyle(Palette.warning)
            }
        }
        .task(id: version) {
            let value = await Task.detached(priority: .userInitiated) { PreviewExcerpt.read(version.url) }.value
            guard !Task.isCancelled else { return }
            excerpt = value
            loaded = version
        }
    }
}

struct FileImagePreview: View {
    let url: URL
    let height: CGFloat
    let label: String
    @State private var loaded: FileVersion?
    @State private var thumbnail: CGImage?

    var body: some View {
        let version = FileVersion(url)
        Group {
            if loaded != version {
                ProgressView().controlSize(.small)
            } else if let thumbnail {
                Image(thumbnail, scale: 1, label: Text(label))
                    .resizable().scaledToFit().frame(maxHeight: height)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.line))
            } else {
                Text(Copy.t("这张图打不开，请检查副本。", "This image could not be opened. Check the copy."))
                    .font(.system(size: 12)).foregroundStyle(Palette.warning)
            }
        }
        .task(id: version) {
            let value = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(version.url as CFURL, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1920
                ] as CFDictionary)
            }.value
            guard !Task.isCancelled else { return }
            thumbnail = value
            loaded = version
        }
    }
}
