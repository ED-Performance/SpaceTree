import Foundation
import Synchronization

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
        var hadFullDiskAccess: Bool? = nil
        var volumeUUID: String? = nil

        init(path: String, name: String, date: Date, volumeURL: String?, files: Int,
             bytes: Int64, denied: Int, duration: TimeInterval,
             hadFullDiskAccess: Bool? = nil, volumeUUID: String? = nil) {
            self.path = path
            self.name = name
            self.date = date
            self.volumeURL = volumeURL
            self.files = files
            self.bytes = bytes
            self.denied = denied
            self.duration = duration
            self.hadFullDiskAccess = hadFullDiskAccess
            self.volumeUUID = volumeUUID
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            path = try c.decode(String.self, forKey: .path)
            name = try c.decode(String.self, forKey: .name)
            date = try c.decode(Date.self, forKey: .date)
            volumeURL = try c.decodeIfPresent(String.self, forKey: .volumeURL)
            files = try c.decodeIfPresent(Int.self, forKey: .files) ?? 0
            bytes = try c.decodeIfPresent(Int64.self, forKey: .bytes) ?? 0
            denied = try c.decodeIfPresent(Int.self, forKey: .denied) ?? 0
            duration = try c.decodeIfPresent(TimeInterval.self, forKey: .duration) ?? 0
            hadFullDiskAccess = try c.decodeIfPresent(Bool.self, forKey: .hadFullDiskAccess)
            volumeUUID = try c.decodeIfPresent(String.self, forKey: .volumeUUID)
        }
    }

    /// STC2: 1.1.1 caches (STC1) could be partial and lack the hardlink flag; they are rescanned.
    static let magic: [UInt8] = Array("STC2".utf8)
    private static let keep = 8

    static var directory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("app.spacetree.mac/scans", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Quit watchdog: io work bumps `progress` at every stage, and `computing` is above zero while a
    /// CPU-only stage runs (serialising, compressing, freeing a tree). Those can take many seconds
    /// on a full disk but never stall on a volume, so quitting waits for them.
    static let progress = Atomic<Int>(0)
    static let computing = Atomic<Int>(0)
    static func step() { progress.add(1, ordering: .relaxed) }
    static func compute<T>(_ body: () throws -> T) rethrows -> T {
        computing.add(1, ordering: .relaxed); step()
        defer { computing.subtract(1, ordering: .relaxed); step() }
        return try body()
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

    /// Best cached scan covering `path`: the newest one that is `path` itself or contains it
    /// (an older exact scan is staler than a newer scan of a parent).
    static func meta(covering path: String) -> Meta? {
        meta(covering: path, in: allMetas())
    }

    static func meta(covering path: String, in all: [Meta]) -> Meta? {
        // Paths under /Volumes are other disks: the boot volume's Data mirror never covers them.
        let isOtherVolume = path == "/Volumes" || path.hasPrefix("/Volumes/")
        let candidates = isOtherVolume ? [path] : [path, "/System/Volumes/Data" + path]
        return all.filter { m in candidates.contains { $0 == m.path || $0.hasPrefix(m.path == "/" ? "/" : m.path + "/") } }
            .max { $0.date < $1.date }
    }

    static var totalSize: Int64 {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return urls.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// Drops one cached analysis (e.g. its folder no longer exists).
    static func remove(_ meta: Meta) {
        let f = files(for: meta.path)
        try? FileManager.default.removeItem(at: f.data)
        try? FileManager.default.removeItem(at: f.meta)
    }

    /// Cached analyses whose folder is gone are useless and misleading: forget them.
    static func pruneMissing() {
        for m in allMetas() where !FileManager.default.fileExists(atPath: m.path) {
            // An unplugged external drive is not a deleted folder: keep its analysis.
            let parts = m.path.split(separator: "/")
            if parts.first == "Volumes", parts.count > 1 {
                let mount = "/Volumes/\(parts[1])"
                if !FileManager.default.fileExists(atPath: mount) { continue }
                // Another disk with the same name is mounted there: says nothing about this one.
                if let uuid = m.volumeUUID, uuid != volumeUUID(of: mount) { continue }
            }
            remove(m)
        }
    }

    /// Identifies the physical volume, so a different USB stick also called "Untitled" isn't confused.
    static func volumeUUID(of path: String) -> String? {
        try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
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
        // Iterative pre-order (same byte layout as before): deep trees can't overflow the stack.
        var stack = [root]
        while let n = stack.popLast() {
            let name = Array(n.name.utf8.prefix(Int(UInt16.max)))
            put(UInt16(name.count).littleEndian); out.append(contentsOf: name)
            var flags: UInt8 = 0
            if n.isDirectory { flags |= 1 }
            if n.isPackage { flags |= 2 }
            if n.accessDenied { flags |= 4 }
            if n.isHardlink { flags |= 8 }
            out.append(flags)
            put(n.allocated.littleEndian); put(n.logical.littleEndian)
            put(n.modified.timeIntervalSince1970.bitPattern.littleEndian)
            put(UInt32(n.children.count).littleEndian)
            stack.append(contentsOf: n.children.reversed())
        }
        return out
    }

    static func write(_ raw: [UInt8], meta: Meta) {
        guard let packed = compute({ try? (Data(raw) as NSData).compressed(using: .lzfse) as Data }) else { return }
        let f = files(for: meta.path)
        // Data first, then its index: an interrupted write leaves at most an orphan .stc (pruned below).
        do {
            try packed.write(to: f.data, options: .atomic); step()
            try JSONEncoder().encode(meta).write(to: f.meta, options: .atomic); step()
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
        // Data files without an index (a write cut short by quitting or a crash) are never read again.
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let indexed = Set(urls.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent })
        for u in urls where u.pathExtension == "stc" && !indexed.contains(u.deletingPathExtension().lastPathComponent) {
            try? FileManager.default.removeItem(at: u)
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
            /// One node's header; children follow in pre-order.
            func readNode(parent: Node?) -> (Node, Int)? {
                let len = Int(get(UInt16.self))
                guard ok, i + len <= buf.count else { ok = false; return nil }
                let name = String(decoding: UnsafeRawBufferPointer(rebasing: buf[i..<i + len]), as: UTF8.self)
                i += len
                let flags = get(UInt8.self)
                let n = Node(name: parent == nil ? meta.name : name, parent: parent, isDirectory: flags & 1 != 0,
                             isPackage: flags & 2 != 0, rootPath: parent == nil ? meta.path : nil)
                n.accessDenied = flags & 4 != 0
                n.isHardlink = flags & 8 != 0
                n.allocated = get(Int64.self)
                n.logical = get(Int64.self)
                let t = Double(bitPattern: get(UInt64.self))
                n.modified = t.isFinite ? Date(timeIntervalSince1970: t) : .distantPast
                let count = Int(get(UInt32.self))
                // Every child needs at least 31 bytes, so a larger count can only be corruption.
                guard ok, n.allocated >= 0, n.logical >= 0,
                      (n.isDirectory || count == 0),
                      count <= (buf.count - i) / 31 else { ok = false; return nil }
                if !n.isDirectory { n.fileCount = 1 }
                n.children.reserveCapacity(count)
                return (n, count)
            }
            // Iterative rebuild: a stack of (node, children still to read).
            guard let (root, rootCount) = readNode(parent: nil) else { return nil }
            var stack: [(Node, Int)] = [(root, rootCount)]
            while var (n, left) = stack.popLast() {
                if left == 0 {
                    if let p = stack.last?.0 {          // finished: fold totals into the parent
                        p.fileCount += n.fileCount
                        p.dirCount += n.dirCount + (n.isDirectory ? 1 : 0)
                    }
                    continue
                }
                left -= 1
                stack.append((n, left))
                guard let (c, cc) = readNode(parent: n) else {
                    Node.releaseIteratively(root)   // a damaged deep cache must not free recursively
                    return nil
                }
                n.children.append(c)
                stack.append((c, cc))
            }
            guard ok && i == buf.count else { Node.releaseIteratively(root); return nil }
            return root
        }
    }
}
