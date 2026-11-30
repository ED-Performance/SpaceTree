import SwiftUI
import WidgetKit

// Widget extension entry point. Compiled together with WidgetSnapshot.swift, WidgetViews.swift
// and CategoryStyle.swift from Sources/SpaceTree by scripts/build.sh.

struct Entry: TimelineEntry {
    let date: Date
    let snap: WidgetSnapshot
}

struct Provider: TimelineProvider {
    private func current() -> WidgetSnapshot {
        var s = WidgetSnapshot.load() ?? WidgetSnapshot()
        s.refreshStartupVolume()
        return s
    }
    func placeholder(in context: Context) -> Entry { Entry(date: .now, snap: .demo) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, snap: context.isPreview && WidgetSnapshot.load() == nil ? .demo : current()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        // Free space changes all the time; the analysis part updates when the app reloads us.
        completion(Timeline(entries: [Entry(date: .now, snap: current())],
                            policy: .after(.now.addingTimeInterval(15 * 60))))
    }
}

struct SpaceTreeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry
    var body: some View {
        SpaceWidgetView(snap: entry.snap, size: family == .systemSmall ? .small : family == .systemMedium ? .medium : .large)
            .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct SpaceTreeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.spacetree.mac.space", provider: Provider()) { SpaceTreeWidgetView(entry: $0) }
            .configurationDisplayName("SpaceTree")
            .description("Free space and what takes it up. Choose the style in SpaceTree › Settings › Widget.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct SpaceTreeWidgets: WidgetBundle {
    var body: some Widget { SpaceTreeWidget() }
}
