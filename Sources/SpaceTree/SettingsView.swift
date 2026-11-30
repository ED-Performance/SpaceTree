import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Permissions", systemImage: "lock.shield") { PermissionsSettings() }
        }
        .frame(width: 560, height: 560)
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
                        Button("Clear") { ScanCache.clear(); cacheSize = ScanCache.totalSize }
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
