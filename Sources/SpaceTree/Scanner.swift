import Foundation
import Synchronization

/// Fast parallel directory scanner built on getattrlistbulk (one syscall returns the attributes
/// of many directory entries, no per-file stat) and a small pool of real worker threads.
/// Top-level subtrees are scanned in parallel and handed back one by one, so the UI can show
/// a growing tree after a few seconds instead of waiting for the whole volume.
final class Scanner: @unchecked Sendable {
    struct Options: Sendable {
        var crossVolumes = false
    }

    let files = Atomic<Int>(0)
    let bytes = Atomic<Int64>(0)
    let denied = Atomic<Int>(0)
    /// Read errors other than "no permission" (ejected disk, dropped share, I/O error): result is incomplete.
    let failures = Atomic<Int>(0)
    private let cancelled = Atomic<Bool>(false)
    private let lock = NSLock()
    private var _currentPath = ""
    private var allowedDevs: Set<Int32> = []
    private var excluded: Set<String> = []
    private var options = Options()
    private let hardlinks = HardlinkSet()

    // Worker pool (shared by all concurrent scanSubtree calls of this scanner).
    private let poolCond = NSCondition()
    private var stack: [DirJob] = []          // LIFO: depth-first keeps the live set small
    private var outstanding = 0               // queued + in-flight jobs
    private var liveWorkers = 0

    /// Worker threads per scanner. Warm-cache scans are kernel-CPU bound, so roughly one per core.
    nonisolated(unsafe) static var workerCount: Int = min(8, max(4, ProcessInfo.processInfo.activeProcessorCount - 2))
    private static let bufferSize = 256 * 1024

