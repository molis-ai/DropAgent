import SwiftUI

struct PanelRootView: View {
    @ObservedObject var session: AppSession
    var onClose: () -> Void
    var onMinimize: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(session: session, onClose: onClose, onMinimize: onMinimize)
            if !session.saveIssues.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                    Text(session.saveWarning).frame(maxWidth: .infinity, alignment: .leading)
                    if session.saveIssues.contains(.draft) {
                        Button(Copy.t("另存草稿…", "Save drafts…")) { session.rescueDrafts() }
                            .accessibilityIdentifier("save-drafts")
                    }
                    Button(Copy.t("重试保存", "Retry save")) { session.retrySaving() }
                        .accessibilityIdentifier("retry-save")
                }
                .font(.system(size: 12))
                .foregroundStyle(Palette.danger)
                .padding(.horizontal, 16).padding(.bottom, 6)
            }
            ZStack(alignment: .topLeading) {
                GeometryReader { _ in
                    HStack(spacing: 0) {
                        WorkbenchSidebar(session: session)
                            .frame(width: LivePanelChrome.sidebarWidth)
                        WorkbenchDetail(session: session)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Palette.panel)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.line))
                            .padding(.trailing, 7).padding(.bottom, 7)
                    }
                }
                .opacity(coversBody ? 0 : 1)
                .allowsHitTesting(!coversBody)
                .accessibilityHidden(coversBody)
                if session.spotlight.isActive && !coversBody {
                    Color.clear.contentShape(Rectangle()).onTapGesture { session.spotlight.setText("") }.padding(.leading, LivePanelChrome.sidebarWidth)
                    HeaderSearchMenu(session: session).padding(.leading, LivePanelChrome.sidebarWidth).padding(.top, 6)
                }
                if session.settingsOpen { SettingsPane(session: session) }
                else if session.showsSetupCard { SetupCard(session: session) }
            }
        }
        .background(Palette.panel2)
        .overlay {
            DropZoneOverlay(
                title: Copy.t("加入材料", "Add to materials"),
                subtitle: Copy.t("松手加入副本，确认后再发送", "Drop copies here and review before sending"),
                offered: session.panelDropOffered,
                hot: session.panelDropOffered,
                reduceMotion: reduceMotion
            )
            .accessibilityIdentifier("panel-drop-zone")
            .accessibilityHidden(!session.panelDropOffered)
        }
        .overlay(RoundedRectangle(cornerRadius: LivePanelChrome.cardRadius).strokeBorder(Palette.line))
        .dropAgentPaper()
        .padding(LivePanelChrome.dockShadowPad)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
        .panelResizeHandles()
        .ignoresSafeArea()
        .preferredColorScheme(session.prefs.appearance.colorScheme)
        .tint(Palette.accent)
        .symbolRenderingMode(.monochrome)
        .alert(Copy.t("结束 \(session.tuiTitle) 会话？", "End the \(session.tuiTitle) session?"),
               isPresented: $session.confirmTerminalEnd) {
            Button(Copy.t("结束会话", "End session"), role: .destructive) {
                session.resetTUISession()
            }
            Button(Copy.t("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(Copy.t("正在执行的终端任务会停止。只想收起窗口时，点对话区的向下箭头。",
                        "This stops work in the terminal. Use the down arrow in Chat to keep it running."))
        }
        .onAppear { session.refreshSetup() }
        .onChange(of: session.settingsOpen) { _, open in
            if open { session.closeClipHistory() }
            session.refreshSetup()
        }
    }

    private var coversBody: Bool { session.settingsOpen || session.showsSetupCard }
}
