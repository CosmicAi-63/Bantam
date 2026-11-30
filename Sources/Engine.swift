import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import CWebP

enum OutFormat: String {
    case same, jpeg, png, heic, webp
    var ext: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        case .webp: return "webp"
        case .same: return ""
        }
    }
    var uti: CFString? {
        switch self {
        case .jpeg: return UTType.jpeg.identifier as CFString
        case .png: return UTType.png.identifier as CFString
        case .heic: return UTType.heic.identifier as CFString
        default: return nil
        }
    }
    func matches(ext e: String) -> Bool {
        let e = e.lowercased()
        switch self {
        case .jpeg: return e == "jpg" || e == "jpeg"
        case .heic: return e == "heic" || e == "heif"
        case .png: return e == "png"
        case .webp: return e == "webp"
        case .same: return true
        }
    }
}

struct Settings {
    var mode = "preset"
    var preset = "m"
    var targetKB = 500
    var format: OutFormat = .same
    var meta = "keep"   // keep | nogps | strip
    init() {}
    init(json: [String: Any]) {
        mode = json["mode"] as? String ?? "preset"
        preset = json["preset"] as? String ?? "m"
        targetKB = json["targetKB"] as? Int ?? 500
        format = OutFormat(rawValue: json["format"] as? String ?? "same") ?? .same
        meta = json["meta"] as? String ?? "keep"
    }
}

struct Outcome { var before = 0, after = 0, failed = 0, unchanged = 0 }

