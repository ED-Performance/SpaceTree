import AppKit
import SwiftUI
import TipKit

// MARK: - Full Disk Access probe

enum FullDiskAccess {
    /// Quarantined apps run from Downloads or a DMG get a randomized "translocated" path, so a
    /// permission granted there doesn't stick.
    static var runsFromTemporaryLocation: Bool {
        let p = Bundle.main.bundlePath
        return p.contains("/AppTranslocation/") || p.hasPrefix("/Volumes/")
    }

    /// TCC-protected file every Mac has; readable only with Full Disk Access.
    static var isGranted: Bool {
        let fd = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        if fd >= 0 { close(fd); return true }
        return false
    }
}

// MARK: - Welcome sheet

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("onboarded") private var onboarded = false
    @AppStorage("onboardingPage") private var page = 0   // survives "Quit & Reopen" from System Settings
    @State private var granted = FullDiskAccess.isGranted

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch page {
                case 0: welcome
                case 1: access
                default: start
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
            .id(page)

            footer
        }
        .frame(width: 580, height: 560)
        .task(id: page) {
            // Poll only on the access page.
            while page == 1 && !Task.isCancelled {
                granted = FullDiskAccess.isGranted
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // Page 1
    private var welcome: some View {
        VStack(spacing: 26) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
                .shadow(color: .black.opacity(0.2), radius: 10, y: 6)
            VStack(spacing: 6) {
                Text("Welcome to SpaceTree").font(.largeTitle.weight(.bold))
                Text("Find out in seconds what’s using your storage.")
                    .font(.title3).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 18) {
                Feature(symbol: "list.bullet.indent", color: .blue, title: String(localized: "Everything at a Glance"),
                        text: String(localized: "Tree, treemap, largest files and file types. Switch with ⌘1 to ⌘4."))
                Feature(symbol: "bolt.fill", color: .orange, title: String(localized: "Live Scan"),
                        text: String(localized: "Results appear while the scan is still running."))
                Feature(symbol: "arrow.uturn.backward.circle.fill", color: .green, title: String(localized: "Clean Up Safely"),
                        text: String(localized: "Everything goes to the Trash. ⌘Z brings it right back."))
                Feature(symbol: "icloud.fill", color: .cyan, title: String(localized: "Gentle"),
                        text: String(localized: "Read-only, nothing uploaded. iCloud files aren’t downloaded."))
            }
            .frame(maxWidth: 420)
        }
        .padding(.horizontal, 40).padding(.top, 36)
    }

    // Page 2
    private var access: some View {
        VStack(spacing: 22) {
            Image(systemName: granted ? "checkmark.shield.fill" : "lock.shield.fill")
                .font(.system(size: 64))
                .foregroundStyle(granted ? .green : .orange)
                .symbolRenderingMode(.hierarchical)
                .contentTransition(.symbolEffect(.replace))
            VStack(spacing: 6) {
                Text(granted ? String(localized: "Access Granted") : String(localized: "Full Disk Access")).font(.largeTitle.weight(.bold))
                Text(granted
                     ? String(localized: "SpaceTree can now see every folder. The numbers match Finder.")
                     : String(localized: "Without this permission, Mail, Photos, Messages and app containers stay invisible. That often leaves many gigabytes unaccounted for."))
                    .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
            if !granted && FullDiskAccess.runsFromTemporaryLocation {
                Label("Move SpaceTree to your Applications folder first and open it from there. macOS doesn’t keep permissions for apps started from Downloads or a disk image.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .frame(maxWidth: 420, alignment: .leading)
            }
            if !granted {
                VStack(alignment: .leading, spacing: 12) {
                    Step(n: 1, text: String(localized: "Click “Open System Settings”."))
                    Step(n: 2, text: String(localized: "Drag this icon into the list, or click “+” and choose SpaceTree."))
                    Step(n: 3, text: String(localized: "Turn the switch on. This page notices it automatically."))
                    Text("Only “Privacy & Security” opens? Scroll down to “Full Disk Access” there.")
                        .font(.caption).foregroundStyle(.secondary).padding(.leading, 32)
                }
                .frame(maxWidth: 400)
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                        .draggable(Bundle.main.bundleURL)
                        .help("Drag into the “Full Disk Access” list")
                        .padding(8)
                        .background(.fill.quaternary, in: .rect(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(style: .init(lineWidth: 1.5, dash: [5, 4])).foregroundStyle(.tertiary))
                    Button("Open System Settings") { model.openFullDiskAccessSettings() }
                        .buttonStyle(.glassProminent).controlSize(.large)
                }
            }
        }
        .padding(.horizontal, 40).padding(.top, 36)
        .animation(.smooth, value: granted)
    }

    // Page 3
    private var start: some View {
        VStack(spacing: 22) {
            Image(systemName: "internaldrive.fill").font(.system(size: 60)).foregroundStyle(.tint)
                .symbolRenderingMode(.hierarchical)
            VStack(spacing: 6) {
                Text("Ready").font(.largeTitle.weight(.bold))
                Text("Where should we start?").font(.title3).foregroundStyle(.secondary)
            }
            VStack(spacing: 10) {
                ForEach(model.volumes.prefix(3)) { v in
                    Button { finish(then: .volume(v)) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: v.symbol).font(.title2).foregroundStyle(.secondary).frame(width: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(v.name).font(.headline)
                                Text("\(Fmt.bytes(v.used)) used · \(Fmt.bytes(v.available)) free")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .padding(12)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .background(.fill.quinary, in: .rect(cornerRadius: 12))
                }
                Button { finish(then: .place(Place(name: String(localized: "Home"), symbol: "house", path: NSHomeDirectory()))) } label: {
                    Label("Just My Home Folder", systemImage: "house").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass).controlSize(.large)
            }
            .frame(maxWidth: 380)
        }
        .padding(.horizontal, 40).padding(.top, 36)
    }

    private var footer: some View {
        HStack {
            HStack(spacing: 7) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(i == page ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                        .frame(width: 7, height: 7)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(page + 1) of 3")
            Spacer()
            if page == 0 {
                Button("Skip") { finish(then: nil) }.controlSize(.large)
                    .keyboardShortcut(.cancelAction)
            }
            if page > 0 {
                Button("Back") { withAnimation(.smooth) { page -= 1 } }.controlSize(.large)
            }
            if page < 2 {
                Button(page == 1 && !granted ? String(localized: "Later") : String(localized: "Continue")) { withAnimation(.smooth) { page += 1 } }
                    .buttonStyle(.glassProminent).controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Choose Myself") { finish(then: nil) }.controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }

    private func finish(then item: SidebarItem?) {
        onboarded = true
        page = 0
        dismiss()
        if let item { model.sidebarSelection = item }
    }
}

private struct Feature: View {
    let symbol: String, color: Color, title: String, text: String
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title2).foregroundStyle(color).frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct Step: View {
    let n: Int, text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "\(n)").font(.callout.weight(.bold)).foregroundStyle(.white)
                .frame(width: 22, height: 22).background(.tint, in: .circle)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - TipKit tips (shown once each, in order)

struct ViewModesTip: Tip {
    var title: Text { Text("Four Views") }
    var message: Text? { Text("Tree, treemap, largest files and file types. Switch with ⌘1 to ⌘4.") }
    var image: Image? { Image(systemName: "square.grid.2x2") }
}

struct DrillDownTip: Tip {
    var title: Text { Text("Drill Down") }
    var message: Text? { Text("Double-click a folder to open it. ⌘[ goes back, ⌘↑ goes up one level.") }
    var image: Image? { Image(systemName: "arrow.down.right.and.arrow.up.left") }
}

struct InspectorTip: Tip {
    var title: Text { Text("Details and Cleanup") }
    var message: Text? { Text("Details about the selection appear on the right. Show or hide them here (⌥⌘I). Space opens Quick Look, ⌘⌫ moves to the Trash, ⌘Z brings it back.") }
    var image: Image? { Image(systemName: "sidebar.right") }
}

struct JunkTip: Tip {
    var title: Text { Text("Green Sparkles") }
    var message: Text? { Text("They mark caches and build folders that are safe to delete. Apps recreate them when needed.") }
    var image: Image? { Image(systemName: "sparkles") }
}

@MainActor
enum Tour {
    /// One popover at a time, in this order.
    static let group = TipGroup(.ordered) {
        ViewModesTip()
        DrillDownTip()
        InspectorTip()
    }
    static let junk = JunkTip()

    static func configure() {
        try? Tips.configure([.displayFrequency(.immediate)])
    }
}
