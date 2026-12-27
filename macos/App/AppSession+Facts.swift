import MolisDropJob
import MolisDropShelf
import Foundation

extension AppSession {
    var selectedItems: [Item] { shelf.selectedItems() }
    var hasAgent: Bool { currentModel != nil || (settings.connectionID == nil && presence.executable != nil) }
    var canSendToTUI: Bool {
        if currentModel != nil { return !machineBusy && !isCapturing && !chatMaterials.contains(where: \.isAwaitingPage) }
        guard paneFocus != .clipboard, hasAgent, !isCapturing, !preparingTUI, pendingTUI == nil else { return false }
        if paneFocus == .result {
            return !selectedResults.isEmpty && selectedResults.allSatisfy { $0.output != nil }
        }
        if selectedItems.contains(where: { $0.status == .running || $0.status == .confirm || $0.isAwaitingPage }) {
            return false
        }
        return true
    }
    var composerPlaceholder: String {
        if currentModel != nil { return Copy.t("写下问题，↵ 确认发送，⇧↵ 换行", "Ask a question · ↵ Review · ⇧↵ New line") }
        if preparingTUI { return Copy.t("正在准备副本…", "Preparing copies…") }
        if hasAgent == false { return Copy.t("未找到所选终端工具", "Selected CLI not found") }
        if isCapturing { return Copy.t("正在抓当前页", "Capturing the current page") }
        if selectedItems.contains(where: \.isAwaitingPage) {
            return Copy.t("正在抓取网页正文", "Loading page content")
        }
        if selectedItems.contains(where: { $0.status == .running }) {
            return Copy.t("等任务结束，或点取消", "Wait for the job to finish, or cancel")
        }
        if selectedItems.contains(where: { $0.status == .confirm }) {
            return Copy.t("先运行或取消这次动作", "Run or cancel this action first")
        }
        return Copy.t("写给 \(tuiTitle)，回车发送", "Write to \(tuiTitle), press Return to send")
    }
    var recipeUnavailableText: String {
        if probingRuntime { return Copy.t("正在检查可用动作…", "Checking supported actions…") }
        guard hasAgent else { return Copy.t("未找到所选终端工具。", "Selected CLI not found.") }
        if helpUnavailable {
            return Copy.t("未读到 \(tuiTitle) 的命令帮助。请在终端菜单中点「重新检测」。",
                          "Could not read \(tuiTitle) command help. Choose Check again in the terminal menu.")
        }
        return HotKeyCopy.missingJobLine(tuiTitle: tuiTitle)
    }

    var hasRecipe: Bool {
        if currentModel != nil { return true }
        if settings.connectionID != nil { return false }
        let key = presence.runtimeKey
        return key.isEmpty == false && key == recipePresence.runtimeKey
    }
    var tuiTitle: String { currentModel?.displayName ?? presence.shortTitle }
    var showsSetupCard: Bool {
        SetupCardPolicy.shouldShowCard(
            dismissed: prefs.setupCardDismissed,
            captureReady: SetupCardPolicy.captureReady(setup),
            isDiagnostic: suppressSetupCard,
            panelVisible: true,
            requested: setupCardRequested
        )
    }

    var showsCaptureBanner: Bool {
        SetupCardPolicy.shouldShowCaptureBanner(
            onboarded: showsOnboarding == false,
            isEmpty: items.isEmpty && results.isEmpty,
            captureReady: SetupCardPolicy.captureReady(setup),
            dismissed: prefs.setupCardDismissed,
            isDiagnostic: suppressSetupCard,
            covering: settingsOpen || showsSetupCard
        )
    }

    var showsFirstActionHint: Bool {
        paneFocus == .input && !showsFloat && Onboarding.shouldShowCoach(
            dismissed: prefs.firstActionHintDismissed,
            hasSelection: selectedItems.isEmpty == false,
            isBusy: isCapturing
                || selectedItems.contains { $0.status == .confirm || $0.status == .running }
        )
    }
    var guidedSample: Item? {
        guard !prefs.firstActionHintDismissed else { return nil }
        if paneFocus == .result, let result = selectedResult {
            return result.sourceItemIDs.compactMap { shelf.item(id: $0) }.first(where: OnboardingSample.contains)
        }
        guard selectedItems.count == 1 else { return nil }
        return selectedItems.first(where: OnboardingSample.contains)
    }

