import SwiftUI

struct SettingsWorkspace: View {
    @ObservedObject var session: AppSession

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsForm.sectionTitle(Copy.t("默认工作区", "Workspace"))
            SettingsForm.toggleRow(
                title: Copy.t("记录剪贴板历史", "Keep clipboard history"),
                caption: Copy.t("暂停后保留已有记录，仍可手动粘贴。", "Pausing keeps existing history. You can still paste manually."),
                isOn: session.prefs.observeClipboard,
                identifier: "settings-clipboard"
            ) { session.setClipboardObservation($0) }
            SettingsForm.toggleRow(
                title: Copy.t("自动暂存复制的文件", "Stage copied files automatically"),
                caption: Copy.t("只处理开启后在访达复制的文件。", "Only new file copies will be staged."),
                isOn: session.prefs.stageCopiedFiles,
                identifier: "settings-stage-files"
            ) { session.prefs.stageCopiedFiles = $0; session.savePreferences(); session.updateClipboardObserver() }
            SettingsForm.pathRow(
                title: Copy.t("写入区域", "Incoming files"),
                caption: Copy.t(
                    "保存添加的材料副本，原文件保持不变。",
                    "Stores copies of added files. Originals stay unchanged."
                ),
                path: MolisDropPaths.inbox,
                isOverride: session.prefs.inboxPath != nil,
                choose: { session.pickWorkspaceFolder(.inbox) },
                reset: { session.setWorkspaceFolder(.inbox, url: nil) }
            )
            SettingsForm.pathRow(
                title: Copy.t("输出结果", "Results"),
                caption: Copy.t(
                    "按任务保存输入快照和结果。隐藏只移出列表，删除任务会清除该任务副本。",
                    "Stores input snapshots and results by job. Hide keeps files. Deleting a job removes its copies."
                ),
                path: MolisDropPaths.jobs,
                isOverride: session.prefs.jobsPath != nil,
                choose: { session.pickWorkspaceFolder(.jobs) },
                reset: { session.setWorkspaceFolder(.jobs, url: nil) }
            )
            Text(Copy.t("加密对话与模型记录保存在下方目录的 Conversations 和 Sessions 中。删除本机记录不会清除服务商留存。",
                        "Encrypted chats and model records are in Conversations and Sessions here. Local deletion does not affect provider retention."))
                .font(.caption).foregroundStyle(Palette.muted)
            Text(MolisDropPaths.root.path).font(.caption.monospaced()).textSelection(.enabled)
        }
    }
}
