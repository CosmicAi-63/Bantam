import AppKit
import WebKit
import ImageIO
import UniformTypeIdentifiers

/// "Advanced" metadata editor: a window listing every metadata tag of the first file, editable.
/// Edits are written losslessly (no re-encode) with CGImageDestinationCopyImageSource.
final class AdvancedWindow: NSObject, NSWindowDelegate {
    static let shared = AdvancedWindow()

    private var window: NSWindow?
    private var web: WKWebView?
    private var files: [URL] = []
    private var busy = false

    func show(files: [URL]) {
        close()
        guard !files.isEmpty else { return }
        self.files = files
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let h = Handler(); h.owner = self
        cfg.userContentController.add(h, name: "adv")
        let web = KeyWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 560), configuration: cfg)
        self.web = web
        let w = NSWindow(contentRect: web.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Edit metadata"
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentView = web
        w.minSize = NSSize(width: 480, height: 380)
        w.center()
        window = w
        if let ui = Bundle.main.resourceURL?.appendingPathComponent("ui") {
            web.loadFileURL(ui.appendingPathComponent("advanced.html"), allowingReadAccessTo: ui)
        }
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
        weak var owner: AdvancedWindow?
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { owner?.handle(m.body) }
    }

    private func send(_ obj: [String: Any]) {
        guard let web, let d = try? JSONSerialization.data(withJSONObject: obj), let s = String(data: d, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.adv&&window.adv.receive(\(s))", completionHandler: nil)
    }

    private func handle(_ body: Any) {
        guard let m = body as? [String: Any], let type = m["type"] as? String else { return }
        switch type {
        case "ready":
            let tags = Self.readTags(files[0])
            send(["type": "init", "count": files.count, "name": files[0].lastPathComponent, "tags": tags])
        case "cancel":
            close()
        case "apply":
            guard !busy else { return }
            busy = true
            let how = m["how"] as? String ?? "replace"
            let edits = (m["edits"] as? [[String: Any]]) ?? []
            let urls = files
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let (ok, failed) = Self.apply(urls: urls, edits: edits, copy: how == "copy")
                DispatchQueue.main.async {
                    self?.busy = false
                    self?.send(["type": "done", "ok": ok, "failed": failed])
                }
            }
        default: break
        }
    }

    // MARK: read
    static func readTags(_ url: URL) -> [[String: Any]] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let md = CGImageSourceCopyMetadataAtIndex(src, 0, nil) else { return [] }
        var out: [[String: Any]] = []
        CGImageMetadataEnumerateTagsUsingBlock(md, nil, nil) { path, tag in
            let prefix = CGImageMetadataTagCopyPrefix(tag) as String? ?? ""
            if prefix == "iio" { return true }   // ImageIO bookkeeping, not real metadata
            let name = CGImageMetadataTagCopyName(tag) as String? ?? ""
            let type = CGImageMetadataTagGetType(tag)
            let raw = CGImageMetadataTagCopyValue(tag)
            var value = ""
            var editable = false
            if let s = raw as? String { value = s; editable = type == .string }
            else if let n = raw as? NSNumber { value = n.stringValue }
            else if let list = raw as? [CGImageMetadataTag] {   // arrays / language alternatives
                value = list.map { t -> String in
                    let v = CGImageMetadataTagCopyValue(t)
                    return (v as? String) ?? (v as? NSNumber)?.stringValue ?? ""
                }.joined(separator: ", ")
            }
            else if let r = raw { value = "\(r)" }
            let isGPS = name.hasPrefix("GPS")
            let group = isGPS ? "Location" : prefix.lowercased().hasPrefix("exif") ? "EXIF" : prefix.lowercased() == "tiff" ? "Camera" : prefix.uppercased()
            out.append(["path": path as String, "name": name, "group": group, "value": value, "editable": editable])
            return true
        }
        return out
    }

    // MARK: write
    static func apply(urls: [URL], edits: [[String: Any]], copy: Bool) -> (Int, Int) {
        let md = CGImageMetadataCreateMutable()
        for e in edits {
            guard let path = e["path"] as? String else { continue }
            if e["delete"] as? Bool == true {
                CGImageMetadataSetValueWithPath(md, nil, path as CFString, kCFNull)
            } else if let v = e["value"] as? String {
                let parts = path.split(separator: ":", maxSplits: 1).map(String.init)
                let ns: CFString? = parts.count == 2 ? [
                    "tiff": kCGImageMetadataNamespaceTIFF, "exif": kCGImageMetadataNamespaceExif,
                    "exifEX": kCGImageMetadataNamespaceExifEX, "dc": kCGImageMetadataNamespaceDublinCore,
                    "xmp": kCGImageMetadataNamespaceXMPBasic, "photoshop": kCGImageMetadataNamespacePhotoshop,
                ][parts[0]] : nil
                if let ns, let tag = CGImageMetadataTagCreate(ns, parts[0] as CFString, parts[1] as CFString, .string, v as CFString) {
                    CGImageMetadataSetTagWithPath(md, nil, path as CFString, tag)
                } else {
                    CGImageMetadataSetValueWithPath(md, nil, path as CFString, v as CFString)
                }
            }
        }
        let job = Backups.Job(copyMode: copy, suffix: "-edited")
        var ok = 0, failed = 0
        for u in urls {
            autoreleasepool {
                guard let src = CGImageSourceCreateWithURL(u as CFURL, nil), let uti = CGImageSourceGetType(src) else { failed += 1; return }
                let data = NSMutableData()
                guard let dest = CGImageDestinationCreateWithData(data, uti, 1, nil) else { failed += 1; return }
                let opts: [CFString: Any] = [kCGImageDestinationMetadata: md, kCGImageDestinationMergeMetadata: true]
                var err: Unmanaged<CFError>?
                guard CGImageDestinationCopyImageSource(dest, src, opts as CFDictionary, &err) else { failed += 1; return }
                do { try job.apply(original: u, data: data as Data, fmt: Engine.format(of: u)); ok += 1 }
                catch { failed += 1 }
            }
        }
        job.commit()
        return (ok, failed)
    }
}
