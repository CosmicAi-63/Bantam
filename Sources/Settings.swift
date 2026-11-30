import AppKit
import ServiceManagement

enum Theme: String, CaseIterable {
    case system, light, dark
    var title: String { rawValue.capitalized }

    static var current: Theme { Theme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .system }

    /// Setting the app appearance themes both this window and the panel's web view (prefers-color-scheme follows it).
    func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        UserDefaults.standard.set(rawValue, forKey: "theme")
    }
}

/// Created when opened and released when closed, so it costs nothing while idle.
final class SettingsWindow: NSObject, NSWindowDelegate {
    private let hotkey: HotkeyManager
    private let recorder: ShortcutRecorder
    private var window: NSWindow?
    private var appearance: NSSegmentedControl!
    private var shortcut: NSPopUpButton!
    private var login: NSButton!
    private var undo: NSButton!

    var windowNumber: Int { window?.windowNumber ?? 0 }   // used by the --settings debug flag

    init(hotkey: HotkeyManager, recorder: ShortcutRecorder) {
        self.hotkey = hotkey
        self.recorder = recorder
    }

    func show() {
        if let w = window { NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil); return }

        func label(_ s: String) -> NSTextField {
            let t = NSTextField(labelWithString: s); t.font = .systemFont(ofSize: 13, weight: .medium); t.alignment = .right; return t
        }
        func note(_ s: String) -> NSTextField {
            let t = NSTextField(labelWithString: s); t.font = .systemFont(ofSize: 11); t.textColor = .secondaryLabelColor; return t
        }

        appearance = NSSegmentedControl(labels: Theme.allCases.map(\.title), trackingMode: .selectOne, target: self, action: #selector(themeChanged))
        appearance.selectedSegment = Theme.allCases.firstIndex(of: Theme.current) ?? 0

        shortcut = NSPopUpButton(frame: .zero, pullsDown: false)
        shortcut.target = self; shortcut.action = #selector(shortcutPicked)
        let record = NSButton(title: "Record…", target: self, action: #selector(recordShortcut))
        let shortcutRow = NSStackView(views: [shortcut, record]); shortcutRow.spacing = 8
        let shortcutCol = NSStackView(views: [shortcutRow, note("Active while Finder is in front.")])
        shortcutCol.orientation = .vertical; shortcutCol.alignment = .leading; shortcutCol.spacing = 4

        login = NSButton(checkboxWithTitle: "Launch at login", target: self, action: #selector(toggleLogin))

        undo = NSButton(title: "Undo last downsize", target: self, action: #selector(undoLast))
        let undoCol = NSStackView(views: [undo, note("Originals are kept for 24 hours.")])
        undoCol.orientation = .vertical; undoCol.alignment = .leading; undoCol.spacing = 4

        let grid = NSGridView(views: [
            [label("Appearance"), appearance],
            [label("Shortcut"), shortcutCol],
            [label("Startup"), login],
            [label("Backups"), undoCol],
        ])
        grid.rowSpacing = 18
        grid.columnSpacing = 14
        grid.column(at: 0).xPlacement = .trailing
        grid.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 26),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -26),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -28),
        ])

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 240), styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = "Downsizer Settings"
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentView = content
        w.setContentSize(content.fittingSize)
        w.center()
        window = w
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    private func refresh() {
        shortcut.removeAllItems()
        let cur = hotkey.shortcut
        var matched = false
        for p in Shortcut.presets {
            shortcut.addItem(withTitle: p.label)
            if p.code == cur.code && p.mods == cur.mods { shortcut.selectItem(at: shortcut.numberOfItems - 1); matched = true }
        }
        if !matched { shortcut.addItem(withTitle: cur.label); shortcut.selectItem(at: shortcut.numberOfItems - 1) }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        undo.isEnabled = Backups.hasUndo()
    }

    @objc private func themeChanged() {
        Theme.allCases[appearance.selectedSegment].apply()
    }
    @objc private func shortcutPicked() {
        let i = shortcut.indexOfSelectedItem
        if i < Shortcut.presets.count { hotkey.set(Shortcut.presets[i]) }
    }
    @objc private func recordShortcut() {
        recorder.present { [weak self] s in
            self?.hotkey.set(s)
            self?.refresh()
            self?.show()
        }
    }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSSound.beep() }
        refresh()
    }
    @objc private func undoLast() {
        undo.isEnabled = false
        DispatchQueue.global(qos: .userInitiated).async {
            Backups.undoLast()
            DispatchQueue.main.async { [weak self] in self?.refresh() }
        }
    }

    func windowWillClose(_ notification: Notification) {
        window?.delegate = nil
        window = nil
    }
}
