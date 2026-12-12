import SwiftUI

struct SettingsWorkspace: View {
    @ObservedObject var session: AppSession

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsForm.sectionTitle(Copy.t("默认工作区", "Workspace"))
            SettingsForm.toggleRow(
                title: Copy.t("记录剪贴板并暂存复制的文件", "Save clipboard history and stage copied files"),
                caption: Copy.t("暂停后保留已有记录，仍可手动粘贴。", "Pausing keeps existing history. You can still paste manually."),
                isOn: session.prefs.observeClipboard,
                identifier: "settings-clipboard"
            ) { session.setClipboardObservation($0) }
            SettingsForm.pathRow(
                title: Copy.t("写入区域", "Incoming files"),
                caption: Copy.t(
                    "保存添加的材料副本，原文件保持不变。",
                    "Stores copies of added files. Originals stay unchanged."
                ),
                path: DropAgentPaths.inbox,
                isOverride: session.prefs.inboxPath != nil,
                choose: { session.pickWorkspaceFolder(.inbox) },
                reset: { session.setWorkspaceFolder(.inbox, url: nil) }
            )
            SettingsForm.pathRow(
                title: Copy.t("输出结果", "Results"),
                caption: Copy.t(
                    "按任务保存生成的文件。",
                    "Stores generated files, organized by task."
                ),
                path: DropAgentPaths.jobs,
                isOverride: session.prefs.jobsPath != nil,
                choose: { session.pickWorkspaceFolder(.jobs) },
                reset: { session.setWorkspaceFolder(.jobs, url: nil) }
            )
        }
    }
}
