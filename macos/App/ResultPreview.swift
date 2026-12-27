import AppKit
import MolisDropIngest
import MolisDropShelf
import SwiftUI

struct ResultPreview: View {
    let item: Item
    var expanded = false

    @ViewBuilder
    var body: some View {
        if item.kind == .web {
            webMaterials
        }
        if item.kind == .image {
            imagePreview
        }
        if item.kind == .url {
            urlMaterials
        }
        if (item.kind == .clip || item.kind == .markdown), item.output == nil, let part = item.parts.first {
            FileTextPreview(url: part.url) { body in
                if item.kind == .clip {
                    Text(body).font(.system(size: 12)).textSelection(.enabled)
                } else {
                    switch StagedPreview.mode(title: item.title, body: body) {
                    case .json: ResultBodyView.json(ResultJSON.pretty(body) ?? body)
                    case .markdown: ResultBodyView.markdown(body, baseDirectory: part.url.deletingLastPathComponent())
                    case .code: ResultBodyView.code(body)
                    }
                }
            }
        }
        if item.kind == .folder {
            folderListing
        }
        if item.kind == .pdf && item.output == nil && item.status != .done {
            Text(Copy.t("这是 PDF，拖出到其他应用打开。", "This is a PDF. Drag it out to open elsewhere."))
                .font(.system(size: 11))
                .foregroundStyle(Palette.faint)
        }
        if item.kind == .file && item.output == nil && item.status != .done {
            if let url = PanelInspect.htmlURL(item) {
                FileTextPreview(url: url) { htmlExtracted($0, baseURL: url) }
            } else if let url = item.parts.first?.url, url.pathExtension.lowercased() == "rtf" {
                FileTextPreview(url: url) { Text($0).textSelection(.enabled) }
            } else {
                Text(Copy.t("这是文件，拖出到其他应用打开。", "This is a file. Drag it out to open elsewhere."))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.faint)
            }
        }
        if let output = item.output {
            FileTextPreview(url: output) { resultDocument($0, output: output) }
        } else if item.status == .sent {
            Text(Copy.t("材料已送进终端。在「终端」里继续说。", "This material is in the terminal. Keep talking there."))
                .font(.system(size: 11))
                .foregroundStyle(Palette.faint)
        }
    }

    @ViewBuilder
    private func resultDocument(_ body: String, output: URL) -> some View {
        let ext = output.pathExtension.lowercased()
        if ext == "json" {
            ResultBodyView.json(ResultJSON.pretty(body) ?? body)
        } else if ReadableHTML.isHTMLFile(output) {
            htmlExtracted(body, baseURL: output)
        } else {
            ResultBodyView.markdown(body, baseDirectory: output.deletingLastPathComponent())
        }
    }

    @ViewBuilder
    private func htmlExtracted(_ raw: String, baseURL: URL) -> some View {
        let markdown = ReadableHTML.markdown(from: raw, baseURL: baseURL)
        if markdown.isEmpty {
            Text(Copy.t("抽不出正文。可以拖出到浏览器打开。", "No readable text. Drag it out to open in a browser."))
                .font(.system(size: 11))
                .foregroundStyle(Palette.faint)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(Copy.htmlExtractedHint)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.faint)
                ResultBodyView.markdown(markdown, baseDirectory: baseURL.deletingLastPathComponent())
            }
        }
    }

    @ViewBuilder
    private var imagePreview: some View {
        if let url = item.parts.first?.url {
            FileImagePreview(url: url, height: expanded ? 480 : 220, label: Copy.t("图片 \(item.title)", "Image \(item.title)"))
                .padding(.bottom, 4)
        }
    }

    @ViewBuilder
    private var urlMaterials: some View {
        VStack(alignment: .leading, spacing: 6) {
            SourceLinkText(url: item.sourceURL, size: 12)
            Text(Copy.t(
                "这是链接，不会自动抓正文。要网页材料请用 \(HotKeyCenter.shared.captureChord.label)。",
                "This is a link; the page body is not fetched. Capture a page with \(HotKeyCenter.shared.captureChord.label)."
            ))
                .font(.system(size: 11))
                .foregroundStyle(Palette.faint)
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var folderListing: some View {
        let names = folderNames
        if names.isEmpty {
            Text(Copy.t("这个文件夹是空的，或打不开。", "This folder is empty, or it cannot be opened."))
                .font(.system(size: 11))
                .foregroundStyle(Palette.faint)
                .padding(.bottom, 4)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(names, id: \.self) { name in
                    Text(name)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
                if folderCount > names.count {
                    Text(Copy.t(
                        "还有 \(folderCount - names.count) 项未列出。",
                        "\(folderCount - names.count) more items not listed."
                    ))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.faint)
                }
            }
            .padding(.bottom, 4)
        }
    }

    private var folderURL: URL {
        item.parts.first?.url ?? item.sourceURL
    }

    private var folderCount: Int {
        let kids = (try? FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)) ?? []
        return kids.filter { $0.lastPathComponent.hasPrefix(".") == false }.count
    }

    private var folderNames: [String] {
        let kids = (try? FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)) ?? []
        return kids
            .map(\.lastPathComponent)
            .filter { $0.hasPrefix(".") == false }
            .sorted()
            .prefix(12)
            .map { $0 }
    }

    private var displayedPageEvent: String {
        let labels = [
            "网页需要登录或授权，请在浏览器复制正文": "Sign-in or access required. Copy the article from your browser.",
            "链接未返回可读取的网页": "No readable web page at this link.",
            "网页加载超时": "Page load timed out.",
            "正文没拉下来": "Could not fetch the article.",
            "正文未抓到": "No readable article was found.",
            "截图未抓到": "No screenshot was captured.",
            "抓取已中断": "Capture was interrupted.",
            "无法保存网页，请检查目录权限和可用空间": "Could not save the page. Check folder access and free space.",
            Item.pendingPageEvent: "Loading page…"
        ]
        return item.event.components(separatedBy: " · ").map { Copy.t($0, labels[$0] ?? $0) }.joined(separator: " · ")
    }

    @ViewBuilder
    private var webMaterials: some View {
        VStack(alignment: .leading, spacing: 6) {
            SourceLinkText(url: item.sourceURL, size: 12)
            if item.event.isEmpty == false {
                Text(displayedPageEvent)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.warning)
            }
            if let png = item.parts.first(where: { $0.name.hasSuffix(".png") }) {
                FileImagePreview(url: png.url, height: expanded ? 300 : 140, label: Copy.t("页面截图", "Page screenshot"))
            }
            if let md = item.parts.first(where: { $0.name.hasSuffix(".md") }) {
                FileTextPreview(url: md.url) { body in
                    ResultBodyView.markdown(body, baseDirectory: md.url.deletingLastPathComponent())
                }
            }
        }
        .padding(.bottom, 4)
    }
}
