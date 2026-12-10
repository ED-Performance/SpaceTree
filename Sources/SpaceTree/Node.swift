import Foundation

/// One file or folder in a scanned tree. Built on a background thread, then treated as
/// read-mostly on the main thread (mutations only via `AppModel` on main).
final class Node: Identifiable, Hashable, @unchecked Sendable {
    let name: String
    weak var parent: Node?
    let isDirectory: Bool
    let isPackage: Bool
    var children: [Node] = []

    /// Bytes actually allocated on disk (st_blocks * 512), hardlinks counted once.
    var allocated: Int64 = 0
    /// Logical file size (st_size).
    var logical: Int64 = 0
    var fileCount: Int = 0
    var dirCount: Int = 0
    var modified: Date = .distantPast
    var accessDenied = false
    /// A file with more than one hard link (sizes are counted once, on the first link seen).
    var isHardlink = false
    var dominantCache: Category?
    /// Size mode `dominantCache` was computed in (switching "Show Size As" invalidates it).
    var dominantCacheMode: SizeMode?

    /// Root node keeps its absolute path; others derive it from the parent chain.
    private var rootPath: String?

    init(name: String, parent: Node?, isDirectory: Bool, isPackage: Bool = false, rootPath: String? = nil) {
        self.name = name
        self.parent = parent
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.rootPath = rootPath
    }

    var id: Node { self }
    static func == (a: Node, b: Node) -> Bool { a === b }
    func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) }

    var path: String {
        if let rootPath { return rootPath }
        guard let parent else { return name }
        let p = parent.path
        return p == "/" ? "/" + name : p + "/" + name
    }
    var url: URL { URL(fileURLWithPath: path, isDirectory: isDirectory) }
    var ext: String { isDirectory && !isPackage ? "" : (name as NSString).pathExtension.lowercased() }

    func size(_ mode: SizeMode) -> Int64 { mode == .allocated ? allocated : logical }
    /// Size in the user's chosen mode (used by table columns and sorting).
    var displaySize: Int64 { Node.mode == .allocated ? allocated : logical }
    var share: Double {
        guard let p = parent else { return 1 }
        guard p.displaySize > 0 else { return 0 }   // empty parent: no meaningful share
        return Double(displaySize) / Double(p.displaySize)
    }
    var itemCount: Int { fileCount + dirCount }
    nonisolated(unsafe) static var mode: SizeMode = .allocated

    /// Children for the outline table. `nil` for leaves so no disclosure triangle is drawn.
    var outlineChildren: [Node]? {
        guard isDirectory, !children.isEmpty else { return nil }
        return Node.sorter.map { s in s.sorted(self) } ?? children
    }

    /// Ancestors from root to self.
    var lineage: [Node] {
        var out: [Node] = []
        var n: Node? = self
        while let c = n { out.append(c); n = c.parent }
        return out.reversed()
    }

    func isDescendant(of other: Node) -> Bool {
        var n: Node? = self
        while let c = n { if c === other { return true }; n = c.parent }
        return false
    }

    /// Iterative depth-first walk over all descendants (deep trees must not overflow thread stacks).
    /// `body` gets each child with the state inherited from its parent and says whether to descend.
    func walk<State>(_ initial: State, _ body: (Node, State) -> (descend: Bool, state: State)) {
        var stack: [(Node, State)] = [(self, initial)]
        while let (n, st) = stack.popLast() {
            if Task.isCancelled { return }
            var next: [(Node, State)] = []
            for c in n.children {
                let r = body(c, st)
                if r.descend { next.append((c, r.state)) }
            }
            stack.append(contentsOf: next.reversed())   // keep size order (largest first)
        }
    }

    /// Serialises background walks (largest files, types, search) against trash/undo mutations.
    static let treeLock = NSLock()

    private func invalidateAncestors() {
        var a: Node? = parent
        while let n = a { n.dominantCache = nil; a = n.parent }
    }

    /// Frees a tree without deep recursive deinit chains.
    static func releaseIteratively(_ root: Node) {
        var stack = [root]
        while let n = stack.popLast() {
            stack.append(contentsOf: n.children)
            n.children = []
        }
    }

    /// Re-insert a previously detached node (undo of "move to trash").
    func attach(to p: Node) {
        rootPath = nil
        parent = p
        invalidateAncestors()
        p.children.append(self)
        p.children.sort { $0.allocated > $1.allocated }
        var a: Node? = p
        while let n = a {
            n.allocated = n.allocated.satAdd(allocated)
            n.logical = n.logical.satAdd(logical)
            n.fileCount += fileCount
            n.dirCount += dirCount + (isDirectory ? 1 : 0)
            a = n.parent
        }
    }

    func find(path target: String) -> Node? {
        let base = self.path
        guard target == base || target.hasPrefix(base == "/" ? "/" : base + "/") else { return nil }
        if target == base { return self }
        let rest = target.dropFirst(base == "/" ? 1 : base.count + 1)
        var n = self
        for comp in rest.split(separator: "/") {
            guard let c = n.children.first(where: { $0.name == comp }) else { return nil }
            n = c
        }
        return n
    }

    /// Remove from the tree and subtract the totals from all ancestors.
    func detach() {
        guard let p = parent else { return }
        rootPath = path          // keep absolute paths valid for the detached subtree
        invalidateAncestors()
        p.children.removeAll { $0 === self }
        var a: Node? = p
        while let n = a {
            // A total clamped at .max (absurd sparse files) can't be subtracted from: rebuild it from the
            // children (bottom-up, so they are final). Otherwise never let it drop below zero.
            n.allocated = n.allocated == .max ? n.children.sizeSum(\.allocated) : max(0, n.allocated - allocated)
            n.logical = n.logical == .max ? n.children.sizeSum(\.logical) : max(0, n.logical - logical)
            n.fileCount -= fileCount
            n.dirCount -= dirCount + (isDirectory ? 1 : 0)
            a = n.parent
        }
        parent = nil
    }

    // MARK: Table sorting (column sort applied lazily per node, cached by generation)
    nonisolated(unsafe) static var sorter: ChildSorter?
}

extension Sequence where Element == Node {
    /// Saturating sum of a size of each node.
    func sizeSum(_ size: (Node) -> Int64) -> Int64 { reduce(Int64(0)) { $0.satAdd(size($1)) } }
}

enum SizeMode: String, CaseIterable, Identifiable {
    case allocated, logical
    var id: String { rawValue }
    var label: String { self == .allocated ? String(localized: "On Disk") : String(localized: "Logical Size") }
}

/// Caches sorted child arrays for a given sort order.
final class ChildSorter: @unchecked Sendable {
    let order: [KeyPathComparator<Node>]
    private var cache: [ObjectIdentifier: [Node]] = [:]
    init(order: [KeyPathComparator<Node>]) { self.order = order }
    func sorted(_ n: Node) -> [Node] {
        let k = ObjectIdentifier(n)
        if let c = cache[k], c.count == n.children.count { return c }
        let s = n.children.sorted(using: order)
        cache[k] = s
        return s
    }
}
