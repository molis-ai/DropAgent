import AppKit
import DropAgentIngest
import DropAgentPasteboard

@MainActor
final class EdgeDropController {
    private let session: AppSession
    private let panelVisible: () -> Bool
    private let panelFrame: () -> NSRect?
    private let onDragOverPanel: () -> Void
    private let onDragAwayFromPanel: () -> Void

    private var window: NSWindow?
    private(set) var catcherArmed = false
    private var didAdmit = false
    private var snapshot: ClipboardPayload = .empty
    private var snapshotChange: Int?
    private var hideWork: DispatchWorkItem?
    private var dragWatchdog: DispatchWorkItem?
    private var revealWork: DispatchWorkItem?
    private var dragOrigin: NSPoint?
    private var dragStartedAt: Date?
    private var revealed = false
    private var dismissed = false
    private var center: NSPoint?
    private var lastMouse: NSPoint?
    private var consumedChangeCount = -1

    init(
        session: AppSession,
        panelVisible: @escaping () -> Bool,
        panelFrame: @escaping () -> NSRect?,
        onDragOverPanel: @escaping () -> Void,
        onDragAwayFromPanel: @escaping () -> Void
    ) {
        self.session = session
        self.panelVisible = panelVisible
        self.panelFrame = panelFrame
        self.onDragOverPanel = onDragOverPanel
        self.onDragAwayFromPanel = onDragAwayFromPanel
    }

    private var edgeView: EdgeDropView? {
        window?.contentView as? EdgeDropView
    }

