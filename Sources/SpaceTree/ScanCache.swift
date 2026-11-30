import Foundation

/// Persists finished scans so reopening a location is instant. A rescan only happens
/// when the user asks for one (or nothing is cached yet).
///
/// Format: LZFSE-compressed pre-order stream. Per node:
/// u16 nameLen · name UTF-8 · u8 flags · i64 allocated · i64 logical · f64 modified · u32 childCount
enum ScanCache {
    struct Meta: Codable, Sendable {
        var path: String
        var name: String
        var date: Date
        var volumeURL: String?
        var files: Int
        var bytes: Int64
        var denied: Int
        var duration: TimeInterval
    }

    private static let magic: [UInt8] = Array("STC1".utf8)
    private static let keep = 8

    static var directory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("app.spacetree.mac/scans", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: "cacheScans") as? Bool ?? true }

    private static func key(_ path: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325           // FNV-1a
        for b in path.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return String(h, radix: 16)
    }
    private static func files(for path: String) -> (data: URL, meta: URL) {
        let k = key(path)
        return (directory.appendingPathComponent(k + ".stc"), directory.appendingPathComponent(k + ".json"))
    }

    // MARK: Index

    static func allMetas() -> [Meta] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }.compactMap {
            (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(Meta.self, from: $0) }
        }
    }

    /// Best cached scan covering `path`: an exact match first, else the newest scan that contains it.
    static func meta(covering path: String) -> Meta? {
        let all = allMetas()
        let candidates = [path, "/System/Volumes/Data" + path]
        if let exact = all.first(where: { candidates.contains($0.path) }) { return exact }
        return all.filter { m in candidates.contains { $0.hasPrefix(m.path == "/" ? "/" : m.path + "/") } }
            .max { $0.date < $1.date }
    }

    static var totalSize: Int64 {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return urls.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    static func clear() {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Save

    /// Serialise the tree (hold `Node.treeLock` while calling), then `write` without the lock.
    static func serialize(_ root: Node) -> [UInt8] {
        var out: [UInt8] = magic
        out.reserveCapacity(1 << 20)
        func put<T>(_ v: T) { withUnsafeBytes(of: v) { out.append(contentsOf: $0) } }
        func write(_ n: Node) {
            let name = Array(n.name.utf8.prefix(Int(UInt16.max)))
            put(UInt16(name.count).littleEndian); out.append(contentsOf: name)
            var flags: UInt8 = 0
            if n.isDirectory { flags |= 1 }
            if n.isPackage { flags |= 2 }
            if n.accessDenied { flags |= 4 }
            out.append(flags)
            put(n.allocated.littleEndian); put(n.logical.littleEndian)
            put(n.modified.timeIntervalSince1970.bitPattern.littleEndian)
            put(UInt32(n.children.count).littleEndian)
            for c in n.children { write(c) }
        }
        write(root)
        return out
    }

    static func write(_ raw: [UInt8], meta: Meta) {
        guard let packed = try? (Data(raw) as NSData).compressed(using: .lzfse) as Data else { return }
        let f = files(for: meta.path)
        do {
            try packed.write(to: f.data, options: .atomic)
            try JSONEncoder().encode(meta).write(to: f.meta, options: .atomic)
        } catch { return }
        prune()
    }

    private static func prune() {
        let metas = allMetas().sorted { $0.date > $1.date }
        for m in metas.dropFirst(keep) {
            let f = files(for: m.path)
            try? FileManager.default.removeItem(at: f.data)
            try? FileManager.default.removeItem(at: f.meta)
        }
    }

    // MARK: Load

    static func load(_ meta: Meta) -> Node? {
        let f = files(for: meta.path)
        guard let packed = try? Data(contentsOf: f.data),
              let raw = try? (packed as NSData).decompressed(using: .lzfse) as Data else { return nil }
        return parse(raw, meta: meta)
    }

    /// Rebuilds a tree from `serialize` output; nil for anything malformed.
    static func parse(_ raw: Data, meta: Meta) -> Node? {
        raw.withUnsafeBytes { (buf: UnsafeRawBufferPointer) -> Node? in
            guard buf.count > 4, Array(buf.prefix(4)) == magic else { return nil }
            var i = 4
            var ok = true
            func get<T: FixedWidthInteger>(_: T.Type) -> T {
                guard i + MemoryLayout<T>.size <= buf.count else { ok = false; return 0 }
                let v = buf.loadUnaligned(fromByteOffset: i, as: T.self)
                i += MemoryLayout<T>.size
                return T(littleEndian: v)
            }
            var depth = 0
            func read(parent: Node?) -> Node? {
                depth += 1; defer { depth -= 1 }
                guard depth < 4096 else { ok = false; return nil }   // corrupt file: bail out
                let len = Int(get(UInt16.self))
                guard ok, i + len <= buf.count else { ok = false; return nil }
                let name = String(decoding: UnsafeRawBufferPointer(rebasing: buf[i..<i + len]), as: UTF8.self)
                i += len
                let flags = get(UInt8.self)
                let n = Node(name: parent == nil ? meta.name : name, parent: parent, isDirectory: flags & 1 != 0,
                             isPackage: flags & 2 != 0, rootPath: parent == nil ? meta.path : nil)
                n.accessDenied = flags & 4 != 0
                n.allocated = get(Int64.self)
                n.logical = get(Int64.self)
                n.modified = Date(timeIntervalSince1970: Double(bitPattern: get(UInt64.self)))
                let count = Int(get(UInt32.self))
                // Every child needs at least 31 bytes, so a larger count can only be corruption.
                guard ok, count <= (buf.count - i) / 31 else { ok = false; return nil }
                if !n.isDirectory { n.fileCount = 1 }
                n.children.reserveCapacity(count)
                for _ in 0..<count {
                    guard let c = read(parent: n) else { return nil }
                    n.children.append(c)
                    n.fileCount += c.fileCount
                    n.dirCount += c.dirCount + (c.isDirectory ? 1 : 0)
                }
                return n
            }
            let root = read(parent: nil)
            return ok && i == buf.count ? root : nil
        }
    }
}
