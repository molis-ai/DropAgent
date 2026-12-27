import MolisDropJob
import SwiftUI

struct RecipeConfirmationView: View {
    @ObservedObject var session: AppSession

    @State private var showPermissions = false

    var body: some View {
        let batch = session.confirmedItems
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(session.displayedActionName(batch.first?.recipe))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Text(Copy.t("\(batch.count) 份材料", batch.count == 1 ? "1 material" : "\(batch.count) materials"))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
            }
            if !batch.isEmpty {
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(spacing: 10) {
                        ForEach(Array(batch.enumerated()), id: \.element.id) { index, item in
                            Text("\(index + 1) · \(item.title)").lineLimit(1).fixedSize()
                        }
                    }.font(.caption)
                }.frame(height: 21)
            }
            Text(session.recipeActorLine + "\n" + outputDescription)
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let recipe = session.confirmRecipeID,
               RecipeCatalog.choices(for: recipe).choices.isEmpty == false
            {
                RecipeOptionChips(session: session, recipe: recipe)
            }
            if session.currentModel != nil && !session.isLocalRecipe(session.confirmRecipeID)
                && batch.contains(where: { $0.kind == .image || $0.kind == .pdf }) {
                ImageConsent(session:session)
            }
            DisclosureGroup(Copy.t("权限与文件去向", "Permissions and file access"), isExpanded: $showPermissions) {
                RecipeFacts(
                    count: batch.count,
                    requested: session.hasRecipe && !session.isLocalRecipe(session.confirmRecipeID)
                        && session.recipePresence.isolation == .workspace,
                    write: session.recipeWriteFact,
                    network: session.recipeNetworkFact,
                    isolation: session.recipeIsolationFact
                )
            }.font(.system(size: 12)).foregroundStyle(Palette.muted)
            .onAppear {
                showPermissions = session.currentModel == nil && !session.isLocalRecipe(session.confirmRecipeID)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
        .padding(.bottom, 2)
    }

    private var outputDescription: String {
        if let recipe = session.confirmRecipeID, recipe != .shortcut {
            let name = RecipeCatalog.spec(recipe).outputFileName
            return Copy.t("将在结果区生成 \(name)。原文件保持不变。", "Creates \(name). Your original file stays unchanged.")
        }
        if let action = session.shortcut(stored: session.confirmStoredRecipe) {
            let file = session.customJobSpec(for: action, items: session.confirmedItems).outputFileName
            return Copy.t("将在结果区生成 \(file)。", "Creates \(file).")
        }
        return Copy.t("将在结果区生成一个新文件。原文件保持不变。", "Creates a new file in Results. Your original stays unchanged.")
    }

}

struct RecipeConfirmationActions: View {
    @ObservedObject var session: AppSession

    var showSource: () -> Void

    private var action: String {
        if session.isLocalRecipe(session.confirmRecipeID) { return Copy.t("开始提取", "Start extraction") }
        if session.currentModel == nil { return Copy.t("交给终端处理", "Run in terminal") }
        switch session.confirmRecipeID {
        case .summarize: return Copy.t("发送并总结", "Send and summarize")
        case .translate: return Copy.t("发送并翻译", "Send and translate")
        case .redact: return Copy.t("发送并脱敏", "Send and redact")
        case .extract: return Copy.t("发送并提取", "Send and extract")
        default: return Copy.t("确认处理", "Run action")
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Button { session.cancelConfirm() } label: {
                Text(Copy.t("返回", "Back"))
            }
            .buttonStyle(QuietButtonStyle())
            .background(AccessibleID(identifier: "visible-cancel-confirm").accessibilityHidden(true))
            .accessibilityIdentifier("cancel-confirm")
            Spacer(minLength: 0)
            Button(Copy.t("查看原文", "View source"), action: showSource)
                .buttonStyle(QuietButtonStyle(subtle: true)).accessibilityIdentifier("review-source")
            if !session.isLocalRecipe(session.confirmRecipeID) && !session.hasRecipe {
                Button(Copy.t("配置 AI", "Set up AI")) { session.configureAI() }.buttonStyle(PrimaryButtonStyle())
            } else {
                Button { Task { await session.confirmRun() } } label: {
                    HStack(spacing: 6) {
                        Text(action)
                        Image(systemName: "arrow.right")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!session.canConfirmRun || !session.runningItems.isEmpty)
                .background(AccessibleID(identifier: "visible-confirm-run").accessibilityHidden(true))
                .accessibilityIdentifier("confirm-run")
            }
        }
    }
}

struct ImageConsent: View {
    @ObservedObject var session: AppSession
    var body: some View {
        Toggle(Copy.t("发送所选图片和 PDF 页图（需视觉模型）","Include selected images and PDF pages (vision model required)"),isOn:$session.sendImages)
            .toggleStyle(.checkbox).font(.caption)
            .help(Copy.t("关闭时仅发送本机提取的文字。一次最多发送 6 张、10 MB。","Off sends extracted text. Limit 6 images and 10 MB."))
    }
}
