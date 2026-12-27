import Foundation

enum Onboarding {
    static let sampleFileName = "molis-drop Sample.pdf"
    static var title: String { Copy.t("先试一份 PDF", "Try a sample PDF") }
    static var intro: String {
        Copy.t("提取文字，核对原文，再把结果带走。\n全程在本机完成，无需配置 AI。",
               "Extract text from a sample PDF on this Mac. No network or AI setup needed.")
    }
    static var tryTitle: String { Copy.t("试用示例 PDF", "Try sample PDF") }
    static var coach: String {
        Copy.t("选择动作，确认后运行。新文件会出现在结果区。",
               "Choose an action, review, then run. New files appear in Results.")
    }
    static var coachDismiss: String { Copy.t("关闭引导", "Dismiss guide") }
    static func shouldShow(markerExists: Bool, isEmpty: Bool) -> Bool { !markerExists && isEmpty }
    static func shouldShowCoach(dismissed: Bool, hasSelection: Bool, isBusy: Bool) -> Bool {
        !dismissed && hasSelection && !isBusy
    }
}
