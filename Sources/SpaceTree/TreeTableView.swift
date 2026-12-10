import SwiftUI

struct TreeTableView: View {
    @Environment(AppModel.self) private var model
    let focus: Node

    var body: some View {
        @Bindable var model = model
        let _ = model.version
        let rows = focus.outlineChildren ?? []
        Table(rows, children: \.outlineChildren, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("Name", value: \.name) { n in NameCell(node: n, collected: model.isCollected(n)) }
                .width(min: 220, ideal: 360)
            TableColumn("Size", value: \.displaySize) { n in
                Text(Fmt.bytes(n.displaySize)).monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .foregroundStyle(n.displaySize == 0 ? .tertiary : .primary)
            }
            .width(min: 80, ideal: 90, max: 120)
            TableColumn("Share", value: \.share) { n in
                ShareBar(share: n.share, color: n.barColor)
                    .help("\(Fmt.percent(n.share)) of “\(n.parent?.name ?? "")”")
            }
                .width(min: 110, ideal: 150, max: 220)
            TableColumn("Items", value: \.itemCount) { n in
                Text(n.isDirectory ? Fmt.count(n.itemCount) : "–").monospacedDigit()
                    .help(n.isDirectory ? String(localized: "Files: \(Fmt.count(n.fileCount)), folders: \(Fmt.count(n.dirCount))") : "")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 60, ideal: 80, max: 110)
            TableColumn("Modified", value: \.modified) { n in
                Text(Fmt.date(n.modified)).foregroundStyle(.secondary)
            }
            .width(min: 110, ideal: 150, max: 190)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .nodeContextMenu()
        .onKeyPress(.space) { model.toggleQuickLook(); return .handled }
        .overlay {
            if rows.isEmpty && !model.isScanning {
                ContentUnavailableView("Empty Folder", systemImage: "folder", description: Text("Nothing here."))
            }
        }
    }
}

struct NameCell: View {
    let node: Node
    var collected = false
    var body: some View {
        content.onDrag { NSItemProvider(object: node.url as NSURL) }
    }
    private var content: some View {
        HStack(spacing: 6) {
            NodeIcon(node: node)
            Text(node.name).lineLimit(1).truncationMode(.middle)
            if node.accessDenied {
                Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.orange)
                    .help("No access — grant Full Disk Access")
            }
            if collected {
                Image(systemName: "tray.full.fill").font(.caption2).foregroundStyle(.tint)
                    .help("In the Collector")
            }
            if let hint = Junk.hint(for: node) {
                Image(systemName: "sparkles").font(.caption2).foregroundStyle(.green)
                    .help(hint)
            }
        }
    }
}

struct ShareBar: View {
    let share: Double
    let color: Color
    var body: some View {
        let s = share
        HStack(spacing: 8) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(color.gradient)
                        .frame(width: max(s > 0 ? 3 : 0, g.size.width * s))
                }
            }
            .frame(height: 6)
            Text(Fmt.percent(s)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
    }
}

// MARK: - Shared context menu + double click

struct NodeContextMenu: ViewModifier {
    @Environment(AppModel.self) private var model
    func body(content: Content) -> some View {
        content.contextMenu(forSelectionType: Node.self) { items in
            let nodes = Array(items)
            if nodes.count == 1, let n = nodes.first, n.isDirectory {
                Button("Open in SpaceTree", systemImage: "arrow.down.right.circle") { model.navigate(to: n) }
            }
            if nodes.count == 1, let n = nodes.first {
                Button("Open", systemImage: "arrow.up.forward.app") { model.openItem(n) }
            }
            Button("Show in Finder", systemImage: "folder") { model.reveal(nodes) }
            Button("Quick Look", systemImage: "eye") {
                model.selection = Set(nodes); model.toggleQuickLook()
            }
            Button("Copy Path", systemImage: "doc.on.doc") { model.copyPath(nodes) }
            Button(nodes.allSatisfy(model.isCollected) ? String(localized: "Remove from Collector") : String(localized: "Add to Collector"),
                   systemImage: "tray.and.arrow.down") { model.toggleCollect(nodes) }
            Divider()
            Button("Move to Trash", systemImage: "trash", role: .destructive) { model.requestTrash(nodes) }
        } primaryAction: { items in
            guard items.count == 1, let n = items.first else { return }
            if n.isDirectory && !n.isPackage { model.navigate(to: n) } else { model.openItem(n) }
        }
    }
}

extension View {
    func nodeContextMenu() -> some View { modifier(NodeContextMenu()) }
}
