import Foundation
import Testing
@testable import SpaceTree

@Suite struct TreemapTests {
    @Test func squarifyFillsRectWithoutOverlap() {
        let rect = CGRect(x: 0, y: 0, width: 400, height: 300)
        let sizes: [Double] = [50, 25, 12, 8, 3, 1, 0.5, 0.5]
        let total = sizes.reduce(0, +)
        let values = sizes.map { $0 / total * Double(rect.width * rect.height) }
        let rects = TreemapLayout.squarify(values, in: rect)
        #expect(rects.count == values.count)
        let area = rects.reduce(0) { $0 + Double($1.width * $1.height) }
        #expect(abs(area - Double(rect.width * rect.height)) < 1)
        for (i, a) in rects.enumerated() {
            #expect(rect.insetBy(dx: -0.01, dy: -0.01).contains(a))
            for b in rects[(i + 1)...] { #expect(a.intersection(b).width * a.intersection(b).height < 0.01) }
        }
    }

    @Test func squarifyRejectsInvalidInput() {
        let bad = TreemapLayout.squarify([100, .nan, -10], in: CGRect(x: 0, y: 0, width: 200, height: 0))
        #expect(bad.isEmpty)
    }
}

@Suite struct NodeTests {
    private func tree() -> (Node, Node, Node) {
        let root = Node(name: "root", parent: nil, isDirectory: true, rootPath: "/tmp/x")
        let dir = Node(name: "dir", parent: root, isDirectory: true)
        let file = Node(name: "a.bin", parent: dir, isDirectory: false)
        file.allocated = 4096; file.logical = 4000; file.fileCount = 1
        dir.children = [file]; dir.allocated = 4096; dir.logical = 4000; dir.fileCount = 1
        root.children = [dir]; root.allocated = 4096; root.logical = 4000; root.fileCount = 1; root.dirCount = 1
        return (root, dir, file)
    }

    @Test func detachAndAttachKeepTotalsConsistent() {
        let (root, dir, file) = tree()
        file.detach()
        #expect(root.allocated == 0 && dir.fileCount == 0 && root.fileCount == 0)
        #expect(file.path == "/tmp/x/dir/a.bin")          // detached nodes keep absolute paths
        file.attach(to: dir)
        #expect(root.allocated == 4096 && root.fileCount == 1 && file.path == "/tmp/x/dir/a.bin")
    }

    @Test func cacheRoundTripIsLossless() throws {
        let (root, _, _) = tree()
        let meta = ScanCache.Meta(path: "/tmp/x", name: "root", date: Date(), volumeURL: nil,
                                  files: 1, bytes: 4096, denied: 0, duration: 1)
        let back = try #require(ScanCache.parse(Data(ScanCache.serialize(root)), meta: meta))
        #expect(back.allocated == 4096 && back.logical == 4000 && back.fileCount == 1 && back.dirCount == 1)
        #expect(back.children.first?.children.first?.name == "a.bin")
        // Corrupt input must be rejected, not crash.
        var bad = ScanCache.serialize(root); bad.removeLast(3)
        #expect(ScanCache.parse(Data(bad), meta: meta) == nil)
        // Caches written by 1.1.1 (STC1) are rejected and rescanned.
        var old = ScanCache.serialize(root); old.replaceSubrange(0..<4, with: Array("STC1".utf8))
        #expect(ScanCache.parse(Data(old), meta: meta) == nil)
    }

    @Test func cacheRejectsFileNodeWithChildren() {
        var raw: [UInt8] = ScanCache.magic
        func put<T>(_ v: T) { withUnsafeBytes(of: v) { raw.append(contentsOf: $0) } }

        // Root: marked as file (flags 0) but claims one child.
        put(UInt16(4).littleEndian)
        raw.append(contentsOf: Array("root".utf8))
        raw.append(0)
        put(Int64(1).littleEndian)
        put(Int64(1).littleEndian)
        put(Date().timeIntervalSince1970.bitPattern.littleEndian)
        put(UInt32(1).littleEndian)

        // Child file.
        put(UInt16(5).littleEndian)
        raw.append(contentsOf: Array("child".utf8))
        raw.append(0)
        put(Int64(1).littleEndian)
        put(Int64(1).littleEndian)
        put(Date().timeIntervalSince1970.bitPattern.littleEndian)
        put(UInt32(0).littleEndian)

        let meta = ScanCache.Meta(path: "/tmp/x", name: "root", date: Date(), volumeURL: nil,
                                  files: 0, bytes: 0, denied: 0, duration: 0)
        #expect(ScanCache.parse(Data(raw), meta: meta) == nil)
    }

    @Test func cacheMetaDecodesWhenOptionalFieldsAreMissing() throws {
        let json = Data("""
        {
          "path": "/tmp/x",
          "name": "root",
          "date": "2026-01-01T12:00:00Z",
          "files": 4,
          "bytes": 4096,
          "denied": 0
        }
        """.utf8)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let meta = try dec.decode(ScanCache.Meta.self, from: json)
        #expect(meta.duration == 0)
        #expect(meta.hadFullDiskAccess == nil)
        #expect(meta.volumeUUID == nil)
    }

