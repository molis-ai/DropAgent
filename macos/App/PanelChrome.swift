import AppKit
import MolisDropPasteboard
import Foundation
import SwiftUI

struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDragView {
        WindowDragView()
    }

    func updateNSView(_ view: WindowDragView, context: Context) {}
}

final class WindowDragView: NSView {
    override func mouseDown(with event: NSEvent) {
        guard let panel = window as? MolisDropPanel, panel.userResizing == false else { return }
        panel.beginUserMove(at: panel.convertPoint(toScreen: event.locationInWindow))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let panel = window as? MolisDropPanel else { return }
        panel.continueUserMove(at: panel.convertPoint(toScreen: event.locationInWindow))
    }

    override func mouseUp(with event: NSEvent) {
        (window as? MolisDropPanel)?.endUserMove()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }
}

final class MolisDropPanel: NSPanel {
    var onMouseInsideChange: ((Bool) -> Void)?
    var onUserMoved: (() -> Void)?
    private(set) var userMoving = false
    private(set) var userResizing = false
    private var moveStart = NSPoint.zero
    private var moveOffset = NSPoint.zero
    private var resizeEdge: PanelResize.Edge?
    private var resizeStart = NSRect.zero
    private var resizePoint = NSPoint.zero
    private var tracking: NSTrackingArea?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        if MolisDropPaths.offscreen && place != .out {
            fputs("e2e: fail attempted to show workbench panel\n", stderr)
            exit(1)
        }
        super.order(place, relativeTo: otherWin)
    }

    func beginUserMove(at point: NSPoint) {
        guard userResizing == false else { return }
        moveStart = frame.origin
        moveOffset = NSPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        userMoving = true
    }

    func continueUserMove(at point: NSPoint) {
        guard userMoving else { return }
        setFrameOrigin(NSPoint(x: point.x - moveOffset.x, y: point.y - moveOffset.y))
    }

    func endUserMove() {
        guard userMoving else { return }
        userMoving = false
        if frame.origin != moveStart { onUserMoved?() }
    }

    func beginUserResize(edge: PanelResize.Edge, at point: NSPoint) {
        guard userMoving == false else { return }
        resizeEdge = edge
        resizeStart = frame
        resizePoint = point
        userResizing = true
    }

    func continueUserResize(at point: NSPoint) {
        guard userResizing, let edge = resizeEdge else { return }
        let visible = screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? frame
        setFrame(
            PanelResize.frame(start: resizeStart, from: resizePoint, to: point, edge: edge, visible: visible),
            display: true
        )
    }

    func endUserResize() {
        guard userResizing else { return }
        userResizing = false
        resizeEdge = nil
        if frame != resizeStart { onUserMoved?() }
    }

    func installMouseTracking() {
        guard let contentView else { return }
        if let tracking {
            contentView.removeTrackingArea(tracking)
        }
        let area = NSTrackingArea(
            rect: contentView.bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        contentView.addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        onMouseInsideChange?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onMouseInsideChange?(false)
    }
}

enum LivePanelChrome {
    static var styleMask: NSWindow.StyleMask { .borderless }
    static let panelWidth: CGFloat = 1160
    static let panelHeight: CGFloat = 568
    static let panelMinWidth: CGFloat = 800
    static let panelMinHeight: CGFloat = 480
    static let dockMinHeight: CGFloat = 168
    static let dockShadowPad: CGFloat = 36
    static let paperShadowRadius: CGFloat = 16
    static let paperShadowY: CGFloat = 8
    static let cardRadius: CGFloat = 17
    static let sidebarWidth: CGFloat = 213
    static let floatExpandDuration: TimeInterval = 0.28
    static let scrollGutter: CGFloat = 12
    static let columnHeadHeight: CGFloat = 32
    static let shelfOnlyMin: CGFloat = 260
}

enum FirstOpen {
    static func shouldReveal(markerExists: Bool, isDiagnostic: Bool) -> Bool {
        isDiagnostic == false && markerExists == false
    }
}

