import AppKit
import DropAgentAgent
import SwiftUI

extension AppDelegate {
    func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "DropAgentStatusItem"
        item.behavior = []
        item.isVisible = true
        if let button = item.button {
            button.image = StatusIcon.image()
            button.imagePosition = .imageOnly
            button.title = ""
            button.toolTip = "DropAgent"
            button.setAccessibilityLabel("DropAgent")
            button.target = self
            button.action = #selector(statusClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            let drop = StatusDropView(frame: button.bounds)
            drop.autoresizingMask = [.width, .height]
            drop.session = session
            drop.panelVisible = { [weak self] in self?.panel?.isVisible == true }
            drop.onClick = { [weak self] in self?.statusClicked(nil) }
            drop.onDropAdmitted = { [weak self] in self?.showPanel() }
            button.addSubview(drop)
            button.registerForDraggedTypes(IncomingDrop.draggedTypes)
        }
        statusItem = item
        pinStatusItem()
    }

    func pinStatusItem() {
        guard let item = statusItem else { return }
        item.behavior = []
        item.isVisible = true
    }

    @objc func statusClicked(_ sender: Any?) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
            return
        }
        togglePanel()
    }

    func showMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(
            withTitle: session.hasAgent
                ? Copy.t("\(session.tuiTitle) 已选中", "\(session.tuiTitle) selected")
                : Copy.t("未选择 AI 来源", "No AI source selected"),
            action: nil,
            keyEquivalent: ""
        )
        let tuiMenu = NSMenu(title: Copy.t("AI 来源", "AI source"))
        for model in session.models {
            let item = tuiMenu.addItem(withTitle:model.displayName + " · " + model.host,
                                       action:#selector(selectModelSource(_:)),keyEquivalent:"")
            item.target = self
            item.representedObject = model.id.uuidString
            item.state = session.currentModel?.id == model.id ? .on : .off
        }
        if !session.models.isEmpty { tuiMenu.addItem(.separator()) }
        for engine in AgentEngine.allCases {
            let found = session.installedEngines.contains { $0.engine == engine }
            let title = found
                ? engine.shortTitle
                : Copy.t("\(engine.shortTitle)（未安装）", "\(engine.shortTitle) (not installed)")
            let item = tuiMenu.addItem(withTitle: title, action: #selector(selectTUIEngine(_:)), keyEquivalent: "")
            item.representedObject = engine.rawValue
            item.target = self
            let selected = session.settings.tuiEngine.engine == engine
            item.state = selected ? .on : .off
        }
        let tuiItem = menu.addItem(withTitle: Copy.t("选择 AI 来源…", "Choose AI source…"), action: nil, keyEquivalent: "")
        menu.setSubmenu(tuiMenu, for: tuiItem)
        menu.addItem(withTitle: Copy.t("指定可执行文件…", "Choose executable…"), action: #selector(pickTUIExecutable), keyEquivalent: "")
        for engine in AgentEngine.allCases {
            let item = menu.addItem(
                withTitle: Copy.t("如何安装 \(engine.shortTitle)", "How to install \(engine.shortTitle)"),
                action: #selector(openEngineInstall(_:)),
                keyEquivalent: ""
            )
            item.representedObject = engine.rawValue
        }
        menu.addItem(withTitle: HotKeyCopy.menuCaptureTitle(captureOK: session.hotKeyCaptureOK), action: #selector(capturePage), keyEquivalent: "")
        menu.addItem(withTitle: HotKeyCopy.menuFilesTitle(filesOK: session.hotKeyFilesOK), action: #selector(admitFrontFiles), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: Copy.t("退出 DropAgent", "Quit DropAgent"), action: #selector(quit), keyEquivalent: "q")
        for item in menu.items {
            item.target = self
            if item.submenu == nil {
                item.isEnabled = item.action != nil
            }
        }
        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    @objc func selectModelSource(_ sender:NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let model = session.models.first(where: { $0.id.uuidString == raw }) else { return }
        session.chooseModel(model)
    }

    @objc func pickTUIExecutable() { session.pickTUIExecutable() }
    @objc func openEngineInstall(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let engine = AgentEngine(rawValue: raw)
        else { return }
        session.openTUIInstall(engine)
    }
    @objc func selectTUIEngine(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let preference = TUIEnginePreference(rawValue: raw)
        else { return }
        session.setTUIPreference(preference)
    }
    @objc func capturePage() {
        Task { @MainActor [weak self] in
            self?.session.prepareCapture()
            self?.showPanel()
            await self?.session.captureCurrentPage()
        }
    }

    @objc func admitFrontFiles() {
        Task { @MainActor [weak self] in
            self?.session.prepareFrontFiles()
            self?.showPanel()
            await self?.session.admitFrontSelection()
        }
    }
    @objc func quit() { NSApp.terminate(nil) }
}
