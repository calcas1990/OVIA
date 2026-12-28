import SwiftUI

extension Mode {
    var title: String {
        switch self {
        case .full: return tr("Full Screen")
        case .window: return tr("Window")
        case .quick: return tr("Quick Panel")
        }
    }
}

extension Controller {
    func setupCommands() {
        registrar.fire = { [weak self] key in
            guard let self else { return }
            if key == Preferences.primaryShortcutKey || Mode(rawValue: key) != nil {
                self.toggleActiveMode()
            } else if let id = UUID(uuidString: key) {
                self.select(id)
                self.show(self.s.prefs.launchMode == .quick ? .window : self.s.prefs.launchMode)
            }
        }
        trackpadGesture.onAction = { [weak self] action in
            guard let self, !self.s.editing else { return }
            switch action {
            case .open:
                // Mirrors native macOS Apps toggle: pinch opens when hidden and toggles closed when visible.
                if self.presentation == .hidden || self.presentation == .dismissing {
                    self.show(self.s.prefs.launchMode)
                } else if self.presentation == .visible || self.presentation == .presenting {
                    self.dismiss()
                }
            case .close:
                if self.presentation == .visible || self.presentation == .presenting {
                    self.dismiss()
                }
            }
        }
        trackpadGesture.onSpreadProgress = { [weak self] progress in
            guard let self, !self.s.editing, self.s.motion,
                  self.presentation == .visible,
                  let glass = self.main as? GlassWindow else { return }
            glass.applyInteractiveDismissProgress(progress)
        }
        trackpadGesture.onSpreadCancel = { [weak self] in
            guard let self, !self.s.editing,
                  self.presentation == .visible,
                  let glass = self.main as? GlassWindow else { return }
            glass.cancelInteractiveDismiss(motion: self.s.motion)
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let w = self.main, w.isKeyWindow, event.window === w,
                  NSApp.modalWindow == nil, !(w.firstResponder is NSTextView) else { return event }
            if let textView = w.firstResponder as? NSTextView, textView.hasMarkedText() { return event }
            let flags = event.modifierFlags.intersection([.command, .option, .control])
            if flags == .command && event.charactersIgnoringModifiers == "=" { self.s.zoom(8); return nil }
            guard flags.isEmpty else { return event }
            switch event.keyCode {
            case 53:
                if !GridInput.InputView.cancel(in: w.contentView) { self.escape() }
                return nil
            case 51, 117:
                if self.s.editing && !self.s.selection.isEmpty {
                    self.s.change { $0.remove(self.s.selection) }
                    return nil
                }
            default:
                if !self.s.quick && self.s.folder == nil, let string = event.characters,
                   string.unicodeScalars.first.map({ $0.value >= 32 && $0.value < 0xf700 }) == true {
                    self.focus(event)
                    return nil
                }
            }
            return event
        }
    }

    func focus(_ event: NSEvent? = nil) {
        guard !s.quick else { return }
        s.folder = nil
        if !s.prefs.search { s.revealSearch = true }
        DispatchQueue.main.async { [weak self] in
            guard let self, let field = self.searchField, let w = self.main else { return }
            if field.currentEditor() == nil { w.makeFirstResponder(field) }
            if let event { field.currentEditor()?.keyDown(with: event) }
        }
    }

    func escape() {
        if !s.query.isEmpty { s.query = ""; main?.makeFirstResponder(nil) }
        else if s.folder != nil { s.folder = nil; s.selection = [] }
        else if s.editing { s.selection = [] }
        else { dismiss() }
    }

