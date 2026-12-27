import SwiftUI

/// Keyboard-accessible counterpart to the six drop targets at the screen edge.
struct FileWheelMenu: View {
    @ObservedObject var session: AppSession
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text(Copy.t("文件轮盘", "File wheel")).font(.headline)
            ZStack {
                Circle().stroke(Palette.line, lineWidth: 1).frame(width: 180, height: 180)
                Button(action: dismiss) { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle()).accessibilityLabel(Copy.t("取消", "Cancel"))
                ForEach(Array(session.wheelSlices.enumerated()), id: \.offset) { index, slice in
                    let angle = CGFloat(index) * .pi / 3
                    Button { perform(slice.action) } label: {
                        VStack(spacing: 5) {
                            Image(systemName: slice.symbol).font(.system(size: 15))
                            Text(slice.title).font(.system(size: 12, weight: .medium))
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(width: 94, height: 52).background(Palette.panel)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowButtonStyle())
                    .disabled(!enabled(slice))
                    .offset(x: 106 * sin(angle), y: -92 * cos(angle))
                }
            }.frame(width: 300, height: 246)
            Text(Copy.t("拖文件到屏幕边缘，移到动作上松手。移回中心可取消。",
                        "Drag a file to the screen edge. Release over an action or return to the center to cancel."))
                .font(.system(size: 12)).foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center).frame(width: 270)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(16).foregroundStyle(Palette.text).background(Palette.panel)
    }

    private func enabled(_ slice: WheelSlice) -> Bool {
        if slice.action == .shelf { return true }
        guard slice.enabled, session.paneFocus == .input, !session.selectedItems.isEmpty,
              !session.jobInFlight, !session.showsRunConfirmation, !session.modelBusy else { return false }
        if case .recipe(let recipe) = slice.action { return session.recipeFitsSelection(recipe) }
        return true
    }

    private func perform(_ action: WheelAction) {
        dismiss()
        switch action {
        case .shelf: session.pickFilesToAdmit()
        case .send: session.prepareWheelChat(session.selectedItems.map(\.id))
        case .recipe(let recipe): session.chooseRecipe(recipe)
        }
    }
}
