import AppKit
import Foundation

enum PanelPlacement {
    static let screenPad: CGFloat = 8

    static func underStatusItem(button: NSRect, visible: NSRect, size: NSSize) -> NSRect {
        // AppKit can return a non-empty status button at (0, 0) before the
        // menu bar has laid it out, or when the item is tucked behind a notch.
        let valid = button.height > 1 && abs(button.minY - visible.maxY) <= 36
            && button.maxX >= visible.minX && button.minX <= visible.maxX
        let top = (valid ? button.minY : visible.maxY) - 6
        let width = size.width
        let height = size.height
        let x = (valid ? button.maxX : visible.maxX) - width
        return clamp(NSRect(x: x, y: top - height, width: width, height: height), visible: visible)
    }

    static func placed(savedX: CGFloat, savedTop: CGFloat, size: NSSize, visible: NSRect) -> NSRect {
        clamp(
            NSRect(x: savedX, y: savedTop - size.height, width: size.width, height: size.height),
            visible: visible
        )
    }

    static func clamp(_ frame: NSRect, visible: NSRect) -> NSRect {
        let width = min(max(LivePanelChrome.panelMinWidth, frame.width), max(1, visible.width - screenPad * 2))
        let height = min(max(LivePanelChrome.panelMinHeight, frame.height), max(1, visible.height - screenPad * 2))
        var x = frame.origin.x
        // Saved coordinates describe the top edge even when old heights are below the minimum.
        var y = frame.maxY - height
        let minX = visible.minX + screenPad
        let maxX = visible.maxX - width - screenPad
        let minY = visible.minY + screenPad
        let maxY = visible.maxY - height - screenPad
        if maxX >= minX {
            x = min(max(minX, x), maxX)
        } else {
            x = minX
        }
        if maxY >= minY {
            y = min(max(minY, y), maxY)
        } else {
            y = minY
        }
        return NSRect(x: x, y: y, width: width, height: height)
    }

    static func screen(forSavedX x: CGFloat, top: CGFloat, fallback: NSScreen?) -> NSScreen? {
        let probe = NSPoint(x: x, y: top - 1)
        return NSScreen.screens.first { $0.visibleFrame.insetBy(dx: -1, dy: -1).contains(probe) }
            ?? fallback
            ?? NSScreen.main
    }
}