struct AccessibleID: NSViewRepresentable {
    var identifier: String

    func makeNSView(context: Context) -> NSView {
        let view = HitThroughIDView(frame: .zero)
        view.setAccessibilityIdentifier(identifier)
        view.setAccessibilityElement(true)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        view.setAccessibilityIdentifier(identifier)
    }
}

private final class HitThroughIDView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
final class PaperHostView<Content: View>: NSHostingView<Content> {
    var dropSession: AppSession?

    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ClickModifiers.installIfNeeded()
        wantsLayer = true
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor
        registerForDraggedTypes(IncomingDrop.draggedTypes)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        panelDragOperation(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        panelDragOperation(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropSession?.panelDropOffered = false
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        dropSession?.panelDropOffered = false
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        panelDragOperation(sender) == .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropSession?.admitPasteboard(sender.draggingPasteboard) ?? false
    }

    private func panelDragOperation(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let session = dropSession else { return [] }
        if session.isShelfDrag || PasteboardService.isShelfDrag(sender.draggingPasteboard) {
            session.panelDropOffered = false
            return []
        }
        session.beginExternalDrag()
        session.panelDropOffered = true
        return .copy
    }
}

extension View {
    func molisDropPaper() -> some View {
        clipShape(RoundedRectangle(cornerRadius: LivePanelChrome.cardRadius, style: .continuous))
            .compositingGroup()
            .shadow(
                color: Color.black.opacity(0.18),
                radius: LivePanelChrome.paperShadowRadius,
                y: LivePanelChrome.paperShadowY
            )
    }
}

enum ClickModifiers {
    @MainActor static var command = false
    @MainActor private static var monitor: Any?

    @MainActor
    static func installIfNeeded() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            let command = event.modifierFlags.contains(.command)
            if Thread.isMainThread {
                MainActor.assumeIsolated { ClickModifiers.command = command }
            } else {
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated { ClickModifiers.command = command }
                }
            }
            return event
        }
    }
}

@MainActor
enum StatusChrome {
    private struct Snapshot {
        var window: NSWindow
        var level: NSWindow.Level
        var alpha: CGFloat
        var ignoresMouseEvents: Bool
        var wasVisible: Bool
    }

    private static var stored: [Snapshot] = []
    private static var blockActivateRestore = false

    static var restoresOnActivate: Bool { blockActivateRestore == false }

    static func hideForPrompt() {
        captureStatusWindows()
        for item in stored {
            item.window.ignoresMouseEvents = true
            item.window.alphaValue = 0
            item.window.level = .normal
            item.window.orderOut(nil)
        }
    }

    static func lowerForPicker() {
        captureStatusWindows()
        for item in stored {
            item.window.level = .floating
        }
    }

    static func lowerForPermission() {
        captureStatusWindows()
        for item in stored {
            item.window.level = .normal
            item.window.orderBack(nil)
        }
    }

    private static func captureStatusWindows() {
        NSApp.activate(ignoringOtherApps: true)
        blockActivateRestore = true
        if stored.isEmpty == false { return }
        stored = NSApp.windows.filter { window in
            window.level >= .statusBar && StatusChrome.isMenuExtra(window) == false
        }.map { window in
            Snapshot(
                window: window,
                level: window.level,
                alpha: window.alphaValue,
                ignoresMouseEvents: window.ignoresMouseEvents,
                wasVisible: window.isVisible
            )
        }
    }

    static func restore() {
        blockActivateRestore = false
        for item in stored {
            item.window.level = item.level
            item.window.alphaValue = item.alpha
            item.window.ignoresMouseEvents = item.ignoresMouseEvents
            if item.wasVisible {
                item.window.orderFront(nil)
            }
        }
        stored = []
    }

    static func finishPromptKeepHidden() {
        blockActivateRestore = false
    }

    static func isMenuExtra(_ window: NSWindow) -> Bool {
        NSStringFromClass(type(of: window)).contains("NSStatusBarWindow")
    }
}
