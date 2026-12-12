import SwiftUI

struct SettingsRuntime: View {
    @ObservedObject var session: AppSession
    @State private var commandDraft = ""
    @State private var commandError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SettingsForm.sectionTitle(Copy.t("执行器", "Runtime"))
                Spacer()
                if session.probingRuntime { ProgressView().controlSize(.small) }
                Button(Copy.t("重新检测", "Check again")) {
                    session.refreshPresence(force: true, refreshHelp: true)
                }
                .buttonStyle(QuietButtonStyle(subtle: true))
                .disabled(session.probingRuntime || session.machineBusy)
                .accessibilityIdentifier("settings-runtime-refresh")
            }
            if session.tuiProcessRunning {
                HStack {
                    Text(session.activeTerminalMessage).font(.system(size: 12)).foregroundStyle(Palette.muted)
                    Spacer()
                    Button(Copy.t("结束会话…", "End session…")) { session.confirmTerminalEnd = true }
                        .buttonStyle(QuietButtonStyle(danger: true))
                        .disabled(session.preparingTUI || session.pendingTUI != nil)
                }
            }
            if session.hasAgent && !session.hasRecipe && !session.probingRuntime {
                Text(session.recipeUnavailableText)
                    .font(.system(size: 12))
                    .foregroundStyle(session.helpUnavailable ? Palette.warning : Palette.muted)
            }
            Text(Copy.t(
                "有画面的进内嵌终端。纯 CLI 会在默认 shell 里发出一条普通命令。",
                "TUI tools open in the panel terminal. Plain CLIs are sent as a normal shell command."
            ))
            .font(.system(size: 11))
            .foregroundStyle(Palette.faint)
            ForEach(session.settings.customRuntimes) { custom in
                VStack(alignment: .leading, spacing: 6) {
                    Text(custom.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Palette.text)
                    Text(custom.executable)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Palette.muted)
                        .textSelection(.enabled)
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        Button(action: { session.setCustomRuntimeKind(custom.id, kind: .tui) }) {
                            Text("TUI")
                        }
                        .buttonStyle(QuietButtonStyle(selected: custom.kind == .tui, expand: true))
                        Button(action: { session.setCustomRuntimeKind(custom.id, kind: .cli) }) {
                            Text("CLI")
                        }
                        .buttonStyle(QuietButtonStyle(selected: custom.kind == .cli, expand: true))
                        Button(action: { session.removeCustomRuntime(custom.id) }) {
                            Text(Copy.t("删除", "Remove"))
                        }
                        .buttonStyle(QuietButtonStyle(danger: true, expand: true))
                    }
                    .frame(height: 30)
                    .disabled(session.tuiProcessRunning)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.panel2.opacity(0.65))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.line))
            }
            HStack(spacing: 8) {
                TextField(
                    Copy.t("命令名或路径，例如 kimi", "Command name or path, e.g. kimi"),
                    text: $commandDraft
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(Palette.panel)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .onSubmit { addCommand() }
                .accessibilityIdentifier("settings-runtime-command")
                Button(action: addCommand) {
                    Text(Copy.t("添加", "Add"))
                }
                .buttonStyle(QuietButtonStyle())
                .accessibilityIdentifier("settings-add-runtime-command")
            }
            .disabled(session.tuiProcessRunning)
            if let commandError {
                Text(commandError)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.warning)
            }
            Button(action: { session.pickTUIExecutable() }) {
                Text(Copy.t("选择可执行文件…", "Choose executable…"))
            }
            .buttonStyle(QuietButtonStyle(expand: true))
            .accessibilityIdentifier("settings-add-runtime")
            .disabled(session.tuiProcessRunning)
        }
    }

    private func addCommand() {
        let text = commandDraft
        Task {
            commandError = await session.addRuntimeCommand(text)
            if commandError == nil && text == commandDraft { commandDraft = "" }
        }
    }
}
