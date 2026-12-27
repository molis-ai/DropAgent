import AppKit
import MolisDropJob
import MolisDropShelf
import Foundation

struct ShortcutAction: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var kinds: [ItemKind]
    var prompt: String

    init(id: String = UUID().uuidString, name: String, kinds: [ItemKind], prompt: String) {
        self.id = id
        self.name = name
        self.kinds = kinds
        self.prompt = prompt
    }

    var kindSet: Set<ItemKind> { Set(kinds) }

    var storedRecipe: String { RecipeID.storedShortcut(id: id) }
}

struct ShortcutPoolNotice: Equatable {
    var id: String
    var name: String
}

enum ActionSlot: Equatable, Identifiable {
    case recipe(RecipeID)
    case shortcut(String)

    var id: String {
        switch self {
        case .recipe(let recipe): return recipe.rawValue
        case .shortcut(let id): return RecipeID.storedShortcut(id: id)
        }
    }

    static func parse(_ raw: String) -> ActionSlot? {
        if let recipe = RecipeID(rawValue: raw), recipe != .shortcut {
            return .recipe(recipe)
        }
        if let id = RecipeID.shortcutStoredID(raw) {
            return .shortcut(id)
        }
        return nil
    }
}

struct ShortcutDraft: Equatable {
    var id: String?
    var name: String
    var kinds: Set<ItemKind>
    var prompt: String
    var attemptedSave = false

    var missingField: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Copy.t("请填写动作名称。", "Enter an action name.")
        }
        if kinds.isEmpty { return Copy.t("请至少选择一种材料类型。", "Choose at least one material type.") }
        if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Copy.t("请填写执行指令。", "Enter instructions for this action.")
        }
        return nil
    }

    static func blank(matching: [ItemKind] = []) -> ShortcutDraft {
        ShortcutDraft(
            id: nil,
            name: "",
            kinds: matching.isEmpty ? [.pdf, .markdown, .clip, .web] : Set(matching),
            prompt: ""
        )
    }

    static func edit(_ action: ShortcutAction) -> ShortcutDraft {
        ShortcutDraft(id: action.id, name: action.name, kinds: action.kindSet, prompt: action.prompt)
    }
}

enum ActionBarReorder {
    static func origin(id: String, order: [String], sizes: [String: CGFloat]) -> CGFloat {
        var cursor: CGFloat = 0
        for item in order {
            if item == id { return cursor }
            cursor += sizes[item] ?? 0
        }
        return cursor
    }

    static func insertIndex(
        dragging: String,
        center: CGFloat,
        order: [String],
        sizes: [String: CGFloat]
    ) -> Int {
        var index = 0
        for id in order where id != dragging {
            let mid = origin(id: id, order: order, sizes: sizes) + (sizes[id] ?? 0) / 2
            if center < mid { return index }
            index += 1
        }
        return index
    }

    static func previewOrder(dragging: String, insert: Int, order: [String]) -> [String] {
        var rest = order.filter { $0 != dragging }
        rest.insert(dragging, at: min(max(insert, 0), rest.count))
        return rest
    }

    static func offset(
        id: String,
        dragging: String?,
        start: [String],
        preview: [String],
        sizes: [String: CGFloat]
    ) -> CGFloat {
        guard let dragging, start.isEmpty == false, preview.isEmpty == false else { return 0 }
        if id == dragging { return 0 }
        return origin(id: id, order: preview, sizes: sizes) - origin(id: id, order: start, sizes: sizes)
    }
}

enum ActionBarLayout {
    static var defaultOrder: [String] {
        RecipeID.barRecipes.map(\.rawValue)
    }

    static func slots(order: [String], shortcuts: [ShortcutAction]) -> [ActionSlot] {
        let known = Set(shortcuts.map(\.id))
        let parsed = (order.isEmpty ? defaultOrder : order).compactMap(ActionSlot.parse)
        var seen = Set<String>()
        var result: [ActionSlot] = []
        for slot in parsed {
            if seen.contains(slot.id) { continue }
            if case .shortcut(let id) = slot, known.contains(id) == false { continue }
            if case .recipe(let recipe) = slot, recipe == .shortcut { continue }
            seen.insert(slot.id)
            result.append(slot)
        }
        return result
    }

    static func poolSlots(order: [String], shortcuts: [ShortcutAction]) -> [ActionSlot] {
        let onBar = Set(slots(order: order, shortcuts: shortcuts).map(\.id))
        var result: [ActionSlot] = []
        for recipe in RecipeID.barRecipes {
            let slot = ActionSlot.recipe(recipe)
            if onBar.contains(slot.id) == false {
                result.append(slot)
            }
        }
        for action in shortcuts where onBar.contains(action.storedRecipe) == false {
            result.append(.shortcut(action.id))
        }
        return result
    }
}
