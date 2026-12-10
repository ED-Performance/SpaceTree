import SwiftUI
import WidgetKit

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Widget", systemImage: "rectangle.3.group") { WidgetSettings() }
            Tab("Permissions", systemImage: "lock.shield") { PermissionsSettings() }
        }
        .frame(width: 600, height: 640)
        .scenePadding()
    }
}

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("sizeMode") private var sizeMode: SizeMode = .allocated
    @AppStorage("units") private var units: Units = .decimal
    @AppStorage("crossVolumes") private var crossVolumes = false
    @AppStorage("confirmTrash") private var confirmTrash = false
    @AppStorage("cacheScans") private var cacheScans = true
    @State private var cacheSize = ScanCache.totalSize

    var body: some View {
        Form {
            Section {
                Picker("Show Size As", selection: $sizeMode) {
                    ForEach(SizeMode.allCases) { Text($0.label).tag($0) }
                }
                Picker("Units", selection: $units) {
                    ForEach(Units.allCases) { Text($0.label).tag($0) }
                }
            } footer: {
                Text("“On Disk” shows the space actually used (like Finder). Logical size ignores compression and block sizes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Save Analyses", isOn: $cacheScans)
                LabeledContent("Saved Analyses") {
                    HStack {
                        Text(Fmt.bytes(cacheSize)).monospacedDigit().foregroundStyle(.secondary)
                        Button("Clear") {
                            ScanCache.clear()
                            // The widget's copy (top folders of the last analysis) goes too.
                            try? FileManager.default.removeItem(at: WidgetSnapshot.fileURL)
                            WidgetCenter.shared.reloadAllTimelines()
                            cacheSize = ScanCache.totalSize
                            model.refreshRecents()
                        }
                            .disabled(cacheSize == 0)
                    }
                }
            } footer: {
                Text("Results are saved locally and shown instantly the next time you open them. A new scan runs only when you choose “Rescan” (⌘R).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Include Other Volumes When Scanning", isOn: $crossVolumes)
                Toggle("Ask Before Deleting", isOn: $confirmTrash)
            } footer: {
                Text("Anything you move to the Trash can be brought back with ⌘Z.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: sizeMode) { model.applySettings() }
        .onChange(of: units) { model.applySettings() }
    }
}

// MARK: - Widget

struct WidgetSettings: View {
    @AppStorage("widgetPreset") private var preset: WidgetPreset = .overview
    @State private var snap = WidgetSettings.currentSnapshot()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Widget").font(.title3.weight(.semibold))
                    Text("Choose what the SpaceTree widget shows. It updates after every analysis; free space refreshes on its own.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    ForEach(WidgetPreset.allCases) { p in
                        Button { preset = p } label: {
                            VStack(spacing: 6) {
                                Image(systemName: p.symbol).font(.title2)
                                Text(p.title).font(.caption).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(preset == p ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : AnyShapeStyle(.fill.quinary),
                                        in: .rect(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(preset == p ? Color.accentColor : .clear, lineWidth: 1.5))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack(alignment: .top, spacing: 14) {
                    preview(.small, width: 158, height: 158)
                    preview(.medium, width: 338, height: 158)
                }
                preview(.large, width: 338, height: 354)
                Label("To add it: right-click the desktop › Edit Widgets… › search for SpaceTree.", systemImage: "plus.square.on.square")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .onChange(of: preset) { _, p in
            var s = WidgetSnapshot.load() ?? WidgetSnapshot()
            s.preset = p
            s.save()
            WidgetCenter.shared.reloadAllTimelines()
            snap = Self.currentSnapshot()
        }
    }

    private func preview(_ size: WidgetSize, width: CGFloat, height: CGFloat) -> some View {
        var s = snap
        s.preset = preset
        return SpaceWidgetView(snap: s, size: size)
            .padding(16)
            .frame(width: width, height: height)
            .background(.fill.tertiary, in: .rect(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.separator.opacity(0.5)))
    }

    private static func currentSnapshot() -> WidgetSnapshot {
        var s = WidgetSnapshot.load() ?? .demo
        s.refreshStartupVolume()
        return s
    }
}