    static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "photoslibrary", "plugin", "kext", "xcarchive", "pkg",
        "rtfd", "logicx", "fcpbundle", "musiclibrary", "dsym", "appex", "imovielibrary",
        "tvlibrary", "photolibrary", "band", "sparsebundle", "xcodeproj", "xcworkspace", "playground",
    ]
    private static let SF_DATALESS: UInt32 = 0x4000_0000

    var currentPath: String { lock.withLock { _currentPath } }
    func cancel() {
        cancelled.store(true, ordering: .relaxed)
        poolCond.lock(); poolCond.broadcast(); poolCond.unlock()
    }
    var isCancelled: Bool { cancelled.load(ordering: .relaxed) }

    /// Never let a scan download iCloud "dataless" files.
    static func disableDatalessMaterialization() {
        _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                           IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }

    /// Reads the top level of `path`. Returns the root (with its files already counted) and the
    /// subdirectories, which are *not* yet attached to the root. Call `scanSubtree` for each.
    /// Opens a directory for listing. Paths longer than PATH_MAX (deep trees, long names) can't be
    /// opened in one go, so they are walked component by component with openat. errno is kept on failure.
    static func openDirectory(_ path: String) -> Int32 {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let fd = open(path, flags)
        guard fd < 0, errno == ENAMETOOLONG, path.hasPrefix("/") else { return fd }
        var cur = open("/", flags)
        for comp in path.split(separator: "/") where cur >= 0 {
            let next = openat(cur, String(comp), flags)
            let err = errno
            close(cur)
            cur = next
            if cur < 0 { errno = err }
        }
        return cur
    }

    func begin(path rawPath: String, displayName: String, options: Options) -> (Node, [(Node, String)]) {
        self.options = options
        var path = rawPath.count > 1 && rawPath.hasSuffix("/") ? String(rawPath.dropLast()) : rawPath
        if let r = realpath(path, nil) { path = String(cString: r); free(r) }
        if path == "/" && FileManager.default.fileExists(atPath: "/System/Volumes/Data") { path = "/System/Volumes/Data" }
        let root = Node(name: displayName, parent: nil, isDirectory: true, rootPath: path)
        var st = stat()
        guard lstat(path, &st) == 0 else {
            // An unreadable root must never count as a complete (empty) analysis.
            if errno == EACCES || errno == EPERM { root.accessDenied = true } else { failures.add(1, ordering: .relaxed) }
            return (root, [])
        }
        allowedDevs = [st.st_dev]
        // Firmlinks: from "/" the Data volume would be counted twice.
        excluded = ["/System/Volumes", "/Volumes", "/dev"]
        if path.hasPrefix("/Volumes/") || path == "/Volumes" { excluded.remove("/Volumes") }
        // The boot volume is scanned as its Data volume, where /Volumes (every mounted disk) lives
        // as /System/Volumes/Data/Volumes: exclude it there too, even with "Include Other Volumes".
        if path == "/System/Volumes/Data" { excluded.insert(path + "/Volumes") }
        root.allocated = Int64(st.st_blocks) * 512
        root.logical = Int64(st.st_size)
        root.modified = Date(timespec: st.st_mtimespec)

        let buf = UnsafeMutableRawPointer.allocate(byteCount: Scanner.bufferSize, alignment: 16)
        defer { buf.deallocate() }
        var subdirs: [(Node, String)] = []
        let fd = Scanner.openDirectory(path)
        if fd < 0 {
            if errno == EACCES || errno == EPERM { root.accessDenied = true; denied.add(1, ordering: .relaxed) }
            else { failures.add(1, ordering: .relaxed) }   // gone, not a folder, I/O error: incomplete
        } else {
            subdirs = listDirectory(root, fd: fd, dev: st.st_dev, path: path, depth: 0, attachDirs: false, buf: buf)
            close(fd)
        }
        aggregate(root)
        root.children.sort { $0.allocated > $1.allocated }
        return (root, subdirs)
    }

    /// Fully scans one detached subtree (blocking). Returns with the subtree aggregated and
    /// every level sorted by allocated size, descending.
    func scanSubtree(_ node: Node, path: String) {
        let done = DispatchSemaphore(value: 0)
        submit([DirJob(node: node, path: path, depth: 1, parent: nil, done: done)])
        done.wait()
    }

    // MARK: - Worker pool

    private func submit(_ jobs: [DirJob]) {
        poolCond.lock()
        stack.append(contentsOf: jobs)
        outstanding += jobs.count
        let want = min(Scanner.workerCount, outstanding)
        while liveWorkers < want {
            liveWorkers += 1
            let t = Thread { [self] in workerLoop() }
            t.qualityOfService = .userInitiated
            t.start()
        }
        if jobs.count == 1 { poolCond.signal() } else { poolCond.broadcast() }
        poolCond.unlock()
    }

    private func workerLoop() {
        let buf = UnsafeMutableRawPointer.allocate(byteCount: Scanner.bufferSize, alignment: 16)
        defer { buf.deallocate() }
        var finishedOne = false
        while true {
            poolCond.lock()
            if finishedOne {
                outstanding -= 1
                if outstanding == 0 { poolCond.broadcast() }
            }
            while stack.isEmpty && outstanding > 0 { poolCond.wait() }
            guard let job = stack.popLast() else {
                liveWorkers -= 1          // nothing queued or in flight: exit, respawned on next submit
                poolCond.unlock()
                return
            }
            poolCond.unlock()
            process(job, buf: buf)
            finishedOne = true
        }
    }

    private func process(_ job: DirJob, buf: UnsafeMutableRawPointer) {
        if !isCancelled {
            let fd = Scanner.openDirectory(job.path)
            if fd < 0 {
                if errno == EACCES || errno == EPERM {
                    job.node.accessDenied = true
                    denied.add(1, ordering: .relaxed)
                } else if errno != ENOENT && errno != ENOTDIR {
                    failures.add(1, ordering: .relaxed)    // vanished folders are normal; I/O errors are not
                }
            } else {
                var st = stat()
                if fstat(fd, &st) == 0 {
                    if !options.crossVolumes && !allowedDevs.contains(st.st_dev) {
                        job.drop = true   // crossed into another volume after all: drop it
                    } else {
                        // Authoritative own size of the directory (same values lstat gives).
                        job.node.allocated = Int64(st.st_blocks) * 512
                        job.node.logical = Int64(st.st_size)
                        let subdirs = listDirectory(job.node, fd: fd, dev: st.st_dev, path: job.path,
                                                    depth: job.depth, attachDirs: true, buf: buf)
                        if !subdirs.isEmpty {
                            let jobs = subdirs.map { DirJob(node: $0.0, path: $0.1, depth: job.depth + 1, parent: job, done: nil) }
                            job.subJobs = jobs
                            job.pending.add(jobs.count, ordering: .relaxed)
                            submit(jobs)
                        }
                    }
                }
                close(fd)
            }
        }
        complete(job)
    }

    /// One unit of `job` (its own listing or one child subtree) is done. The thread that brings
    /// the counter to zero aggregates the directory and cascades upwards.
    private func complete(_ job: DirJob) {
        var j = job
        while j.pending.subtract(1, ordering: .acquiringAndReleasing).newValue == 0 {
            let n = j.node
            if j.subJobs.contains(where: { $0.drop }) {
                let gone = Set(j.subJobs.filter { $0.drop }.map { ObjectIdentifier($0.node) })
                n.children.removeAll { gone.contains(ObjectIdentifier($0)) }
            }
            j.subJobs = []
            aggregate(n)
            n.children.sort { $0.allocated > $1.allocated }
            if let done = j.done { done.signal(); return }
            guard let p = j.parent else { return }
            j = p
        }
    }

    private func aggregate(_ node: Node) {
        for c in node.children {
            node.allocated = node.allocated.satAdd(c.allocated)
            node.logical = node.logical.satAdd(c.logical)
            node.fileCount += c.fileCount
            node.dirCount += c.dirCount + (c.isDirectory ? 1 : 0)
            if c.modified > node.modified { node.modified = c.modified }
        }
    }

    // MARK: - getattrlistbulk

    private static let cmnAttrs = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME | ATTR_CMN_ERROR
        | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_FLAGS | ATTR_CMN_FILEID)
    private static let dirAttrs = attrgroup_t(ATTR_DIR_MOUNTSTATUS | ATTR_DIR_ALLOCSIZE | ATTR_DIR_DATALENGTH)
    private static let fileAttrs = attrgroup_t(ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE | ATTR_FILE_DATALENGTH)

    /// Lists one open directory: files become finished leaf nodes, subdirectories are returned
    /// (and attached to `node` when `attachDirs`). Dataless folders are attached but not returned.
    private func listDirectory(_ node: Node, fd: Int32, dev: Int32, path: String, depth: Int,
                               attachDirs: Bool, buf: UnsafeMutableRawPointer) -> [(Node, String)] {
        var al = attrlist()
        al.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        al.commonattr = Scanner.cmnAttrs
        al.dirattr = Scanner.dirAttrs
        al.fileattr = Scanner.fileAttrs

        var subdirs: [(Node, String)] = []
        var localFiles = 0
        var localBytes: Int64 = 0
        let prefix = path == "/" ? "/" : path + "/"
        let cross = options.crossVolumes

        func addDir(_ name: String, alloc: Int64, logical: Int64, mtime: timespec, flags: UInt32) {
            let childPath = prefix + name
            if excluded.contains(childPath) { return }
            let ext = (name as NSString).pathExtension.lowercased()
            let child = Node(name: name, parent: node, isDirectory: true,
                             isPackage: !ext.isEmpty && Scanner.packageExtensions.contains(ext))
            child.allocated = alloc
            child.logical = logical
            child.modified = Date(timespec: mtime)
            // Dataless (iCloud-evicted) folders: keep them, list nothing below, never materialize.
            let dataless = flags & Scanner.SF_DATALESS != 0
            if attachDirs || dataless { node.children.append(child) }
            if !dataless { subdirs.append((child, childPath)) }
        }
        func addFile(_ name: String, alloc a: Int64, logical l: Int64, mtime: timespec, hardlinked: Bool, ino: UInt64) {
            var alloc = a, logical = l
            if hardlinked && !hardlinks.insert(dev: dev, ino: ino) { alloc = 0; logical = 0 }
            let child = Node(name: name, parent: node, isDirectory: false)
            child.allocated = alloc
            child.logical = logical
            child.fileCount = 1
            child.isHardlink = hardlinked
            child.modified = Date(timespec: mtime)
            node.children.append(child)
            localFiles += 1
            localBytes = localBytes.satAdd(alloc)
        }

        /// Plain lstat of one entry, used when the bulk listing can't give us everything we need.
        func fallback(_ namePtr: UnsafeRawPointer, _ name: String) {
            var st = stat()
            guard fstatat(fd, namePtr.assumingMemoryBound(to: CChar.self), &st, AT_SYMLINK_NOFOLLOW) == 0 else { return }
            let mode = st.st_mode & S_IFMT
            if mode == S_IFDIR {
                if !cross && !allowedDevs.contains(st.st_dev) { return }
                addDir(name, alloc: Int64(st.st_blocks) * 512, logical: Int64(st.st_size),
                       mtime: st.st_mtimespec, flags: st.st_flags)
            } else {
                addFile(name, alloc: Int64(st.st_blocks) * 512, logical: Int64(st.st_size), mtime: st.st_mtimespec,
                        hardlinked: st.st_nlink > 1 && mode == S_IFREG, ino: st.st_ino)
            }
        }

        let bufEnd = UnsafeRawPointer(buf) + Scanner.bufferSize
        outer: while !isCancelled {
            let count = getattrlistbulk(fd, &al, buf, Scanner.bufferSize, 0)
            if count < 0 {
                if errno == EINTR { continue }
                if errno != ENOENT { failures.add(1, ordering: .relaxed) }
                break
            }
            if count == 0 { break }
            var entry = UnsafeRawPointer(buf)
            for _ in 0..<Int(count) {
                let length = Int(entry.loadUnaligned(as: UInt32.self))
                // Never trust an entry that would leave the buffer.
                let headerSize = 4 + MemoryLayout<attribute_set_t>.size
                guard length >= headerSize, entry + length <= bufEnd else { break outer }
                let entryEnd = entry + length
                defer { entry += length }
                let ret = entry.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self)
                var f = entry + 4 + MemoryLayout<attribute_set_t>.size
                let c = ret.commonattr
                var err: UInt32 = 0
                if c & attrgroup_t(ATTR_CMN_ERROR) != 0 { err = f.loadUnaligned(as: UInt32.self); f += 4 }
                guard c & attrgroup_t(ATTR_CMN_NAME) != 0 else { continue }
                let nameOff = Int(f.loadUnaligned(as: Int32.self))
                let nameLen = Int(f.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
                let namePtr = f + nameOff
                guard nameLen > 0, namePtr >= entry, namePtr + nameLen <= entryEnd else { continue }
                f += 8
                let name = String(decoding: UnsafeRawBufferPointer(start: namePtr, count: nameLen - 1), as: UTF8.self)

                let need = attrgroup_t(ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_FLAGS | ATTR_CMN_FILEID)
                if err != 0 || c & need != need {
                    fallback(namePtr, name)      // per-entry error: lstat just this one
                    continue
                }
                let objType = f.loadUnaligned(as: UInt32.self); f += 4
                let mtime = f.loadUnaligned(as: timespec.self); f += MemoryLayout<timespec>.size
                let flags = f.loadUnaligned(as: UInt32.self); f += 4
                let fileID = f.loadUnaligned(as: UInt64.self); f += 8

                if objType == VDIR.rawValue {
                    let d = ret.dirattr
                    var mnt: UInt32 = 0, alloc: Int64 = 0, logical: Int64 = 0
                    if d & attrgroup_t(ATTR_DIR_MOUNTSTATUS) != 0 { mnt = f.loadUnaligned(as: UInt32.self); f += 4 }
                    if d & attrgroup_t(ATTR_DIR_ALLOCSIZE) != 0 { alloc = f.loadUnaligned(as: Int64.self); f += 8 }
                    if d & attrgroup_t(ATTR_DIR_DATALENGTH) != 0 { logical = f.loadUnaligned(as: Int64.self); f += 8 }
                    // Never trigger automounts; other volumes only when asked to.
                    if mnt & UInt32(DIR_MNTSTATUS_TRIGGER) != 0 { continue }
                    if mnt & UInt32(DIR_MNTSTATUS_MNTPOINT) != 0 && !cross { continue }
                    addDir(name, alloc: alloc, logical: logical, mtime: mtime, flags: flags)
                } else {
                    let fa = ret.fileattr
                    // Some file systems omit sizes in bulk listings: count them via lstat instead of as 0.
                    let sizes = attrgroup_t(ATTR_FILE_ALLOCSIZE | ATTR_FILE_DATALENGTH)
                    if fa & sizes != sizes { fallback(namePtr, name); continue }
                    var links: UInt32 = 1, alloc: Int64 = 0, logical: Int64 = 0
                    if fa & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0 { links = f.loadUnaligned(as: UInt32.self); f += 4 }
                    if fa & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0 { alloc = f.loadUnaligned(as: Int64.self); f += 8 }
                    if fa & attrgroup_t(ATTR_FILE_DATALENGTH) != 0 { logical = f.loadUnaligned(as: Int64.self); f += 8 }
                    addFile(name, alloc: alloc, logical: logical, mtime: mtime,
                            hardlinked: links > 1 && objType == VREG.rawValue, ino: fileID)
                }
            }
        }
        files.add(localFiles, ordering: .relaxed)
        bytes.add(localBytes, ordering: .relaxed)
        if depth <= 5 { lock.withLock { _currentPath = path } }
        return subdirs
    }
}

