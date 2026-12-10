import AppKit
import Synchronization
import SwiftUI
import TipKit
import WidgetKit

enum ViewMode: String, CaseIterable, Identifiable {
    case tree, treemap, largest, types
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tree: String(localized: "Tree")
        case .treemap: String(localized: "Treemap")
        case .largest: String(localized: "Largest Files")
        case .types: String(localized: "File Types")
        }
    }
    var symbol: String {
        switch self {
        case .tree: "list.bullet.indent"
        case .treemap: "square.grid.3x1.below.line.grid.1x2"
        case .largest: "arrow.down.square"
        case .types: "chart.pie"
        }
    }
}

enum SidebarItem: Hashable {
    case volume(VolumeInfo)
    case place(Place)
    case custom(String)
}

@MainActor @Observable
final class AppModel {
    // Scan state
    var root: Node?
    var rootVolume: VolumeInfo?
    var isScanning = false
    var scannedFiles = 0
    var scannedBytes: Int64 = 0
    var deniedCount = 0
    var currentPath = ""
    var scanStarted = Date()
    /// Whether the shown result was produced with Full Disk Access (then denied folders are SIP-protected).
    var scanHadFullDiskAccess = false
    var scanDuration: TimeInterval = 0
    /// When the shown result was produced (nil while scanning). Older results come from the cache.
    var resultDate: Date?
    var isLoadingCache = false
    /// The shown tree came from the cache, not from a scan in this session: it may be outdated.
    var resultFromCache = false
    /// True only for a scan that ran to the end without read errors (or a cache of one).
    /// Partial results are shown but never saved or sent to the widget.
    var resultIsComplete = false
    /// Volume UUID of the disk the shown tree was read from (from its saved analysis, or resolved
    /// at the first save after a scan). Re-saves reuse it instead of asking what is mounted now.
    @ObservationIgnored private var rootUUID: String?
    /// Bumped by every scan and cache load; late async results of an older request are dropped.
    private var generation = 0
    /// Set whenever code (not the user) changes `sidebarSelection`, so the sidebar's change handler doesn't open it again.
    var suppressSidebarOpen = false
    /// Extra sentence for the trash confirmation (why we ask).
    var pendingTrashNote: String?
    private var needsRefresh = false
    /// Bumped whenever the tree changes shape; views read it to refresh.
    var version = 0

    // Navigation
    var focus: Node?
    var back: [Node] = []
    var forward: [Node] = []
    var selection: Set<Node> = []
    var sidebarSelection: SidebarItem?
    var mode: ViewMode = .tree {
        didSet {
            if mode != oldValue { ViewModesTip().invalidate(reason: .actionPerformed) }
            if mode == .types { selection = [] }   // that view shows no selection: nothing may act on one
        }
    }
    /// Whether the main window is the key window (no Settings, sheet or Quick Look in front).
    var mainWindowIsKey = true
    /// Ticks once a minute so "analyzed 5 minutes ago" stays current.
    var clock = Date()
    var showInspector = true {
        didSet { InspectorTip().invalidate(reason: .actionPerformed) }
    }
    var searchText = ""
    var quickLookURL: URL?

    // Trash + undo
    /// `dev`/`ino` identify the item in the Trash, so undo never moves back something else.
    typealias Trashed = (node: Node, parent: Node, trashURL: URL, dev: dev_t, ino: ino_t)
    var lastTrashed: [Trashed] = []
    /// Ablage ("collector"): paths, so it survives rescans and cache reloads.
    var collected: [String] = [] { didSet { collectedSet = Set(collected) } }
    private(set) var collectedSet: Set<String> = []
    /// Root the collected paths belong to; a different root starts with an empty collector.
    private var collectedRoot: String?
    private func resetCollector(forRoot path: String) {
        if collectedRoot != path { collected = []; showShelfList = false }
        collectedRoot = path
    }
    var showShelfList = false
    var sortOrder = [KeyPathComparator(\Node.displaySize, order: .reverse)] {
        didSet { Node.sorter = ChildSorter(order: sortOrder); version += 1 }
    }
    var trashError: String?
    var pendingTrash: [Node] = []

    var volumes: [VolumeInfo] = []
    /// Cached analyses, newest first (sidebar "Recent").
    var recents: [ScanCache.Meta] = []
    var hasFullDiskAccess = FullDiskAccess.isGranted
    var focusSearch = false
    var snapshotCount: Int?
    private var scanner: Scanner?
    private var scanningPath = ""
    /// `scanningPath` resolved the way the scanner resolves it (symlinks, "/" as the Data volume).
    private var scanningBase = ""
    private var ticker: Timer?

    var selectedNode: Node? { selection.count == 1 ? selection.first : nil }
    /// Node shown in the inspector: selection, else current folder.
    var inspected: Node? { selectedNode ?? focus }

    /// The app's model, for the app delegate (quit handling).
    static weak var current: AppModel?

