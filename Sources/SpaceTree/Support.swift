import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Formatting

enum Units: String, CaseIterable, Identifiable {
    case decimal, binary
    var id: String { rawValue }
    var label: String { self == .decimal ? String(localized: "Decimal (like Finder, 1 KB = 1000 B)") : String(localized: "Binary (1 KiB = 1024 B)") }
}

enum Fmt {
    nonisolated(unsafe) static var units: Units = .decimal
    static func bytes(_ b: Int64) -> String {
        b.formatted(.byteCount(style: units == .decimal ? .file : .binary))
    }
    static func count(_ n: Int) -> String { n.formatted(.number) }
    static func percent(_ v: Double) -> String { v.formatted(.percent.precision(.fractionLength(v < 0.1 ? 1 : 0))) }
    static func date(_ d: Date) -> String {
        d == .distantPast ? "–" : d.formatted(date: .abbreviated, time: .shortened)
    }
}

// MARK: - File categories

enum Category: String, CaseIterable, Identifiable {
    case video, images, audio, archives, apps, code, documents, system, other
    var id: String { rawValue }

    /// Localized display name.
    var title: String {
        switch self {
        case .video: String(localized: "Videos")
        case .images: String(localized: "Images")
        case .audio: String(localized: "Audio")
        case .archives: String(localized: "Archives & Disk Images")
        case .apps: String(localized: "Apps")
        case .code: String(localized: "Development")
        case .documents: String(localized: "Documents")
        case .system: String(localized: "System & Caches")
        case .other: String(localized: "Other")
        }
    }

    var color: Color {
        switch self {
        case .video: .purple
        case .images: .pink
        case .audio: .orange
        case .archives: .yellow
        case .apps: .cyan
        case .code: .green
        case .documents: .teal
        case .system: .gray
        case .other: .brown
        }
    }
    var symbol: String {
        switch self {
        case .video: "film"
        case .images: "photo"
        case .audio: "waveform"
        case .archives: "archivebox"
        case .apps: "app.badge"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .documents: "doc.text"
        case .system: "gearshape.2"
        case .other: "questionmark.square.dashed"
        }
    }

    private static let map: [String: Category] = {
        var m: [String: Category] = [:]
        func add(_ c: Category, _ exts: String) { for e in exts.split(separator: " ") { m[String(e)] = c } }
        add(.video, "mp4 mov m4v mkv avi wmv flv webm mts m2ts mpg mpeg 3gp prores braw r3d")
        add(.images, "jpg jpeg png heic heif gif tiff tif bmp webp raw cr2 cr3 nef arw dng psd psb svg ai eps sketch fig afphoto afdesign xcf")
        add(.audio, "mp3 m4a aac wav aiff aif flac alac ogg opus caf mid midi logicx band")
        add(.archives, "zip rar 7z tar gz tgz bz2 xz zst dmg iso img pkg sparseimage sparsebundle xip ipsw")
        add(.apps, "app framework bundle plugin appex kext dylib")
        add(.code, "swift m h c cpp hpp js ts tsx jsx json py rb go rs java kt php html css scss vue astro sql sh yml yaml toml lock map o a xcodeproj xcworkspace xcarchive dsym pack idx")
        add(.documents, "pdf doc docx xls xlsx ppt pptx pages numbers key txt md rtf rtfd csv epub odt ods")
        add(.system, "log cache db sqlite sqlite3 db-wal db-shm plist tmp vmem sleepimage dat bin")
        return m
    }()

    static func of(_ n: Node, inCache: Bool = false) -> Category {
        let e = n.ext
        if let c = map[e] { return c }
        if n.isDirectory && n.isPackage { return .apps }
        return inCache || isCacheDir(n.parent) ? .system : .other
    }

    static func isCacheName(_ name: String) -> Bool {
        name.range(of: "cache", options: .caseInsensitive) != nil || name == "tmp" || name == "Logs" || name == "DerivedData"
    }
    private static func isCacheDir(_ n: Node?) -> Bool {
        var a = n; var depth = 0
        while let x = a, depth < 6 { if isCacheName(x.name) { return true }; a = x.parent; depth += 1 }
        return false
    }

    /// Category holding the most bytes below a folder (cached on the node).
    static func dominant(_ n: Node) -> Category {
        guard n.isDirectory, !n.isPackage else { return of(n) }
        if let c = n.dominantCache { return c }
        var bytes: [Category: Int64] = [:]
        var budget = 20_000   // children are size-sorted, so the sample covers most bytes
        func walk(_ x: Node, _ cache: Bool) {
            for c in x.children {
                budget -= 1
                if budget < 0 { return }
                if c.isDirectory && !c.isPackage { walk(c, cache || isCacheName(c.name)) }
                else { bytes[of(c, inCache: cache), default: 0] += c.displaySize }
            }
        }
        walk(n, isCacheName(n.name) || isCacheDir(n.parent))
        let c = bytes.max { $0.value < $1.value }?.key ?? .other
        n.dominantCache = c
        return c
    }
}

// MARK: - Junk heuristics