/// One directory waiting to be (or being) scanned.
private final class DirJob: @unchecked Sendable {
    let node: Node
    let path: String
    let depth: Int
    let parent: DirJob?
    let done: DispatchSemaphore?
    /// 1 for the directory's own listing + 1 per subdirectory not yet finished.
    let pending = Atomic<Int>(1)
    var subJobs: [DirJob] = []
    var drop = false

    init(node: Node, path: String, depth: Int, parent: DirJob?, done: DispatchSemaphore?) {
        self.node = node; self.path = path; self.depth = depth; self.parent = parent; self.done = done
    }
}

/// (device, inode) pairs of multiply-linked files seen so far, sharded to keep lock contention low.
private final class HardlinkSet: @unchecked Sendable {
    private struct Key: Hashable { let dev: Int32; let ino: UInt64 }
    private final class Shard { let lock = NSLock(); var set = Set<Key>() }
    private let shards = (0..<64).map { _ in Shard() }

    /// Returns true the first time a (dev, ino) pair is seen.
    func insert(dev: Int32, ino: UInt64) -> Bool {
        let h = (ino &+ UInt64(UInt32(bitPattern: dev))) &* 0x9E37_79B9_7F4A_7C15
        let s = shards[Int(h >> 58)]
        s.lock.lock(); defer { s.lock.unlock() }
        return s.set.insert(Key(dev: dev, ino: ino)).inserted
    }
}

extension Date {
    init(timespec t: timespec) {
        self.init(timeIntervalSince1970: TimeInterval(t.tv_sec) + TimeInterval(t.tv_nsec) / 1e9)
    }
}
