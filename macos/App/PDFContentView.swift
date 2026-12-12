import PDFKit
import SwiftUI

struct PDFContentView: View {
    let url: URL
    @State private var version: FileVersion?
    @State private var document: PDFDocument?

    var body: some View {
        let current = FileVersion(url)
        Group {
            if version != current {
                ProgressView().controlSize(.small)
            } else if let document, document.isLocked {
                Text(Copy.t("这份 PDF 有密码。请先解锁并另存一份，再把新文件放进来。", "This PDF is locked. Unlock and save a new copy before adding it."))
                    .foregroundStyle(Palette.warning).padding(20)
            } else if let document, document.pageCount > 0 {
                PDFReader(document: document)
            } else {
                Text(Copy.t("这份 PDF 打不开。请检查文件是否完整，再重新添加。", "Cannot open this PDF. Check the file and add it again."))
                    .foregroundStyle(Palette.warning).padding(20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: current) {
            let opened = await Self.open(current.url)
            guard !Task.isCancelled else { return }
            document = opened
            version = current
        }
    }

    // Transfer a freshly created document once. Only PDFView uses it from here on.
    nonisolated private static func open(_ url: URL) async -> sending PDFDocument? {
        guard !Task.isCancelled else { return nil }
        return PDFDocument(url: url)
    }
}

private struct PDFReader: NSViewRepresentable {
    let document: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.autoScales = true
        view.displaysPageBreaks = true
        view.setAccessibilityLabel(Copy.t("PDF 预览，可滚动和选择文字", "PDF preview. Scroll or select text."))
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        view.backgroundColor = Palette.paper2NS
        if view.document !== document {
            view.document = document
        }
    }
}
