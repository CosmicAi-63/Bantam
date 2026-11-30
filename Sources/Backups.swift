import Foundation

/// Backups of replaced originals, kept 24 h. Cleanup runs at launch and on each panel open,
/// so nothing wakes up while idle.
enum Backups {
    struct Entry: Codable { let original: String; let backup: String?; let output: String }
    struct Manifest: Codable { let id: String; let date: Date; let entries: [Entry] }

    static let fm = FileManager.default
    static var root: URL {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Downsizer/Backups", isDirectory: true)
    }

    private static func stamp() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyyMMddHHmmssSSS"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: Date())
    }

    static func uniqueURL(dir: URL, base: String, ext: String) -> URL {
        var u = dir.appendingPathComponent(ext.isEmpty ? base : "\(base).\(ext)")
        var n = 2
        while fm.fileExists(atPath: u.path) {
            u = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"); n += 1
        }
        return u
    }

    final class Job {
        let dir: URL
        let copyMode: Bool
        var entries: [Entry] = []

        let suffix: String

        init(copyMode: Bool, suffix: String = "-downsized") {
            self.copyMode = copyMode
            self.suffix = suffix
            dir = Backups.root.appendingPathComponent("\(Backups.stamp())-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try? Backups.fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        func apply(original: URL, data: Data, fmt: OutFormat) throws {
            let fm = Backups.fm
            let folder = original.deletingLastPathComponent()
            let base = original.deletingPathExtension().lastPathComponent
            let sameType = fmt.matches(ext: original.pathExtension)
            let ext = sameType ? original.pathExtension : fmt.ext
            let modDate = (try? fm.attributesOfItem(atPath: original.path))?[.modificationDate] as? Date

            if copyMode {
                let out = Backups.uniqueURL(dir: folder, base: base + suffix, ext: ext)
                try data.write(to: out, options: .atomic)
                if let modDate { try? fm.setAttributes([.modificationDate: modDate], ofItemAtPath: out.path) }
                entries.append(Entry(original: original.path, backup: nil, output: out.path))
                return
            }

            let backup = dir.appendingPathComponent("\(entries.count)-\(original.lastPathComponent)")
            try fm.copyItem(at: original, to: backup)
            let tmp = folder.appendingPathComponent(".dz-\(UUID().uuidString)")
            do {
                try data.write(to: tmp)
                if sameType {
                    _ = try fm.replaceItemAt(original, withItemAt: tmp)
                    if let modDate { try? fm.setAttributes([.modificationDate: modDate], ofItemAtPath: original.path) }
                    entries.append(Entry(original: original.path, backup: backup.path, output: original.path))
                } else {
                    let out = Backups.uniqueURL(dir: folder, base: base, ext: ext)
                    try fm.moveItem(at: tmp, to: out)
                    try fm.removeItem(at: original)
                    if let modDate { try? fm.setAttributes([.modificationDate: modDate], ofItemAtPath: out.path) }
                    entries.append(Entry(original: original.path, backup: backup.path, output: out.path))
                }
            } catch {
                try? fm.removeItem(at: tmp)
                try? fm.removeItem(at: backup)
                throw error
            }
        }

        func commit() {
            guard !entries.isEmpty else { try? Backups.fm.removeItem(at: dir); return }
            let m = Manifest(id: dir.lastPathComponent, date: Date(), entries: entries)
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
            if let d = try? enc.encode(m) { try? d.write(to: dir.appendingPathComponent("manifest.json")) }
        }
    }

    private static func jobDirs() -> [URL] {
        let all = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.lastPathComponent.first != "." }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func hasUndo() -> Bool {
        jobDirs().contains { fm.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) }
    }

    @discardableResult
    static func undoLast() -> Bool {
        guard let dir = jobDirs().first(where: { fm.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) }),
              let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")) else { return false }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        guard let m = try? dec.decode(Manifest.self, from: data) else { return false }
        for e in m.entries {
            let out = URL(fileURLWithPath: e.output), orig = URL(fileURLWithPath: e.original)
            try? fm.removeItem(at: out)
            if let b = e.backup {
                try? fm.removeItem(at: orig)
                try? fm.copyItem(at: URL(fileURLWithPath: b), to: orig)
            }
        }
        try? fm.removeItem(at: dir)
        return true
    }

    static func cleanup() {
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        for d in jobDirs() {
            let created = (try? d.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            if created < cutoff { try? fm.removeItem(at: d) }
        }
    }
}