    @Test func bootCacheNeverCoversOtherVolumes() {
        let boot = ScanCache.Meta(path: "/System/Volumes/Data", name: "Macintosh HD", date: Date(), volumeURL: "/",
                                  files: 0, bytes: 0, denied: 0, duration: 0)
        #expect(ScanCache.meta(covering: "/Volumes/Stick", in: [boot]) == nil)
        #expect(ScanCache.meta(covering: "/Volumes/Stick/Photos", in: [boot]) == nil)
        #expect(ScanCache.meta(covering: "/Users/me/Downloads", in: [boot])?.path == boot.path)
        let stick = ScanCache.Meta(path: "/Volumes/Stick", name: "Stick", date: Date(), volumeURL: nil,
                                   files: 0, bytes: 0, denied: 0, duration: 0)
        #expect(ScanCache.meta(covering: "/Volumes/Stick/Photos", in: [boot, stick])?.path == stick.path)
    }

    @Test func newerParentScanWinsOverOlderExactScan() {
        let old = ScanCache.Meta(path: "/Users/me/Downloads", name: "Downloads", date: Date(timeIntervalSinceNow: -3600),
                                 volumeURL: nil, files: 0, bytes: 0, denied: 0, duration: 0)
        let home = ScanCache.Meta(path: "/Users/me", name: "me", date: Date(), volumeURL: nil,
                                  files: 0, bytes: 0, denied: 0, duration: 0)
        #expect(ScanCache.meta(covering: "/Users/me/Downloads", in: [old, home])?.path == home.path)
        let fresh = ScanCache.Meta(path: old.path, name: old.name, date: Date(timeIntervalSinceNow: 60), volumeURL: nil,
                                   files: 0, bytes: 0, denied: 0, duration: 0)
        #expect(ScanCache.meta(covering: "/Users/me/Downloads", in: [fresh, home])?.path == fresh.path)
    }
}

@Suite struct ScannerTests {
    @Test func scanCountsFilesAndHardlinksOnce() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("spacetree-test-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        try fm.createDirectory(at: base.appendingPathComponent("sub/deep"), withIntermediateDirectories: true)
        let blob = Data(repeating: 7, count: 100_000)
        try blob.write(to: base.appendingPathComponent("one.bin"))
        try blob.write(to: base.appendingPathComponent("sub/two.bin"))
        try blob.write(to: base.appendingPathComponent("sub/deep/three.bin"))
        try fm.linkItem(at: base.appendingPathComponent("one.bin"), to: base.appendingPathComponent("sub/link.bin"))

        let s = Scanner()
        let (root, subdirs) = s.begin(path: base.path, displayName: "t", options: .init())
        for (child, path) in subdirs {
            s.scanSubtree(child, path: path)
            root.children.append(child)
            root.logical += child.logical; root.fileCount += child.fileCount; root.dirCount += child.dirCount + 1
        }
        #expect(root.fileCount == 4)                              // 3 files + 1 hardlink entry
        #expect(root.dirCount == 2)
        // The hardlinked bytes count once: 3 × 100 000 across all file nodes.
        func fileBytes(_ n: Node) -> Int64 { n.isDirectory ? n.children.reduce(0) { $0 + fileBytes($1) } : n.logical }
        let total = fileBytes(root)
        #expect(total == 300_000)
    }
}

@Suite struct FormatTests {
    @Test func binaryUnitsAreLabelledIEC() {
        #expect(formatBytes(512, binary: true) == "512 B")
        #expect(formatBytes(1024, binary: true) == "1 KiB")
        #expect(formatBytes(3 * 1024 * 1024 * 1024, binary: true).hasSuffix(" GiB"))
        #expect(formatBytes(Int64(1.5 * 1024 * 1024 * 1024 * 1024), binary: true).hasSuffix(" TiB"))
        #expect(formatBytes(.max, binary: true).hasSuffix(" EiB"))
        #expect(!formatBytes(5_000_000_000, binary: false).contains("iB"))
    }

    @Test func scanArgumentResolvesRelativeFolders() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("spacetree-arg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base.appendingPathComponent("sub"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try Data([1]).write(to: base.appendingPathComponent("file"))
        let cwd = base.path
        #expect(AppModel.scanArgument("sub", cwd: cwd) == base.appendingPathComponent("sub").path)
        #expect(AppModel.scanArgument("./sub/../sub", cwd: cwd) == base.appendingPathComponent("sub").path)
        #expect(AppModel.scanArgument(base.path, cwd: "/") == base.path)
        #expect(AppModel.scanArgument("file", cwd: cwd) == nil)
        #expect(AppModel.scanArgument("missing", cwd: cwd) == nil)
    }
}
