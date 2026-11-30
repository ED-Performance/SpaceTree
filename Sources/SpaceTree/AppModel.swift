import AppKit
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
    var scanDuration: TimeInterval = 0
    /// When the shown result was produced (nil while scanning). Older results come from the cache.
    var resultDate: Date?
    var isLoadingCache = false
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
        didSet { if mode != oldValue { ViewModesTip().invalidate(reason: .actionPerformed) } }
    }
    var showInspector = true {
        didSet { InspectorTip().invalidate(reason: .actionPerformed) }
    }
    var searchText = ""
    var quickLookURL: URL?

    // Trash + undo
    var lastTrashed: [(node: Node, parent: Node, trashURL: URL)] = []
    /// Ablage ("collector"): paths, so it survives rescans and cache reloads.
    var collected: [String] = [] { didSet { collectedSet = Set(collected) } }
    private(set) var collectedSet: Set<String> = []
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
    private var ticker: Timer?

    var selectedNode: Node? { selection.count == 1 ? selection.first : nil }
    /// Node shown in the inspector: selection, else current folder.
    var inspected: Node? { selectedNode ?? focus }

    init() {
        Scanner.disableDatalessMaterialization()
        refreshVolumes()
        refreshRecents()
        applySettings()
        // `SpaceTree --scan <path> [--mode tree|treemap|largest|types]`
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--mode"), i + 1 < args.count, let m = ViewMode(rawValue: args[i + 1]) { mode = m }
        if let i = args.firstIndex(of: "--scan"), i + 1 < args.count {
            let p = (args[i + 1] as NSString).expandingTildeInPath
            DispatchQueue.main.async { [weak self] in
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
        NotificationCenter.default.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshVolumes() }
        }
        NotificationCenter.default.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshVolumes() }
        }
    }

    func applySettings() {
        let d = UserDefaults.standard
        Node.mode = SizeMode(rawValue: d.string(forKey: "sizeMode") ?? "") ?? .allocated
        Fmt.units = Units(rawValue: d.string(forKey: "units") ?? "") ?? .decimal
        Node.sorter = ChildSorter(order: sortOrder)
        version += 1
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
    func show(path rawPath: String, name: String, volume: VolumeInfo?) {
        let path = Self.realPath(rawPath)
        if let n = root?.find(path: mapped(path)) {
            navigate(to: n)
            return
        }
        if ScanCache.isEnabled, let meta = ScanCache.meta(covering: path) {
            loadCached(meta, focusPath: path, volume: volume)
            return
        }
        scan(path: path, name: name, volume: volume)
    }

    nonisolated static func realPath(_ p: String) -> String {
        guard let r = realpath(p, nil) else { return p }
        defer { free(r) }
        return String(cString: r)
    }

    func loadCached(_ meta: ScanCache.Meta, focusPath: String?, volume: VolumeInfo?) {
        stop()
        isLoadingCache = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let node = ScanCache.load(meta)
            await MainActor.run {
                guard let self else { return }
                self.isLoadingCache = false
                guard let node else { self.scan(path: meta.path, name: meta.name, volume: volume); return }
                if let old = self.root { DispatchQueue.global(qos: .utility).async { _ = old } }
                self.refreshVolumes()
                self.rootVolume = volume ?? self.volumes.first { $0.scanPath == meta.path }
                self.root = node; self.focus = node
                self.back = []; self.forward = []; self.selection = []; self.lastTrashed = []
                self.scannedFiles = meta.files; self.scannedBytes = meta.bytes
                self.deniedCount = meta.denied; self.scanDuration = meta.duration
                self.resultDate = meta.date
                Node.sorter = ChildSorter(order: self.sortOrder)
                if let p = focusPath, let n = node.find(path: self.mapped(p)), n !== node { self.focus = n }
                UserDefaults.standard.set(meta.path, forKey: "lastRoot")
                self.exportWidget()
                self.version += 1
            }
        }
    }

    /// On launch: reopen the last result instantly (no scan).
    func restoreLast() {
        guard ScanCache.isEnabled, root == nil, !isScanning,
              let p = UserDefaults.standard.string(forKey: "lastRoot"),
              let meta = ScanCache.allMetas().first(where: { $0.path == p }) else { return }
        loadCached(meta, focusPath: nil, volume: nil)
    }

    /// Hands a small summary of the current analysis to the widget and asks it to redraw.
    func exportWidget() {
        guard let root, !isScanning else { return }
        let preset = WidgetPreset(rawValue: UserDefaults.standard.string(forKey: "widgetPreset") ?? "") ?? .overview
        let name = root.name, date = resultDate ?? Date(), total = root.displaySize
        let top = root.children.sorted { $0.displaySize > $1.displaySize }.prefix(9).map {
            WidgetSnapshot.Item(name: $0.name, bytes: $0.displaySize, isFolder: $0.isDirectory && !$0.isPackage,
                                category: Category.of($0).rawValue)
        }
        Task.detached(priority: .utility) {
            let types = AppModel.typeStats(in: root).prefix(8)
                .map { WidgetSnapshot.TypeShare(category: $0.category.rawValue, bytes: $0.bytes) }
            var s = WidgetSnapshot()
            s.preset = preset
            s.analysisName = name; s.analysisDate = date; s.analysisBytes = total
            s.top = Array(top); s.types = types
            s.refreshStartupVolume()
            s.save()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func saveCache() {
        exportWidget()
        guard ScanCache.isEnabled, let root, !isScanning else { return }
        let meta = ScanCache.Meta(path: root.path, name: root.name, date: resultDate ?? Date(),
                                  volumeURL: rootVolume?.url.path, files: root.fileCount, bytes: root.allocated,
                                  denied: deniedCount, duration: scanDuration)
        DispatchQueue.global(qos: .utility).async {
            let raw = Node.treeLock.withLock { ScanCache.serialize(root) }
            ScanCache.write(raw, meta: meta)
            DispatchQueue.main.async { [weak self] in self?.refreshRecents() }
        }
    }

    private func mapped(_ path: String) -> String {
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

    func openCustom(_ path: String) {
        sidebarSelection = .custom(path)
        scan(path: path, name: FileManager.default.displayName(atPath: path), volume: nil)
    }

    func scan(path: String, name: String, volume: VolumeInfo?) {
        // Same target already running (e.g. sidebar onChange + direct call): ignore.
        if isScanning && scanningPath == path { return }
        stop()
        scanningPath = path
        if let old = root { DispatchQueue.global(qos: .utility).async { _ = old } }  // free big trees off-main
        refreshVolumes()
        let s = Scanner()
        scanner = s
        rootVolume = volume.flatMap { v in volumes.first { $0.url == v.url } } ?? volume
        root = nil; focus = nil; back = []; forward = []; selection = []
        scannedFiles = 0; scannedBytes = 0; deniedCount = 0; currentPath = path
        resultDate = nil
        lastTrashed = []
        isScanning = true
        scanStarted = Date()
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
                self.version += 1
            }
            // Biggest-first is unknown up front; scan concurrently, attach as each finishes.
            DispatchQueue.concurrentPerform(iterations: max(subdirs.count, 1)) { i in
                guard i < subdirs.count else { return }
                let (child, p) = subdirs[i]
                s.scanSubtree(child, path: p)
                DispatchQueue.main.async {
                    guard let self, self.scanner === s else { return }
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
        root.allocated += child.allocated
        root.logical += child.logical
        root.fileCount += child.fileCount
        root.dirCount += child.dirCount + 1
        if child.modified > root.modified { root.modified = child.modified }
        needsRefresh = true      // sort + redraw coalesced in tick() (10 Hz)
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
        scanDuration = Date().timeIntervalSince(scanStarted)
        resultDate = Date()
        version += 1
        if let root { UserDefaults.standard.set(root.path, forKey: "lastRoot") }
        saveCache()
        Notifier.scanFinished(name: root?.name ?? "", size: root?.allocated ?? 0, duration: scanDuration)
    }

    func stop() {
        guard isScanning else { return }
        scanner?.cancel()
        tick()
        scanner = nil          // late subtree callbacks and finish() are ignored from here on
        ticker?.invalidate(); ticker = nil
        isScanning = false
        scanDuration = Date().timeIntervalSince(scanStarted)
        version += 1
    }

    // MARK: Navigation

    func navigate(to n: Node) {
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
        if let f = focus { forward.append(f) }
        focus = b; selection = []
    }
    func goForward() {
        guard let f = forward.popLast() else { return }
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
    var collectedSize: Int64 { collectedNodes.reduce(0) { $0 + $1.displaySize } }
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
        for p in paths where !collected.contains(p) && root?.find(path: mapped(p)) != nil { collected.append(p) }
        version += 1
    }
    func trashCollected() {
        let nodes = collectedNodes
        guard !nodes.isEmpty else { return }
        requestTrash(nodes, alwaysConfirm: true)
    }

    /// Entry point for ⌘⌫ / context menu. Asks first only if the user enabled it.
    func requestTrash(_ nodes: [Node], alwaysConfirm: Bool = false) {
        let nodes = nodes.filter { $0.parent != nil }
        guard !nodes.isEmpty else { return }
        if alwaysConfirm || UserDefaults.standard.bool(forKey: "confirmTrash") {
            pendingTrash = nodes
        } else {
            trash(nodes)
        }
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
        var batch: [(node: Node, parent: Node, trashURL: URL)] = []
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
            do {
                var out: NSURL?
                try FileManager.default.trashItem(at: n.url, resultingItemURL: &out)
                n.detach()
                selection = selection.filter { !($0 === n || $0.isDescendant(of: n)) }
                if focus.map({ $0.isDescendant(of: n) || $0 === n }) ?? false { focus = parent }
                back.removeAll { $0 === n || $0.isDescendant(of: n) }
                forward.removeAll { $0 === n || $0.isDescendant(of: n) }
                if let out { batch.append((n, parent, out as URL)) } else { notUndoable.append(n.name) }
                collected.removeAll { $0 == n.path || $0.hasPrefix(n.path + "/") }
            } catch {
                trashError = String(localized: "“\(n.name)” couldn’t be moved to the Trash: \(error.localizedDescription)")
            }
        }
        if !batch.isEmpty { lastTrashed = batch }
        saveCache()
        Node.sorter = ChildSorter(order: sortOrder)
        refreshVolumes()
        version += 1
    }

    var canUndoTrash: Bool { !lastTrashed.isEmpty }
    func undoTrash() {
        guard !lastTrashed.isEmpty else { return }
        Node.treeLock.lock(); defer { Node.treeLock.unlock() }
        var restored: Set<Node> = []
        for t in lastTrashed.reversed() {
            let dest = URL(fileURLWithPath: t.parent.path).appendingPathComponent(t.node.name)
            // Never overwrite: if something new took the name, leave the item in the Trash.
            if FileManager.default.fileExists(atPath: dest.path) {
                trashError = String(localized: "“\(t.node.name)” stays in the Trash: Something with the same name is now in its original location.")
                continue
            }
            do {
                try FileManager.default.moveItem(at: t.trashURL, to: dest)
                t.node.attach(to: t.parent)
                restored.insert(t.node)
            } catch {
                trashError = String(localized: "“\(t.node.name)” couldn’t be restored: \(error.localizedDescription)")
            }
        }
        lastTrashed = []
        selection = restored
        saveCache()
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

    func refreshRecents() {
        Task.detached(priority: .utility) {
            let m = ScanCache.allMetas().sorted { $0.date > $1.date }
            await MainActor.run { [weak self] in self?.recents = m }
        }
    }

    /// Volume metadata can stall on network mounts: never query it on the main thread.
    func refreshVolumes() {
        Task.detached(priority: .utility) {
            let v = VolumeInfo.all()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.volumes = v
                if let r = self.rootVolume { self.rootVolume = v.first { $0.url == r.url } ?? r }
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
        func walk(_ x: Node) {
            if Task.isCancelled { return }
            for c in x.children {
                if c.isDirectory && !c.isPackage { walk(c); continue }
                let s = c.displaySize
                if heap.count < limit || s > minSize {
                    heap.append(c)
                    if heap.count > limit * 2 {
                        heap.sort { $0.displaySize > $1.displaySize }
                        heap.removeLast(heap.count - limit)
                        minSize = heap.last?.displaySize ?? 0
                    }
                }
            }
        }
        walk(n)
        heap.sort { $0.displaySize > $1.displaySize }
        return Array(heap.prefix(limit))
    }

    struct TypeStat: Identifiable { let category: Category; var bytes: Int64; var count: Int; var id: String { category.id } }

    nonisolated static func typeStats(in n: Node) -> [TypeStat] {
        Node.treeLock.lock(); defer { Node.treeLock.unlock() }
        var bytes: [Category: Int64] = [:], counts: [Category: Int] = [:]
        func walk(_ x: Node, _ cache: Bool) {
            if Task.isCancelled { return }
            for c in x.children {
                if c.isDirectory && !c.isPackage { walk(c, cache || Category.isCacheName(c.name)); continue }
                let cat = Category.of(c, inCache: cache)
                bytes[cat, default: 0] += c.displaySize
                counts[cat, default: 0] += c.isPackage ? 1 : c.fileCount
            }
        }
        walk(n, Category.isCacheName(n.name))
        return bytes.map { TypeStat(category: $0.key, bytes: $0.value, count: counts[$0.key] ?? 0) }
            .filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
    }

    nonisolated static func search(_ q: String, in n: Node, limit: Int = 500) -> [Node] {
        Node.treeLock.lock(); defer { Node.treeLock.unlock() }
        var out: [Node] = []
        func walk(_ x: Node) {
            if Task.isCancelled { return }
            for c in x.children {
                if c.name.localizedCaseInsensitiveContains(q) { out.append(c) }
                if out.count > limit * 4 {   // keep only the largest hits, bounded memory
                    out.sort { $0.displaySize > $1.displaySize }
                    out.removeLast(out.count - limit)
                }
                if c.isDirectory { walk(c) }
            }
        }
        walk(n)
        out.sort { $0.displaySize > $1.displaySize }
        return Array(out.prefix(limit))
    }
}
