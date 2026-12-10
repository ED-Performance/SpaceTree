import Foundation
import Testing
@testable import SpaceTree

/// Hostile file systems: everything here must scan without crashing and with honest totals.
@Suite struct ChaosTests {
    private func scan(_ path: String) -> (Node, SpaceTree.Scanner) {
        let s = SpaceTree.Scanner()
        let (root, subdirs) = s.begin(path: path, displayName: "t", options: .init())
        for (child, p) in subdirs {
            s.scanSubtree(child, path: p)
            root.children.append(child)
            root.allocated += child.allocated; root.logical += child.logical
            root.fileCount += child.fileCount; root.dirCount += child.dirCount + 1
        }
        return (root, s)
    }

    private func tempDir() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("spacetree-chaos-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private func cleanup(_ u: URL) {
        // Locked folders must be unlocked before they can be removed.
        if let e = FileManager.default.enumerator(atPath: u.path) {
            for case let p as String in e { chmod(u.appendingPathComponent(p).path, 0o755) }
        }
        _ = try? FileManager.default.removeItem(at: u)
    }

    @Test func weirdNamesAreScannedAndCounted() throws {
        let base = try tempDir(); defer { cleanup(base) }
        let names = ["emoji 🚀🌲", "new\nline", "-dash", "tab\tname", " leading", "trailing ", "café",
                     "cafe\u{301}", String(repeating: "ü", count: 127), "日本語のファイル", "\u{202E}gpj.exe"]
        for n in names { try Data(repeating: 1, count: 1000).write(to: base.appendingPathComponent(n)) }
        // APFS treats "café" and "cafe\u{301}" as one name, so compare with what is really on disk.
        let onDisk = try FileManager.default.contentsOfDirectory(atPath: base.path)
        let (root, _) = scan(base.path)
        #expect(root.fileCount == onDisk.count)
        #expect(Set(root.children.map(\.name)) == Set(onDisk))
        #expect(root.logical == Int64(onDisk.count * 1000) + root.logicalOwnDirSize)
    }

    @Test func symlinkLoopsAndSpecialFilesDontHang() throws {
        let base = try tempDir(); defer { cleanup(base) }
        let fm = FileManager.default
        try fm.createDirectory(at: base.appendingPathComponent("d"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: base.appendingPathComponent("loopA").path, withDestinationPath: "loopB")
        try fm.createSymbolicLink(atPath: base.appendingPathComponent("loopB").path, withDestinationPath: "loopA")
        try fm.createSymbolicLink(atPath: base.appendingPathComponent("toRoot").path, withDestinationPath: "/")
        try fm.createSymbolicLink(atPath: base.appendingPathComponent("d/up").path, withDestinationPath: "..")
        #expect(mkfifo(base.appendingPathComponent("pipe").path, 0o644) == 0)
        let (root, _) = scan(base.path)
        // Links and the pipe are entries of their own, never followed.
        #expect(root.dirCount == 1)
        #expect(root.fileCount == 5)
        #expect(root.logical < 10_000)
    }

    @Test func lockedFolderIsReportedNotFatal() throws {
        let base = try tempDir(); defer { cleanup(base) }
        let locked = base.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked.appendingPathComponent("inner"), withIntermediateDirectories: true)
        try Data(count: 5000).write(to: locked.appendingPathComponent("secret.bin"))
        chmod(locked.path, 0)
        let (root, s) = scan(base.path)
        let node = try #require(root.children.first { $0.name == "locked" })
        #expect(node.accessDenied)
        #expect(s.denied.load(ordering: .relaxed) == 1)
    }

    @Test func pathsLongerThanPathMaxAreNotSilentlyDropped() throws {
        let base = try tempDir(); defer { cleanup(base) }
        // Build ~40 × 40 bytes deep with *at() calls: plain paths would exceed PATH_MAX (1024).
        var fd = open(base.path, O_RDONLY | O_DIRECTORY)
        let seg = String(repeating: "x", count: 39)
        for _ in 0..<40 {
            #expect(mkdirat(fd, seg, 0o755) == 0)
            let next = openat(fd, seg, O_RDONLY | O_DIRECTORY)
            close(fd); fd = next
        }
        let f = openat(fd, "deep.bin", O_CREAT | O_WRONLY, 0o644)
        _ = Data(count: 4096).withUnsafeBytes { write(f, $0.baseAddress, 4096) }
        close(f); close(fd)
        let (root, s) = scan(base.path)
        #expect(root.fileCount == 1)
        #expect(root.dirCount == 40)
        #expect(s.denied.load(ordering: .relaxed) == 0)
    }

