import MolisDropShelf
import SwiftUI

struct ShortcutComposer: View {
    @ObservedObject var session: AppSession
    var inset = true

    var body: some View {
        if session.shortcutDraft != nil {
            form
        }
    }

    private var draftBind: Binding<ShortcutDraft> {
        Binding(
            get: { session.shortcutDraft ?? .blank() },
            set: { session.shortcutDraft = $0 }
        )
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(draftBind.wrappedValue.id == nil
                 ? Copy.t("新建自定义动作", "New custom action")
                 : Copy.t("编辑自定义动作", "Edit custom action"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.text)
            TextField(Copy.t("动作名称，如「提取付款日期」", "Action name, e.g. Extract payment dates"), text: draftBind.name)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(Palette.panel2)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityIdentifier("shortcut-name")
            HStack(spacing: 6) {
                ForEach(ItemKind.allCases, id: \.self) { kind in
                    let on = draftBind.wrappedValue.kinds.contains(kind)
                    Button {
                        if on { draftBind.wrappedValue.kinds.remove(kind) }
                        else { draftBind.wrappedValue.kinds.insert(kind) }
                    } label: {
                        Text(Copy.kindWord(kind))
                    }
                    .buttonStyle(TagButtonStyle(selected: on))
                    .accessibilityIdentifier("shortcut-kind-\(kind.rawValue)")
                }
            }
            TextEditor(text: draftBind.prompt)
                .font(.system(size: 12))
                .foregroundStyle(Palette.text)
                .frame(minHeight: 64, maxHeight: 88)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Palette.panel2)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if draftBind.wrappedValue.prompt.isEmpty {
                        Text(Copy.t("要如何处理材料？例如，列出付款日期和金额。", "What should the action do? For example, list payment dates and amounts."))
                            .font(.system(size: 12)).foregroundStyle(Palette.muted)
                            .padding(.horizontal, 11).padding(.vertical, 7)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .accessibilityLabel(Copy.t("执行指令", "Action instructions"))
                .accessibilityIdentifier("shortcut-prompt")
            if !inset { ShortcutComposerActions(session: session) }
        }
        .padding(.horizontal, inset ? 16 : 0)
        .padding(.top, inset ? 8 : 0)
        .padding(.bottom, 4)
    }
}

struct ShortcutComposerActions: View {
    @ObservedObject var session: AppSession

    var body: some View {
        HStack(spacing: 12) {
            Button(action: session.saveShortcutDraft) {
                Text(Copy.t("保存", "Save"))
            }
            .buttonStyle(PrimaryButtonStyle())
            .background(AccessibleID(identifier: "visible-shortcut-save").accessibilityHidden(true))
            .accessibilityIdentifier("shortcut-save")
            Button(action: session.closeShortcutComposer) {
                Text(Copy.t("取消", "Cancel"))
            }
            .buttonStyle(QuietButtonStyle())
            .accessibilityIdentifier("shortcut-cancel")
            if let draft = session.shortcutDraft, draft.attemptedSave, let hint = draft.missingField {
                Text(hint)
                    .font(.system(size: 11)).foregroundStyle(Palette.warning)
                    .lineLimit(2).help(hint)
                    .accessibilityIdentifier("shortcut-required-field")
            }
            Spacer(minLength: 0)
        }
    }
}
