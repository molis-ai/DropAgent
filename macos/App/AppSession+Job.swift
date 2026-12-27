import MolisDropRuntime
import MolisDropJob
import MolisDropShelf
import Foundation

extension AppSession {
    func chooseRecipe(_ recipe: RecipeID) {
        guard !jobInFlight, flushStageEdit() else { return }
        stopStageEdit()
        onPanelInteraction?()
        otherOpen = false
        actionBarEditing = false
        shortcutDraft = nil
        paneFocus = .input
        if guidedSample == nil { dismissFirstActionHint() }
        let skipped = prepareConfirmation(recipe.fullTitle, kinds: RecipeCatalog.spec(recipe).acceptedKinds)
        if needsAISetup && RecipeCatalog.spec(recipe).requiresAgent { configureAI() }
        if skipped > 0 {
            errorText = Copy.t(
                "有 \(skipped) 项不能用「\(Copy.recipeShort(recipe))」",
                "\(skipped) items cannot use “\(Copy.recipeShort(recipe))”"
            )
        }
        aiTab = .work
        refresh()
    }

    func cancelConfirm() {
        onPanelInteraction?()
        clearConfirmDrafts()
        refresh()
    }

    func prepareConfirmation(_ recipe: String, kinds: Set<ItemKind>) -> Int {
        sendImages = false
        let ids = Set(recipeBatch.filter { kinds.contains($0.kind) }.map(\.id))
        let skipped = selectedItems.count - ids.count
        guard skipped == 0, ids.count >= (RecipeID.fromStored(recipe)?.minimumCount ?? 1) else {
            clearConfirmDrafts()
            return skipped
        }
        shelf.updateConfirmations(ids, recipe: recipe)
        return 0
    }

    func clearConfirmDrafts(keeping: Set<ItemID> = []) {
        shelf.updateConfirmations(keeping)
    }

    // Selection and the rows covered by a confirmation must describe the
    // same batch. Never silently run on an older subset after a command-click.
    var confirmedItems: [Item] {
        guard paneFocus == .input else { return [] }
        let batch = selectedItems
        guard let stored = batch.first?.recipe, let recipe = RecipeID.fromStored(stored),
              batch.count >= recipe.minimumCount,
              batch.allSatisfy({ $0.status == .confirm && $0.recipe == stored }) else { return [] }
        return batch
    }

    func syncConfirmDrafts() {
        clearConfirmDrafts(keeping: Set(confirmedItems.map(\.id)))
    }

    func confirmRun() async {
        guard !modelBusy, !jobInFlight, runningItems.isEmpty, paneFocus == .input, flushStageEdit() else { return }
        let batch = confirmedItems
        guard let first = batch.first else {
            syncConfirmDrafts()
            return
        }
        if batch.contains(where: \.isAwaitingPage) {
            errorText = human(JobError.pagePending)
            return
        }
        let custom = shortcut(stored: first.recipe).map { customJobSpec(for: $0, items: batch) }
        guard let recipe = custom != nil ? RecipeID.shortcut : RecipeID.fromStored(first.recipe),
              recipe != .shortcut || custom != nil,
              batch.count >= recipe.minimumCount else {
            errorText = Copy.t("请重新选择材料和动作。", "Choose the materials and action again.")
            return
        }
        if (custom != nil || RecipeCatalog.spec(recipe).requiresAgent) && !hasRecipe {
            errorText = recipeUnavailableText
            return
        }
        jobInFlight = true
        defer { jobInFlight = false }
        await runBatch(batch.map(\.id), recipe: recipe, custom: custom)
    }