    @Test func folderVanishingDuringScanIsHarmless() throws {
        let base = try tempDir(); defer { cleanup(base) }
        for i in 0..<200 {
            let d = base.appendingPathComponent("d\(i)/sub")
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            try Data(count: 100).write(to: d.appendingPathComponent("f"))
        }
        let s = SpaceTree.Scanner()
        let (root, subdirs) = s.begin(path: base.path, displayName: "t", options: .init())
        for i in stride(from: 0, to: 200, by: 2) { try? FileManager.default.removeItem(at: base.appendingPathComponent("d\(i)")) }
        for (child, p) in subdirs { s.scanSubtree(child, path: p); root.children.append(child) }
        #expect(s.denied.load(ordering: .relaxed) == 0)   // vanished folders are not "no access"
    }

    @Test func unopenableRootIsAFailureNotAnEmptyResult() throws {
        let base = try tempDir(); defer { cleanup(base) }
        let file = base.appendingPathComponent("plain.bin")
        try Data(count: 100).write(to: file)
        for path in [file.path, base.appendingPathComponent("missing").path] {
            let s = SpaceTree.Scanner()
            let (_, subdirs) = s.begin(path: path, displayName: "t", options: .init())
            #expect(subdirs.isEmpty)
            #expect(s.failures.load(ordering: .relaxed) > 0, "\(path) must make the result incomplete")
        }
    }

    @Test func discardedTreeIsFreedOnlyAfterQueuedSaves() throws {
        let base = try tempDir(); defer { cleanup(base) }
        for i in 0..<20 {
            let d = base.appendingPathComponent("d\(i)")
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            try Data(count: 100).write(to: d.appendingPathComponent("f"))
        }
        let (root, _) = scan(base.path)
        final class Box: @unchecked Sendable { var raw: [UInt8] = [] }
        let box = Box()
        // A save queued before the tree is replaced must still see the whole tree.
        AppModel.ioQueue.async {
            Thread.sleep(forTimeInterval: 0.05)
            box.raw = Node.treeLock.withLock { ScanCache.serialize(root) }
        }
        AppModel.discard(root)
        AppModel.ioQueue.sync {}
        let meta = ScanCache.Meta(path: base.path, name: "t", date: Date(), volumeURL: nil,
                                  files: 20, bytes: 0, denied: 0, duration: 0)
        let back = try #require(ScanCache.parse(Data(box.raw), meta: meta))
        #expect(back.fileCount == 20)
        #expect(root.children.isEmpty)
    }

    /// A boot volume scan never walks into /Volumes (other disks), even when crossing volumes.
    @Test func bootScanExcludesVolumesWhenCrossingVolumes() {
        let s = SpaceTree.Scanner()
        let (root, subdirs) = s.begin(path: "/", displayName: "t", options: .init(crossVolumes: true))
        let names = Set(subdirs.map { $0.1 } + root.children.map(\.path))
        #expect(!names.contains("/System/Volumes/Data/Volumes"))
        #expect(!names.contains("/Volumes"))
        #expect(!subdirs.isEmpty)
    }

    /// Huge sparse files must not overflow a folder's total (Int64 overflow traps).
    @Test func hugeSparseFilesDontOverflowTotals() throws {
        let base = try tempDir(); defer { cleanup(base) }
        let size: off_t = (1 << 55) - 1
        for i in 0..<300 {
            let fd = open(base.appendingPathComponent("s\(i)").path, O_CREAT | O_WRONLY, 0o644)
            #expect(fd >= 0)
            #expect(ftruncate(fd, size) == 0)
            close(fd)
        }
        let (root, _) = scan(base.path)
        #expect(root.fileCount == 300)
        #expect(root.logical == .max)
        #expect(root.children.sizeSum { $0.logical } == .max)
        let extra = Node(name: "x", parent: nil, isDirectory: false)
        extra.logical = size
        extra.attach(to: root)
        #expect(root.logical == .max)
    }
}

