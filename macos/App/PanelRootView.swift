import SwiftUI

struct PanelRootView: View {
    @ObservedObject var session: AppSession
    var onClose: () -> Void
    var onMinimize: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(session: session, onClose: onClose, onMinimize: onMinimize)
            Rectangle().fill(Palette.line).frame(height: 1)
            if session.answerNeedsSaving && (!session.showsFloat || session.settingsOpen) {
                HStack {
                    Label(Copy.t("回答尚未保存到本机", "Answer not saved locally"), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Palette.warning)
                    Spacer()
                    Button(Copy.t("返回对话", "Return to chat")) { session.settingsOpen = false; session.otherOpen = true }
                }.padding(.horizontal, 16).padding(.vertical, 6)
            }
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
                        if session.directoryVisible {
                            WorkbenchSidebar(session: session)
                                .frame(width: LivePanelChrome.sidebarWidth)
                            Rectangle().fill(Palette.line).frame(width: 1)
                        }
                        WorkbenchDetail(session: session)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Palette.panel)
                    }
                }
                .opacity(coversBody ? 0 : 1)
                .allowsHitTesting(!coversBody)
                .accessibilityHidden(coversBody)
                if session.directoryVisible && session.spotlight.isActive && !coversBody {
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
        .molisDropPaper()
        .padding(LivePanelChrome.dockShadowPad)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
        .panelResizeHandles()
        .ignoresSafeArea()
        .preferredColorScheme(session.prefs.appearance.colorScheme)
        .tint(Palette.accent)
        .symbolRenderingMode(.monochrome)
        .alert(session.deletionRequest?.title ?? "", isPresented: Binding(
            get: { session.deletionRequest != nil },
            set: { if !$0 { session.deletionRequest = nil } }
        ), presenting: session.deletionRequest) { request in
            Button(Copy.t("取消", "Cancel"), role: .cancel) { session.deletionRequest = nil }
            Button(Copy.t("永久删除", "Delete permanently"), role: .destructive) { session.confirmDeletion(request) }
        } message: { request in Text(request.impact) }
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