    private func runBatch(_ ids: [ItemID], recipe: RecipeID, custom: CustomJobSpec? = nil) async {
        let previousResults = Set(shelf.results().map(\.id))
        let sources = Set(ids)
        errorText = nil
        let option = choiceID(for: recipe)
        let model = modelExecutor
        sendImages = false
        let runtime = jobRunner == nil && model == nil ? recipePresence : nil
        let operation = Task { [job] in
            try await job.start(itemIDs: ids, recipe: recipe, optionID: option, custom: custom, expectedRuntime: runtime, model: model)
        }
        activeRun = operation
        defer { activeRun = nil }
        do {
            _ = try await operation.value
        } catch AgentError.cancelled {
            refresh()
            return
        } catch {
            errorText = human(error)
        }
        if let record = shelf.results().first(where: { !previousResults.contains($0.id) && Set($0.sourceItemIDs) == sources }) {
            presentJobResult(sourceIDs: sources)
            if model == nil, let engine = runtime?.engine {
                if record.failureReason?.contains("未通过登录验证") == true { cliLoginNeeded = engine }
                if record.status == .done, cliLoginNeeded == engine, !isLocalRecipe(recipe) { cliLoginNeeded = nil }
            }
            if let reason = record.failureReason {
                // The focused result already shows the actionable reason and retry.
                errorText = paneFocus == .result && selectedResultID == record.id ? nil : Copy.jobMessage(reason)
            }
        } else {
            refresh()
        }
    }

    func cancelRun() {
        if waitingForPages != nil {
            // The independent capture can still be used. A cancelled action must
            // neither block a retry nor clear the next run when that capture ends.
            waitingForPages = nil
            jobInFlight = false
            return
        }
        activeRun?.cancel()
        job.cancel()
    }

    func startWheelRecipe(ids: [ItemID], recipe: RecipeID) async {
        guard flushStageEdit() else { return }
        guard !jobInFlight, runningItems.isEmpty else {
            errorText = Copy.t("已有任务在运行。新材料已保留，请稍后选择动作。", "A job is running. Your new materials are in the workspace.")
            return
        }
        guard hasRecipe else {
            if needsAISetup { configureAI() }
            errorText = hasAgent
                ? recipeUnavailableText
                : Copy.t("选择模型或终端后再处理。文件已留在材料中。", "Choose a model or terminal. Files remain in Materials.")
            return
        }
        let spec = RecipeCatalog.spec(recipe)
        let pages = ids.filter { shelf.item(id: $0)?.kind == .web }
        let token = UUID()
        waitingForPages = (token, Set(pages))
        jobInFlight = true
        var started = false
        defer {
            if started || waitingForPages?.token == token {
                waitingForPages = nil
                jobInFlight = false
            }
        }
        for id in pages {
            await pageTasks[id]?.value
            guard waitingForPages?.token == token, !Task.isCancelled else { return }
            guard let page = shelf.item(id: id), !page.isAwaitingPage,
                  page.parts.contains(where: { $0.name == "page.md" }) else {
                errorText = Copy.t("网页正文没有就绪，未自动执行。请检查材料后再试。", "The page body isn't ready. Review your materials before running the action.")
                return
            }
        }
        let fitted = ids.filter { id in
            guard let item = shelf.item(id: id) else { return false }
            return spec.acceptedKinds.contains(item.kind)
        }
        if fitted.isEmpty {
            errorText = Copy.t(
                "这份材料不能用「\(Copy.recipeShort(recipe))」",
                "This item cannot use “\(Copy.recipeShort(recipe))”"
            )
            return
        }
        guard fitted.count == ids.count else {
            errorText = Copy.t("部分材料不适用或已移除，请重新选择。", "Some materials are incompatible or missing. Select again.")
            return
        }
        started = true
        waitingForPages = nil
        shelf.setSelection(Set(fitted))
        jobInFlight = false
        chooseRecipe(recipe)
    }

    func presentJobResult(sourceIDs: Set<ItemID>) {
        // Completion must not replace another material, preview, or an open draft.
        let followsJob = paneFocus == .input && aiTab == .work && !otherOpen && !settingsOpen
            && !stageEditing && shortcutDraft == nil
            && Set(selectedItems.map(\.id)) == sourceIDs
        refresh()
        if followsJob {
            adoptNewestResult(matching: sourceIDs)
            aiTab = .work
        }
    }

    func adoptNewestResult(matching sourceIDs: Set<ItemID>? = nil) {
        refresh()
        let newest = results.first { record in
            sourceIDs == nil || Set(record.sourceItemIDs) == sourceIDs
        }
        guard let newest else { return }
        if !matchesShelfQuery(newest.title) { spotlight.setText("") }
        comparingResult = false
        comparisonSourceID = nil
        selectedResultID = newest.id
        paneFocus = .result
    }
}
