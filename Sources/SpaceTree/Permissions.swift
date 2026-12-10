import AppKit
import SwiftUI
@preconcurrency import UserNotifications

// MARK: - Notifications

@MainActor
enum Notifier {
    /// Tell the user a long scan finished while they were elsewhere. Asks for permission the
    /// first time it is actually useful ("ask on use").
    static func scanFinished(name: String, size: Int64, duration: TimeInterval) {
        guard !NSApp.isActive else { return }
        NSApp.requestUserAttention(.informationalRequest)
        guard duration > 8 else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            let c = UNMutableNotificationContent()
            c.title = String(localized: "Analysis Complete")
            c.body = String(localized: "\(name): \(Fmt.bytes(size)) scanned in \(Int(duration)) s.")
            c.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
        }
    }
}

// MARK: - Permission model

enum PermissionState: Equatable {
    case granted, denied, onDemand, notNeeded
    var label: String {
        switch self {
        case .granted: String(localized: "Granted")
        case .denied: String(localized: "Not Granted")
        case .onDemand: String(localized: "Requested When Needed")
        case .notNeeded: String(localized: "Not Needed")
        }
    }
    var color: Color {
        switch self {
        case .granted: .green
        case .denied: .orange
        case .onDemand, .notNeeded: .secondary
        }
    }
}

struct PermissionInfo: Identifiable {
    let id: String
    let symbol: String
    let tint: Color
    let title: String
    let purpose: String
    let usedBy: String
    let state: PermissionState
    let settingsURL: String?
}

@MainActor @Observable
final class PermissionsModel {
    var fullDisk = FullDiskAccess.isGranted
    var notifications: UNAuthorizationStatus = .notDetermined

    func refresh() {
        fullDisk = FullDiskAccess.isGranted
        UNUserNotificationCenter.current().getNotificationSettings { s in
            let st = s.authorizationStatus
            DispatchQueue.main.async { self.notifications = st }
        }
    }

    func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
            DispatchQueue.main.async { self.refresh() }
        }
    }

    var items: [PermissionInfo] {
        let privacy = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
        return [
            PermissionInfo(
                id: "fda", symbol: "externaldrive.fill.badge.checkmark", tint: .blue,
                title: String(localized: "Full Disk Access"),
                purpose: String(localized: "Lets SpaceTree read every folder. Only then do the totals match Finder."),
                usedBy: String(localized: "Used for: scanning Mail, Messages, Photos, Safari, app containers and system folders"),
                state: fullDisk ? .granted : .denied, settingsURL: privacy + "?Privacy_AllFiles"),
            PermissionInfo(
                id: "files", symbol: "folder.fill", tint: .cyan,
                title: String(localized: "Files & Folders"),
                purpose: String(localized: "Desktop, Documents, Downloads, removable media and network volumes. Already covered by Full Disk Access."),
                usedBy: String(localized: "Used for: scanning these locations, Trash"),
                state: fullDisk ? .granted : .onDemand, settingsURL: privacy + "?Privacy_FilesAndFolders"),
            PermissionInfo(
                id: "notify", symbol: "bell.badge.fill", tint: .red,
                title: String(localized: "Notifications"),
                purpose: String(localized: "Lets you know when a long scan finishes while you’re in another app."),
                usedBy: String(localized: "Used for: scan completion"),
                state: notifications == .authorized || notifications == .provisional ? .granted
                    : notifications == .denied ? .denied : .onDemand,
                settingsURL: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=app.spacetree.mac"),
        ]
    }
}

// MARK: - Settings pane (like System Settings' own privacy lists)

struct PermissionsSettings: View {
    @Environment(AppModel.self) private var model
    @State private var perms = PermissionsModel()

    var body: some View {
        Form {
            Section {
                ForEach(perms.items) { p in row(p) }
            } header: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Permissions").font(.title3.weight(.semibold)).foregroundStyle(.primary)
                    Text("What each permission does and what SpaceTree uses it for. macOS asks for any other access only when it’s needed.")
                        .font(.callout).foregroundStyle(.secondary).textCase(nil)
                }
                .padding(.bottom, 6)
            }
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Not Needed").fontWeight(.semibold)
                        Text("Accessibility, Screen Recording, Automation, Network and Location Services. SpaceTree only reads names and sizes and sends nothing to the internet.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "hand.raised.fill").foregroundStyle(.green)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { perms.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            perms.refresh(); model.hasFullDiskAccess = perms.fullDisk
        }
    }

    private func row(_ p: PermissionInfo) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: p.symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(p.tint.gradient, in: .rect(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(p.title).font(.headline)
                    HStack(spacing: 4) {
                        Circle().fill(p.state.color).frame(width: 7, height: 7)
                        Text(p.state.label).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(p.purpose).font(.callout)
                Text(p.usedBy).font(.caption).foregroundStyle(.tertiary)
                HStack {
                    if p.id == "notify" && perms.notifications == .notDetermined {
                        Button("Allow") { perms.requestNotifications() }
                    }
                    if let url = p.settingsURL {
                        Button("Open System Settings") { SystemSettings.open(url) }
                    }
                }
                .controlSize(.small)
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 6)
    }
}

enum SystemSettings {
    /// Newer pane IDs first; the legacy ones regressed in macOS 27.3 (they open only "Privacy & Security").
    static func open(_ url: String) {
        if let u = URL(string: url), NSWorkspace.shared.open(u) { return }
        let legacy = url.replacingOccurrences(of: "com.apple.settings.PrivacySecurity.extension",
                                              with: "com.apple.preference.security")
        if let u = URL(string: legacy) { NSWorkspace.shared.open(u) }
    }
}
