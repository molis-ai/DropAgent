import AppKit
import SwiftUI

struct ComposerField: NSViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    var placeholder: String
    var enabled: Bool
    var modelName: String? = nil
    var onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, focused: $focused, onSubmit: onSubmit)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = ComposerTextField(string: "")
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: modelName == nil ? 12 : 14)
        field.delegate = context.coordinator
        let multiline = modelName != nil
        field.lineBreakMode = multiline ? .byWordWrapping : .byTruncatingTail
        field.cell?.usesSingleLineMode = !multiline
        field.cell?.wraps = multiline
        field.cell?.isScrollable = !multiline
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        applyChrome(field)
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.multiline = modelName != nil
        nsView.setAccessibilityLabel(modelName.map { Copy.t("写给 \($0)", "Message \($0)") } ?? Copy.t("写给终端", "Write to terminal"))
        context.coordinator.text = $text
        context.coordinator.focused = $focused
        context.coordinator.onSubmit = onSubmit
        let composing = (nsView.currentEditor() as? NSTextView)?.hasMarkedText() == true
        if nsView.stringValue != text && composing == false {
            nsView.stringValue = text
        }
        if nsView.isEnabled != enabled { nsView.isEnabled = enabled }
        if nsView.isEditable != enabled { nsView.isEditable = enabled }
        applyChrome(nsView)
        (nsView as? ComposerTextField)?.focusRequested = focused && enabled
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        guard modelName != nil, let width = proposal.width, width > 10, width.isFinite else { return nil }
        let bounds = (text + " " as NSString).boundingRect(with: NSSize(width: width - 6, height: 9999),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: 14)])
        return CGSize(width: width, height: min(98, max(22, ceil(bounds.height) + 4)))
    }

    private func applyChrome(_ field: NSTextField) {
        field.textColor = enabled ? Palette.textNS : Palette.mutedNS
        if let editor = field.currentEditor() as? NSTextView {
            editor.insertionPointColor = Palette.textNS
            editor.selectedTextAttributes = [.backgroundColor: Palette.selectionNS, .foregroundColor: Palette.textNS]
        }
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .font: NSFont.systemFont(ofSize: modelName == nil ? 12 : 14),
                .foregroundColor: Palette.faintNS,
            ]
        )
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var multiline = false
        var text: Binding<String>
        var focused: Binding<Bool>
        var onSubmit: () -> Void

        init(text: Binding<String>, focused: Binding<Bool>, onSubmit: @escaping () -> Void) {
            self.text = text
            self.focused = focused
            self.onSubmit = onSubmit
        }

        func controlTextDidChange(_ obj: Notification) {
            text.wrappedValue = (obj.object as? NSTextField)?.stringValue ?? ""
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            if !focused.wrappedValue { focused.wrappedValue = true }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            // Disabling the control can end editing inside updateNSView.
            // Publish the change only after AppKit has completed the transition.
            guard let field = obj.object as? NSTextField else { return }
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field, field.currentEditor() == nil, self.focused.wrappedValue else { return }
                self.focused.wrappedValue = false
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            let enter = commandSelector == #selector(NSResponder.insertNewline(_:))
            if multiline && (commandSelector == #selector(NSResponder.insertLineBreak(_:))
                || (enter && NSApp.currentEvent?.modifierFlags.contains(.shift) == true)) {
                textView.insertText("\n", replacementRange: textView.selectedRange())
                return true
            }
            guard enter else { return false }
            onSubmit()
            return true
        }
    }
}

private final class ComposerTextField: NSTextField {
    var focusRequested = false {
        didSet { if focusRequested { requestFocusIfNeeded() } }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        requestFocusIfNeeded()
    }

    private func requestFocusIfNeeded() {
        guard focusRequested, window != nil, currentEditor() == nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.focusRequested, self.isEnabled, !self.isHiddenOrHasHiddenAncestor,
                  let window = self.window, window.isVisible, window.isKeyWindow,
                  self.currentEditor() == nil else { return }
            window.makeFirstResponder(self)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if let editor = currentEditor() as? NSTextView {
            editor.insertionPointColor = Palette.textNS
            editor.selectedTextAttributes = [.backgroundColor: Palette.selectionNS, .foregroundColor: Palette.textNS]
        }
        return ok
    }
}