    var gearNeedsAttention: Bool {
        SetupCardPolicy.gearNeedsAttention(hasAgent: hasAgent, setup: setup)
    }
    var showsRunConfirmation: Bool {
        shortcutDraft == nil && !isCapturing && !confirmedItems.isEmpty
    }
    var recipeActorLine: String {
        if activeRecipeID == .pdfText {
            return Copy.t("本机提取，不发送。", "On-device extraction, not sent.")
        }
        if isLocalRecipe(activeRecipeID) {
            return Copy.t("本机识别，不发送。", "On-device recognition, not sent.")
        }
        if currentModel != nil {
            let warning = activeRecipeID == .redact ? Copy.t("脱敏前的原文将发送给服务商。分享前请核对脱敏范围。", "Unredacted text will reach the provider.") : ""
            return modelTarget + "\n" + warning + (sendImages ? Copy.t("图片与 PDF 以页图发送，可能计费。","Sending image data and PDF pages. Charges may apply.") : Copy.t("发送正文（含本机识别文字），可能计费。", "Send text including local OCR. Charges may apply."))
        }
        if hasRecipe {
            if activeRecipeID == .redact {
                return Copy.t("\(tuiTitle) 可能将脱敏前的原文发送给模型服务，请核对结果。", "\(tuiTitle) may send unredacted content to its provider. Review the result.")
            }
            return Copy.t("\(tuiTitle) 处理副本，可能将内容发送给模型服务。", "\(tuiTitle) processes copies and may send content to its model provider.")
        }
        return HotKeyCopy.recipeActorLine(hasRecipe: hasRecipe, hasAgent: hasAgent, tuiTitle: tuiTitle)
    }
    var recipeIsolationFact: String {
        if confirmRecipeID == .pdfText {
            return Copy.t("本机提取，不发送", "On-device extraction, not sent")
        }
        if isLocalRecipe(confirmRecipeID) {
            return Copy.t("本机识别，不发送", "On-device, not sent")
        }
        guard hasRecipe else { return Copy.t("无执行入口", "No exec entry") }
        if currentModel != nil { return Copy.t("模型无文件权限", "No file access") }
        if recipePresence.isolation == .workspace {
            return Copy.t("已请求 Workspace Sandbox", "Workspace sandbox requested")
        }
        return Copy.jobMessage(agent.isolationCopy(for: recipePresence))
    }
    var recipeWriteFact: String {
        if isLocalRecipe(confirmRecipeID) {
            return Copy.t("仅任务目录", "Job folder only")
        }
        guard hasRecipe else { return Copy.t("无执行入口", "No exec entry") }
        if currentModel != nil || recipePresence.isolation == .workspace { return Copy.t("仅任务目录", "Job folder only") }
        return Copy.t("未确认仅任务目录", "Job-folder limit unconfirmed")
    }
    var recipeNetworkFact: String {
        if isLocalRecipe(confirmRecipeID) {
            return Copy.t("关", "Off")
        }
        guard hasRecipe else { return Copy.t("无执行入口", "No exec entry") }
        if currentModel != nil { return Copy.t("仅模型服务", "Model only") }
        if recipePresence.isolation != .workspace { return Copy.t("未确认", "Unconfirmed") }
        let wants = confirmRecipeID.map { $0 != .shortcut && RecipeCatalog.spec($0).needsNetwork } ?? false
        return wants ? Copy.t("请求开启", "Requested on") : Copy.t("请求关闭", "Requested off")
    }
    var confirmRecipeID: RecipeID? {
        RecipeID.fromStored(confirmStoredRecipe)
    }
    var shortcutFooter: String {
        let keys = HotKeyCopy.hotkeyLine(hasAgent: hasAgent, toggleOK: hotKeyToggleOK, captureOK: hotKeyCaptureOK, filesOK: hotKeyFilesOK)
        if isCapturing {
            return "正在抓当前页，完成前先不发送。\n" + keys
        }
        if selectedItems.contains(where: { $0.status == .confirm || $0.status == .running }) {
            return keys
        }
        if currentModel != nil { return modelTarget + " · " + Copy.t("确认后发送所选内容。", "Review selected content before sending.") + "\n" + keys }
        return HotKeyCopy.footer(hasAgent: hasAgent, tuiTitle: tuiTitle, toggleOK: hotKeyToggleOK, captureOK: hotKeyCaptureOK, filesOK: hotKeyFilesOK)
    }

    var recipeBatch: [Item] {
        selectedItems.filter { $0.status == .idle || $0.status == .confirm || $0.status == .failed || $0.status == .sent }
    }

    func recipeFitsSelection(_ recipe: RecipeID) -> Bool {
        let spec = RecipeCatalog.spec(recipe)
        let batch = recipeBatch
        guard batch.count >= recipe.minimumCount else { return false }
        return batch.allSatisfy { spec.acceptedKinds.contains($0.kind) }
    }

    func canRunRecipe(_ recipe: RecipeID) -> Bool {
        guard paneFocus == .input, !jobInFlight, runningItems.isEmpty,
              !selectedItems.contains(where: \.isAwaitingPage), recipeFitsSelection(recipe) else { return false }
        if RecipeCatalog.spec(recipe).requiresAgent { return !modelBusy && (hasRecipe || (needsAISetup && !showsRunConfirmation)) }
        return true
    }

    var canConfirmRun: Bool {
        guard showsRunConfirmation, !modelBusy, !jobInFlight, runningItems.isEmpty,
              !selectedItems.contains(where: \.isAwaitingPage) else { return false }
        if shortcut(stored: confirmStoredRecipe) != nil {
            return canConfirmShortcut
        }
        guard let recipe = confirmRecipeID, recipe != .shortcut else { return false }
        return canRunRecipe(recipe)
    }