enum Engine {
    static let exts: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "webp"]
    static let defaultQuality = 0.82

    static func presetPx(_ id: String) -> Int { ["s": 1280, "m": 1920, "l": 2560, "o": 100_000][id] ?? 1920 }

    static func format(of url: URL) -> OutFormat {
        switch url.pathExtension.lowercased() {
        case "png": return .png
        case "heic", "heif": return .heic
        case "webp": return .webp
        default: return .jpeg
        }
    }
    static func resolve(_ f: OutFormat, for url: URL) -> OutFormat { f == .same ? format(of: url) : f }
    static func fileSize(_ url: URL) -> Int {
        // FileManager, not URL resource values: those are cached per URL object and go stale after a replace/undo.
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    // MARK: decode (ImageIO downsamples while decoding, so the full bitmap is never held)
    struct Source { let src: CGImageSource; let props: [CFString: Any]; let longest: Int }

    static func open(_ url: URL) -> Source? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(s) > 0,
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any] else { return nil }
        let w = p[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = p[kCGImagePropertyPixelHeight] as? Int ?? 0
        return Source(src: s, props: p, longest: max(w, h))
    }

    static func thumbnail(_ s: Source, maxPx: Int) -> CGImage? {
        let o: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,   // bakes EXIF orientation in
            kCGImageSourceThumbnailMaxPixelSize: max(16, min(maxPx, s.longest)),  // never upscale
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(s.src, 0, o as CFDictionary)
    }

    // MARK: encode
    static func hasAlpha(_ cg: CGImage) -> Bool {
        switch cg.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    static func flatten(_ cg: CGImage) -> CGImage? {
        let w = cg.width, h = cg.height
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// Keeps EXIF/GPS/TIFF/IPTC from the original; drops orientation and stale pixel dimensions.
    static func keptProps(_ props: [CFString: Any], meta: String = "keep") -> [CFString: Any] {
        var out: [CFString: Any] = [:]
        if meta == "strip" { return out }
        if var exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif.removeValue(forKey: kCGImagePropertyExifPixelXDimension)
            exif.removeValue(forKey: kCGImagePropertyExifPixelYDimension)
            out[kCGImagePropertyExifDictionary] = exif
        }
        if var tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff.removeValue(forKey: kCGImagePropertyTIFFOrientation)
            out[kCGImagePropertyTIFFDictionary] = tiff
        }
        if meta != "nogps", let gps = props[kCGImagePropertyGPSDictionary] { out[kCGImagePropertyGPSDictionary] = gps }
        if let iptc = props[kCGImagePropertyIPTCDictionary] { out[kCGImagePropertyIPTCDictionary] = iptc }
        return out
    }

    static func encode(_ cg: CGImage, _ fmt: OutFormat, quality: Double, props: [CFString: Any], meta: String = "keep") -> Data? {
        if fmt == .webp { return webp(cg, Float(quality * 100)) }
        guard let uti = fmt.uti else { return nil }
        var image = cg
        if fmt == .jpeg, hasAlpha(cg), let flat = flatten(cg) { image = flat }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, uti, 1, nil) else { return nil }
        var p = keptProps(props, meta: meta)
        if fmt != .png { p[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, image, p as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    static func webp(_ cg: CGImage, _ q: Float) -> Data? {
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        if hasAlpha(cg) {   // libwebp wants straight alpha
            var i = 0
            while i < buf.count {
                let a = Int(buf[i + 3])
                if a > 0 && a < 255 {
                    buf[i] = UInt8(min(255, Int(buf[i]) * 255 / a))
                    buf[i + 1] = UInt8(min(255, Int(buf[i + 1]) * 255 / a))
                    buf[i + 2] = UInt8(min(255, Int(buf[i + 2]) * 255 / a))
                }
                i += 4
            }
        }
        var out: UnsafeMutablePointer<UInt8>? = nil
        let n = buf.withUnsafeBufferPointer { WebPEncodeRGBA($0.baseAddress, Int32(w), Int32(h), Int32(w * 4), q, &out) }
        guard n > 0, let o = out else { return nil }
        defer { WebPFree(o) }
        return Data(bytes: o, count: n)
    }

    // MARK: solving
    static func preset(_ url: URL, _ s: Source, id: String, fmt: OutFormat, meta: String = "keep") -> Data? {
        guard let cg = thumbnail(s, maxPx: presetPx(id)) else { return nil }
        return encode(cg, fmt, quality: defaultQuality, props: s.props, meta: meta)
    }

    /// Largest quality (then largest size) that fits under `targetBytes`.
    static func solveTarget(_ s: Source, targetBytes: Int, fmt: OutFormat, meta: String = "keep") -> Data? {
        var maxPx = s.longest
        var smallest: Data?
        for _ in 0..<10 {
            guard let cg = thumbnail(s, maxPx: maxPx) else { return smallest }
            if fmt == .png {
                if let d = encode(cg, fmt, quality: 1, props: s.props, meta: meta) {
                    if d.count <= targetBytes { return d }
                    if smallest == nil || d.count < smallest!.count { smallest = d }
                }
            } else {
                var lo = 0.2, hi = 0.92
                var best: Data?
                if let top = encode(cg, fmt, quality: hi, props: s.props, meta: meta), top.count <= targetBytes { return top }
                for _ in 0..<6 {
                    let mid = (lo + hi) / 2
                    guard let d = encode(cg, fmt, quality: mid, props: s.props, meta: meta) else { break }
                    if smallest == nil || d.count < smallest!.count { smallest = d }
                    if d.count <= targetBytes { best = d; lo = mid } else { hi = mid }
                }
                if let best { return best }
            }
            let next = Int(Double(max(cg.width, cg.height)) * 0.8)
            if next < 200 { break }
            maxPx = next
        }
        return smallest
    }

    // MARK: estimates (real encodes, on a sample when there are many files)
    static func estimate(urls: [URL], format: OutFormat) -> [String: Int] {
        let sample = Array(urls.prefix(8))
        var sums = ["s": 0, "m": 0, "l": 0]
        var sampleBytes = 0
        for u in sample {
            autoreleasepool {
                guard let s = open(u) else { return }
                let size = fileSize(u)
                sampleBytes += size
                let fmt = resolve(format, for: u)
                let keepsType = format == .same
                for id in ["s", "m", "l"] {
                    let d = preset(u, s, id: id, fmt: fmt)?.count ?? size
                    sums[id]! += keepsType ? min(d, size) : d
                }
            }
        }
        if urls.count > sample.count, sampleBytes > 0 {
            let total = urls.reduce(0) { $0 + fileSize($1) }
            let f = Double(total) / Double(sampleBytes)
            for k in sums.keys { sums[k] = Int(Double(sums[k]!) * f) }
        }
        return sums
    }

    // MARK: apply
    static func run(urls: [URL], settings: Settings, how: String, progress: (Int, Int) -> Void) -> Outcome {
        var out = Outcome()
        let job = Backups.Job(copyMode: how == "copy")
        for (i, u) in urls.enumerated() {
            autoreleasepool {
                let before = fileSize(u)
                let fmt = resolve(settings.format, for: u)
                let converting = settings.format != .same && !fmt.matches(ext: u.pathExtension)
                guard let s = open(u) else { out.failed += 1; return }
                var result: Data?
                if settings.mode == "target" {
                    let tb = settings.targetKB * 1024
                    if !(before <= tb && !converting && settings.meta == "keep") { result = solveTarget(s, targetBytes: tb, fmt: fmt, meta: settings.meta) }
                } else {
                    result = preset(u, s, id: settings.preset, fmt: fmt, meta: settings.meta)
                }
                if let d = result, converting || settings.meta != "keep" || d.count < before {
                    do { try job.apply(original: u, data: d, fmt: fmt); out.before += before; out.after += d.count }
                    catch { out.failed += 1 }
                } else {
                    out.unchanged += 1; out.before += before; out.after += before
                }
            }
            progress(i + 1, urls.count)
        }
        job.commit()
        return out
    }
}
