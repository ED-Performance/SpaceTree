import SwiftUI
import QuickLook
import TipKit
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.controlActiveState) private var activeState
    @AppStorage("onboarded") private var onboarded = false

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            DetailView()
                .inspector(isPresented: $model.showInspector) {
                    InspectorView()
                        .inspectorColumnWidth(min: 260, ideal: 290, max: 380)
                }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first else { return false }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue else { return false }
            model.openDropped(u.path)
            return true
        }
        .quickLookPreview($model.quickLookURL)
        .onChange(of: activeState, initial: true) { _, st in model.mainWindowIsKey = st == .key }
        .sheet(isPresented: Binding(get: { !onboarded && !CommandLine.arguments.contains("--scan") },
                                    set: { if !$0 { onboarded = true } })) {
            OnboardingView().environment(model).interactiveDismissDisabled()
        }
        .confirmationDialog(trashTitle, isPresented: Binding(get: { !model.pendingTrash.isEmpty },
                                                             set: { if !$0 { model.pendingTrash = [] } })) {
            Button("Move to Trash", role: .destructive) { model.trash(model.pendingTrash) }
        } message: {
            Text(model.pendingTrashNote ?? String(localized: "You can undo this with ⌘Z."))
        }
        .alert("Error", isPresented: Binding(get: { model.trashError != nil }, set: { if !$0 { model.trashError = nil } })) {
            Button("OK") {}
        } message: { Text(model.trashError ?? "") }
    }

    private var trashTitle: String {
        let n = model.pendingTrash
        let size = Fmt.bytes(n.reduce(0) { $0 + $1.displaySize })
        return n.count == 1 ? String(localized: "Move “\(n[0].name)” (\(size)) to the Trash?") : String(localized: "Move \(n.count) items (\(size)) to the Trash?")
    }
}

// MARK: - Detail

struct DetailView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var model = model
        Group {
            if let focus = model.focus {
                VStack(spacing: 0) {
                    SummaryHeader(focus: focus)
                    Divider()
                    content(focus)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .safeAreaInset(edge: .bottom) {
                            if !model.collectedNodes.isEmpty { ShelfBar().padding(12) }
                        }
                        .animation(.smooth, value: model.collected.isEmpty)
                    Divider()
                    PathBar(node: model.selectedNode ?? focus)
                        .popoverTip(tourTip(DrillDownTip.self), arrowEdge: .bottom)
                }
            } else if model.isScanning || model.isLoadingCache {
                ProgressView(model.isLoadingCache ? String(localized: "Loading saved analysis…") : String(localized: "Reading folder…")).controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                EmptyStateView()
            }
        }
        .hoverTipHost()
        .navigationTitle(model.focus?.name ?? "SpaceTree")
        .navigationSubtitle(subtitle)
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search files and folders")
        .searchFocused($searchFocused)
        .onChange(of: model.focusSearch) { _, v in if v { searchFocused = true; model.focusSearch = false } }
        .toolbar { toolbar }
    }

    @ViewBuilder private func content(_ focus: Node) -> some View {
        if !model.searchText.isEmpty {
            SearchResultsView(focus: focus, query: model.searchText)
        } else {
            switch model.mode {
            case .tree: TreeTableView(focus: focus)
            case .treemap: TreemapView(focus: focus)
            case .largest: LargestFilesView(focus: focus)
            case .types: TypesView(focus: focus)
            }
        }
    }

    /// The tour's current tip if it is of type `T` and there is something to explain yet.
    private func tourTip<T: Tip>(_ type: T.Type) -> T? {
        guard model.focus != nil, !model.isScanning else { return nil }
        return Tour.group.currentTip as? T
    }

    private var subtitle: String {
        if model.isScanning {
            return String(localized: "Scanning… \(Fmt.count(model.scannedFiles)) files · \(Fmt.bytes(model.scannedBytes))")
        }
        if model.isLoadingCache { return String(localized: "Loading saved analysis…") }
        guard let f = model.focus else { return "" }
        var s = f.itemCount == 1 ? String(localized: "\(Fmt.bytes(f.displaySize)) · 1 item")
            : String(localized: "\(Fmt.bytes(f.displaySize)) · \(Fmt.count(f.itemCount)) items")
        if !model.isScanning && !model.resultIsComplete && model.root != nil {
            return s + " · " + String(localized: "incomplete")
        }
        if let raw = model.resultDate {
            let now = model.clock, d = min(raw, now)        // never "in 3 hours" after a clock change
            s += " · " + (now.timeIntervalSince(d) < 60 ? String(localized: "just analyzed")
                : String(localized: "analyzed \(d.formatted(.relative(presentation: .named)))"))
        }
        return s
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        @Bindable var model = model
        ToolbarItemGroup(placement: .navigation) {
            Button { model.goBack() } label: { Label("Back", systemImage: "chevron.left") }
                .disabled(model.back.isEmpty)
            Button { model.goForward() } label: { Label("Forward", systemImage: "chevron.right") }
                .disabled(model.forward.isEmpty)
        }
        ToolbarItem(placement: .principal) {
            Picker("View", selection: $model.mode) {
                ForEach(ViewMode.allCases) { m in
                    Label(m.title, systemImage: m.symbol).tag(m)
                        .help(m.title + " (⌘\((ViewMode.allCases.firstIndex(of: m) ?? 0) + 1))")
                }
            }
            .pickerStyle(.segmented)
            .labelStyle(.iconOnly)
            .help("Choose a view (⌘1–4)")
            .disabled(model.focus == nil)
            .popoverTip(tourTip(ViewModesTip.self), arrowEdge: .top)
        }
        ToolbarItem(placement: .primaryAction) {
            if model.isScanning {
                Button { model.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                    .help("Stop scan (⌘.)")
            } else if model.root == nil {
                Button { model.chooseFolder() } label: { Label("Analyze Folder", systemImage: "folder.badge.plus") }
                    .help("Analyze a folder (⌘O)")
            } else {
                Button { model.rescan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                    .help("Rescan (⌘R)")
            }
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            Button { model.showInspector.toggle() } label: { Label("Info", systemImage: "info.circle") }
                .help("Show or hide info (⌥⌘I)")
                .popoverTip(tourTip(InspectorTip.self))
        }
    }
}

// MARK: - Empty state

struct EmptyStateView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ContentUnavailableView {
            Label("Where did your storage go?", systemImage: "internaldrive")
                .symbolRenderingMode(.hierarchical)
        } description: {
            Text("Choose a volume or location on the left — or just drag a folder into this window.")
        } actions: {
            HStack {
                if let v = model.volumes.first(where: \.isRoot) ?? model.volumes.first {
                    Button("Analyze \(v.name)") {
                        model.select(.volume(v))
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                }
                Button("Choose Folder…") { model.chooseFolder() }
                    .buttonStyle(.glass)
                    .controlSize(.large)
            }
        }
    }
}