enum Junk {
    static let hints: [String: String] = [
        "DerivedData": String(localized: "Xcode build cache — rebuilt on the next build."),
        "node_modules": String(localized: "npm dependencies — restore them with npm install."),
        "Caches": String(localized: "Caches — apps recreate them when needed."),
        ".Trash": String(localized: "Trash — empty it to free the space."),
        "Pods": String(localized: "CocoaPods — restore them with pod install."),
        "__pycache__": String(localized: "Python bytecode — recreated automatically."),
        ".gradle": String(localized: "Gradle cache — gets recreated."),
        ".npm": String(localized: "npm cache — safe to clear."),
        "Archives": String(localized: "Xcode archives — old builds can usually go."),
        "iOS DeviceSupport": String(localized: "Debug symbols for old iOS versions — usually not needed."),
    ]
    static func hint(for n: Node) -> String? { n.isDirectory ? hints[n.name] : nil }
}

// MARK: - Icons (main thread, cached)

@MainActor
enum Icons {
    private static var byExt: [String: NSImage] = [:]
    private static var byPath: [String: NSImage] = [:]
    private static let folder = NSWorkspace.shared.icon(for: .folder)

    static func image(for n: Node) -> NSImage {
        if n.isPackage || n.parent == nil {
            let p = n.path
            if let i = byPath[p] { return i }
            let i = NSWorkspace.shared.icon(forFile: p)
            byPath[p] = i
            return i
        }
        if n.isDirectory { return folder }
        let e = n.ext
        if let i = byExt[e] { return i }
        let i = NSWorkspace.shared.icon(for: UTType(filenameExtension: e) ?? .data)
        byExt[e] = i
        return i
    }
}

struct NodeIcon: View {
    let node: Node
    var size: CGFloat = 16
    var body: some View {
        Image(nsImage: Icons.image(for: node)).resizable().interpolation(.high)
            .frame(width: size, height: size)
    }
}

// MARK: - Volumes

struct VolumeInfo: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let total: Int64
    let available: Int64
    let availableImportant: Int64
    let isInternal: Bool
    let isRemovable: Bool
    let isNetwork: Bool
    var id: URL { url }
    static func == (a: VolumeInfo, b: VolumeInfo) -> Bool { a.url == b.url }
    func hash(into h: inout Hasher) { h.combine(url) }
    var isRoot: Bool { url.path == "/" }
    var used: Int64 { max(0, total - available) }
    var purgeable: Int64 { max(0, availableImportant - available) }
    /// What we actually walk: on the boot volume that's the Data volume (firmlinks!).
    var scanPath: String {
        isRoot && FileManager.default.fileExists(atPath: "/System/Volumes/Data") ? "/System/Volumes/Data" : url.path
    }
    var symbol: String {
        if isNetwork { return "server.rack" }
        if isRemovable || !isInternal { return "externaldrive.fill" }
        return "internaldrive.fill"
    }

    static func all() -> [VolumeInfo] {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                      .volumeAvailableCapacityForImportantUsageKey, .volumeIsInternalKey,
                                      .volumeIsRemovableKey, .volumeIsLocalKey, .volumeIsBrowsableKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { u in
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.volumeIsBrowsable ?? true,
                  let total = v.volumeTotalCapacity, total > 0 else { return nil }
            return VolumeInfo(url: u, name: v.volumeLocalizedName ?? u.lastPathComponent,
                              total: Int64(total), available: Int64(v.volumeAvailableCapacity ?? 0),
                              availableImportant: v.volumeAvailableCapacityForImportantUsage ?? Int64(v.volumeAvailableCapacity ?? 0),
                              isInternal: v.volumeIsInternal ?? false, isRemovable: v.volumeIsRemovable ?? false,
                              isNetwork: !(v.volumeIsLocal ?? true))
        }
        .sorted { ($0.isRoot ? 0 : 1, $0.name) < ($1.isRoot ? 0 : 1, $1.name) }
    }
}

struct Place: Identifiable, Hashable {
    let name: String
    let symbol: String
    let path: String
    var id: String { path }

    static var all: [Place] {
        let h = NSHomeDirectory()
        let list: [Place] = [
            Place(name: String(localized: "Home"), symbol: "house", path: h),
            Place(name: String(localized: "Desktop"), symbol: "menubar.dock.rectangle", path: h + "/Desktop"),
            Place(name: String(localized: "Documents"), symbol: "doc", path: h + "/Documents"),
            Place(name: String(localized: "Downloads"), symbol: "arrow.down.circle", path: h + "/Downloads"),
            Place(name: String(localized: "Applications"), symbol: "square.grid.3x3", path: "/Applications"),
            Place(name: String(localized: "Library"), symbol: "building.columns", path: h + "/Library"),
            Place(name: String(localized: "Developer"), symbol: "hammer", path: h + "/Developer"),
        ]
        return list.filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}

extension Node {
    /// Folders use the accent color, files their category color.
    var barColor: Color { isDirectory && !isPackage ? .accentColor : Category.of(self).color }
}
