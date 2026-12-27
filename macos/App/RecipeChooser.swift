import MolisDropJob
import SwiftUI

struct ActionChipFrameKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

struct DragGrip: View {
    var body: some View {
        HStack(spacing: 1.5) {
            VStack(spacing: 1.5) {
                dot
                dot
                dot
            }
            VStack(spacing: 1.5) {
                dot
                dot
                dot
            }
        }
        .frame(width: 8, height: 32)
        .contentShape(Rectangle())
        .help(Copy.t("拖动排序", "Drag to reorder"))
        .accessibilityLabel(Copy.t("拖动排序", "Drag to reorder"))
    }

    private var dot: some View {
        Circle()
            .fill(Palette.faint)
            .frame(width: 2, height: 2)
    }
}

struct RecipeChooser: View {
    @ObservedObject var session: AppSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draggingID: String?
    @State private var dragLocation = CGPoint.zero
    @State private var grabOffset: CGFloat = 0
    @State private var dragOrder: [String] = []
    @State private var previewIDs: [String] = []
    @State private var chipFrames: [String: CGRect] = [:]
    @State private var actionViewport = CGRect.zero
    @State private var clippedEdges: Edge.Set = []
    @State private var startFrames: [String: CGRect] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if session.showsFirstActionHint && (session.guidedSample != nil || session.hasRecipe) {
                if session.guidedSample != nil {
                    SampleActionGuide(session: session)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                    JourneyEcho(strong: Onboarding.coach)
                    Spacer(minLength: 8)
                    JourneyLink(title: Onboarding.coachDismiss, kind: .skip) {
                        session.dismissFirstActionHint()
                    }
                    .accessibilityIdentifier("onboard-coach-dismiss")
                }
                .accessibilityIdentifier("onboard-coach")
                }
            }
            if let notice = session.shortcutPoolNotice {
                poolNotice(notice)
            }
            if !session.hasRecipe && session.guidedSample == nil {
                HStack(spacing: 8) {
                    Text(session.hasAgent || session.probingRuntime ? session.recipeUnavailableText :
                        Copy.t("配置自己的模型或选择终端即可使用 AI。图片与 PDF 可直接提取文字。", "Choose a model or terminal for AI actions. You can extract text from images and PDFs now."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(Copy.t("配置 AI", "Set up AI")) {
                        session.settingsSection = .machine
                        session.settingsOpen = true
                    }
                    .buttonStyle(QuietButtonStyle(subtle: true))
                }
                .padding(.horizontal, 6)
            }
            if session.guidedSample == nil || !session.showsFirstActionHint { actionRow }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 4) {
        ScrollView(.horizontal, showsIndicators: true) {
            HStack(spacing: 6) {
                ForEach(session.barSlots(organizing: session.actionBarEditing)) { slot in
                    slotChip(slot)
                        .opacity(draggingID == slot.id || isOverflowItem(slot) ? 0 : 1)
                        .allowsHitTesting(!isOverflowItem(slot))
                        .accessibilityHidden(isOverflowItem(slot))
                        .offset(x: neighborOffset(slot.id))
                        .animation(
                            reduceMotion || draggingID == slot.id ? nil : Palette.selectionMotion,
                            value: previewIDs
                        )
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(
                                    key: ActionChipFrameKey.self,
                                    value: [slot.id: geo.frame(in: .named("action-bar"))]
                                )
                            }
                        )
                }
            }
            .padding(.leading, 2)
            .coordinateSpace(name: "action-bar")
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.bounds(of: .named("action-viewport")) ?? .zero
            } action: { actionViewport = $0 }
            .onGeometryChange(for: Edge.Set.self) { proxy in
                guard let visible = proxy.bounds(of: .named("action-viewport")) else { return [] }
                var edges: Edge.Set = []
                if visible.minX > 1 { edges.insert(.leading) }
                if visible.maxX < proxy.size.width - 1 { edges.insert(.trailing) }
                return edges
            } action: { clippedEdges = $0 }
            .overlay(alignment: .topLeading) { floatingChip }
            .onPreferenceChange(ActionChipFrameKey.self) { frames in
                if draggingID == nil {
                    chipFrames = frames
                }
            }
        }
        .coordinateSpace(name: "action-viewport")
        .mask {
            HStack(spacing: 0) {
                if clippedEdges.contains(.leading) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 16)
                }
                Rectangle()
                if clippedEdges.contains(.trailing) {
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 16)
                }
            }
        }
        .scrollDisabled(draggingID != nil)
        .accessibilityIdentifier("acts")
                Divider()
                    .overlay(Palette.line)
                    .frame(height: 18)
                    .padding(.horizontal, 4)
                recipeButton(
                    title: Copy.t("对话", "Chat"),
                    symbol: session.currentModel == nil ? "terminal" : "bubble.left",
                    enabled: true,
                    selected: session.otherOpen,
                    help: Copy.t("打开对话，确认要发送的材料。", "Open chat and review the selected materials."),
                    identifier: "recipe-other"
                ) {
                    session.setActionBarEditing(false)
                    session.toggleOther()
                }
            Menu {
                if overflowing && !session.actionBarEditing {
                    Section(Copy.t("当前动作", "Actions")) {
                        ForEach(session.barSlots(organizing: false)) { slot in
                            Button { session.chooseSlot(slot) } label: {
                                Label(slotTitle(slot), systemImage: slotSymbol(slot))
                            }
                            .disabled(!session.canRunSlot(slot))
                        }
                    }
                }
                Button(session.actionBarEditing ? Copy.t("完成整理", "Done arranging") : Copy.t("整理动作", "Arrange actions")) {
                    session.setActionBarEditing(!session.actionBarEditing)
                }.accessibilityIdentifier("recipe-arrange")
                Button(Copy.t("新建动作", "New action")) { session.openShortcutComposer() }
                    .accessibilityIdentifier("recipe-add")
            } label: {
                Image(systemName: overflowing && !session.actionBarEditing ? "ellipsis.circle" : "ellipsis")
                    .font(.system(size: 14)).foregroundStyle(Palette.muted).frame(width: 28, height: 30)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(actionMenuLabel)
                .help(actionMenuLabel)
                .background(AccessibleID(identifier: overflowing ? "actions-overflow" : "actions-menu").frame(width: 0, height: 0))
        }
    }

    private func isOverflowItem(_ slot: ActionSlot) -> Bool {
        guard !session.actionBarEditing, actionViewport.width > 0, actionViewport.minX < 1,
              let frame = chipFrames[slot.id] else { return false }
        return frame.maxX > actionViewport.maxX + 1
    }

    private var overflowing: Bool {
        !clippedEdges.isEmpty
    }

    private var actionMenuLabel: String {
        if overflowing && !session.actionBarEditing {
            return Copy.t("显示全部动作，也可横向滚动动作栏", "Show all actions or scroll the action bar horizontally")
        }
        return Copy.t("管理动作", "Manage actions")
    }

    private func poolNotice(_ notice: ShortcutPoolNotice) -> some View {
        HStack(spacing: 8) {
            Text(Copy.t("「\(notice.name)」已保存", "“\(notice.name)” has been saved"))
                .font(.system(size: 12))
                .foregroundStyle(Palette.text)
            Button(Copy.t("加入动作栏", "Add to bar")) {
                session.pinPooledShortcutToBar()
            }
            .buttonStyle(QuietButtonStyle())
            .accessibilityIdentifier("pool-notice-pin")
            Button(Copy.t("打开设置", "Open settings")) {
                session.openActionPoolInSettings()
            }
            .buttonStyle(QuietButtonStyle())
            .accessibilityIdentifier("pool-notice-settings")
            Spacer(minLength: 0)
            Button {
                session.dismissShortcutPoolNotice()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
            }
            .buttonStyle(IconButtonStyle(size: 24))
            .accessibilityLabel(Copy.t("好", "OK"))
            .accessibilityIdentifier("pool-notice-dismiss")
        }
        .padding(.horizontal, 10)
        .accessibilityIdentifier("shortcut-pool-notice")
    }

    private func slotChip(_ slot: ActionSlot) -> some View {
        HStack(spacing: 0) {
            grabArea(slot)
            if session.actionBarEditing {
                Button {
                    session.hideSlot(slot)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                }
                .buttonStyle(IconButtonStyle(size: 24))
                .accessibilityIdentifier("action-hide-\(slot.id)")
            }
        }
    }

    @ViewBuilder
    private func grabArea(_ slot: ActionSlot) -> some View {
        HStack(spacing: 0) {
            if session.actionBarEditing {
                DragGrip()
                    .accessibilityIdentifier("action-handle-\(slot.id)")
                    .highPriorityGesture(dragGesture(for: slot.id))
            }
            recipeButton(
                title: slotTitle(slot),
                symbol: slotSymbol(slot),
                primary: !session.actionBarEditing && slot.id == primarySlot?.id,
                enabled: session.actionBarEditing || session.canRunSlot(slot),
                selected: false,
                help: session.slotHelp(slot),
                identifier: slotButtonID(slot)
            ) {
                if session.actionBarEditing == false {
                    session.chooseSlot(slot)
                }
            }
        }
    }

    @ViewBuilder
    private var floatingChip: some View {
        if let id = draggingID,
           let slot = session.barSlots(organizing: true).first(where: { $0.id == id })
        {
            slotChip(slot)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Palette.panel)
                )
                .scaleEffect(reduceMotion ? 1 : 1.04)
                .shadow(
                    color: Color.black.opacity(reduceMotion ? 0 : 0.16),
                    radius: reduceMotion ? 0 : 12,
                    y: reduceMotion ? 0 : 5
                )
                .offset(x: floatingX, y: reduceMotion ? 0 : -2)
                .allowsHitTesting(false)
        }
    }

    private func dragGesture(for id: String) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("action-bar"))
            .onChanged { value in
                if draggingID == nil {
                    let order = session.barSlots(organizing: true).map(\.id)
                    dragOrder = order
                    previewIDs = order
                    startFrames = chipFrames
                    grabOffset = value.startLocation.x - (chipFrames[id]?.minX ?? 0)
                    draggingID = id
                    session.beginActionDrag(id: id)
                    NSCursor.closedHand.set()
                }
                dragLocation = value.location
                updatePreview()
            }
            .onEnded { _ in
                commitDrag()
            }
    }

    private func updatePreview() {
        guard let draggingID else { return }
        let sizes = startFrames.mapValues(\.width)
        let width = sizes[draggingID] ?? 0
        let origin = startFrames[dragOrder.first ?? ""]?.minX ?? 0
        let center = floatingX + width / 2 - origin
        let insert = ActionBarReorder.insertIndex(
            dragging: draggingID,
            center: center,
            order: dragOrder,
            sizes: sizes
        )
        let preview = ActionBarReorder.previewOrder(dragging: draggingID, insert: insert, order: dragOrder)
        if preview != previewIDs {
            previewIDs = preview
        }
    }

    private func commitDrag() {
        if previewIDs.isEmpty == false {
            session.applyActionOrder(previewIDs)
        }
        session.endActionDrag()
        draggingID = nil
        dragLocation = .zero
        grabOffset = 0
        dragOrder = []
        previewIDs = []
        startFrames = [:]
        NSCursor.arrow.set()
    }

    private var floatingX: CGFloat {
        dragLocation.x - grabOffset
    }

    private func neighborOffset(_ id: String) -> CGFloat {
        ActionBarReorder.offset(
            id: id,
            dragging: draggingID,
            start: dragOrder,
            preview: previewIDs,
            sizes: startFrames.mapValues(\.width)
        )
    }

    private func slotTitle(_ slot: ActionSlot) -> String {
        switch slot {
        case .recipe(let recipe):
            switch recipe {
            case .extract: return Copy.t("提取", "Extract")
            case .toMarkdown: return Copy.t("转 MD", "To MD")
            default: return Copy.recipeShort(recipe)
            }
        case .shortcut(let id):
            return session.shortcut(id: id)?.name ?? Copy.t("快捷", "Shortcut")
        }
    }

    private func slotSymbol(_ slot: ActionSlot) -> String {
        switch slot {
        case .recipe(let recipe):
            return RecipeGlyph.symbol(recipe)
        case .shortcut:
            return RecipeGlyph.symbol(.shortcut)
        }
    }

    private func slotButtonID(_ slot: ActionSlot) -> String {
        switch slot {
        case .recipe(let recipe):
            return "recipe-\(recipe.rawValue)"
        case .shortcut(let id):
            return "recipe-shortcut-\(id)"
        }
    }

    private var primarySlot: ActionSlot? {
        let slots = session.barSlots(organizing: false)
        return slots.first {
            if case .recipe(let recipe) = $0 { return recipe == .pdfText || recipe == .imageText }
            return false
        } ?? slots.first(where: session.canRunSlot)
    }

    private func recipeButton(
        title: String,
        symbol: String,
        primary: Bool = false,
        enabled: Bool,
        selected: Bool,
        help: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .regular))
                Text(title)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .buttonStyle(ActionButtonStyle(selected: selected, primary: primary))
        .background(identifier == "recipe-other" ? Palette.field : .clear, in: RoundedRectangle(cornerRadius: 8))
        .disabled(!enabled)
        .help(help)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(title)
        .accessibilityHint(help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct RecipeOptionChips: View {
    @ObservedObject var session: AppSession
    let recipe: RecipeID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let group = RecipeCatalog.choices(for: recipe)
        let current = session.choiceID(for: recipe)
        let label = Text(Copy.jobMessage(group.label))
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Palette.text)
        let choices = HStack(spacing: 8) {
            ForEach(group.choices) { choice in
                let on = current == choice.id
                Button { session.setChoice(choice.id, for: recipe) } label: {
                    Text(Copy.choice(choice))
                }
                .buttonStyle(TagButtonStyle(selected: on))
                .accessibilityIdentifier("recipe-opt-\(choice.id)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : Palette.motion, value: current)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                label
                choices
                if !group.hint.isEmpty {
                    Text(Copy.jobMessage(group.hint)).font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
            }.fixedSize()
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    label
                    Text(Copy.jobMessage(group.hint)).font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
                choices
            }
        }
    }
}