    @objc func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp, let status {
            let menu = statusMenu()
            menu.delegate = self
            status.menu = menu
            status.button?.performClick(nil)
        } else {
            if !s.editing && Date().timeIntervalSince(lastBlur) < 0.22 { return }
            toggleActiveMode()
        }
    }

    /// Dock context menu provides quick access to Organize, Refresh Apps, and Settings.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard s != nil else { return nil }
        return dockMenu()
    }

    func dockMenu() -> NSMenu {
        let menu = NSMenu()
        item(menu, tr("Organize"), "organize", icon: .organize)
        item(menu, tr("Refresh Apps"), "refreshApps", icon: .refresh)
        item(menu, tr("Settings"), "settings", icon: .settings)
        return menu
    }

    func statusMenu() -> NSMenu {
        let menu = NSMenu()
        item(menu, tr("Open or Hide OVIA"), "toggleActive", icon: .brandMark)
        item(menu, tr("Organize"), "organize", "e", icon: .organize)
        item(menu, tr("Refresh Apps"), "refreshApps", "r", icon: .refresh)
        item(menu, tr("Settings"), "settings", ",", icon: .settings)
        menu.addItem(.separator())
        item(menu, tr("Quit OVIA"), "quit", "q", icon: .quit)
        return menu
    }

    func item(_ menu: NSMenu, _ title: String, _ action: String, _ key: String = "",
              _ modifiers: NSEvent.ModifierFlags = .command, icon: OVIAIcon.Glyph? = nil) {
        let i = menu.addItem(withTitle: title, action: #selector(runCommand(_:)), keyEquivalent: key)
        i.representedObject = action
        i.target = self
        i.keyEquivalentModifierMask = modifiers
        i.image = icon.map { OVIAIcon.templateImage($0, size: 15) }
    }

    func submenu(_ parent: NSMenu, _ title: String, _ child: NSMenu) {
        let i = parent.addItem(withTitle: title, action: nil, keyEquivalent: "")
        child.title = title
        i.submenu = child
    }

    func menus() {
        let bar = NSMenu()
        let app = NSMenu()
        item(app, tr("About OVIA"), "about")
        item(app, tr("Settings"), "settings", ",")
        app.addItem(.separator())
        item(app, tr("Organize"), "organize", "e")
        item(app, tr("Add Applications"), "addCustomApps")
        item(app, tr("Refresh Apps"), "refreshApps", "r")
        app.addItem(.separator())
        item(app, tr("Quit OVIA"), "quit", "q")
        submenu(bar, "OVIA", app)

        let edit = NSMenu()
        item(edit, tr("Undo"), "undo", "z")
        item(edit, tr("Redo"), "redo", "z", [.command, .shift])
        for (name, selector, key) in [("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: tr(name), action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        submenu(bar, tr("Edit"), edit)

        let view = NSMenu()
        item(view, tr("Zoom In"), "in", "+")
        item(view, tr("Zoom Out"), "out", "-")
        item(view, tr("Actual Size"), "default", "0")
        view.addItem(withTitle: tr("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        submenu(bar, tr("View"), view)
        NSApp.mainMenu = bar
    }

    @objc func runCommand(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String else { return }
        if let id = UUID(uuidString: key) { select(id); show(s.prefs.launchMode == .quick ? .window : s.prefs.launchMode); return }
        switch key {
        case "toggleActive": toggleActiveMode()
        case "organize": organize(quick: s.prefs.launchMode == .quick)
        case "refreshApps": s.refreshApps(showHUD: true)
        case "addCustomApps": pickCustomApps()
        case "settings", "about": preferences(about: key == "about")
        case "quit": NSApp.terminate(nil)
        case "undo", "redo":
            if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
                if key == "redo" { editor.undoManager?.redo() } else { editor.undoManager?.undo() }
            } else { s.undo(redo: key == "redo") }
        case "in": s.zoom(8)
        case "out": s.zoom(-8)
        case "default": s.zoom(0)
        default: break
        }
    }

    func preferences(about: Bool = false) {
        if let settings, !about { settings.makeKeyAndOrderFront(nil); NSApp.activate(); return }
        settings?.close()
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 760, height: 600),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = tr("Settings")
        w.minSize = CGSize(width: 720, height: 520)
        w.isReleasedWhenClosed = false
        w.delegate = self
        let content = NSHostingView(rootView: SettingsView(s: s, host: self, about: about))
        content.sizingOptions = []
        w.contentView = content
        w.center()
        settings = w
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
    }

    /// Presents a native macOS alert strictly using default system button styling:
    /// right button follows macOS Accent Color; left button is neutral gray. Never destructive/red.
    func alert(_ text: String, _ button: String? = nil, cancelButton: String? = nil, _ field: NSTextField? = nil) -> Bool {
        let a = NSAlert()
        a.messageText = text
        let primary = a.addButton(withTitle: button ?? tr("OK"))
        primary.hasDestructiveAction = false
        if button != nil {
            let secondary = a.addButton(withTitle: cancelButton ?? tr("Cancel"))
            secondary.hasDestructiveAction = false
        }
        if let field { a.accessoryView = field; a.window.initialFirstResponder = field }
        transitioning = true
        defer { transitioning = false }
        NSApp.activate()
        return a.runModal() == .alertFirstButtonReturn
    }
    func inform(_ text: String) { _ = alert(text) }
    func confirm(_ text: String, confirmTitle: String, cancelTitle: String? = nil) -> Bool {
        alert(text, confirmTitle, cancelButton: cancelTitle)
    }
    func ask(_ title: String, value: String = "") -> String? {
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 280, height: 26))
        field.stringValue = value
        guard alert(title, tr("OK"), field) else { return nil }
        return String(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
    }
}
