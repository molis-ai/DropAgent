import SwiftUI

struct ComposerBar: View {
    @ObservedObject var session: AppSession
    @State private var composerFocused = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            if session.currentModel == nil {
                Text(session.selectedItems.isEmpty ? "" : "\(session.selectedItems.count)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Palette.muted)
                .frame(minWidth: 16, alignment: .leading)
                .padding(.bottom, 10)
                .accessibilityHidden(session.selectedItems.isEmpty)
            }
            ComposerField(
                text: $session.promptText,
                focused: $composerFocused,
                placeholder: session.composerPlaceholder,
                enabled: session.canSendToTUI,
                modelName: session.currentModel?.displayName,
                onSubmit: { session.sendToTUI() }
            )
            .frame(minHeight: session.currentModel == nil ? 36 : 24)
            .padding(.vertical, session.currentModel == nil ? 0 : 8)
            .padding(.horizontal, 10)
            .background(session.currentModel == nil ? Palette.field : Palette.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(composerFocused ? Palette.accent : Palette.line, lineWidth: composerFocused ? 1.5 : 1)
            }
            Button { session.sendToTUI() } label: {
                Label(Copy.t("发送", "Send"), systemImage: "arrow.up")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!session.canSendToTUI || (session.currentModel != nil && session.promptText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty))
            .accessibilityIdentifier("send")
            .accessibilityLabel(session.currentModel != nil ? Copy.t("发送给 \(session.tuiTitle)","Send to \(session.tuiTitle)") : Copy.t("发送到 \(session.tuiTitle) 终端", "Send to the \(session.tuiTitle) terminal"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .onAppear { if session.otherOpen { composerFocused = true } }
        .onChange(of: session.otherOpen) { _, open in composerFocused = open }
    }
}