private extension Node {
    /// Logical size of the folder entry itself (directories report a small st_size).
    var logicalOwnDirSize: Int64 { logical - children.reduce(0) { $0 + $1.logical } }
}

@Suite struct TrashSafetyTests {
    let home = "/Users/tester"
    let app = "/Users/tester/Applications/SpaceTree.app"
    func p(_ s: String) -> Bool { AppModel.isProtected(s, home: home, appPath: app) }

    @Test func systemAndAccountFoldersAreProtected() {
        for s in ["/", "/Applications", "/System", "/Library", "/Users", "/private", "/usr",
                  "/System/Volumes/Data/Users", "/System/Volumes/Data/Applications", "/Users/tester",
                  "/Users/tester/Library", "/Users/tester/Documents", "/Users/tester/Downloads/",
                  "/Users/tester/.Trash", "/Users/tester/Applications", "/System/Volumes/Data",
                  "/Users/tester/Library/Mobile Documents", "/Users/tester/Library/Keychains",
                  "/Users/tester/Library/Containers", "/private/var/folders/xy/abc", "/private/tmp/x",
                  app, app + "/Contents/MacOS/SpaceTree", "/System/Volumes/Data\(app)",
                  "/Users/tester/Library/Mobile Documents/com~apple~CloudDocs", "/Users/tester/.ssh",
                  "/Users/tester/Library/CloudStorage/Dropbox", "/Users/tester/Library/CloudStorage/OneDrive-Personal",
                  "/Users/tester/Library/Containers/com.apple.mail", "/Users/tester/Library/Group Containers/group.x",
                  "/Users/tester/Pictures/Photos Library.photoslibrary",
                  "/System/Volumes/Data/Users/tester/Library/Mobile Documents/com~apple~CloudDocs/"] {
            #expect(p(s), "\(s) must be protected")
        }
    }

    @Test func ordinaryItemsAreNot() {
        for s in ["/Users/tester/Downloads/big.dmg", "/Users/tester/Library/Caches", "/Users/tester/Projects",
                  "/Applications/Some.app", "/Users/tester/Library/Developer/Xcode/DerivedData",
                  "/System/Volumes/Data/Users/tester/Movies/clip.mov", "/Volumes/External/Backup",
                  "/Users/tester/Library/Mobile Documents/com~apple~CloudDocs/old.zip",
                  "/Users/tester/Library/CloudStorage/Dropbox/big.mov", "/Users/tester/.ssh/old_key.bak",
                  "/Users/tester/Pictures/Old/Archive.photoslibrary", "/Users/tester/Pictures/holiday.jpg"] {
            #expect(!p(s), "\(s) should be trashable")
        }
    }

    @Test func symlinkedHomeIsResolved() throws {
        // Not under /private (all of which is protected anyway), so the symlink is what matters.
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/spacetree-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let real = base.appendingPathComponent("real"), link = base.appendingPathComponent("link")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let realHome = AppModel.realPath(real.path)
        // A checkout below /private (e.g. /tmp) is protected wholesale; the negative check is meaningless there.
        let underPrivate = realHome.hasPrefix("/private/")
        for s in [realHome, realHome + "/Documents", realHome + "/Library/Keychains"] {
            #expect(AppModel.isProtected(s, home: link.path, appPath: app), "\(s) must be protected")
        }
        if !underPrivate { #expect(!AppModel.isProtected(realHome + "/Downloads/big.dmg", home: link.path, appPath: app)) }
    }
}

@Suite struct ScanCoverageTests {
    @Test func bootVolumeScanCoversFirmlinkedPaths() {
        let data = "/System/Volumes/Data"
        #expect(AppModel.scan(base: data, covers: "/Users/me/Documents"))
        #expect(AppModel.scan(base: data, covers: data + "/Users/me"))
        #expect(AppModel.scan(base: data, covers: data))
        #expect(!AppModel.scan(base: data, covers: "/Volumes/Stick/x"))
    }

