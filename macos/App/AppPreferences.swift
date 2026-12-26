import AppKit
import Foundation
import SwiftUI

enum AppearancePreference: String, Codable, CaseIterable, Identifiable {
    case light
    case dark
    case system

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }

    @MainActor
    var resolvedIsDark: Bool {
        switch self {
        case .light: return false
        case .dark: return true
        case .system:
            return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
    }
}

enum AppLanguage: String, Codable, CaseIterable, Identifiable {
    case zh
    case en
    case system

    var id: String { rawValue }

    static var systemIsChinese: Bool {
        if let first = Locale.preferredLanguages.first, first.hasPrefix("zh") {
            return true
        }
        return Locale.current.language.languageCode?.identifier == "zh"
    }

    var resolved: AppLanguage {
        switch self {
        case .zh, .en: return self
        case .system: return Self.systemIsChinese ? .zh : .en
        }
    }
}

struct AppPreferences: Codable, Equatable {
    var appearance: AppearancePreference
    var language: AppLanguage
    var inboxPath: String?
    var jobsPath: String?
    var setupCardDismissed: Bool
    var firstActionHintDismissed: Bool
    var toggleHotKey: HotKeyChord
    var captureHotKey: HotKeyChord
    var filesHotKey: HotKeyChord
    var hideHotKey: HotKeyChord
    var pasteHotKey: HotKeyChord
    var copyHotKey: HotKeyChord
    var deleteHotKey: HotKeyChord
    var showDropWheel: Bool
    var observeClipboard = false
    var stageCopiedFiles = false
    var clipboardConsentVersion = 1
    var actionOrder: [String]
    var shortcuts: [ShortcutAction]
    var panelX: Double?
    var panelTop: Double?
    var panelWidth: Double?
    var panelHeight: Double?

    static let `default` = AppPreferences()