    init() {
        Self.current = self
        Scanner.disableDatalessMaterialization()
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.clock = Date() }
        }
        refreshVolumes()
        refreshRecents()
        applySettings()
        // `SpaceTree --scan <path> [--mode tree|treemap|largest|types]`
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--mode"), i + 1 < args.count, let m = ViewMode(rawValue: args[i + 1]) { mode = m }
        if let i = args.firstIndex(of: "--scan"), i + 1 < args.count {
            let raw = args[i + 1]
            DispatchQueue.main.async { [weak self] in
                guard let p = Self.scanArgument(raw, cwd: FileManager.default.currentDirectoryPath) else {
                    let name = (raw as NSString).lastPathComponent
                    self?.trashError = String(localized: "“\(name)” isn’t available any more. It may have been ejected, moved or renamed.")
                    return
                }
                self?.scan(path: p, name: FileManager.default.displayName(atPath: p), volume: nil)
            }
        } else {
            DispatchQueue.main.async { [weak self] in self?.restoreLast() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.hasFullDiskAccess = FullDiskAccess.isGranted
                self?.refreshVolumes()
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshVolumes() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshVolumes() }
        }
    }

    func applySettings() {
        let d = UserDefaults.standard
        Node.mode = SizeMode(rawValue: d.string(forKey: "sizeMode") ?? "") ?? .allocated
        Fmt.units = Units(rawValue: d.string(forKey: "units") ?? "") ?? .decimal
        Node.sorter = ChildSorter(order: sortOrder)
        version += 1
        // Units / size mode changed: the widget shows the same numbers as the app. Without an
        // analysis to export, the widget still gets the units.
        if ScanCache.isEnabled, root != nil, !isScanning, resultIsComplete {
            exportWidget()
        } else {
            let preset = WidgetPreset(rawValue: UserDefaults.standard.string(forKey: "widgetPreset") ?? "") ?? .overview
            Self.writeWidgetPreset(preset, binaryUnits: Fmt.units == .binary) {}
        }
    }

    // MARK: Scanning

    func open(_ item: SidebarItem) {
        switch item {
        case .volume(let v): show(path: v.scanPath, name: v.name, volume: v)
        case .place(let p): show(path: p.path, name: p.name, volume: nil)
        case .custom(let path): show(path: path, name: FileManager.default.displayName(atPath: path), volume: nil)
        }
    }

    /// Never rescans on its own: shows the current tree, else a cached result, else scans once.
    /// File-system lookups (realpath, cache index, existence) can stall on slow or network
    /// volumes, so they run off the main thread; the result is dropped if a newer request won.
    func show(path rawPath: String, name: String, volume: VolumeInfo?) {
        showRequest += 1
        let req = showRequest, gen = generation
        let useCache = ScanCache.isEnabled
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let path = Self.realPath(rawPath)
            var cached: ScanCache.Meta?
            if useCache, let meta = ScanCache.meta(covering: path),
               FileManager.default.fileExists(atPath: meta.path),
               meta.volumeUUID == nil || meta.volumeUUID == ScanCache.volumeUUID(of: meta.path) {   // same disk, not just same name
                cached = meta
            }
            DispatchQueue.main.async {
                guard let self, self.showRequest == req, self.generation == gen else { return }
                self.pendingFocus = nil          // an earlier pick inside the scan is superseded
                if let n = self.root?.find(path: self.mapped(path)) {
                    self.navigate(to: n)
                } else if self.isScanning, self.isInScan(path) {
                    self.pendingFocus = path     // not attached yet: go there once its subtree arrives
                } else if let cached, !(cached.path == self.root?.path && self.resultIsComplete) {
                    // (The saved analysis of the tree shown now, maybe with its save still queued,
                    // can't contain the folder either: scan it instead of reloading it from disk.)
                    self.loadCached(cached, focusPath: path, volume: volume)
                } else {
                    self.scan(path: path, name: name, volume: volume)
                }
            }
        }
    }
    private var showRequest = 0
    /// Folder the user picked inside the running scan before its subtree was attached.
    private var pendingFocus: String?

    private func isInScan(_ path: String) -> Bool {
        // Before the scan root arrives, compare with the resolved scan path (as Scanner.begin
        // resolves it): picks are resolved too, and the boot volume is scanned as its Data volume.
        Self.scan(base: root?.path ?? scanningBase, covers: path)
    }

    /// Whether a scan rooted at `base` (resolved) contains the resolved `path`.
    nonisolated static func scan(base: String, covers path: String) -> Bool {
        let p = base == "/System/Volumes/Data" && !path.hasPrefix(base) ? base + path : path
        // Other disks under /Volumes are never part of a scan of the boot volume.
        let onOtherDisk = { (q: String) in q == "/Volumes" || q.hasPrefix("/Volumes/") }
        if onOtherDisk(path) && !onOtherDisk(base) { return false }
        return p == base || p.hasPrefix(base == "/" ? "/" : base + "/")
    }

    /// `--scan <path>`: a relative path is taken from the working directory; only folders qualify.
    nonisolated static func scanArgument(_ raw: String, cwd: String) -> String? {
        var p = (raw as NSString).expandingTildeInPath
        if !p.hasPrefix("/") { p = (cwd as NSString).appendingPathComponent(p) }
        p = (p as NSString).standardizingPath
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue else { return nil }
        return p
    }

    nonisolated static func realPath(_ p: String) -> String {
        guard let r = realpath(p, nil) else { return p }
        defer { free(r) }
        return String(cString: r)
    }

    func loadCached(_ meta: ScanCache.Meta, focusPath: String?, volume: VolumeInfo?) {
        flushPendingSave()   // the tree about to be replaced still has unsaved trash/undo changes
        stop()
        pendingFocus = nil
        generation += 1
        let gen = generation
        isLoadingCache = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let node = ScanCache.load(meta)
            DispatchQueue.main.async {
                guard let self, self.generation == gen else {            // a newer scan/load won
                    if let node { Self.discard(node) }                      // deep trees: no recursive deinit
                    return
                }
                self.isLoadingCache = false
                guard let node else {
                    // Unreadable, damaged or cleared meanwhile: forget it and scan what was asked for.
                    Self.ioQueue.async { ScanCache.remove(meta); DispatchQueue.main.async { self.refreshRecents() } }
                    // Restoring on launch asked for nothing: show the empty state, never start a full scan.
                    guard let p = focusPath else { return }
                    self.scan(path: p, name: FileManager.default.displayName(atPath: p), volume: volume)
                    return
                }
                // The cached tree doesn't contain the requested folder: scan it instead of showing the parent.
                let target = focusPath.map { node.find(path: self.mapped($0, root: node)) }
                if let p = focusPath, (target ?? nil) == nil {
                    Self.discard(node)
                    self.scan(path: p, name: FileManager.default.displayName(atPath: p), volume: volume)
                    return
                }
                self.flushPendingSave()   // trash/undo in the old tree while this loaded: save it first
                self.resultFromCache = true
                self.resultIsComplete = true
                self.rootUUID = meta.volumeUUID
                if let old = self.root { Self.discard(old) }
                self.refreshVolumes()
                self.rootVolume = volume ?? self.volumes.first { $0.scanPath == meta.path }
                self.resetCollector(forRoot: meta.path)
                self.root = node; self.focus = node
                self.back = []; self.forward = []; self.selection = []; self.setLastTrashed([])
                self.scannedFiles = meta.files; self.scannedBytes = meta.bytes
                self.deniedCount = meta.denied; self.scanDuration = meta.duration
                self.scanHadFullDiskAccess = meta.hadFullDiskAccess ?? false
                self.resultDate = meta.date
                Node.sorter = ChildSorter(order: self.sortOrder)
                if let n = target ?? nil, n !== node { self.focus = n }
                UserDefaults.standard.set(meta.path, forKey: "lastRoot")
                self.exportWidget()
                self.version += 1
            }
        }
    }

    /// The user acted in the tree still shown while a cache load ran: that load must not replace it.
    private func cancelCacheLoad() {
        guard isLoadingCache else { return }
        generation += 1          // the load's result is discarded when it arrives
        isLoadingCache = false
    }

    /// On launch: reopen the last result instantly (no scan).
    func restoreLast() {
        guard ScanCache.isEnabled, root == nil, !isScanning,
              let p = UserDefaults.standard.string(forKey: "lastRoot") else { return }
        let gen = generation, req = showRequest
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let meta = ScanCache.allMetas().first(where: { $0.path == p }),
                  FileManager.default.fileExists(atPath: meta.path),
                  meta.volumeUUID == nil || meta.volumeUUID == ScanCache.volumeUUID(of: meta.path)   // same disk, not just same name
            else { return }
            DispatchQueue.main.async {
                // Anything the user opened meanwhile wins over the restored result.
                guard let self, self.generation == gen, self.showRequest == req,
                      self.root == nil, !self.isScanning else { return }
                self.loadCached(meta, focusPath: nil, volume: nil)
            }
        }
    }

    /// Hands a small summary of the current analysis to the widget and asks it to redraw.
    /// All cache/widget file writes run here, one after another; an older request never lands last.
    nonisolated static let ioQueue = DispatchQueue(label: "app.spacetree.io", qos: .utility)

    /// Frees a tree that is no longer shown. Queued saves and exports may still read it, and view
    /// walkers may still hold it: free it on the serial ioQueue (after those saves) under treeLock.
    nonisolated static func discard(_ old: Node) {
        ioQueue.async { ScanCache.compute { Node.treeLock.withLock { Node.releaseIteratively(old) } } }
    }
    /// Newest widget export; read on ioQueue (also while holding treeLock) without a main hop.
    private nonisolated let widgetLatest = Atomic<Int>(0)
    private var cacheRequest = 0
    /// Newest save request per analysed path: only a newer save of the same path supersedes one
    /// (a quick scan of another folder must not drop the pending save of a big volume).
    /// Readable on ioQueue without hopping to main.
    private nonisolated let cacheLatest = Mutex<[String: Int]>([:])

    func exportWidget() {
        // widget.json lists the top folders: with "Save Analyses" off, nothing is written to disk.
        guard ScanCache.isEnabled, let root, !isScanning, resultIsComplete else { return }
        let req = widgetLatest.add(1, ordering: .relaxed).newValue
        let binary = Fmt.units == .binary
        let name = root.name, date = resultDate ?? Date(), total = root.displaySize
        let top = root.children.sorted { $0.displaySize > $1.displaySize }.prefix(9).map {
            WidgetSnapshot.Item(name: $0.name, bytes: $0.displaySize, isFolder: $0.isDirectory && !$0.isPackage,
                                category: Category.of($0).rawValue)
        }
        Self.ioQueue.async { [weak self] in
            guard ScanCache.isEnabled else { return }         // turned off while this was queued
            // Checked again once the lock is ours: trash/undo may have queued a newer export meanwhile.
            let isStale = { self.map { $0.widgetLatest.load(ordering: .relaxed) != req } ?? false }
            guard !isStale(), let stats = ScanCache.compute({
                Node.treeLock.withLock { isStale() ? nil : AppModel.typeStatsLocked(in: root) }
            }) else { return }                                   // a newer export is queued
            let types = stats.prefix(8)
                .map { WidgetSnapshot.TypeShare(category: $0.category.rawValue, bytes: $0.bytes) }
            var s = WidgetSnapshot()
            // Read the preset now, so a choice made in Settings meanwhile isn't overwritten.
            s.preset = WidgetPreset(rawValue: UserDefaults.standard.string(forKey: "widgetPreset") ?? "") ?? .overview
            s.binaryUnits = binary
            s.analysisName = name; s.analysisDate = date; s.analysisBytes = total
            s.top = Array(top); s.types = types
            s.refreshStartupVolume()
            s.save(); ScanCache.step()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// "Save Analyses" turned back on: save the analysis shown now and hand it to the widget.
    func savingEnabled() { saveCache() }

    private func saveCache() {
        exportWidget()
        guard ScanCache.isEnabled, let root, !isScanning, resultIsComplete else { return }
        let meta = ScanCache.Meta(path: root.path, name: root.name, date: resultDate ?? Date(),
                                  volumeURL: rootVolume?.url.path, files: root.fileCount, bytes: root.allocated,
                                  denied: deniedCount, duration: scanDuration, hadFullDiskAccess: scanHadFullDiskAccess)
        cacheRequest += 1
        let req = cacheRequest, key = root.path, known = rootUUID, gen = generation
        cacheLatest.withLock { $0[key] = req }
        Self.ioQueue.async { [weak self] in
            guard ScanCache.isEnabled else { return }         // turned off while this was queued
            let isStale = { self.map { $0.cacheLatest.withLock({ $0[key] }) != req } ?? false }
            // A newer save of this path is queued (checked again once the lock is ours).
            guard !isStale(), let raw = ScanCache.compute({
                Node.treeLock.withLock { isStale() ? nil : ScanCache.serialize(root) }
            }) else { return }
            var m = meta
            // The folder is gone (ejected, deleted): nothing to save it for.
            guard FileManager.default.fileExists(atPath: m.path) else { return }
            ScanCache.step()
            // The disk the tree came from, not whatever is mounted there now. Resolving can stall
            // on slow volumes: never on main.
            m.volumeUUID = known ?? ScanCache.volumeUUID(of: m.path)
            ScanCache.step()
            if known == nil, let uuid = m.volumeUUID {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == gen, self.rootUUID == nil else { return }
                    self.rootUUID = uuid
                }
            }
            // Saving turned off or cleared meanwhile (clearing supersedes every queued save).
            guard ScanCache.isEnabled, !isStale() else { return }
            ScanCache.write(raw, meta: m)
            DispatchQueue.main.async { [weak self] in self?.refreshRecents() }
        }
    }

    /// Deletes the widget's copy of the analysis and, unless `widgetOnly`, all saved analyses.
    /// Runs on ioQueue behind any queued write, which is superseded first so it can't re-create them.
    /// The widget keeps its preset and units (only the analysis goes).
    func clearSavedData(widgetOnly: Bool = false, done: (@MainActor (Int64) -> Void)? = nil) {
        pendingSave?.cancel(); pendingSave = nil
        widgetLatest.add(1, ordering: .relaxed)
        if !widgetOnly { cacheLatest.withLock { $0.removeAll() } }
        let binary = Fmt.units == .binary
        Self.ioQueue.async { [weak self] in
            if !widgetOnly { ScanCache.clear() }
            var s = WidgetSnapshot()
            s.preset = WidgetPreset(rawValue: UserDefaults.standard.string(forKey: "widgetPreset") ?? "") ?? .overview
            s.binaryUnits = binary
            s.refreshStartupVolume()
            s.save()
            WidgetCenter.shared.reloadAllTimelines()
            let size = ScanCache.totalSize
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.refreshRecents()
                    done?(size)
                }
            }
        }
    }

    /// Writes the widget preset behind any queued export. With "Save Analyses" off, the file
    /// carries no analysis (top items, types), only the preset and the startup disk.
    nonisolated static func writeWidgetPreset(_ p: WidgetPreset, binaryUnits: Bool, done: @escaping @MainActor () -> Void) {
        ioQueue.async {
            var s = WidgetSnapshot.load() ?? WidgetSnapshot()
            s.preset = p
            s.binaryUnits = binaryUnits
            if !ScanCache.isEnabled {
                s.analysisName = nil; s.analysisDate = nil; s.analysisBytes = 0
                s.top = []; s.types = []
            }
            s.save()
            WidgetCenter.shared.reloadAllTimelines()
            DispatchQueue.main.async { MainActor.assumeIsolated { done() } }
        }
    }

    /// Trash/undo in quick succession: write cache and widget once, shortly after the last change
    /// (each save walks the whole tree under treeLock, which trash/undo on main also need).
    private var pendingSave: DispatchWorkItem?
    private func scheduleSave() {
        pendingSave?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.flushPendingSave() } }
        pendingSave = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
    }
    /// Queues a debounced save now (before the tree is replaced, or on quit).
    func flushPendingSave() {
        guard let w = pendingSave else { return }
        pendingSave = nil
        w.cancel()
        saveCache()
    }

    private func mapped(_ path: String) -> String { mapped(path, root: root) }

    private func mapped(_ path: String, root: Node?) -> String {
        guard let root, root.path == "/System/Volumes/Data", !path.hasPrefix(root.path) else { return path }
        return "/System/Volumes/Data" + path
    }

    func rescan() {
        guard let root else { return }
        scan(path: root.path, name: root.name, volume: rootVolume)
    }

    func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = false
        p.prompt = String(localized: "Analyze")
        p.message = String(localized: "Choose a folder or volume to analyze.")
        if p.runModal() == .OK, let u = p.url { openCustom(u.path) }
    }

    /// Selects a sidebar row from code and opens it. The flag tells the sidebar's change handler
    /// that this selection is already handled (only set when the value really changes, else it
    /// would swallow the next user selection).
    func select(_ item: SidebarItem, open shouldOpen: Bool = true) {
        if sidebarSelection != item { suppressSidebarOpen = true; sidebarSelection = item }
        if shouldOpen { open(item) }
    }

    /// A folder dropped on the window: one inside the current analysis (e.g. a row dragged from the
    /// table) is opened in place instead of rescanned, which would drop the analysis, undo and collector.
    func openDropped(_ path: String) {
        let real = Self.realPath(path)
        if let n = root?.find(path: mapped(real)), n.isDirectory { navigate(to: n); return }
        if isScanning, isInScan(real) { pendingFocus = real; return }   // as in show(): keep the scan running
        openCustom(path)
    }

    func openCustom(_ path: String) {
        select(.custom(path), open: false)
        scan(path: path, name: FileManager.default.displayName(atPath: path), volume: nil)
    }

    func scan(path: String, name: String, volume: VolumeInfo?) {
        // Same target already running (e.g. sidebar onChange + direct call): ignore.
        if isScanning && scanningPath == path { return }
        // Ejected drive or moved folder: keep what we have instead of replacing it with an empty tree.
        guard FileManager.default.fileExists(atPath: path) else {
            trashError = String(localized: "“\(name)” isn’t available any more. It may have been ejected, moved or renamed.")
            return
        }
        flushPendingSave()   // the tree about to be replaced still has unsaved trash/undo changes
        stop()
        pendingFocus = nil
        generation += 1
        isLoadingCache = false
        resultIsComplete = false
        resultFromCache = false
        rootUUID = nil
        scanningPath = path
        scanningBase = Self.realPath(path)
        if scanningBase == "/" && FileManager.default.fileExists(atPath: "/System/Volumes/Data") {
            scanningBase = "/System/Volumes/Data"
        }
        if let old = root { Self.discard(old) }  // free big trees off-main, after pending saves of it
        refreshVolumes()
        let s = Scanner()
        scanner = s
        rootVolume = volume.flatMap { v in volumes.first { $0.url == v.url } } ?? volume
        resetCollector(forRoot: Self.realPath(path))
        root = nil; focus = nil; back = []; forward = []; selection = []
        scannedFiles = 0; scannedBytes = 0; deniedCount = 0; currentPath = path
        resultDate = nil
        setLastTrashed([])
        isScanning = true
        scanStarted = Date()
        scanHadFullDiskAccess = FullDiskAccess.isGranted
        Node.sorter = ChildSorter(order: sortOrder)

        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        let opts = Scanner.Options(crossVolumes: UserDefaults.standard.bool(forKey: "crossVolumes"))

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let (root, subdirs) = s.begin(path: path, displayName: name, options: opts)
            DispatchQueue.main.async {
                guard let self, self.scanner === s else { return }
                self.root = root
                self.focus = root
                // A whole volume opened as a folder (Finder, drop, --scan): recognize it as that volume.
                if self.rootVolume == nil { self.rootVolume = self.volumes.first { $0.scanPath == root.path } }
                self.version += 1
            }
            // Biggest-first is unknown up front; scan concurrently, attach as each finishes.
            DispatchQueue.concurrentPerform(iterations: max(subdirs.count, 1)) { i in
                guard i < subdirs.count else { return }
                let (child, p) = subdirs[i]
                s.scanSubtree(child, path: p)
                DispatchQueue.main.async {
                    // Stopped or superseded: the subtree is dropped; free it without deep recursion.
                    guard let self, self.scanner === s else { Self.discard(child); return }
                    self.attachScanned(child, to: root)
                }
            }
            DispatchQueue.main.async {
                guard let self, self.scanner === s else { return }
                self.finish()
            }
        }
    }

    private func attachScanned(_ child: Node, to root: Node) {
        root.children.append(child)
        root.allocated = root.allocated.satAdd(child.allocated)
        root.logical = root.logical.satAdd(child.logical)
        root.fileCount += child.fileCount
        root.dirCount += child.dirCount + 1
        if child.modified > root.modified { root.modified = child.modified }
        needsRefresh = true      // sort + redraw coalesced in tick() (10 Hz)
        if let p = pendingFocus, let n = root.find(path: mapped(p)) {
            pendingFocus = nil
            if n !== focus { navigate(to: n) }
        }
    }

    private func tick() {
        guard let s = scanner else { return }
        scannedFiles = s.files.load(ordering: .relaxed)
        scannedBytes = s.bytes.load(ordering: .relaxed)
        deniedCount = s.denied.load(ordering: .relaxed)
        currentPath = s.currentPath
        if needsRefresh, let root {
            needsRefresh = false
            root.children.sort { $0.allocated > $1.allocated }
            version += 1
        }
    }

    private func finish() {
        tick()
        ticker?.invalidate(); ticker = nil
        isScanning = false
        // A pick the scan never attached (excluded like /usr or /dev, vanished): opened after the save below.
        let missed = pendingFocus.flatMap { p in root?.find(path: mapped(p)) == nil ? p : nil }
        pendingFocus = nil
        scanDuration = Date().timeIntervalSince(scanStarted)
        resultDate = Date()
        resultFromCache = false
        let failures = scanner?.failures.load(ordering: .relaxed) ?? 0
        resultIsComplete = failures == 0 && root.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        if !resultIsComplete {
            trashError = String(localized: "The scan couldn’t read everything (the disk may have been ejected or a network share dropped). This result is incomplete and won’t be saved.")
        }
        version += 1
        if let root, resultIsComplete { UserDefaults.standard.set(root.path, forKey: "lastRoot") }
        saveCache()
        // An incomplete result already shows its error: never announce it as a finished analysis.
        if resultIsComplete { Notifier.scanFinished(name: root?.name ?? "", size: root?.allocated ?? 0, duration: scanDuration) }
        // Don't swap the tree under work the user has started meanwhile (collected items, undoable trash).
        if let p = missed, collected.isEmpty, lastTrashed.isEmpty { show(path: p, name: FileManager.default.displayName(atPath: p), volume: nil) }
    }

    func stop() {
        guard isScanning else { return }
        scanner?.cancel()
        tick()
        scanner = nil          // late subtree callbacks and finish() are ignored from here on
        ticker?.invalidate(); ticker = nil
        isScanning = false
        resultIsComplete = false   // a stopped scan is partial: never cache it as a full analysis
        scanDuration = Date().timeIntervalSince(scanStarted)
        version += 1
    }

    // MARK: Navigation

    /// Every navigation supersedes a pending pick inside the running scan and a running cache load
    /// (a late load must not replace the tree the user is moving around in).
    func navigate(to n: Node) {
        // Views can briefly hold nodes of a replaced tree (treemap cells, search rows): never focus those.
        guard let root, n === root || n.isDescendant(of: root) else { return }
        pendingFocus = nil
        cancelCacheLoad()
        if n.isDirectory { DrillDownTip().invalidate(reason: .actionPerformed) }
        let target = n.isDirectory ? n : (n.parent ?? n)
        guard target !== focus else { selection = [n]; return }
        if let f = focus { back.append(f) }
        forward.removeAll()
        focus = target
        selection = n.isDirectory ? [] : [n]
    }
    func goBack() {
        guard let b = back.popLast() else { return }
        pendingFocus = nil
        cancelCacheLoad()
        if let f = focus { forward.append(f) }
        focus = b; selection = []
    }
    func goForward() {
        guard let f = forward.popLast() else { return }
        pendingFocus = nil
        cancelCacheLoad()
        if let c = focus { back.append(c) }
        focus = f; selection = []
    }
    func goUp() { if let p = focus?.parent { navigate(to: p) } }
    var canGoUp: Bool { focus?.parent != nil }

    // MARK: Actions

    func reveal(_ nodes: [Node]) {
        NSWorkspace.shared.activateFileViewerSelecting(nodes.map(\.url))
    }
    func openItem(_ n: Node) { NSWorkspace.shared.open(n.url) }
    func copyPath(_ nodes: [Node]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(nodes.map(\.path).joined(separator: "\n"), forType: .string)
    }
    func toggleQuickLook() {
        if quickLookURL != nil { quickLookURL = nil; return }
        quickLookURL = (selectedNode ?? selection.first)?.url
    }

    // MARK: Ablage

    var collectedNodes: [Node] {
        let _ = version
        let nodes = collected.compactMap { root?.find(path: mapped($0)) }
        let set = Set(nodes)
        return nodes.filter { n in !n.lineage.dropLast().contains { set.contains($0) } }
    }
    var collectedSize: Int64 { collectedNodes.sizeSum(\.displaySize) }
    func isCollected(_ n: Node) -> Bool { !collectedSet.isEmpty && collectedSet.contains(n.path) }

    func toggleCollect(_ nodes: [Node]) {
        let nodes = nodes.filter { $0.parent != nil }
        guard !nodes.isEmpty else { return }
        if nodes.allSatisfy(isCollected) {
            let paths = Set(nodes.map(\.path))
            collected.removeAll { paths.contains($0) }
        } else {
            for n in nodes where !isCollected(n) { collected.append(n.path) }
        }
        version += 1
    }
    func collect(paths: [String]) {
        // Store the node's own path (e.g. /System/Volumes/Data/…), not the one Finder handed us.
        for p in paths { if let n = root?.find(path: mapped(p)), !collected.contains(n.path) { collected.append(n.path) } }
        version += 1
    }
    func trashCollected() {
        let nodes = collectedNodes
        guard !nodes.isEmpty else { return }
        requestTrash(nodes, alwaysConfirm: true)
    }

    /// Entry point for ⌘⌫ / context menu. Asks first only if the user enabled it.
    func requestTrash(_ nodes: [Node], alwaysConfirm: Bool = false) {
        var nodes = nodes.filter { $0.parent != nil }
        // Hard stop for folders macOS or the user's account depend on.
        let blocked = nodes.filter { Self.isProtected($0.path) }
        if !blocked.isEmpty {
            nodes.removeAll { Self.isProtected($0.path) }
            let names = blocked.map(\.name).joined(separator: ", ")
            trashError = String(localized: "SpaceTree doesn’t move system or account folders to the Trash: \(names)")
        }
        guard !nodes.isEmpty else { return }
        let bytes = nodes.sizeSum(\.allocated)
        let items = nodes.reduce(0) { $0 + $1.itemCount + 1 }
        var note: String?
        if resultFromCache, let d = resultDate.map({ min($0, Date()) }) {
            note = String(localized: "This analysis is from \(d.formatted(.relative(presentation: .named))). Rescan (⌘R) if things may have changed.")
        } else if bytes > 10_000_000_000 || items > 10_000 {
            note = String(localized: "That’s a lot at once. You can undo this with ⌘Z.")
        }
        if alwaysConfirm || note != nil || UserDefaults.standard.bool(forKey: "confirmTrash") {
            pendingTrashNote = note
            pendingTrash = nodes
        } else {
            trash(nodes)
        }
    }

    /// Folders that must never be trashed from here: system locations, the user's own top-level
    /// folders, anything that contains the home folder, the Trash or SpaceTree itself.
    /// Home and app path are also checked in resolved form: the home folder may be a symlink.
    nonisolated static func isProtected(_ rawPath: String, home: String = NSHomeDirectory(),
                                        appPath: String = Bundle.main.bundlePath) -> Bool {
        let homes = Set([home, realPath(home)]), apps = Set([appPath, realPath(appPath)])
        return homes.contains { h in apps.contains { a in isProtected(rawPath, resolvedHome: h, appPath: a) } }
    }

    private nonisolated static func isProtected(_ rawPath: String, resolvedHome home: String, appPath: String) -> Bool {
        var p = rawPath
        if p.hasPrefix("/System/Volumes/Data/") { p = String(p.dropFirst("/System/Volumes/Data".count)) }
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        let system: Set<String> = ["/", "/Applications", "/System", "/Library", "/Users", "/Users/Shared", "/private",
                                   "/usr", "/bin", "/sbin", "/opt", "/Volumes", "/cores", "/dev", "/etc", "/var",
                                   "/tmp", "/System/Volumes", "/System/Volumes/Data"]
        let account = ["", "/Library", "/Desktop", "/Documents", "/Downloads", "/Movies", "/Music", "/Pictures",
                       "/Public", "/Applications", "/.Trash", "/.ssh",
                       // Library folders whose loss breaks the account (iCloud Drive, passwords, app data, mail)
                       "/Library/Mobile Documents", "/Library/CloudStorage", "/Library/Keychains",
                       "/Library/Application Support", "/Library/Containers", "/Library/Group Containers",
                       "/Library/Preferences", "/Library/Mail", "/Library/Messages", "/Library/Accounts",
                       "/Library/Calendars", "/Library/Safari", "/Library/LaunchAgents"].map { home + $0 }
        if system.contains(p) || account.contains(p) || p == appPath || p.hasPrefix(appPath + "/") { return true }
        // Their direct children are whole drives or app stores: iCloud Drive (com~apple~CloudDocs),
        // Dropbox/OneDrive, app sandboxes. Photos libraries hold the user's whole photo collection.
        let parent = (p as NSString).deletingLastPathComponent
        let containers = ["/Library/Mobile Documents", "/Library/CloudStorage", "/Library/Containers",
                          "/Library/Group Containers"].map { home + $0 }
        if containers.contains(parent) { return true }
        if parent == home + "/Pictures" && p.lowercased().hasSuffix(".photoslibrary") { return true }
        // Everything below /private (var, tmp, etc, including other apps' temporary folders) is the system's.
        if p.hasPrefix("/private/") { return true }
        let contains = { (inner: String) in inner.hasPrefix(p == "/" ? "/" : p + "/") }
        return contains(home) || contains(appPath)
    }

    func trash(_ nodes: [Node]) {
        pendingTrash = []
        guard let root else { return }
        let set = Set(nodes)
        // Never act on a node whose ancestor is trashed in the same batch, nor on anything
        // that is no longer part of the live tree or lacks an absolute path.
        let targets = nodes.filter { n in
            n.parent != nil && n.isDescendant(of: root) && n.path.hasPrefix("/")
                && !(n.lineage.dropLast().contains { set.contains($0) })
        }
        var batch: [Trashed] = []
        var notUndoable: [String] = []
        defer {
            if !notUndoable.isEmpty {
                let names = notUndoable.joined(separator: ", ")
                trashError = String(localized: "In the Trash, but can’t be restored with ⌘Z: \(names)")
            }
        }
        Node.treeLock.lock(); defer { Node.treeLock.unlock() }
        for n in targets {
            guard let parent = n.parent else { continue }
            // Make sure the thing on disk is still what the analysis saw (no swapped-in folder or file).
            var st = stat()
            let isDir: Bool? = lstat(n.path, &st) == 0 ? (st.st_mode & S_IFMT) == S_IFDIR : nil
            // Hard links carry their size on one link only, so their size can't be compared.
            let sizeChanged = !n.isDirectory && !n.isHardlink && Int64(st.st_size) != n.logical
            if isDir == nil || isDir != n.isDirectory || sizeChanged {
                trashError = String(localized: "“\(n.name)” changed since the analysis and was left alone. Rescan (⌘R) and try again.")
                continue
            }
            do {
                var out: NSURL?
                try FileManager.default.trashItem(at: n.url, resultingItemURL: &out)
                n.detach()
                if let q = quickLookURL?.path, q == n.path || q.hasPrefix(n.path + "/") { quickLookURL = nil }
                selection = selection.filter { !($0 === n || $0.isDescendant(of: n)) }
                if focus.map({ $0.isDescendant(of: n) || $0 === n }) ?? false { focus = parent }
                back.removeAll { $0 === n || $0.isDescendant(of: n) }
                forward.removeAll { $0 === n || $0.isDescendant(of: n) }
                // Moving to the Trash is a rename on the same volume: device and inode stay the same.
                if let out { batch.append((n, parent, out as URL, st.st_dev, st.st_ino)) } else { notUndoable.append(n.name) }
                collected.removeAll { $0 == n.path || $0.hasPrefix(n.path + "/") }
            } catch {
                trashError = String(localized: "“\(n.name)” couldn’t be moved to the Trash: \(error.localizedDescription)")
            }
        }
        if !batch.isEmpty { setLastTrashed(batch) }
        scheduleSave()
        Node.sorter = ChildSorter(order: sortOrder)
        refreshVolumes()
        version += 1
    }

    /// Replaces the undo list. Trashed subtrees that can't come back any more are detached and
    /// may be deep: free them off main without recursive deinit (restored ones are in the tree).
    private func setLastTrashed(_ new: [Trashed]) {
        let old = lastTrashed
        lastTrashed = new
        for t in old where t.node.parent == nil && !new.contains(where: { $0.node === t.node }) {
            Self.discard(t.node)
        }
    }

    var canUndoTrash: Bool { !lastTrashed.isEmpty }
    func undoTrash() {
        guard !lastTrashed.isEmpty else { return }
        Node.treeLock.lock(); defer { Node.treeLock.unlock() }
        var restored: Set<Node> = []
        var failed: [Trashed] = []
        for t in lastTrashed.reversed() {
            let dest = URL(fileURLWithPath: t.parent.path).appendingPathComponent(t.node.name)
            // The item in the Trash must still be the one we put there (not replaced or swapped).
            var st = stat()
            guard lstat(t.trashURL.path, &st) == 0, st.st_dev == t.dev, st.st_ino == t.ino else {
                trashError = String(localized: "“\(t.node.name)” wasn’t restored: The item in the Trash is no longer the one SpaceTree moved there.")
                continue
            }
            // Never overwrite: if something new took the name, leave the item in the Trash.
            if FileManager.default.fileExists(atPath: dest.path) {
                trashError = String(localized: "“\(t.node.name)” stays in the Trash: Something with the same name is now in its original location.")
                failed.append(t)   // can be retried with ⌘Z once the name is free again
                continue
            }
            do {
                try FileManager.default.moveItem(at: t.trashURL, to: dest)
                t.node.attach(to: t.parent)
                restored.insert(t.node)
            } catch {
                trashError = String(localized: "“\(t.node.name)” couldn’t be restored: \(error.localizedDescription)")
                failed.append(t)
            }
        }
        setLastTrashed(failed.reversed())
        selection = restored
        scheduleSave()
        Node.sorter = ChildSorter(order: sortOrder)
        refreshVolumes()
        version += 1
    }

    /// Counts local APFS snapshots of the boot volume (no admin rights needed to list).
    func loadSnapshotCount() {
        Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/tmutil")
            p.arguments = ["listlocalsnapshots", "/"]
            let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
            guard (try? p.run()) != nil else { return }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let n = String(decoding: data, as: UTF8.self).split(separator: "\n").filter { $0.contains("com.apple") }.count
            await MainActor.run { self.snapshotCount = n }
        }
    }

    /// Bumped per refresh: an older, slower refresh never overwrites a newer result.
    @ObservationIgnored private var recentsRequest = 0
    @ObservationIgnored private var volumesRequest = 0

    func refreshRecents() {
        recentsRequest += 1
        let req = recentsRequest
        Task.detached(priority: .utility) {
            ScanCache.pruneMissing()
            let m = ScanCache.allMetas().sorted { $0.date > $1.date }
            await MainActor.run { [weak self] in
                guard let self, self.recentsRequest == req else { return }
                self.recents = m
            }
        }
    }

    /// Volume metadata can stall on network mounts: never query it on the main thread.
    func refreshVolumes() {
        volumesRequest += 1
        let req = volumesRequest
        Task.detached(priority: .utility) {
            let v = VolumeInfo.all()
            await MainActor.run { [weak self] in
                guard let self, self.volumesRequest == req else { return }
                self.volumes = v
                if let r = self.rootVolume { self.rootVolume = v.first { $0.url == r.url } ?? r }
                // A whole volume restored before the volume list arrived (e.g. on launch).
                else if let p = self.root?.path { self.rootVolume = v.first { $0.scanPath == p } }
            }
        }
    }

    func openFullDiskAccessSettings() {
        SystemSettings.open("x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")
    }

    // MARK: Derived data (computed off the main thread)

    nonisolated static func largestFiles(in n: Node, limit: Int = 300) -> [Node] {
        Node.treeLock.lock(); defer { Node.treeLock.unlock() }
        var heap: [Node] = []
        heap.reserveCapacity(limit + 1)
        var minSize: Int64 = 0
        n.walk(()) { c, _ in
            if c.isDirectory && !c.isPackage { return (true, ()) }
            let s = c.displaySize
            if heap.count < limit || s > minSize {
                heap.append(c)
                if heap.count > limit * 2 {
                    heap.sort { $0.displaySize > $1.displaySize }
                    heap.removeLast(heap.count - limit)
                    minSize = heap.last?.displaySize ?? 0
                }
            }
            return (false, ())
        }
        heap.sort { $0.displaySize > $1.displaySize }
        return Array(heap.prefix(limit))
    }

    struct TypeStat: Identifiable { let category: Category; var bytes: Int64; var count: Int; var id: String { category.id } }

    nonisolated static func typeStats(in n: Node) -> [TypeStat] {
        Node.treeLock.withLock { typeStatsLocked(in: n) }
    }

    /// `typeStats` for callers that already hold `Node.treeLock`.
    nonisolated static func typeStatsLocked(in n: Node) -> [TypeStat] {
        var bytes: [Category: Int64] = [:], counts: [Category: Int] = [:]
        n.walk(Category.isCacheName(n.name)) { c, cache in
            if c.isDirectory && !c.isPackage { return (true, cache || Category.isCacheName(c.name)) }
            let cat = Category.of(c, inCache: cache)
            bytes[cat, default: 0] = bytes[cat, default: 0].satAdd(c.displaySize)
            counts[cat, default: 0] += c.isPackage ? 1 : c.fileCount
            return (false, cache)
        }
        return bytes.map { TypeStat(category: $0.key, bytes: $0.value, count: counts[$0.key] ?? 0) }
            .filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
    }

    nonisolated static func search(_ q: String, in n: Node, limit: Int = 500) -> [Node] {
        Node.treeLock.lock(); defer { Node.treeLock.unlock() }
        var out: [Node] = []
        n.walk(()) { c, _ in
            if c.name.localizedCaseInsensitiveContains(q) { out.append(c) }
            if out.count > limit * 4 {   // keep only the largest hits, bounded memory
                out.sort { $0.displaySize > $1.displaySize }
                out.removeLast(out.count - limit)
            }
            return (c.isDirectory, ())
        }
        out.sort { $0.displaySize > $1.displaySize }
        return Array(out.prefix(limit))
    }
}
