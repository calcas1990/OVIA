import SwiftUI
import AppKit

/// Clean borderless NSTextField wired to Session.query with full IME safety.
/// LauncherView draws the magnifying glass and clear button inside the glass capsule,
/// so no NSSearchField bezel/cell subclassing is needed.
struct SearchBox: NSViewRepresentable {
    @ObservedObject var s: Session
    func makeCoordinator() -> Delegate { Delegate(s) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.isBezeled = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        field.font = .systemFont(ofSize: 15)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        s.host?.searchField = field
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        field.placeholderString = tr("Search")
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
                window.makeFirstResponder(nil)
                s?.host?.escape()
                return true
            }
            let key = Int(NSApp.currentEvent?.keyCode ?? 0)
            if [36, 76, 125, 126].contains(key) {
                window.makeFirstResponder(nil)
                NotificationCenter.default.post(name: .oviaGridKey, object: window, userInfo: ["key": key])
                return true
            }
            return false
        }
    }
}
