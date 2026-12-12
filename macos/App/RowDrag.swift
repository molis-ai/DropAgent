import DropAgentPasteboard
import DropAgentShelf
import SwiftUI

struct DragLiftChip: View {
    let item: Item
    var extraCount = 0

    var body: some View {
        HStack(spacing: 6) {
            Text(item.displayTag)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.4)
                .foregroundStyle(Palette.muted)
                .padding(.horizontal, 5)
                .frame(height: 18)
                .background(Palette.panel2)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            Text(item.title)
                .font(.system(size: 13, weight: .medium))
                .tracking(-0.015)
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .truncationMode(.middle)
            if extraCount > 0 {
                Text(Copy.t("及另外 \(extraCount) 项", "and \(extraCount) more"))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: 260, alignment: .leading)
        .background(Palette.panel)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.line))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .shadow(color: Color.black.opacity(0.16), radius: 12, x: 0, y: 6)
    }
}

struct RowDrag: ViewModifier {
    let item: Item
    let group: [Item]
    let session: AppSession

    func body(content: Content) -> some View {
        let payload = PasteboardService.exportGroup(starting: item, selection: group)
        if payload.isEmpty {
            content
        } else {
            content.onDrag {
                guard session.flushStageEdit() else { return NSItemProvider() }
                guard let (provider, urls) = PasteboardService.prepareDrag(payload) else {
                    session.errorText = payload.contains { $0.output == nil && $0.parts.isEmpty }
                        ? Copy.unavailableResults
                        : Copy.t("无法拖出，请检查所选文件是否存在且可读。", "Could not drag. Check that the selected files are still readable.")
                    return NSItemProvider()
                }
                guard session.beginShelfDrag(ids: payload.map(\.id)) else { return NSItemProvider() }
                let generation = session.shelfDragGeneration
                DispatchQueue.main.async {
                    guard session.isShelfDrag, session.shelfDragGeneration == generation else { return }
                    PasteboardService.markShelfDrag(on: session.dragBoard)
                    if urls.count > 1 {
                        PasteboardService.attachFileListToDragPasteboard(urls, to: session.dragBoard)
                    }
                }
                return provider
            } preview: {
                DragLiftChip(item: payload[0], extraCount: max(0, payload.count - 1))
            }
        }
    }
}
