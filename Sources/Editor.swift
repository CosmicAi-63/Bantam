import AppKit
import WebKit
import ImageIO

/// Image editor window (crop, rotate/flip, adjust, annotate). The page and the full-size images are served
/// from one custom scheme so the canvas stays untainted and the editor can export at full resolution.
final class EditorWindow: NSObject, NSWindowDelegate, WKURLSchemeHandler {
    static let shared = EditorWindow()

    private var window: NSWindow?
    private var web: WKWebView?
    private var files: [URL] = []
    private var job: Backups.Job?
    private var ok = 0, failed = 0
    private var live = Set<ObjectIdentifier>()
    private var busy = false

    func show(files: [URL]) {
        close()
        guard !files.isEmpty else { return }
        self.files = files
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let h = Handler(); h.owner = self
        cfg.userContentController.add(h, name: "ed")
        cfg.setURLSchemeHandler(self, forURLScheme: "dzimg")
        let web = KeyWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700), configuration: cfg)
        self.web = web
        let w = NSWindow(contentRect: web.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Edit image"
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentView = web
        w.minSize = NSSize(width: 760, height: 520)
        w.center()
        window = w
        web.load(URLRequest(url: URL(string: "dzimg://app/editor.html")!))
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard let w = window else { return }
        w.delegate = nil
        teardown()
        w.orderOut(nil)
        window = nil
    }

    private func teardown() {
        web?.configuration.userContentController.removeAllScriptMessageHandlers()
        web?.stopLoading()
        window?.contentView = nil
        web = nil
        job = nil
    }

    /// The red button asks the page first: with unsaved edits it shows a "Discard?" confirmation instead of closing.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let web else { return true }
        web.evaluateJavaScript("window.requestClose?(window.requestClose(),1):0") { [weak self] r, _ in
            if (r as? Int) != 1 { self?.close() }   // page not ready: just close
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        window?.delegate = nil
        teardown()
        window = nil
    }

    final class Handler: NSObject, WKScriptMessageHandler {
        weak var owner: EditorWindow?
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { owner?.handle(m.body) }
    }

    private func send(_ obj: [String: Any]) {
        guard let web, let d = try? JSONSerialization.data(withJSONObject: obj), let s = String(data: d, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.ed&&window.ed.receive(\(s))", completionHandler: nil)
    }

    private func handle(_ body: Any) {
        guard let m = body as? [String: Any], let type = m["type"] as? String else { return }
        switch type {
        case "ready":
            send(["type": "init", "files": files.map { ["name": $0.lastPathComponent] }])
        case "cancel":
            close()
        case "begin":
            job = Backups.Job(copyMode: (m["how"] as? String) == "copy", suffix: "-edited")
            ok = 0; failed = 0; busy = true
        case "item":
            guard let job, let i = m["index"] as? Int, files.indices.contains(i),
                  let b64 = m["data"] as? String, let data = Data(base64Encoded: b64) else { send(["type": "ack"]); return }
            let url = files[i]
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var good = false
                autoreleasepool {
                    if let src = CGImageSourceCreateWithData(data as CFData, nil),
                       let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                        let fmt = Engine.format(of: url)
                        let props = Engine.open(url)?.props ?? [:]
                        if let out = Engine.encode(cg, fmt, quality: 0.92, props: props) {
                            do { try job.apply(original: url, data: out, fmt: fmt); good = true } catch {}
                        }
                    }
                }
                DispatchQueue.main.async {
                    if good { self?.ok += 1 } else { self?.failed += 1 }
                    self?.send(["type": "ack"])
                }
            }
        case "finish":
            job?.commit()
            send(["type": "done", "ok": ok, "failed": failed])
            busy = false
        default: break
        }
    }

    // MARK: scheme handler: dzimg://app/editor.html and dzimg://app/img/<index>
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        live.insert(id)
        guard let url = task.request.url else { finish(task, id, nil, "text/plain"); return }
        if url.path == "/editor.html" {
            let page = Bundle.main.resourceURL?.appendingPathComponent("ui/editor.html")
            finish(task, id, page.flatMap { try? Data(contentsOf: $0) }, "text/html")
        } else if url.path.hasPrefix("/img/"), let i = Int(url.path.dropFirst(5)), files.indices.contains(i) {
            let file = files[i]
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var out: Data?, mime = "image/jpeg"
                autoreleasepool {
                    if let s = Engine.open(file), let cg = Engine.thumbnail(s, maxPx: 8192) {
                        let alpha = Engine.hasAlpha(cg)
                        out = Engine.encode(cg, alpha ? .png : .jpeg, quality: 0.97, props: [:])
                        if alpha { mime = "image/png" }
                    }
                }
                DispatchQueue.main.async { self?.finish(task, id, out, mime) }
            }
        } else { finish(task, id, nil, "text/plain") }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) { live.remove(ObjectIdentifier(task)) }

    private func finish(_ task: WKURLSchemeTask, _ id: ObjectIdentifier, _ data: Data?, _ mime: String) {
        guard live.remove(id) != nil else { return }
        guard let data, let url = task.request.url else { task.didFailWithError(URLError(.fileDoesNotExist)); return }
        let r = URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil)
        task.didReceive(r); task.didReceive(data); task.didFinish()
    }
}
