import SwiftUI
import AppKit

/// Clean borderless NSTextField wired to Session.query with full IME safety.
/// LauncherView draws the magnifying glass and clear button inside the glass capsule,
/// so no NSSearchField bezel/cell subclassing is needed.
struct SearchBox: NSViewRepresentable {
    @ObservedObject var s: Session
    var fontSize: CGFloat = 15
    func makeCoordinator() -> Delegate { Delegate(s) }
    func makeNSView(context: Context) -> NSTextField {
        let field = SearchTextField()
        field.host = s.host
        field.isBordered = false
        field.drawsBackground = false
        field.isBezeled = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.allowsEditingTextAttributes = false
        field.isAutomaticTextCompletionEnabled = false
        field.contentType = nil
        field.delegate = context.coordinator
        field.font = .systemFont(ofSize: fontSize)
        field.identifier = NSUserInterfaceItemIdentifier("OVIASearchField")
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        s.host?.searchField = field
        return field
    }

    private final class SearchTextField: NSTextField {
        weak var host: Controller?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, currentEditor() == nil else { return }
            host?.focusSearchIfNeeded()
        }
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        field.placeholderString = tr("Search")
        if field.font?.pointSize != fontSize { field.font = .systemFont(ofSize: fontSize) }
        guard (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        if field.stringValue != s.query { field.stringValue = s.query }
    }

    @MainActor final class Delegate: NSObject, NSTextFieldDelegate {
        weak var s: Session?
        init(_ session: Session) { s = session }
        func controlTextDidChange(_ n: Notification) {
            guard let field = n.object as? NSTextField, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            s?.query = field.stringValue
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard !textView.hasMarkedText(), let window = control.window else { return false }
            if command == #selector(NSResponder.cancelOperation(_:)) {
                if let s, !s.query.isEmpty {
                    s.query = ""
                    return true
                }
                window.makeFirstResponder(nil)
                s?.host?.escape()
                return true
            }
            let event = NSApp.currentEvent
            let modifiers = event?.modifierFlags.intersection([.command, .option, .control]) ?? []
            let key = Int(event?.keyCode ?? 0)
            if modifiers.isEmpty && [36, 76, 125, 126].contains(key) {
                window.makeFirstResponder(nil)
                NotificationCenter.default.post(name: .oviaGridKey, object: window, userInfo: ["key": key])
                return true
            }
            if modifiers.isEmpty && (key == 123 || key == 124) {
                let selection = textView.selectedRange()
                let length = (textView.string as NSString).length
                let atBoundary = textView.string.isEmpty
                    || (key == 124 && selection.length == 0 && selection.location >= length)
                    || (key == 123 && selection.length == 0 && selection.location == 0)
                if atBoundary {
                    window.makeFirstResponder(nil)
                    NotificationCenter.default.post(name: .oviaGridKey, object: window, userInfo: ["key": key])
                    return true
                }
            }
            return false
        }
    }
}
