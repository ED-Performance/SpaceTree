import Charts
import SwiftUI

// Shared between the app (settings preview) and the widget extension.

enum WidgetSize: CaseIterable { case small, medium, large }

struct SpaceWidgetView: View {
    let snap: WidgetSnapshot
    let size: WidgetSize

    var body: some View {
        let _ = (widgetBinaryUnits = snap.binaryUnits ?? false)
        switch snap.preset {
        case .freeSpace: freeSpace
        case .largest: largest
        case .types: types
        case .overview: overview
        }
    }

    // MARK: Presets

    @ViewBuilder private var freeSpace: some View {
        switch size {
        case .small: smallRing
        case .medium: HStack(spacing: 16) { UsageRing(snap: snap, diameter: 112); volumeStats }
        case .large:
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) { UsageRing(snap: snap, diameter: 104); volumeStats }
                CapacityBar(snap: snap).frame(height: 10)
                Divider()
                itemList(count: 3, captioned: true)
                Spacer(minLength: 0)
                footer
            }
        }
    }

    @ViewBuilder private var largest: some View {
        VStack(alignment: .leading, spacing: size == .small ? 6 : 8) {
            WidgetHeader(symbol: "list.number", title: snap.analysisName ?? String(localized: "Largest Items"))
            itemList(count: size == .small ? 3 : size == .medium ? 4 : 8)
            Spacer(minLength: 0)
            if size != .small { footer }
        }
    }

    @ViewBuilder private var types: some View {
        if snap.types.isEmpty {
            // Nothing analysed (or saving off): a hint instead of an empty "Zero kB" donut.
            VStack(alignment: .leading, spacing: 8) {
                WidgetHeader(symbol: "chart.pie", title: String(localized: "File Types"))
                emptyHint
                Spacer(minLength: 0)
            }
        } else {
            typesChart
        }
    }

    @ViewBuilder private var typesChart: some View {
        switch size {
        case .small:
            VStack(spacing: 6) {
                TypeDonut(snap: snap, showTotal: true)
                if let first = snap.types.first, let c = Category(rawValue: first.category) {
                    Text(c.title).font(.caption2.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        case .medium:
            HStack(spacing: 16) {
                TypeDonut(snap: snap, showTotal: true).frame(width: 118)
                typeLegend(count: 4)
            }
        case .large:
            VStack(alignment: .leading, spacing: 14) {
                WidgetHeader(symbol: "chart.pie", title: snap.analysisName ?? String(localized: "File Types"))
                TypeDonut(snap: snap, showTotal: true).frame(height: 128)
                typeLegend(count: 5)
                Spacer(minLength: 0)
                footer
            }
        }
    }

    @ViewBuilder private var overview: some View {
        switch size {
        case .small: smallRing
        case .medium:
            HStack(spacing: 16) {
                UsageRing(snap: snap, diameter: 112)
                VStack(alignment: .leading, spacing: 7) {
                    WidgetHeader(symbol: "internaldrive", title: snap.volumeName)
                    itemList(count: 3, captioned: true)
                    Spacer(minLength: 0)
                }
            }
        case .large:
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 16) { UsageRing(snap: snap, diameter: 96); volumeStats }
                Divider()
                itemList(count: 4, captioned: true)
                if !snap.types.isEmpty { TypeStrip(snap: snap) }
                Spacer(minLength: 0)
                footer
            }
        }
    }

    // MARK: Building blocks

    private var emptyHint: some View {
        Text("Open SpaceTree and analyze a disk to see what takes up space.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private var smallRing: some View {
        VStack(spacing: 8) {
            UsageRing(snap: snap, diameter: 104)
            Text(snap.volumeName).font(.caption.weight(.medium)).lineLimit(1)
        }
    }

    private var volumeStats: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(symbol: "internaldrive", title: snap.volumeName)
            StatLine(color: ringColor(snap.usedFraction), title: String(localized: "Used"), value: snap.used)
            StatLine(color: Color.secondary.opacity(0.35), title: String(localized: "Free"), value: snap.volumeAvailable)
            if snap.volumePurgeable > 0 {
                StatLine(color: .orange, title: String(localized: "Purgeable"), value: snap.volumePurgeable)
            }
            Text(String(localized: "of \(bytes(snap.volumeTotal))"))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    /// `captioned`: the list sits below the startup disk's name; if the analysis is of something
    /// else (another disk or a folder), say so.
    @ViewBuilder private func itemList(count: Int, captioned: Bool = false) -> some View {
        if captioned, !snap.top.isEmpty, let name = snap.analysisName, name != snap.volumeName {
            Text(String(localized: "Top in \(name)"))
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        if snap.top.isEmpty {
            emptyHint
        } else {
            let items = Array(snap.top.prefix(count))
            let maxBytes = Double(max(items.first?.bytes ?? 1, 1))
            VStack(alignment: .leading, spacing: size == .small ? 5 : 7) {
                ForEach(items, id: \.self) { item in
                    ItemRow(item: item, fraction: Double(item.bytes) / maxBytes, compact: size == .small)
                }
            }
        }
    }

    private func typeLegend(count: Int) -> some View {
        let total = Double(max(snap.types.reduce(Int64(0)) { $0.satAdd($1.bytes) }, 1))
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(snap.types.prefix(count), id: \.self) { t in
                let c = Category(rawValue: t.category) ?? .other
                HStack(spacing: 6) {
                    Circle().fill(c.color.gradient).frame(width: 8, height: 8)
                    Text(c.title).font(.caption).lineLimit(1)
                    Spacer(minLength: 4)
                    Text((Double(t.bytes) / total).formatted(.percent.precision(.fractionLength(0))))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var footer: some View {
        if let d = snap.analysisDate {
            Text(String(localized: "Analyzed \(d.formatted(.relative(presentation: .named)))"))
                .font(.caption2).foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Pieces

/// Units follow the app's setting (stored in the snapshot); decimal like Finder by default.
nonisolated(unsafe) var widgetBinaryUnits = false
private func bytes(_ b: Int64) -> String { b.formatted(.byteCount(style: widgetBinaryUnits ? .binary : .file)) }

private func ringColor(_ used: Double) -> Color {
    used > 0.9 ? .red : used > 0.8 ? .orange : .accentColor
}

struct UsageRing: View {
    let snap: WidgetSnapshot
    let diameter: CGFloat
    var body: some View {
        let f = snap.usedFraction
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.18), lineWidth: diameter * 0.1)
            Circle()
                .trim(from: 0, to: f)
                .stroke(ringColor(f).gradient, style: StrokeStyle(lineWidth: diameter * 0.1, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(bytes(snap.volumeAvailable))
                    .font(.system(size: diameter * 0.17, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.6).lineLimit(1)
                Text("free").font(.system(size: diameter * 0.1)).foregroundStyle(.secondary)
            }
            .padding(diameter * 0.16)
        }
        .frame(width: diameter, height: diameter)
    }
}

struct CapacityBar: View {
    let snap: WidgetSnapshot
    var body: some View {
        GeometryReader { g in
            let total = Double(max(snap.volumeTotal, 1))
            HStack(spacing: 1.5) {
                Rectangle().fill(ringColor(snap.usedFraction).gradient)
                    .frame(width: g.size.width * Double(snap.used) / total)
                if snap.volumePurgeable > 0 {
                    Rectangle().fill(Color.orange.opacity(0.8))
                        .frame(width: g.size.width * Double(snap.volumePurgeable) / total)
                }
                Spacer(minLength: 0)
            }
            .background(Color.secondary.opacity(0.18))
            .clipShape(.capsule)
        }
    }
}

struct WidgetHeader: View {
    let symbol: String
    let title: String
    var body: some View {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

struct StatLine: View {
    let color: Color
    let title: String
    let value: Int64
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(bytes(value)).font(.caption.weight(.semibold).monospacedDigit())
        }
    }
}

struct ItemRow: View {
    let item: WidgetSnapshot.Item
    let fraction: Double
    let compact: Bool
    var body: some View {
        let c = Category(rawValue: item.category) ?? .other
        let icon = Image(systemName: item.isFolder ? "folder.fill" : c.symbol)
            .font(.system(size: 9)).foregroundStyle(item.isFolder ? Color.accentColor : c.color)
        VStack(alignment: .leading, spacing: compact ? 0 : 3) {
            if compact {
                // Small widget: name gets the full width, size goes underneath.
                HStack(spacing: 5) { icon; Text(item.name).font(.caption2.weight(.medium)).lineLimit(1) }
                Text(bytes(item.bytes)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .padding(.leading, 16)
            } else {
                HStack(spacing: 5) {
                    icon
                    Text(item.name).font(.caption).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(bytes(item.bytes)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if !compact {
                Capsule().fill(Color.secondary.opacity(0.15))
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule().fill((item.isFolder ? Color.accentColor : c.color).gradient)
                                .frame(width: max(3, g.size.width * fraction))
                        }
                    }
                    .frame(height: 3)
            }
        }
    }
}

struct TypeDonut: View {
    let snap: WidgetSnapshot
    var showTotal = false
    var body: some View {
        Chart(snap.types, id: \.self) { t in
            SectorMark(angle: .value("Size", t.bytes), innerRadius: .ratio(0.64), angularInset: 1.2)
                .cornerRadius(3)
                .foregroundStyle((Category(rawValue: t.category) ?? .other).color.gradient)
        }
        .chartLegend(.hidden)
        .chartBackground { _ in
            if showTotal {
                Text(bytes(snap.types.reduce(Int64(0)) { $0.satAdd($1.bytes) }))
                    .font(.system(.caption, design: .rounded).weight(.bold))
                    .minimumScaleFactor(0.6).lineLimit(1).padding(14)
            }
        }
    }
}

struct TypeStrip: View {
    let snap: WidgetSnapshot
    var body: some View {
        let total = Double(max(snap.types.reduce(Int64(0)) { $0.satAdd($1.bytes) }, 1))
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { g in
                HStack(spacing: 1.5) {
                    ForEach(snap.types, id: \.self) { t in
                        Rectangle().fill((Category(rawValue: t.category) ?? .other).color.gradient)
                            .frame(width: max(2, g.size.width * Double(t.bytes) / total - 1.5))
                    }
                }
                .clipShape(.capsule)
            }
            .frame(height: 8)
            HStack(spacing: 10) {
                ForEach(snap.types.prefix(4), id: \.self) { t in
                    let c = Category(rawValue: t.category) ?? .other
                    HStack(spacing: 4) {
                        Circle().fill(c.color).frame(width: 6, height: 6)
                        Text(c.title).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
    }
}
