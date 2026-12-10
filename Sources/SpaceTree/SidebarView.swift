import AppKit
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.sidebarSelection) {
            Section("Volumes") {
                ForEach(model.volumes) { v in
                    VolumeRow(volume: v).tag(SidebarItem.volume(v))
                }
            }
            Section("Locations") {
                ForEach(Place.all) { p in
                    Label(p.name, systemImage: p.symbol).tag(SidebarItem.place(p))
                }
            }
            let recent = recentItems
            if !recent.isEmpty {
                Section("Recent") {
                    ForEach(recent, id: \.path) { m in
                        Label {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(m.name).lineLimit(1)
                                // Reads the clock so it stays current; never "in 3 hours" after a clock change.
                                Text(min(m.date, model.clock).formatted(.relative(presentation: .named)))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "clock.arrow.circlepath") }
                        .help(m.path)
                        .tag(SidebarItem.custom(m.path))
                    }
                }
            }
            if case .custom(let path) = model.sidebarSelection, !recent.contains(where: { $0.path == path }) {
                Section("Selected") {
                    Label(FileManager.default.displayName(atPath: path), systemImage: "folder")
                        .tag(SidebarItem.custom(path))
                }
            }
        }
        .listStyle(.sidebar)
        .onChange(of: model.sidebarSelection) { _, new in
            guard let new else { return }
            // Code that selects a row opens it itself and sets this flag.
            if model.suppressSidebarOpen { model.suppressSidebarOpen = false; return }
            // AppKit selects the first row on its own when the list first gets focus (no click or
            // key press). That must not start a scan. VoiceOver and Switch Control select without
            // such events, so with an assistive technology running every change counts.
            let ws = NSWorkspace.shared
            let assistive = ws.isVoiceOverEnabled || ws.isSwitchControlEnabled
            let userEvent = NSApp.currentEvent.map { [.leftMouseDown, .leftMouseUp, .keyDown].contains($0.type) } ?? false
            guard userEvent || assistive else {
                if model.root == nil { model.sidebarSelection = nil }
                return
            }
            model.open(new)
        }
        .safeAreaInset(edge: .bottom) {
            Button { model.chooseFolder() } label: {
                Label("Analyze Folder…", systemImage: "folder.badge.plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .padding(12)
        }
    }
}

struct VolumeRow: View {
    let volume: VolumeInfo
    var body: some View {
        let fill = Double(volume.used) / Double(max(volume.total, 1))
        HStack(spacing: 10) {
            Image(systemName: volume.symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(volume.name).lineLimit(1)
                // Display only. SwiftUI's Gauge becomes an editable NSLevelIndicator on macOS
                // (it could be dragged), so this is a plain drawn bar.
                Capsule().fill(.primary.opacity(0.15))
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule().fill((fill > 0.9 ? Color.red : fill > 0.75 ? .orange : .accentColor).gradient)
                                .frame(width: g.size.width * min(max(fill, 0), 1))
                        }
                    }
                    .frame(height: 6)
                    .accessibilityElement()
                    .accessibilityLabel(String(localized: "\(Fmt.percent(fill)) used"))
                    .help("\(Fmt.percent(fill)) used — \(Fmt.bytes(volume.used)) of \(Fmt.bytes(volume.total))")
                Text("\(Fmt.bytes(volume.available)) free of \(Fmt.bytes(volume.total))")
                    .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(.vertical, 3)
    }
}

extension SidebarView {
    /// Cached analyses that aren't already listed as a volume or place.
    var recentItems: [ScanCache.Meta] {
        let fixed = Set(model.volumes.map(\.scanPath) + Place.all.map(\.path))
        return Array(model.recents.filter { !fixed.contains($0.path) }.prefix(5))
    }
}