enum RecipeGlyph {
    static func tone(_ recipe: RecipeID) -> Palette.IconTone {
        switch recipe {
        case .summarize, .imageText: return .slate
        case .pdfText, .redact: return .clay
        case .extract, .translate: return .blue
        case .toMarkdown: return .plum
        case .brief: return .ochre
        case .shortcut: return .ochre
        }
    }

    static func symbol(_ id: RecipeID) -> String {
        switch id {
        case .summarize: return "text.alignleft"
        case .extract: return "curlybraces"
        case .imageText: return "text.viewfinder"
        case .pdfText: return "text.viewfinder"
        case .translate: return "globe"
        case .redact: return "shield"
        case .toMarkdown: return "doc.richtext"
        case .brief: return "square.stack"
        case .shortcut: return "bolt"
        }
    }
}

struct RecipeFacts: View {
    let count: Int
    let requested: Bool
    let write: String
    let network: String
    let isolation: String

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
            row(Copy.t("提供材料", "Inputs"), Copy.t("\(count) 份材料的副本", count == 1 ? "1 working copy" : "\(count) working copies"))
            row(requested ? Copy.t("请求写入", "Write request") : Copy.t("写入", "Write"), write)
            row(Copy.t("工具联网", "Tool network"), network)
            row(Copy.t("隔离", "Isolation"), isolation)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Palette.panel2, in: RoundedRectangle(cornerRadius: 10))
    }

    private func row(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(key)
                .frame(width: 78, alignment: .leading)
                .foregroundStyle(Palette.muted)
            Text(value)
                .foregroundStyle(Palette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12))
    }
}
