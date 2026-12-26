import AppKit
import DropAgentShelf
import SwiftUI

struct ResultPane: View {
    @ObservedObject var session: AppSession

    @ViewBuilder
    var body: some View {
        if session.paneFocus == .result, let record = session.selectedResult, record.output == nil {
            VStack(alignment: .leading, spacing: 14) {
                Text(record.title)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Label(Copy.t("没有可交付的文件", "No result is ready"), systemImage: "exclamationmark.circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Palette.warning)
                Text(record.failureReason.map(Copy.jobMessage) ?? Copy.t("任务未完成，请重新选择动作。", "The task did not finish. Choose an action to try again."))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if session.savedReply(for:record) != nil {
                    Button(Copy.t("从本机回答恢复文件（不再请求模型）", "Restore file from local reply without resending")) {
                        Task { await session.restoreResult(record) }
                    }.disabled(session.machineBusy)
                }
                HStack(spacing: 10) {
                    Button { session.reselectResultSources(record) } label: {
                        Label(Copy.t("返回材料重试", "Back to materials"), systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("retry-result")
                    .background(AccessibleID(identifier: "visible-retry-result").accessibilityHidden(true))
                    if record.jobDirectory != nil {
                        Button(Copy.t("查看任务文件夹", "Show job folder")) {
                            session.showRetainedJob(record)
                        }
                        .buttonStyle(QuietButtonStyle())
                        .accessibilityIdentifier("inspect-job")
                        .background(AccessibleID(identifier: "visible-inspect-job").accessibilityHidden(true))
                    }
                }
                if record.jobDirectory != nil {
                    Text(Copy.t("任务文件夹可能含有未完成的文件，取用前请检查。", "Files in this folder may be incomplete. Check them before use."))
                        .font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else if let item = session.currentResult() {
            VStack(alignment: .leading, spacing: 14) {
                Text(item.output?.lastPathComponent ?? item.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                if let reason = item.failureReason {
                    Text(Copy.jobMessage(reason))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.warning)
                }
                if let isolation = session.resultIsolationLine {
                    Text(Copy.jobMessage(isolation))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider().overlay(Palette.line)
                ResultPreview(item: item)
            }
        } else {
            Text(Copy.t("点上面的文件，或点下面结果区看产出。", "Select a file above, or a result below."))
                .font(.system(size: 11))
                .foregroundStyle(Palette.faint)
        }
    }
}
