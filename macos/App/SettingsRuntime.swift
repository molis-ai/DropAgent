import SwiftUI
import MolisDropRuntime

struct SettingsRuntime: View {
    @ObservedObject var session: AppSession

    private func capability(_ engine: AgentEngine, found: Bool) -> String {
        if !found { return Copy.t("未找到", "Not found") }
        guard session.settings.tuiEngine.engine == engine else { return Copy.t("尚未验证", "Unchecked") }
        if session.probingRuntime { return Copy.t("正在检查…", "Checking…") }
        if session.helpUnavailable { return Copy.t("检测失败", "Check failed") }
        if session.cliLoginNeeded == engine { return Copy.t("需要登录，请登录后重新检测", "Sign in, then check again") }
        return session.hasRecipe ? Copy.t("有动作入口 · 登录待确认", "Actions detected · Check sign-in")
                                 : Copy.t("仅终端", "Terminal only")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            HStack {
                SettingsForm.sectionTitle(Copy.t("外部 CLI", "External CLI"))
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
            ForEach(AgentEngine.allCases) { engine in
                let found = session.installedEngines.contains { $0.engine == engine }
                HStack {
                    Text(engine.shortTitle)
                    Text(capability(engine, found:found))
                        .font(.caption).foregroundStyle(Palette.muted).lineLimit(2)
                    Spacer()
                    if found {
                        Button(session.settings.tuiEngine.engine == engine ? Copy.t("已选择", "Selected") : Copy.t("使用", "Use")) {
                            if let choice = TUIEnginePreference(rawValue: engine.rawValue) { session.setTUIPreference(choice) }
                        }.disabled(session.machineBusy || session.tuiProcessRunning)
                    } else {
                        Button(Copy.t("安装说明", "Install guide")) { session.openTUIInstall(engine) }
                    }
                }
            }
            Text(Copy.t("检测到工具后仍需在各自终端确认登录。", "Sign-in is checked separately in each terminal."))
                .font(.caption).foregroundStyle(Palette.muted)
            Button(Copy.t("定位 codex、claude 或 gemini…", "Locate codex, claude or gemini…")) { session.pickTUIExecutable() }
        }
    }
}