// MARK: - Summary header (volume bar / totals)

struct SummaryHeader: View {
    @Environment(AppModel.self) private var model
    let focus: Node

    var body: some View {
        let _ = model.version
        VStack(alignment: .leading, spacing: 10) {
            if focus.parent == nil, let v = model.rootVolume {
                VolumeBar(volume: v, scanned: model.isScanning ? max(model.scannedBytes, focus.allocated) : focus.allocated, scanning: model.isScanning)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    Stat(title: String(localized: "Size"), value: Fmt.bytes(focus.displaySize),
                         info: Node.mode == .allocated ? String(localized: "Space actually used on disk (like in Finder)") : String(localized: "Logical size of all files"))
                    Stat(title: String(localized: "Files"), value: Fmt.count(focus.fileCount), info: String(localized: "All files in this folder, including subfolders"))
                    Stat(title: String(localized: "Folders"), value: Fmt.count(focus.dirCount), info: String(localized: "All subfolders, at any depth"))
                    if let root = model.root, root !== focus, root.displaySize > 0 {
                        Stat(title: String(localized: "Share of Scan"), value: Fmt.percent(Double(focus.displaySize) / Double(root.displaySize)),
                             info: String(localized: "This folder’s share of “\(root.name)”"))
                    }
                    Spacer()
                    if model.isScanning { ScanActivity() }
                }
            }
            if model.deniedCount > 0 && !model.isScanning {
                AccessBanner(count: model.deniedCount)
            }

        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}

struct Stat: View {
    let title: String
    let value: String
    var color: Color? = nil
    var info: String? = nil
    var body: some View {
        if let info { content.hoverTip(info, align: .leading) } else { content }
    }
    private var content: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if let color { Circle().fill(color).frame(width: 8, height: 8) }
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
                .contentTransition(.numericText())
        }
    }
}

struct ScanActivity: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(model.currentPath).font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 320, alignment: .leading)
                .hoverTip(String(localized: "Reading now:\n\(model.currentPath)"))
        }
    }
}

struct VolumeBar: View {
    @Environment(AppModel.self) private var model
    @State private var showExplain = false
    let volume: VolumeInfo
    let scanned: Int64
    let scanning: Bool

