import AppKit
import Carbon.HIToolbox

struct Shortcut {
    var code: UInt32
    var mods: UInt32     // Carbon modifier mask
    var label: String

    static let presets: [Shortcut] = [
        Shortcut(code: 44, mods: UInt32(optionKey), label: "⌥/"),
        Shortcut(code: 50, mods: UInt32(optionKey), label: "⌥`"),
        Shortcut(code: 49, mods: UInt32(controlKey | optionKey), label: "⌃⌥Space"),
    ]

    static func load() -> Shortcut {
        let d = UserDefaults.standard
        guard d.object(forKey: "hkCode") != nil else { return presets[0] }
        return Shortcut(code: UInt32(d.integer(forKey: "hkCode")), mods: UInt32(d.integer(forKey: "hkMods")),
                        label: d.string(forKey: "hkLabel") ?? "?")
    }
    func save() {
        let d = UserDefaults.standard
        d.set(Int(code), forKey: "hkCode"); d.set(Int(mods), forKey: "hkMods"); d.set(label, forKey: "hkLabel")
    }
}

/// Registers the hotkey with the system only while Finder is frontmost, so the key
/// combination is untouched in every other app.
final class HotkeyManager {
    var onFire: (() -> Void)?
    private(set) var shortcut = Shortcut.load()
    private var ref: EventHotKeyRef?
    private var finderFront = false

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, ud in
            let m = Unmanaged<HotkeyManager>.fromOpaque(ud!).takeUnretainedValue()
            DispatchQueue.main.async { m.onFire?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.setFinderFront(app?.bundleIdentifier == "com.apple.finder")
        }
        setFinderFront(NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder")
    }

    private func setFinderFront(_ v: Bool) {
        finderFront = v
        v ? arm() : disarm()
    }
    private func arm() {
        guard ref == nil else { return }
        RegisterEventHotKey(shortcut.code, shortcut.mods, EventHotKeyID(signature: 0x445A4B59, id: 1),
                            GetApplicationEventTarget(), 0, &ref)
    }
    private func disarm() {
        if let r = ref { UnregisterEventHotKey(r); ref = nil }
    }

    func set(_ s: Shortcut) {
        disarm()
        shortcut = s
        s.save()
        if finderFront { arm() }
    }
}

/// Small window that captures the next key combination.
final class ShortcutRecorder: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var monitor: Any?
    private var done: ((Shortcut) -> Void)?

    func present(_ completion: @escaping (Shortcut) -> Void) {
        close()
        done = completion
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 110), styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = "Shortcut"
        w.isReleasedWhenClosed = false
        w.delegate = self
        let t = NSTextField(wrappingLabelWithString: "Press the new shortcut\nUse ⌘, ⌥ or ⌃ with a key. Esc cancels.")
        t.alignment = .center
        t.frame = NSRect(x: 20, y: 28, width: 280, height: 50)
        w.contentView?.addSubview(t)
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            if e.keyCode == 53 { self.close(); return nil }
            var mods: UInt32 = 0
            var label = ""
            let f = e.modifierFlags
            if f.contains(.control) { mods |= UInt32(controlKey); label += "⌃" }
            if f.contains(.option) { mods |= UInt32(optionKey); label += "⌥" }
            if f.contains(.shift) { mods |= UInt32(shiftKey); label += "⇧" }
            if f.contains(.command) { mods |= UInt32(cmdKey); label += "⌘" }
            guard f.contains(.control) || f.contains(.option) || f.contains(.command) else { NSSound.beep(); return nil }
            let names: [UInt16: String] = [49: "Space", 36: "Return", 48: "Tab", 51: "Delete"]
            label += names[e.keyCode] ?? (e.charactersIgnoringModifiers?.uppercased() ?? "?")
            let s = Shortcut(code: UInt32(e.keyCode), mods: mods, label: label)
            self.close()
            self.done?(s)
            return nil
        }
    }

    func close() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        window?.delegate = nil
        window?.close()
        window = nil
    }
    func windowWillClose(_ notification: Notification) {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }
}