    var activeRecipeID: RecipeID? {
        confirmRecipeID
            ?? selectedItems.first(where: { $0.status == .running }).flatMap { RecipeID.fromStored($0.recipe) }
    }

    func isLocalRecipe(_ recipe: RecipeID?) -> Bool {
        guard let recipe else { return false }
        return RecipeCatalog.spec(recipe).requiresAgent == false
    }

    func recipeHelp(_ recipe: RecipeID) -> String {
        if selectedItems.contains(where: \.isAwaitingPage) { return Copy.t("正在抓取网页正文", "Loading page content") }
        if RecipeCatalog.spec(recipe).requiresAgent && hasRecipe == false {
            return recipeUnavailableText
        }
        if recipeFitsSelection(recipe) { return Copy.recipeFull(recipe) }
        if recipeBatch.isEmpty {
            return Copy.t("先选择一份材料", "Select a material first")
        }
        if recipeBatch.count < recipe.minimumCount {
            return Copy.t(
                "「\(Copy.recipeShort(recipe))」至少要两份材料",
                "“\(Copy.recipeShort(recipe))” needs at least two items"
            )
        }
        return Copy.t(
            "选中的材料不能用「\(Copy.recipeShort(recipe))」",
            "The selected items cannot use “\(Copy.recipeShort(recipe))”"
        )
    }

    var recipeChooserHint: String {
        if !hasRecipe && (helpUnavailable || probingRuntime) { return recipeUnavailableText }
        if hasAgent == false {
            if canRunRecipe(.imageText) {
                return "这张图可以提取文字。其他动作需要配置 AI。"
            }
            if canRunRecipe(.pdfText) {
                return "这份 PDF 可以抽出文字。其他动作需要配置 AI。"
            }
            return "点右上角配置自己的模型或选择终端。图片和 PDF 可在本机提取文字。"
        }
        if hasRecipe == false {
            if canRunRecipe(.imageText) {
                return "\(tuiTitle) 没有无界面执行入口。这张图仍可提取文字。"
            }
            if canRunRecipe(.pdfText) {
                return "\(tuiTitle) 没有无界面执行入口。这份 PDF 仍可抽出文字。"
            }
            return "\(tuiTitle) 没有无界面执行入口，动作不能跑。点「其他」可发给 \(tuiTitle)。"
        }
        if RecipeID.barRecipes.contains(where: recipeFitsSelection) {
            return "点「其他」写一句话，发给 \(tuiTitle) 终端。"
        }
        if recipeBatch.contains(where: { $0.kind == .file }) && recipeBatch.count < RecipeID.brief.minimumCount {
            return Copy.t(
                "这类文件不能总结或翻译。发给 \(tuiTitle)，或再选一份做「整合」。",
                "This kind of file cannot be summarized or translated. Send it to \(tuiTitle), or pick one more item and Combine."
            )
        }
        return "选中的材料不能跑这些动作。发给 \(tuiTitle)。"
    }

    var selectedFailureReason: String? {
        selectedItems.first(where: { $0.status == .failed })?.failureReason
    }

    var failedRetryLine: String? {
        guard selectedFailureReason != nil else { return nil }
        if hasRecipe || canRunRecipe(.imageText) || canRunRecipe(.pdfText) {
            return Copy.t("再点一个动作可以重试。", "Choose an action to try again.")
        }
        return nil
    }

    var isDoneTakeaway: Bool {
        let batch = selectedItems
        return batch.isEmpty == false && batch.allSatisfy { $0.status == .done }
    }

    var isFailedOutputTakeaway: Bool {
        let batch = selectedItems
        return batch.isEmpty == false && batch.allSatisfy { $0.status == .failed && $0.output != nil }
    }

    var isResultTakeaway: Bool {
        isDoneTakeaway || isFailedOutputTakeaway
    }

    var failedOutputRetryRecipe: RecipeID? {
        guard isFailedOutputTakeaway else { return nil }
        guard let recipe = selectedItems.first.flatMap({ RecipeID.fromStored($0.recipe) }) else { return nil }
        if RecipeCatalog.spec(recipe).requiresAgent && hasRecipe == false { return nil }
        return recipe
    }

    var doneActionHint: String {
        if hasAgent {
            return "点下面结果区拿走，或发给 \(tuiTitle)。"
        }
        return "点下面结果区拿走。没有终端也能拖出或复制。"
    }

    var canOpenTerminalTab: Bool {
        tuiSessionDirectory != nil || ttyLines.isEmpty == false
    }

    var resultIsolationLine: String? {
        currentResult()?.isolationShown.spokenFact
    }

    var selectedResult: ResultRecord? {
        guard let id = selectedResultID else { return nil }
        return results.first { $0.id == id } ?? shelf.result(id: id)
    }
}
