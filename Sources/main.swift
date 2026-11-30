import AppKit
import ServiceManagement

// Headless check of the image engine: Downsizer --selftest <folder-with-images>
func selfTest(_ dir: String) {
    let fm = FileManager.default
    let work = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dz-selftest-\(UUID().uuidString.prefix(6))")
    try? fm.createDirectory(at: work, withIntermediateDirectories: true)
    let src = (try? fm.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil)) ?? []
    var urls: [URL] = []
    for u in src where Engine.exts.contains(u.pathExtension.lowercased()) {
        let d = work.appendingPathComponent(u.lastPathComponent)
        try? fm.copyItem(at: u, to: d); urls.append(d)
    }
    print("files:", urls.map { "\($0.lastPathComponent) \(Engine.fileSize($0) / 1024)KB" })
    for f in ["same", "jpeg", "png", "heic", "webp"] {
        let t0 = Date()
        let e = Engine.estimate(urls: urls, format: OutFormat(rawValue: f)!)
        print("estimate \(f):", e.mapValues { $0 / 1024 }, "KB", String(format: "%.2fs", Date().timeIntervalSince(t0)))
    }
    var s = Settings(); s.preset = "s"
    var o = Engine.run(urls: urls, settings: s, how: "replace") { _, _ in }
    print("replace S:", o, "undo:", Backups.undoLast())
    s = Settings(); s.mode = "target"; s.targetKB = 100
    o = Engine.run(urls: urls, settings: s, how: "replace") { _, _ in }
    print("target 100KB:", o, urls.map { "\($0.lastPathComponent) \(Engine.fileSize($0) / 1024)KB" })
    if ProcessInfo.processInfo.environment["DZ_STOP"] != nil { return }
    print("undo:", Backups.undoLast(), urls.map { "\($0.lastPathComponent) \(Engine.fileSize($0) / 1024)KB" })
    s = Settings(); s.format = .webp
    o = Engine.run(urls: urls, settings: s, how: "replace") { _, _ in }
    print("convert webp:", o, ((try? fm.contentsOfDirectory(atPath: work.path)) ?? []).sorted())
    print("undo:", Backups.undoLast(), ((try? fm.contentsOfDirectory(atPath: work.path)) ?? []).sorted())
    s = Settings(); s.format = .heic
    o = Engine.run(urls: urls, settings: s, how: "copy") { _, _ in }
    print("copy heic:", o, ((try? fm.contentsOfDirectory(atPath: work.path)) ?? []).sorted())
    print("undo:", Backups.undoLast(), ((try? fm.contentsOfDirectory(atPath: work.path)) ?? []).sorted())
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    let panel = PanelController()
    let hotkey = HotkeyManager()
    let recorder = ShortcutRecorder()
    lazy var settings = SettingsWindow(hotkey: hotkey, recorder: recorder)

    func applicationDidFinishLaunching(_ n: Notification) {
        DispatchQueue.global(qos: .utility).async { Backups.cleanup() }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let img = NSImage(systemSymbolName: "photo.on.rectangle.angled", accessibilityDescription: "Downsizer")
        img?.isTemplate = true
        statusItem.button?.image = img

        Theme.current.apply()

        let menu = NSMenu()
        let prefs = menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "Quit Downsizer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        statusItem.menu = menu

        hotkey.onFire = { [weak self] in self?.trigger() }

        // Debug: Downsizer --show <folder> [seconds]  opens the panel on that folder's images, then closes it.
        let a = CommandLine.arguments
        if a.contains("--settings") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.openSettings(); NSLog("DZ settings window %d", self?.settings.windowNumber ?? 0) } }
        if let i = a.firstIndex(of: "--show"), i + 1 < a.count {
            let dir = URL(fileURLWithPath: a[i + 1])
            let urls = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { Engine.exts.contains($0.pathExtension.lowercased()) }
            let secs = i + 2 < a.count ? Double(a[i + 2]) ?? 15 : 15
            NSLog("DZ show urls=%d", urls.count); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.panel.show(files: urls, message: nil, origin: NSEvent.mouseLocation) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + secs) { [weak self] in self?.panel.teardown() }
        }
    }

    @objc func openSettings() { settings.show() }

    func trigger() {
        let (urls, err) = finderSelection()
        panel.show(files: urls, message: err, origin: urls.isEmpty ? NSEvent.mouseLocation : anchor())
    }

    /// The selected file's icon position when Finder reports one (Desktop items), else the mouse.
    /// A reported position is only trusted when it is near the cursor.
    func anchor() -> NSPoint {
        let mouse = NSEvent.mouseLocation
        let src = """
        tell application "Finder"
            try
                return desktop position of item 1 of (get selection)
            on error
                return {}
            end try
        end tell
        """
        guard let d = NSAppleScript(source: src)?.executeAndReturnError(nil), d.numberOfItems == 2,
              let x = d.atIndex(1)?.int32Value, let y = d.atIndex(2)?.int32Value,
              let primary = NSScreen.screens.first else { return mouse }
        let p = NSPoint(x: CGFloat(x), y: primary.frame.height - CGFloat(y))
        return hypot(p.x - mouse.x, p.y - mouse.y) < 120 ? p : mouse
    }

    func finderSelection() -> ([URL], String?) {
        let src = """
        tell application "Finder"
            set theSel to selection as alias list
            set out to {}
            repeat with a in theSel
                set end of out to POSIX path of a
            end repeat
            return out
        end tell
        """
        var err: NSDictionary?
        guard let desc = NSAppleScript(source: src)?.executeAndReturnError(&err) else {
            let n = err?[NSAppleScript.errorNumber] as? Int ?? 0
            if n == -1743 { return ([], "Allow Downsizer to control Finder in System Settings → Privacy & Security → Automation.") }
            return ([], "Couldn't read the Finder selection.")
        }
        var paths: [String] = []
        if desc.numberOfItems > 0 {
            for i in 1...desc.numberOfItems { if let p = desc.atIndex(i)?.stringValue { paths.append(p) } }
        } else if let p = desc.stringValue { paths.append(p) }
        let urls = paths.map { URL(fileURLWithPath: $0) }.filter {
            Engine.exts.contains($0.pathExtension.lowercased())
                && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
        return (urls, nil)
    }
}

if let i = CommandLine.arguments.firstIndex(of: "--selftest"), i + 1 < CommandLine.arguments.count {
    selfTest(CommandLine.arguments[i + 1])
    exit(0)
}

if CommandLine.arguments.contains("--undo") { print("undo:", Backups.undoLast()); exit(0) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