    @Test func folderScanCoversOnlyItsOwnPaths() {
        #expect(AppModel.scan(base: "/Users/me", covers: "/Users/me/a"))
        #expect(AppModel.scan(base: "/Users/me", covers: "/Users/me"))
        #expect(!AppModel.scan(base: "/Users/me", covers: "/Users/meX"))
        #expect(!AppModel.scan(base: "/Users/me", covers: "/Users"))
        #expect(AppModel.scan(base: "/Volumes/Stick", covers: "/Volumes/Stick/a"))
    }
}

@Suite struct DeepTreeTests {
    /// 20 000 nested folders on a thread with the 512 KB stack that background tasks get.
    @Test func deepChainsDontOverflowTheStack() {
        var ok = false
        let done = DispatchSemaphore(value: 0)
        let t = Thread {
            let root = Node(name: "r", parent: nil, isDirectory: true, rootPath: "/tmp/r")
            var cur = root
            for i in 0..<20_000 {
                let c = Node(name: "d\(i)", parent: cur, isDirectory: true)
                cur.children = [c]; cur = c
            }
            let f = Node(name: "deep.bin", parent: cur, isDirectory: false)
            f.allocated = 4096; f.logical = 4000; f.fileCount = 1
            cur.children = [f]
            let raw = ScanCache.serialize(root)
            let meta = ScanCache.Meta(path: "/tmp/r", name: "r", date: Date(), volumeURL: nil,
                                      files: 1, bytes: 4096, denied: 0, duration: 0)
            let back = ScanCache.parse(Data(raw), meta: meta)
            let types = AppModel.typeStats(in: root)
            let largest = AppModel.largestFiles(in: root)
            let hits = AppModel.search("deep", in: root)
            _ = Category.dominant(root)
            ok = back?.fileCount == 1 && back?.dirCount == 20_000 && types.count == 1
                && largest.first?.name == "deep.bin" && hits.count == 1
            Node.releaseIteratively(root)
            if let back { Node.releaseIteratively(back) }
            done.signal()
        }
        t.stackSize = 512 * 1024
        t.start()
        done.wait()
        #expect(ok)
    }

    /// A damaged cache of a deep tree is rejected on a background thread without a recursive free.
    @Test func damagedDeepCacheIsRejectedWithoutCrashing() {
        var ok = false
        let done = DispatchSemaphore(value: 0)
        let t = Thread {
            let root = Node(name: "r", parent: nil, isDirectory: true, rootPath: "/tmp/r")
            var cur = root
            for i in 0..<20_000 {
                let c = Node(name: "d\(i)", parent: cur, isDirectory: true)
                cur.children = [c]; cur = c
            }
            let raw = ScanCache.serialize(root)
            Node.releaseIteratively(root)
            let meta = ScanCache.Meta(path: "/tmp/r", name: "r", date: Date(), volumeURL: nil,
                                      files: 0, bytes: 0, denied: 0, duration: 0)
            var bad = raw
            bad[bad.count - 40] = 0xFF          // a child count claims more than is left: parse stops deep inside
            let truncated = ScanCache.parse(Data(raw.dropLast(3)), meta: meta)
            let trailing = ScanCache.parse(Data(raw + [0]), meta: meta)
            let corrupt = ScanCache.parse(Data(bad), meta: meta)
            ok = truncated == nil && trailing == nil && corrupt == nil
            done.signal()
        }
        t.stackSize = 512 * 1024
        t.start()
        done.wait()
        #expect(ok)
    }
}

@Suite struct SaturationTests {
    @Test func detachingFromAClampedFolderNeverTrapsOrGoesNegative() {
        let root = Node(name: "root", parent: nil, isDirectory: true)
        let kids = (0..<3).map { i -> Node in
            let n = Node(name: "f\(i)", parent: nil, isDirectory: false); n.logical = .max - 1; n.allocated = 4096; return n
        }
        for k in kids { k.attach(to: root) }
        #expect(root.logical == .max)
        for k in kids { k.detach() }
        #expect(root.logical >= 0 && root.allocated >= 0)
    }

    @Test func binaryUnitsRollOverInsteadOfShowing1024() {
        #expect(formatBytes(1_048_575, binary: true).hasSuffix("MiB"))
        #expect(formatBytes(1_073_741_823, binary: true).hasSuffix("GiB"))
    }
}
