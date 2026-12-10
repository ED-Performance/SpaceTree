import Charts
import SwiftUI

/// Flat list of nodes (largest files, search results).
struct FlatNodeTable: View {
    @Environment(AppModel.self) private var model
    let nodes: [Node]
    let focus: Node

    var body: some View {
        @Bindable var model = model
        let _ = model.version
        Table(nodes, selection: $model.selection) {
            TableColumn("Name") { n in NameCell(node: n, collected: model.isCollected(n)) }.width(min: 200, ideal: 300)
            TableColumn("Size") { n in
                Text(Fmt.bytes(n.displaySize)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 80, ideal: 90, max: 120)
            TableColumn("Location") { n in
                Text(relativePath(n)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            .width(min: 160, ideal: 320)
            TableColumn("Modified") { n in Text(Fmt.date(n.modified)).foregroundStyle(.secondary) }
                .width(min: 110, ideal: 150, max: 190)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .nodeContextMenu()
        .onKeyPress(.space) { model.toggleQuickLook(); return .handled }
    }

    private func relativePath(_ n: Node) -> String {
        guard let p = n.parent else { return "" }
        let full = p.path, base = focus.path
        if full == base { return focus.name }
        return full.hasPrefix(base + "/") ? focus.name + "/" + full.dropFirst(base.count + 1) : full
    }
}

struct LargestFilesView: View {
    @Environment(AppModel.self) private var model
    let focus: Node
    @State private var nodes: [Node]?

    var body: some View {
        Group {
            if let nodes { FlatNodeTable(nodes: nodes, focus: focus) }
            else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: TaskKey(focus: focus, version: model.isScanning ? -1 : model.version)) {
            if model.isScanning { nodes = nil; return }
            let f = focus
            let r = await detachedCancellable { AppModel.largestFiles(in: f) }
            if !Task.isCancelled { nodes = r }
        }
        .overlay {
            if model.isScanning { WaitForScan() }
        }
    }
}

struct SearchResultsView: View {
    @Environment(AppModel.self) private var model
    let focus: Node
    let query: String
    @State private var nodes: [Node]?

    var body: some View {
        Group {
            if let nodes {
                if nodes.isEmpty { ContentUnavailableView.search(text: query) }
                else { FlatNodeTable(nodes: nodes, focus: focus) }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: "\(query)|\(model.version)|\(ObjectIdentifier(focus).hashValue)") {
            try? await Task.sleep(for: .milliseconds(180))   // debounce typing
            if Task.isCancelled || model.isScanning { return }
            let f = focus, q = query
            let r = await detachedCancellable { AppModel.search(q, in: f) }
            if !Task.isCancelled { nodes = r }
        }
    }
}

struct TaskKey: Hashable {
    let focus: Node
    let version: Int
}

struct WaitForScan: View {
    var body: some View {
        ContentUnavailableView("Scanning…", systemImage: "hourglass",
                               description: Text("This view is calculated as soon as the scan is done."))
            .background(.background)
    }
}

// MARK: - File types

private func examples(_ c: Category) -> String {
    switch c {
    case .video: String(localized: "e.g. .mov, .mp4, .mkv")
    case .images: String(localized: "e.g. .heic, .jpg, .png, .psd, RAW")
    case .audio: String(localized: "e.g. .mp3, .m4a, .wav, Logic projects")
    case .archives: String(localized: "e.g. .zip, .dmg, .iso, .pkg")
    case .apps: String(localized: "Apps, frameworks and plug-ins")
    case .code: String(localized: "Source code, build products, Xcode archives")
    case .documents: String(localized: "e.g. .pdf, .docx, .pages, .txt")
    case .system: String(localized: "Caches, logs, databases, temporary files")
    case .other: String(localized: "Files without a known extension")
    }
}

struct TypesView: View {
    @Environment(AppModel.self) private var model
    let focus: Node
    @State private var stats: [AppModel.TypeStat]?
    @State private var hovered: Category?

    var body: some View {
        Group {
            if let stats, !stats.isEmpty { content(stats) }
            else if stats != nil { ContentUnavailableView("No Files", systemImage: "chart.pie") }
            else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: TaskKey(focus: focus, version: model.isScanning ? -1 : model.version)) {
            if model.isScanning { stats = nil; return }
            let f = focus
            let r = await detachedCancellable { AppModel.typeStats(in: f) }
            if !Task.isCancelled { stats = r }
        }
        .overlay { if model.isScanning { WaitForScan() } }
    }

    private func content(_ stats: [AppModel.TypeStat]) -> some View {
        let total = max(stats.reduce(Int64(0)) { $0.satAdd($1.bytes) }, 1)
        let center = hovered.flatMap { h in stats.first { $0.category == h } }
        return HStack(spacing: 40) {
            Chart(stats) { s in
                SectorMark(angle: .value("Size", s.bytes), innerRadius: .ratio(0.62), angularInset: 1.5)
                    .cornerRadius(5)
                    .foregroundStyle(s.category.color.gradient)
                    .opacity(hovered == nil || hovered == s.category ? 1 : 0.35)
            }
            .chartLegend(.hidden)
            .chartBackground { _ in
                VStack(spacing: 2) {
                    Text(center?.category.title ?? String(localized: "Total")).font(.callout).foregroundStyle(.secondary)
                    Text(Fmt.bytes(center?.bytes ?? total)).font(.title.weight(.semibold)).monospacedDigit()
                        .contentTransition(.numericText())
                    if let c = center {
                        Text(Fmt.percent(Double(c.bytes) / Double(total))).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .animation(.smooth(duration: 0.2), value: hovered)
            }
            .frame(minWidth: 260, maxWidth: 380, minHeight: 260, maxHeight: 380)
            .animation(.smooth, value: hovered)

            VStack(alignment: .leading, spacing: 4) {
                ForEach(stats) { s in
                    HStack(spacing: 12) {
                        Image(systemName: s.category.symbol)
                            .foregroundStyle(s.category.color).frame(width: 22)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(s.category.title).fontWeight(.medium)
                                Spacer()
                                Text(Fmt.bytes(s.bytes)).monospacedDigit()
                            }
                            GeometryReader { g in
                                Capsule().fill(.quaternary).overlay(alignment: .leading) {
                                    Capsule().fill(s.category.color.gradient)
                                        .frame(width: g.size.width * Double(s.bytes) / Double(total))
                                }
                            }
                            .frame(height: 5)
                            Text("\(Fmt.count(s.count)) files · \(Fmt.percent(Double(s.bytes) / Double(total)))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6).padding(.horizontal, 10)
                    .background(hovered == s.category ? AnyShapeStyle(.fill.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
                    .onHover { hovered = $0 ? s.category : (hovered == s.category ? nil : hovered) }
                    .help(examples(s.category))
                }
            }
            .frame(maxWidth: 420)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Runs `body` off the main actor and cancels it when the calling task is cancelled
/// (e.g. the view's `.task(id:)` restarts because the query or folder changed).
func detachedCancellable<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
    let t = Task.detached(priority: .userInitiated, operation: body)
    return await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }
}