    var body: some View {
        let used = volume.used
        let scannedClamped = min(scanned, used)
        let other = max(0, used - scannedClamped)
        let purge = volume.purgeable
        let free = max(0, volume.available - 0)
        let total = max(volume.total, 1)

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 22) {
                Stat(title: String(localized: "Analyzed"), value: Fmt.bytes(scanned), color: .accentColor,
                     info: String(localized: "Everything SpaceTree has read, folder by folder"))
                Stat(title: scanning ? String(localized: "Not Yet Read") : String(localized: "System, Snapshots & No Access"),
                     value: Fmt.bytes(other), color: .secondary,
                     info: scanning ? String(localized: "Still being read") : String(localized: "macOS itself, Time Machine snapshots, swap and folders without read access — details via the question mark"))
                if purge > 0 {
                    Stat(title: String(localized: "Purgeable"), value: Fmt.bytes(purge), color: .orange,
                         info: String(localized: "macOS frees this automatically when needed (e.g. iCloud copies, caches)"))
                }
                Stat(title: String(localized: "Free"), value: Fmt.bytes(free), color: Color(nsColor: .quaternaryLabelColor),
                     info: String(localized: "Space available right now"))
                Button { showExplain.toggle() } label: { Image(systemName: "questionmark.circle") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
                    .hoverTip(String(localized: "Why does this differ from Finder?"))
                    .accessibilityLabel(String(localized: "Why does this differ from Finder?"))
                    .popover(isPresented: $showExplain, arrowEdge: .bottom) {
                        ExplainTotals(volume: volume, scanned: scanned, other: other)
                    }
                Spacer()
                if scanning { ScanActivity() } else {
                    Text("\(Fmt.bytes(volume.total)) total").font(.callout).foregroundStyle(.secondary)
                }
            }
            GeometryReader { g in
                let w = g.size.width
                HStack(spacing: 1.5) {
                    seg(.accentColor, Double(scannedClamped) / Double(total) * w)
                    seg(.secondary.opacity(0.55), Double(other) / Double(total) * w)
                    if purge > 0 { seg(.orange.opacity(0.8), Double(min(purge, free)) / Double(total) * w) }
                    Spacer(minLength: 0)
                }
                .frame(width: w, height: 10)
                .background(Color(nsColor: .quaternaryLabelColor).opacity(0.5), in: .capsule)
                .clipShape(.capsule)
                .animation(.smooth, value: scanned)
            }
            .frame(height: 10)
        }
    }

    private func seg(_ c: Color, _ w: Double) -> some View {
        Rectangle().fill(c.gradient).frame(width: max(0, w))
    }
}

struct AccessBanner: View {
    @Environment(AppModel.self) private var model
    let count: Int
    var body: some View {
        // Full Disk Access advice only fits the startup disk; elsewhere it's plain file permissions.
        if !onBootVolume { neutral }
        else if !model.hasFullDiskAccess { missing }
        else if !model.scanHadFullDiskAccess { granted }
        else { neutral }
    }

    private var onBootVolume: Bool {
        if let v = model.rootVolume { return v.isRoot }
        guard let p = model.root?.path else { return true }
        return p != "/Volumes" && !p.hasPrefix("/Volumes/")
    }

    /// Denied with Full Disk Access, or on another volume: Full Disk Access advice wouldn't help.
    private var neutral: some View {
        Label(String(localized: "Some folders couldn’t be read (no permission)."), systemImage: "lock")
            .font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Access was granted after this scan ran: offer the rescan right here.
    private var granted: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.shield.fill").font(.title3).foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 1) {
                Text("Full Disk Access is now on").font(.callout.weight(.semibold))
                Text("Scan again to include the \(Fmt.count(count)) folders that were locked before.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Scan Again") { model.rescan() }.buttonStyle(.glassProminent)
        }
        .padding(10)
        .background(.green.opacity(0.08), in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.green.opacity(0.25)))
    }

    private var missing: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.shield").font(.title3).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(count == 1 ? String(localized: "1 folder couldn’t be read") : String(localized: "\(Fmt.count(count)) folders couldn’t be read"))
                    .font(.callout.weight(.semibold))
                Text("With Full Disk Access, SpaceTree sees everything — including Mail, Photos and other apps’ system data.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Grant Access…") { model.openFullDiskAccessSettings() }
        }
        .padding(10)
        .background(.orange.opacity(0.08), in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.orange.opacity(0.25)))
    }
}

// MARK: - Path bar (Finder-style)

