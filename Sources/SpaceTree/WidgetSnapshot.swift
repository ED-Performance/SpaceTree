import Foundation

// Shared between the app and the widget extension (compiled into both).
// The app writes ~/Library/Application Support/SpaceTree/widget.json; the sandboxed widget may
// read exactly that folder (temporary-exception entitlement), nothing else.

enum WidgetPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case overview, freeSpace, largest, types
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: String(localized: "Overview")
        case .freeSpace: String(localized: "Free Space")
        case .largest: String(localized: "Largest Items")
        case .types: String(localized: "File Types")
        }
    }
    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .freeSpace: "internaldrive"
        case .largest: "list.number"
        case .types: "chart.pie"
        }
    }
}

struct WidgetSnapshot: Codable, Sendable {
    struct Item: Codable, Sendable, Hashable { var name: String; var bytes: Int64; var isFolder: Bool; var category: String }
    struct TypeShare: Codable, Sendable, Hashable { var category: String; var bytes: Int64 }

    var preset: WidgetPreset = .overview
    var volumeName = "Macintosh HD"
    var volumeTotal: Int64 = 0
    var volumeAvailable: Int64 = 0
    var volumePurgeable: Int64 = 0
    var analysisName: String?
    var analysisDate: Date?
    var analysisBytes: Int64 = 0
    var top: [Item] = []
    var types: [TypeShare] = []
    var binaryUnits: Bool? = nil

    /// Real home folder, also inside the widget's sandbox (where NSHomeDirectory() is the container).
    static var realHome: String {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir { return String(cString: dir) }
        return NSHomeDirectory()
    }
    static var fileURL: URL {
        URL(fileURLWithPath: realHome).appendingPathComponent("Library/Application Support/SpaceTree/widget.json")
    }

    static func load() -> WidgetSnapshot? {
        guard let d = try? Data(contentsOf: fileURL) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(WidgetSnapshot.self, from: d)
    }

    func save() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let d = try? enc.encode(self) else { return }
        try? FileManager.default.createDirectory(at: Self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: Self.fileURL, options: .atomic)
    }

    /// Live numbers for the startup disk (allowed in the sandbox); falls back to the saved ones.
    mutating func refreshStartupVolume() {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey, .volumeLocalizedNameKey]
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let total = v.volumeTotalCapacity, total > 0 else { return }
        volumeTotal = Int64(total)
        volumeAvailable = Int64(v.volumeAvailableCapacity ?? 0)
        volumePurgeable = max(0, (v.volumeAvailableCapacityForImportantUsage ?? 0) - volumeAvailable)
        if let n = v.volumeLocalizedName { volumeName = n }
    }

    var used: Int64 { max(0, volumeTotal - volumeAvailable) }
    var usedFraction: Double { volumeTotal > 0 ? Double(used) / Double(volumeTotal) : 0 }

    static let demo = WidgetSnapshot(
        preset: .overview, volumeName: "Macintosh HD", volumeTotal: 494_000_000_000, volumeAvailable: 128_000_000_000,
        volumePurgeable: 9_800_000_000, analysisName: "Macintosh HD", analysisDate: Date().addingTimeInterval(-7200),
        analysisBytes: 303_000_000_000,
        top: [.init(name: "Users", bytes: 208_000_000_000, isFolder: true, category: "other"),
              .init(name: "Applications", bytes: 52_000_000_000, isFolder: true, category: "apps"),
              .init(name: "Library", bytes: 18_000_000_000, isFolder: true, category: "system"),
              .init(name: "System", bytes: 7_400_000_000, isFolder: true, category: "system"),
              .init(name: "private", bytes: 7_300_000_000, isFolder: true, category: "system")],
        types: [.init(category: "video", bytes: 96_000_000_000), .init(category: "apps", bytes: 61_000_000_000),
                .init(category: "images", bytes: 42_000_000_000), .init(category: "archives", bytes: 31_000_000_000),
                .init(category: "other", bytes: 28_000_000_000), .init(category: "code", bytes: 19_000_000_000)])
}

// Shared with the widget extension (built from this file).
extension Int64 {
    /// Addition that clamps instead of trapping: sparse files can claim sizes near Int64.max,
    /// and a few of them would overflow a folder's total.
    func satAdd(_ x: Int64) -> Int64 {
        let (r, o) = addingReportingOverflow(x)
        return o ? (x > 0 ? .max : .min) : r
    }
}

/// Byte counts for display. Binary mode shows IEC units (KiB, MiB, GiB…): ByteCountFormatter's
/// .binary style divides by 1024 but still labels the result KB, MB, GB.
func formatBytes(_ b: Int64, binary: Bool) -> String {
    guard binary else { return b.formatted(.byteCount(style: .file)) }
    let units = ["B", "KiB", "MiB", "GiB", "TiB", "PiB", "EiB"]
    var v = Double(b), i = 0
    while abs(v) >= 1024 && i < units.count - 1 { v /= 1024; i += 1 }
    var digits = i < 2 ? 0 : i == 2 ? 1 : 2
    // Rounding can reach 1024 (1,048,575 B → "1024 KiB"): move up a unit instead.
    let scale = pow(10, Double(digits))
    if abs((v * scale).rounded() / scale) >= 1024 && i < units.count - 1 { v /= 1024; i += 1; digits = i == 2 ? 1 : 2 }
    return v.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never)) + " " + units[i]
}
