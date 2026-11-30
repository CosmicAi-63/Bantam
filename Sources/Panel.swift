import AppKit
import WebKit
import Darwin

final class DZPanel: NSPanel { override var canBecomeKey: Bool { true } }
final class DZWebView: WKWebView { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: PanelController?
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { target?.handle(m.body) }
}

/// The web view (and its WebContent helper process) exists only while the panel is on screen,
/// so the idle app is just a tiny menu-bar process.
final class PanelController: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 390, height: 280)
    // Where the file sits inside the panel: 50 pt from the edge the arc grows away from.
    static let edge: CGFloat = 70

    private var originInPanel = NSPoint(x: 195, y: 210)   // from the panel's top-left
    private var flipped = false

    private var panel: DZPanel?
    private var web: DZWebView?
    private var files: [URL] = []
    private var message: String?
    private var busy = false
    private var keepOpen = false   // set once the user has picked something: switching desktops or apps must not discard it
    private var gen = 0

    func show(files: [URL], message: String?, origin: NSPoint) {
        teardown()
        self.files = files
        self.message = message
        gen += 1
        DispatchQueue.global(qos: .utility).async { Backups.cleanup() }

        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let handler = WeakHandler(); handler.target = self
        cfg.userContentController.add(handler, name: "dz")

        let web = DZWebView(frame: NSRect(origin: .zero, size: Self.size), configuration: cfg)
        web.setValue(false, forKey: "drawsBackground")
        self.web = web

        let p = DZPanel(contentRect: layout(origin: origin), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.delegate = self
        p.contentView = web
        panel = p
        p.makeKeyAndOrderFront(nil)
        p.makeFirstResponder(web)

        if let ui = Bundle.main.resourceURL?.appendingPathComponent("ui") {
            web.loadFileURL(ui.appendingPathComponent("index.html"), allowingReadAccessTo: ui)
        }
    }

    /// The menu grows upward from the file; near the top of the screen it flips and grows downward.
    private func layout(origin o: NSPoint) -> NSRect {
        let screen = NSScreen.screens.first(where: { NSMouseInRect(o, $0.frame, false) }) ?? NSScreen.main
        let v = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let h = Self.size.height, w = Self.size.width
        flipped = o.y + (h - Self.edge) > v.maxY
        var f = NSRect(x: o.x - w / 2, y: flipped ? o.y - (h - Self.edge) : o.y - Self.edge, width: w, height: h)
        f.origin.x = min(max(f.origin.x, v.minX), v.maxX - w)
        f.origin.y = min(max(f.origin.y, v.minY), v.maxY - h)
        originInPanel = NSPoint(x: o.x - f.minX, y: f.maxY - o.y)
        return f
    }

    func teardown() {
        gen += 1
        if let w = web {
            w.configuration.userContentController.removeAllScriptMessageHandlers()
            w.stopLoading()
            w.removeFromSuperview()
        }
        web = nil
        panel?.delegate = nil
        panel?.contentView = nil
        panel?.orderOut(nil)
        panel = nil
        busy = false
        keepOpen = false
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) { _ = malloc_zone_pressure_relief(nil, 0) }
    }

    func windowDidResignKey(_ notification: Notification) {
        if !busy && !keepOpen { teardown() }
    }

    // MARK: bridge
    private func send(_ obj: [String: Any]) {
        guard let web, let d = try? JSONSerialization.data(withJSONObject: obj),
              let s = String(data: d, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.dz&&window.dz.receive(\(s))", completionHandler: nil)
    }

    func handle(_ body: Any) {
        guard let m = body as? [String: Any], let type = m["type"] as? String else { return }
        switch type {
        case "ready":
            send(["type": "init", "flip": flipped, "origin": ["x": originInPanel.x, "y": originInPanel.y],
                  "files": files.map { ["name": $0.lastPathComponent, "bytes": Engine.fileSize($0)] }])
            if let message { send(["type": "error", "message": message]) }
        case "estimate":
            let fmt = OutFormat(rawValue: m["format"] as? String ?? "same") ?? .same
            let token = gen, urls = files
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let sizes = Engine.estimate(urls: urls, format: fmt)
                _ = malloc_zone_pressure_relief(nil, 0)
                DispatchQueue.main.async {
                    guard let self, self.gen == token else { return }
                    self.send(["type": "estimates", "format": fmt.rawValue, "sizes": sizes])
                }
            }
        case "apply":
            let settings = Settings(json: m["settings"] as? [String: Any] ?? [:])
            let how = m["how"] as? String ?? "replace"
            let urls = files
            busy = true
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let out = Engine.run(urls: urls, settings: settings, how: how) { done, total in
                    DispatchQueue.main.async { self?.send(["type": "progress", "done": done, "total": total]) }
                }
                _ = malloc_zone_pressure_relief(nil, 0)
                DispatchQueue.main.async {
                    self?.busy = false
                    self?.send(["type": "done", "before": out.before, "after": out.after, "failed": out.failed])
                }
            }
        case "undo":
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let ok = Backups.undoLast()
                DispatchQueue.main.async {
                    if ok { self?.send(["type": "undone"]) }
                    else { self?.send(["type": "error", "message": "Nothing to undo."]) }
                }
            }
        case "advanced":
            let urls = files
            teardown()
            AdvancedWindow.shared.show(files: urls)
        case "editor":
            let urls = files
            teardown()
            EditorWindow.shared.show(files: urls)
        case "keepopen":
            keepOpen = (m["value"] as? Bool) ?? false
        case "cancel":
            teardown()
        default: break
        }
    }
}
