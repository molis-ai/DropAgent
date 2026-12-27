import MolisDropIngest
import MolisDropShelf
import SwiftUI

struct ContentStage: View {
    let item: Item
    @ObservedObject var session: AppSession
    var readOnly = false

    private struct EditCheck: Equatable {
        let version: FileVersion
        let inbox: URL
        let jobs: URL
    }
    @State private var editable: EditCheck?

    private var folderRoot: URL {
        item.parts.first?.url ?? item.sourceURL
    }

    var body: some View {
        let active = !readOnly && session.editingCopy?.id == item.id ? session.editingCopy?.url : nil
        let check = readOnly || active != nil ? nil : StageEdit.textCandidate(item).map {
            EditCheck(version: FileVersion($0), inbox: MolisDropPaths.inbox, jobs: MolisDropPaths.jobs)
        }
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: FileKindGlyph.symbol(kind: item.kind, tag: item.displayTag))
                    .foregroundStyle(Palette.muted).accessibilityHidden(true)
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !readOnly && session.paneFocus == .input && session.selectedItems.count > 1 {
                    Text(Copy.t("等 \(session.selectedItems.count) 份材料", "of \(session.selectedItems.count) selected"))
                        .foregroundStyle(Palette.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text("\(readOnly ? Copy.t("原文", "Source") : session.paneFocus == .result ? Copy.t("结果", "Result") : Copy.t("工作副本", "Working copy")) · \(item.displayTag)")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted).lineLimit(1)
                if item.kind == .web, !readOnly, item.status != .running {
                    if item.isAwaitingPage {
                        ProgressView().controlSize(.small)
                        Text(item.parts.contains { $0.name == "page.md" }
                             ? Copy.t("补抓截图中", "Capturing image") : Copy.t("抓取正文中", "Loading page"))
                            .foregroundStyle(Palette.muted)
                        if session.waitingForPages?.ids.contains(item.id) == true {
                            Button(Copy.t("取消动作", "Cancel action")) { session.cancelRun() }.buttonStyle(QuietButtonStyle())
                        }
                    } else if !item.parts.contains(where: { $0.name == "page.md" }) {
                        Text(Copy.t("未取得正文", "No page text")).foregroundStyle(Palette.warning)
                        Button(Copy.t("重新抓取", "Retry capture")) { session.retryPage(item) }
                            .buttonStyle(QuietButtonStyle()).disabled(item.status == .confirm)
                    } else if !item.parts.contains(where: { $0.name == "snapshot.png" }) {
                        Button(Copy.t("补抓截图", "Retry screenshot")) { session.retryPage(item) }
                            .buttonStyle(QuietButtonStyle()).disabled(item.status == .confirm)
                            .help(Copy.t("用链接补抓截图，保留当前正文。", "Capture the linked page again without replacing your text."))
                            .accessibilityIdentifier("retry-screenshot")
                    }
                }
                if !readOnly && session.paneFocus == .result && !session.showsFloat {
                    Button { session.toggleOther() } label: { Image(systemName: "bubble.left") }
                        .buttonStyle(IconButtonStyle())
                        .help(Copy.t("就结果提问", "Ask about this result"))
                        .accessibilityIdentifier("result-chat")
                }
                if active != nil || (check != nil && check == editable) {
                    Button(session.stageEditing ? Copy.t("完成编辑", "Done editing") : Copy.t("编辑副本", "Edit copy")) {
                        if session.stageEditing { session.stopStageEdit() } else { session.beginStageEdit() }
                    }
                    .buttonStyle(QuietButtonStyle(subtle: true))
                    .disabled(item.status == .confirm || item.status == .running)
                    .accessibilityIdentifier("stage-edit")
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(Palette.text)
            .padding(.horizontal, 20)
            .frame(height: 44)
            Divider().overlay(Palette.line)
            if item.parts.isEmpty || (item.output == nil && item.parts.contains(where: { !FileManager.default.fileExists(atPath: $0.url.path) })) {
                Text(Copy.t("副本已缺失，请重新添加材料。", "This copy is missing. Add the material again."))
                    .font(.system(size: 13)).foregroundStyle(Palette.warning).padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if item.kind == .folder {
                FolderFileStage(root: folderRoot, selected: readOnly ? nil : session.folderPreviewURL)
            } else if item.kind == .pdf {
                let url = item.parts.first?.url ?? item.sourceURL
                if FileManager.default.fileExists(atPath: url.path) {
                    PDFContentView(url: url)
                } else {
                    Text(Copy.t("这份 PDF 已经不在了，请重新添加。", "This PDF is no longer available. Add it again."))
                        .font(.system(size: 12)).foregroundStyle(Palette.warning).padding(20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if let url = active {
                editor(url)
            } else {
                reading
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.panel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Copy.t("内容 \(item.title)", "Content \(item.title)"))
        .background(AccessibleID(identifier: "content-stage").frame(width: 0, height: 0).allowsHitTesting(false))
        .accessibilityIdentifier("content-stage")
        .task(id: check) {
            guard let check else { return }
            let source = item
            let url = await Task.detached(priority: .userInitiated) {
                StageEdit.editableURL(source, inboxRoot: check.inbox, jobsRoot: check.jobs)
            }.value
            guard !Task.isCancelled else { return }
            editable = url == check.version.url ? check : nil
        }
        .onChange(of: item.id) { _, _ in
            if !readOnly { session.stopStageEdit() }
        }
        .onChange(of: item.status) { _, status in
            if !readOnly && (status == .confirm || status == .running) {
                session.stopStageEdit()
            }
        }
        .onDisappear { if !readOnly { session.stopStageEdit() } }
    }

    @ViewBuilder
    private var reading: some View {
        let preview = ScrollView {
            ResultPreview(item: item, expanded: true)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.horizontal, session.comparingResult ? 22 : 42)
                .padding(.top, session.comparingResult ? 24 : 35)
                .padding(.bottom, 32)
        }
        preview.accessibilityIdentifier("content-stage-read")
    }

    private func editor(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Copy.stageEditHint)
                .font(.system(size: 11))
                .foregroundStyle(Palette.faint)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 6)
            if item.kind == .web {
                SourceLinkText(url: item.sourceURL, size: 12)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            StageEditor(
                itemID: item.id,
                url: url,
                inboxRoot: MolisDropPaths.inbox,
                jobsRoot: MolisDropPaths.jobs,
                usesCodeFont: usesCodeFont(url),
                onCancel: { session.stopStageEdit() }
            )
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
    }

    private func usesCodeFont(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext != "md" && ext != "txt" && ext != "markdown"
    }
}