    init(
        appearance: AppearancePreference = .light,
        language: AppLanguage = .system,
        inboxPath: String? = nil,
        jobsPath: String? = nil,
        setupCardDismissed: Bool = false,
        firstActionHintDismissed: Bool = false,
        toggleHotKey: HotKeyChord = .toggleDefault,
        captureHotKey: HotKeyChord = .captureDefault,
        filesHotKey: HotKeyChord = .filesDefault,
        hideHotKey: HotKeyChord = .hideDefault,
        pasteHotKey: HotKeyChord = .pasteDefault,
        copyHotKey: HotKeyChord = .copyDefault,
        deleteHotKey: HotKeyChord = .deleteDefault,
        showDropWheel: Bool = true,
        actionOrder: [String] = ActionBarLayout.defaultOrder,
        shortcuts: [ShortcutAction] = [],
        panelX: Double? = nil,
        panelTop: Double? = nil,
        panelWidth: Double? = nil,
        panelHeight: Double? = nil
    ) {
        self.appearance = appearance
        self.language = language
        self.inboxPath = inboxPath
        self.jobsPath = jobsPath
        self.setupCardDismissed = setupCardDismissed
        self.firstActionHintDismissed = firstActionHintDismissed
        self.toggleHotKey = toggleHotKey
        self.captureHotKey = captureHotKey
        self.filesHotKey = filesHotKey
        self.hideHotKey = hideHotKey
        self.pasteHotKey = pasteHotKey
        self.copyHotKey = copyHotKey
        self.deleteHotKey = deleteHotKey
        self.showDropWheel = showDropWheel
        self.actionOrder = actionOrder.isEmpty ? ActionBarLayout.defaultOrder : actionOrder
        self.shortcuts = shortcuts
        self.panelX = panelX
        self.panelTop = panelTop
        self.panelWidth = panelWidth
        self.panelHeight = panelHeight
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appearance = try container.decodeIfPresent(AppearancePreference.self, forKey: .appearance) ?? .light
        language = try container.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .system
        inboxPath = try container.decodeIfPresent(String.self, forKey: .inboxPath)
        jobsPath = try container.decodeIfPresent(String.self, forKey: .jobsPath)
        setupCardDismissed = try container.decodeIfPresent(Bool.self, forKey: .setupCardDismissed) ?? false
        firstActionHintDismissed = try container.decodeIfPresent(Bool.self, forKey: .firstActionHintDismissed) ?? false
        toggleHotKey = try container.decodeIfPresent(HotKeyChord.self, forKey: .toggleHotKey) ?? .toggleDefault
        captureHotKey = try container.decodeIfPresent(HotKeyChord.self, forKey: .captureHotKey) ?? .captureDefault
        filesHotKey = try container.decodeIfPresent(HotKeyChord.self, forKey: .filesHotKey) ?? .filesDefault
        hideHotKey = try container.decodeIfPresent(HotKeyChord.self, forKey: .hideHotKey) ?? .hideDefault
        pasteHotKey = try container.decodeIfPresent(HotKeyChord.self, forKey: .pasteHotKey) ?? .pasteDefault
        copyHotKey = try container.decodeIfPresent(HotKeyChord.self, forKey: .copyHotKey) ?? .copyDefault
        deleteHotKey = try container.decodeIfPresent(HotKeyChord.self, forKey: .deleteHotKey) ?? .deleteDefault
        if try container.decodeIfPresent(Int.self, forKey: .clipboardConsentVersion) == 1 {
            observeClipboard = try container.decodeIfPresent(Bool.self, forKey: .observeClipboard) ?? false
            stageCopiedFiles = try container.decodeIfPresent(Bool.self, forKey: .stageCopiedFiles) ?? false
        }
        showDropWheel = try container.decodeIfPresent(Bool.self, forKey: .showDropWheel) ?? true
        let order = try container.decodeIfPresent([String].self, forKey: .actionOrder) ?? []
        actionOrder = order.isEmpty ? ActionBarLayout.defaultOrder : order
        shortcuts = try container.decodeIfPresent([ShortcutAction].self, forKey: .shortcuts) ?? []
        panelX = try container.decodeIfPresent(Double.self, forKey: .panelX)
        panelTop = try container.decodeIfPresent(Double.self, forKey: .panelTop)
        panelWidth = try container.decodeIfPresent(Double.self, forKey: .panelWidth)
        panelHeight = try container.decodeIfPresent(Double.self, forKey: .panelHeight)
    }

    enum CodingKeys: String, CodingKey {
        case appearance
        case language
        case inboxPath
        case jobsPath
        case setupCardDismissed
        case firstActionHintDismissed
        case toggleHotKey
        case captureHotKey
        case filesHotKey
        case hideHotKey
        case pasteHotKey
        case copyHotKey
        case deleteHotKey
        case showDropWheel
        case observeClipboard, stageCopiedFiles, clipboardConsentVersion
        case actionOrder
        case shortcuts
        case panelX
        case panelTop
        case panelWidth
        case panelHeight
    }

    var savedPanelOrigin: (x: CGFloat, top: CGFloat)? {
        get {
            guard let panelX, let panelTop else { return nil }
            return (CGFloat(panelX), CGFloat(panelTop))
        }
        set {
            panelX = newValue.map { Double($0.x) }
            panelTop = newValue.map { Double($0.top) }
        }
    }

    var savedPanelSize: NSSize? {
        get {
            guard let panelWidth, let panelHeight, panelWidth > 0, panelHeight > 0 else { return nil }
            return NSSize(width: panelWidth, height: panelHeight)
        }
        set {
            panelWidth = newValue.map { Double($0.width) }
            panelHeight = newValue.map { Double($0.height) }
        }
    }

    var inboxURL: URL? {
        inboxPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    var jobsURL: URL? {
        jobsPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func load() -> AppPreferences {
        guard let data = try? Data(contentsOf: DropAgentPaths.prefsFile),
              let decoded = try? JSONDecoder().decode(AppPreferences.self, from: data)
        else { return .default }
        return decoded
    }

    @discardableResult
    func save() -> Bool {
        DropAgentPaths.save(self, to: DropAgentPaths.prefsFile)
    }
}