    func setup() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: EdgePlacement.windowSize, height: EdgePlacement.windowSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.worksWhenModal = true
        panel.sharingType = .readWrite
        panel.level = .statusBar
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = EdgeDropView()
        view.onPick = { [weak self] action, pasteboard in
            guard let self else { return false }
            let live = ClipboardPayload.from(pasteboard: pasteboard)
            let payload = WheelRelease.admitPayload(live: live, snapshot: self.snapshot)
            return self.admit(payload, action: action)
        }
        view.onReleased = { [weak self] in
            self?.finishFromMouseUp()
        }
        panel.contentView = view
        panel.orderOut(nil)
        window = panel
        // Record the current generation. Only the drag source owns its contents.
        consumedChangeCount = session.dragBoard.changeCount
    }

    func handleDrag(type: NSEvent.EventType, at mouse: NSPoint = NSEvent.mouseLocation, now: Date = Date()) {
        if type == .leftMouseDragged {
            hideWork?.cancel()
            hideWork = nil
            // Validate new drags once. Finder can temporarily empty the shared board
            // while a recognized drag is still moving; release ends that drag.
            guard dragOrigin != nil || EdgePlacement.dragPasteboardHasPayload(session.dragBoard, consumedChangeCount: consumedChangeCount) else {
                if session.systemDragActive || catcherArmed {
                    session.finishExternalDrag()
                }
                return
            }
            if !wheelOwns(mouse), panelVisible(), let frame = panelFrame(), PanelIdle.dragApproachingPanel(mouse: mouse, frame: frame) {
                onDragOverPanel()
            } else if session.systemDragActive == false {
                onDragAwayFromPanel()
            }
            noteExternalDrag(at: mouse)
            updatePanelDropOffer(at: mouse)
            pokeDragWatchdog()
            if dragOrigin == nil {
                dragOrigin = mouse
                dragStartedAt = now
            }
            // Drag movement can arrive at display refresh rate. Decode an
            // unchanged image or file list once and re-read on actual release.
            let change = session.dragBoard.changeCount
            if snapshotChange != change {
                let live = ClipboardPayload.from(pasteboard: session.dragBoard)
                if live != .empty {
                    snapshot = live
                    snapshotChange = change
                }
            }
            armRevealTimer()
            updateWheel(at: mouse, now: now)
            return
        }
        finishFromMouseUp(at: mouse)
    }

    func hide() {
        hideWork?.cancel()
        hideWork = nil
        dragWatchdog?.cancel()
        dragWatchdog = nil
        revealWork?.cancel()
        revealWork = nil
        snapshot = .empty
        snapshotChange = nil
        dragOrigin = nil
        dragStartedAt = nil
        revealed = false
        dismissed = false
        center = nil
        lastMouse = nil
        didAdmit = false
        consumedChangeCount = session.dragBoard.changeCount
        concealWheel()
        session.panelDropOffered = false
        window?.alphaValue = 1
        window?.level = .statusBar
    }

    private func updateWheel(at mouse: NSPoint, now: Date = Date()) {
        guard session.prefs.showDropWheel else {
            if catcherArmed { concealWheel() }
            lastMouse = mouse
            return
        }
        // Once revealed, the wheel owns the route through its center to a petal,
        // even when that route crosses the main panel. Leaving its range yields.
        if isOverPanel(mouse) && !revealed {
            if catcherArmed { concealWheel() }
            lastMouse = mouse
            return
        }
        guard let screen = EdgePlacement.screen(for: mouse, screens: NSScreen.screens) else {
            if catcherArmed { concealWheel() }
            lastMouse = mouse
            return
        }
        if dismissed {
            lastMouse = mouse
            return
        }
        if revealed == false {
            let started = dragStartedAt ?? now
            let due = now.timeIntervalSince(started) >= EdgePlacement.revealDelay
            if due == false || EdgePlacement.inTabSafeZone(mouse: mouse, screen: screen) {
                lastMouse = mouse
                return
            }
            revealed = true
            center = mouse
        }
        guard let center else {
            lastMouse = mouse
            return
        }
        if EdgePlacement.leftRange(mouse: mouse, center: center) {
            dismissed = true
            concealWheel()
            lastMouse = mouse
            return
        }
        lastMouse = mouse
        let hot: Int?
        if case .slice(let index) = EdgePlacement.band(mouse: mouse, center: center) {
            hot = index
        } else {
            hot = nil
        }
        showWheel(center: center, hot: hot)
    }

    private func finishFromMouseUp(at mouse: NSPoint = NSEvent.mouseLocation) {
        dragWatchdog?.cancel()
        dragWatchdog = nil
        revealWork?.cancel()
        revealWork = nil
        if WheelRelease.panelTakesDrop(overPanel: isOverPanel(mouse), wheelOwnsDrop: wheelOwns(mouse)) {
            if session.isExternalPanelDrop {
                let live = ClipboardPayload.from(pasteboard: session.dragBoard)
                let payload = WheelRelease.admitPayload(live: live, snapshot: snapshot)
                if payload != .empty {
                    admit(payload, action: .shelf)
                    return
                }
            }
            session.finishExternalDrag()
            return
        }
        if catcherArmed, let center, case .slice(let index) = EdgePlacement.band(mouse: mouse, center: center) {
            let slices = WheelLayout.slices(hasAgent: session.hasAgent, hasRecipe: session.hasRecipe)
            if slices.indices.contains(index), slices[index].enabled {
                let live = ClipboardPayload.from(pasteboard: session.dragBoard)
                let payload = WheelRelease.admitPayload(live: live, snapshot: snapshot)
                if payload != .empty {
                    admit(payload, action: slices[index].action)
                    return
                }
                session.systemDragActive = false
                scheduleHide()
                return
            }
        }
        session.finishExternalDrag()
    }

    private func armRevealTimer() {
        guard session.prefs.showDropWheel else { return }
        guard revealed == false, dismissed == false, revealWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.revealWork = nil
            guard self.revealed == false, self.dismissed == false else { return }
            guard self.session.systemDragActive || EdgePlacement.dragPasteboardHasPayload(self.session.dragBoard, consumedChangeCount: self.consumedChangeCount) else { return }
            self.updateWheel(at: NSEvent.mouseLocation)
        }
        revealWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + EdgePlacement.revealDelay, execute: work)
    }

    private func pokeDragWatchdog() {
        dragWatchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.checkButtonReleased()
        }
        dragWatchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    private func checkButtonReleased() {
        guard dragOrigin != nil || catcherArmed else { return }
        if NSEvent.pressedMouseButtons & 1 != 0 {
            pokeDragWatchdog()
            return
        }
        finishFromMouseUp()
    }

    private func noteExternalDrag(at mouse: NSPoint) {
        if session.isShelfDrag || session.clipDragging || PasteboardService.isShelfDrag(session.dragBoard) { return }
        session.beginExternalDrag()
    }

    private func updatePanelDropOffer(at mouse: NSPoint) {
        session.panelDropOffered = session.isExternalPanelDrop
            && isOverPanel(mouse)
            && wheelOwns(mouse) == false
            && (session.systemDragActive || snapshot != .empty)
    }

    private func isOverPanel(_ mouse: NSPoint) -> Bool {
        panelVisible() && (panelFrame()?.contains(mouse) ?? false)
    }

    private func wheelOwns(_ mouse: NSPoint) -> Bool {
        guard catcherArmed, let center else { return false }
        return !EdgePlacement.leftRange(mouse: mouse, center: center)
    }

    private func showWheel(center: NSPoint, hot: Int?) {
        guard session.prefs.showDropWheel else { return }
        guard let window else { return }
        if catcherArmed == false {
            didAdmit = false
        }
        catcherArmed = true
        let slices = WheelLayout.slices(hasAgent: session.hasAgent, hasRecipe: session.hasRecipe)
        edgeView?.apply(slices: slices, hot: hot)
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 8)
        let frame = EdgePlacement.windowFrame(center: center)
        if window.frame.equalTo(frame) == false {
            window.setFrame(frame, display: true)
        }
        guard !DropAgentPaths.offscreen else { return }
        if window.isVisible == false {
            let reduce = skipWheelMotion
            window.alphaValue = reduce ? 1 : 0
            window.orderFrontRegardless()
            if reduce == false {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.2
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
                    window.animator().alphaValue = 1
                }
            }
        } else {
            window.alphaValue = 1
        }
    }

    private var skipWheelMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || ProcessInfo.processInfo.arguments.contains("--e2e")
            || ProcessInfo.processInfo.arguments.contains("--preview")
            || ProcessInfo.processInfo.arguments.contains("--capture")
    }

    private func concealWheel() {
        catcherArmed = false
        edgeView?.setHot(nil)
        guard let window, window.isVisible else { return }
        if skipWheelMotion {
            window.orderOut(nil)
            window.alphaValue = 1
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = EdgePlacement.concealDuration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.catcherArmed == false else { return }
                self.window?.orderOut(nil)
                self.window?.alphaValue = 1
            }
        })
    }

    @discardableResult
    private func admit(_ payload: ClipboardPayload, action: WheelAction) -> Bool {
        guard didAdmit == false else { return true }
        guard payload != .empty else { return false }
        didAdmit = true
        session.admitFromWheel(payload, action: action)
        // Admission synchronously calls hide(), which resets didAdmit.
        return true
    }

    private func scheduleHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.session.finishExternalDrag()
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }
}
