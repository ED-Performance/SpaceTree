import SwiftUI

// Shared with the widget extension: names, colours and symbols of file categories.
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
}
