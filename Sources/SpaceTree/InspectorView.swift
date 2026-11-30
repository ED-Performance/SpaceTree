import SwiftUI
import TipKit

struct InspectorView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.version
        if let n = model.inspected {
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 8) {
                        NodeIcon(node: n, size: 96)
                            .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                        Text(n.name).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                            .lineLimit(3)
                        Text(kind(n)).font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(.top, 8)

                    Text(Fmt.bytes(n.displaySize))
                        .font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText())
                        .help(Node.mode == .allocated
                                  ? String(localized: "Space used on disk — this much is freed when you delete it.")
                                  : String(localized: "Logical size — the sum of file sizes, ignoring compression and block sizes."))

                    actions(n)

                    if let hint = Junk.hint(for: n) {
                        TipView(Tour.junk)
                        Label(hint, systemImage: "sparkles")
                            .font(.callout)
                            .foregroundStyle(.green)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(.green.opacity(0.08), in: .rect(cornerRadius: 10))
                    }

                    if n.accessDenied {
                        Label("No read access. Give SpaceTree Full Disk Access to see the contents.", systemImage: "lock.fill")
                            .font(.callout).foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(.orange.opacity(0.08), in: .rect(cornerRadius: 10))
                    }

                    GroupBox {
                        VStack(spacing: 8) {
                            row(String(localized: "On Disk"), Fmt.bytes(n.allocated))
                            row(String(localized: "Logical Size"), Fmt.bytes(n.logical))
                            if let p = n.parent { row(String(localized: "Share of “\(p.name)”"), Fmt.percent(n.share)) }
                            if let r = model.root, r !== n, r.displaySize > 0 {
                                row(String(localized: "Share of Scan"), Fmt.percent(Double(n.displaySize) / Double(r.displaySize)))
                            }
                            if let v = model.rootVolume {
                                row(String(localized: "Share of Volume"), Fmt.percent(Double(n.allocated) / Double(max(v.total, 1))))
                            }
                            if n.isDirectory {
                                Divider()
                                row(String(localized: "Files"), Fmt.count(n.fileCount))
                                row(String(localized: "Folders"), Fmt.count(n.dirCount))
                            }
                            Divider()
                            row(n.isDirectory ? String(localized: "Last Modified (Contents)") : String(localized: "Modified"), Fmt.date(n.modified))
                        }
                        .padding(4)
                    }

                    if n.isDirectory, !n.children.isEmpty { TopChildren(node: n, version: model.version) }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Path").font(.caption).foregroundStyle(.secondary)
                        Text(n.path).font(.caption).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(16)
            }
        } else {
            ContentUnavailableView("No Selection", systemImage: "info.circle",
                                   description: Text("Select a file or folder."))
        }
    }

    private func actions(_ n: Node) -> some View {
        Group {
            HStack(spacing: 8) {
                Button { model.reveal([n]) } label: { Label("Show in Finder", systemImage: "folder").labelStyle(.iconOnly) }
                    .help("Show in Finder")
                Button { model.selection = [n]; model.toggleQuickLook() } label: { Label("Quick Look", systemImage: "eye").labelStyle(.iconOnly) }
                    .help("Quick Look — preview without opening (Space)")
                Button { model.copyPath([n]) } label: { Label("Copy Path", systemImage: "doc.on.doc").labelStyle(.iconOnly) }
                    .help("Copy path (⌥⌘C)")
                Button(role: .destructive) { model.requestTrash([n]) } label: { Label("Move to Trash", systemImage: "trash").labelStyle(.iconOnly) }
                    .help("Move to Trash (⌘⌫) — bring it back with ⌘Z")
                    .disabled(n.parent == nil)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(v).monospacedDigit().multilineTextAlignment(.trailing)
        }
        .font(.callout)
    }

    private func kind(_ n: Node) -> String {
        if n.parent == nil { return model.rootVolume != nil ? String(localized: "Volume") : String(localized: "Folder") }
        if n.isPackage { return String(localized: "Package") }
        if n.isDirectory { return String(localized: "Folder") }
        return Category.of(n).title + (n.ext.isEmpty ? "" : " · ." + n.ext)
    }
}

/// Largest children as a compact ranked list.
struct TopChildren: View {
    @Environment(AppModel.self) private var model
    let node: Node
    let version: Int
    var body: some View {
        let top = Array(node.children.sorted { $0.displaySize > $1.displaySize }.prefix(6))
        let total = Double(max(node.displaySize, 1))
        VStack(alignment: .leading, spacing: 8) {
            Text("Largest Items").font(.caption).foregroundStyle(.secondary)
            ForEach(top) { c in
                Button { model.navigate(to: c) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            NodeIcon(node: c, size: 14)
                            Text(c.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(Fmt.bytes(c.displaySize)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .font(.callout)
                        GeometryReader { g in
                            Capsule().fill(.quaternary).overlay(alignment: .leading) {
                                Capsule().fill(c.barColor.gradient)
                                    .frame(width: max(2, g.size.width * Double(c.displaySize) / total))
                            }
                        }
                        .frame(height: 4)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("\(Fmt.percent(Double(c.displaySize) / total)) of “\(node.name)” — click to open")
            }
        }
    }
}