struct PathBar: View {
    @Environment(AppModel.self) private var model
    let node: Node
    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(node.lineage.enumerated()), id: \.element) { i, n in
                        if i > 0 { Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary) }
                        Button { model.navigate(to: n) } label: {
                            HStack(spacing: 4) {
                                NodeIcon(node: n, size: 14)
                                Text(n.name).lineLimit(1)
                            }
                            .padding(.horizontal, 4).padding(.vertical, 2)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help("Open \(n.name) — \(Fmt.bytes(n.displaySize))")
                    }
                }
                .padding(.horizontal, 12)
            }
            if let s = model.selection.count > 1 ? model.selection : nil {
                Text("\(s.count) selected · \(Fmt.bytes(s.reduce(0) { $0 + $1.displaySize }))")
                    .foregroundStyle(.secondary).padding(.trailing, 12).monospacedDigit()
            } else if !model.isScanning && model.scanDuration > 0 && model.focus?.parent == nil {
                Text("Scanned in \(model.scanDuration.formatted(.number.precision(.fractionLength(1)))) s")
                    .foregroundStyle(.tertiary).padding(.trailing, 12)
            }
        }
        .font(.caption)
        .frame(height: 26)
    }
}

// MARK: - "Why doesn't this match Finder?"

struct ExplainTotals: View {
    @Environment(AppModel.self) private var model
    let volume: VolumeInfo
    let scanned: Int64
    let other: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Why does this differ from Finder?").font(.headline)
            row("internaldrive", .accentColor, String(localized: "Analyzed"), Fmt.bytes(scanned),
                String(localized: "Everything SpaceTree has read, folder by folder."))
            row("questionmark.folder", .secondary, String(localized: "Unattributed"), Fmt.bytes(other), otherText)
            if volume.purgeable > 0 {
                row("sparkles", .orange, String(localized: "Purgeable"), Fmt.bytes(volume.purgeable),
                    String(localized: "Space macOS frees on its own when needed, e.g. iCloud copies and caches. Finder counts it as “available”."))
            }
            row("square.on.square", .purple, String(localized: "APFS Clones"), "–",
                String(localized: "Copied files share storage until one copy is changed. They’re counted separately here."))
            if model.deniedCount > 0 && !model.hasFullDiskAccess {
                Button("Grant Full Disk Access…") { model.openFullDiskAccessSettings() }
                    .buttonStyle(.glassProminent)
            }
        }
        .padding(18)
        .frame(width: 380)
        .onAppear { model.loadSnapshotCount() }
    }

    private var otherText: String {
        if let n = model.snapshotCount, n > 0 {
            return String(localized: "macOS itself (sealed system volume), swap files, local Time Machine snapshots (currently \(n)) and folders without read access.")
        }
        return String(localized: "macOS itself (sealed system volume), swap files, local Time Machine snapshots and folders without read access.")
    }

    private func row(_ symbol: String, _ color: Color, _ title: String, _ value: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack { Text(title).fontWeight(.semibold); Spacer(); Text(value).monospacedDigit() }
                Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Ablage (collector shelf)

struct ShelfBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        let nodes = model.collectedNodes
        HStack(spacing: 12) {
            Image(systemName: "tray.full.fill").font(.title3).foregroundStyle(.tint)
            Button { model.showShelfList.toggle() } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Collector").font(.headline)
                    Text(nodes.count == 1 ? String(localized: "1 item · \(Fmt.bytes(model.collectedSize))")
                         : String(localized: "\(nodes.count) items · \(Fmt.bytes(model.collectedSize))"))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        .contentTransition(.numericText())
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .hoverTip(String(localized: "Show collected items (⇧⌘L)"), edge: .top)
            .popover(isPresented: $model.showShelfList, arrowEdge: .top) { ShelfList() }
            Spacer()
            Button("Clear") { model.collected = [] }
                .hoverTip(String(localized: "Clear the Collector — nothing gets deleted"), edge: .top)
            Button("Move to Trash…") { model.trashCollected() }
                .buttonStyle(.glassProminent).tint(.red)
                .hoverTip(String(localized: "Move all collected items to the Trash — asks first, ⌘Z brings them back"), edge: .top)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .dropDestination(for: URL.self) { urls, _ in
            model.collect(paths: urls.map { AppModel.realPath($0.path) }); return true
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

struct ShelfList: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.collectedNodes) { n in
                HStack(spacing: 8) {
                    NodeIcon(node: n, size: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(n.name).lineLimit(1)
                        Text(n.parent?.path ?? "").font(.caption2).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.head)
                    }
                    Spacer()
                    Text(Fmt.bytes(n.displaySize)).monospacedDigit().foregroundStyle(.secondary)
                    Button { model.toggleCollect([n]) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.tertiary)
                        .help("Remove from Collector")
                }
                .padding(.vertical, 6).padding(.horizontal, 12)
                .contentShape(.rect)
                .onTapGesture { model.navigate(to: n) }
            }
        }
        .padding(.vertical, 6)
        .frame(width: 380)
    }
}
