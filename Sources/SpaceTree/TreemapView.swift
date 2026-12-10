import SwiftUI

struct TreemapView: View {
    @Environment(AppModel.self) private var model
    let focus: Node
    @State private var hover: Node?
    @State private var hoverPoint: CGPoint = .zero
    @State private var cells: [TreemapCell] = []
    @State private var layoutTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { g in
            let _ = model.version
            Canvas { ctx, size in
                for c in cells { draw(c, in: &ctx) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Treemap"))
            .accessibilityValue(Text(verbatim: "\(focus.name), \(Fmt.bytes(focus.displaySize))"))
            .accessibilityChildren {
                // One element per top-level cell (the canvas itself has none).
                ZStack(alignment: .topLeading) {
                    ForEach(Array(cells.enumerated()).filter { $0.element.depth == 0 }, id: \.offset) { _, c in
                        Rectangle()
                            .frame(width: c.rect.width, height: c.rect.height)
                            .offset(x: c.rect.minX, y: c.rect.minY)
                            .accessibilityLabel(Text(verbatim: c.node.name))
                            .accessibilityValue(Text(verbatim: Fmt.bytes(c.node.displaySize)))
                    }
                }
            }
            .onAppear { relayout(g.size) }
            .onChange(of: g.size) { _, s in relayout(s, debounce: true) }
            .onChange(of: model.version) { relayout(g.size) }
            .onChange(of: focus) { relayout(g.size) }
            .onDisappear { layoutTask?.cancel() }
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): hoverPoint = p; hover = cell(at: p)?.node
                case .ended: hover = nil
                }
            }
            .gesture(SpatialTapGesture(count: 2).onEnded { v in
                guard let n = cell(at: v.location)?.node else { return }
                // Zoom one level below the current folder towards the clicked cell.
                let target = n.lineage.first { $0.parent === focus } ?? n
                if target.isDirectory { model.navigate(to: target) } else { model.openItem(target) }
            })
            .simultaneousGesture(SpatialTapGesture().onEnded { v in
                if let n = cell(at: v.location)?.node { model.selection = [n] }
            })
            .overlay(alignment: .topLeading) {
                if let hover { tooltip(hover, in: g.size) }
            }
            .contextMenu {
                if let n = hover {
                    Text(n.name)
                    Button("Show in Finder", systemImage: "folder") { model.reveal([n]) }
                    Button("Quick Look", systemImage: "eye") { model.selection = [n]; model.toggleQuickLook() }
                    Button("Copy Path", systemImage: "doc.on.doc") { model.copyPath([n]) }
                    Button(model.isCollected(n) ? String(localized: "Remove from Collector") : String(localized: "Add to Collector"),
                           systemImage: "tray.and.arrow.down") { model.toggleCollect([n]) }
                    Divider()
                    Button("Move “\(n.name)” to the Trash", systemImage: "trash", role: .destructive) { model.requestTrash([n]) }
                }
            }
        }
        .padding(10)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.space) { model.toggleQuickLook(); return .handled }
    }

    /// Layout runs off the main thread. The root's child list is snapshotted here because it is
    /// the only array that still grows during a scan; everything below it is immutable once attached.
    private func relayout(_ size: CGSize, debounce: Bool = false) {
        layoutTask?.cancel()
        let f = focus, top = focus.children, rect = CGRect(origin: .zero, size: size)
        layoutTask = Task {
            if debounce {
                try? await Task.sleep(for: .milliseconds(60))
                if Task.isCancelled { return }
            }
            let new = await Task.detached(priority: .userInitiated) {
                Node.treeLock.withLock { TreemapLayout.cells(for: f, top: top, in: rect) }
            }.value
            if !Task.isCancelled { cells = new }
        }
    }

    private func cell(at p: CGPoint) -> TreemapCell? { cells.last { $0.rect.contains(p) } }

    private func draw(_ c: TreemapCell, in ctx: inout GraphicsContext) {
        let r = c.rect
        let isSel = model.selection.contains(c.node)
        let isHover = hover === c.node
        let shape = RoundedRectangle(cornerRadius: c.depth == 0 ? 6 : 3).path(in: r)
        if c.isGroup {
            ctx.fill(shape, with: .color(.primary.opacity(0.04 + 0.03 * Double(c.depth))))
            ctx.stroke(shape, with: .color(.primary.opacity(0.12)), lineWidth: 0.5)
            if r.height > 34 && r.width > 50 {
                label(c.node, in: CGRect(x: r.minX + 6, y: r.minY + 2, width: r.width - 12, height: 16),
                      ctx: &ctx, color: .secondary, bold: true)
            }
        } else {
            let base = c.color
            ctx.fill(shape, with: .linearGradient(Gradient(colors: [base.opacity(0.95), base.mix(with: .black, by: 0.25)]),
                                                  startPoint: r.origin, endPoint: CGPoint(x: r.maxX, y: r.maxY)))
            if isHover { ctx.fill(shape, with: .color(.white.opacity(0.18))) }
            if r.width > 56 && r.height > 22 {
                label(c.node, in: r.insetBy(dx: 5, dy: 3), ctx: &ctx, color: .white, bold: false)
            }
        }
        if model.isCollected(c.node) {
            ctx.stroke(shape, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
        }
        if isSel {
            ctx.stroke(shape, with: .color(.white), lineWidth: 2.5)
            ctx.stroke(shape, with: .color(.accentColor), lineWidth: 1.5)
        }
    }

    private func label(_ n: Node, in r: CGRect, ctx: inout GraphicsContext, color: Color, bold: Bool) {
        var t = Text(n.name).font(.system(size: 11, weight: bold ? .semibold : .medium)).foregroundStyle(color)
        if !bold && r.height > 30 {
            t = t + Text("\n" + Fmt.bytes(n.displaySize)).font(.system(size: 10)).foregroundStyle(color.opacity(0.8))
        } else if bold {
            t = t + Text("  " + Fmt.bytes(n.displaySize)).font(.system(size: 10)).foregroundStyle(.tertiary)
        }
        ctx.draw(ctx.resolve(t), in: r)
    }

    private func tooltip(_ n: Node, in size: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                NodeIcon(node: n, size: 18)
                Text(n.name).font(.callout.weight(.semibold)).lineLimit(1)
            }
            Text(Fmt.bytes(n.displaySize) + (n.isDirectory ? " · " + String(localized: "\(Fmt.count(n.itemCount)) items") : ""))
                .font(.caption).monospacedDigit()
            Text(n.parent?.path ?? n.path).font(.caption2).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.head)
        }
        .padding(10)
        .frame(maxWidth: 300, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
        .offset(x: min(hoverPoint.x + 16, size.width - 310), y: min(hoverPoint.y + 16, size.height - 80))
        .allowsHitTesting(false)
    }
}

struct TreemapCell {
    let rect: CGRect
    let node: Node
    let depth: Int
    let isGroup: Bool
    let color: Color
}

/// Squarified treemap (Bruls, Huizing, van Wijk).
enum TreemapLayout {
    static let maxDepth = 3
    static let minSide: CGFloat = 3

    static func cells(for root: Node, top: [Node]? = nil, in rect: CGRect) -> [TreemapCell] {
        var out: [TreemapCell] = []
        out.reserveCapacity(4000)
        layoutChildren(of: root, children: top, in: rect, depth: 0, into: &out)
        return out
    }

    private static func layoutChildren(of node: Node, children: [Node]? = nil, in rect: CGRect, depth: Int,
                                       into out: inout [TreemapCell]) {
        let items = (children ?? node.children).filter { $0.displaySize > 0 }.sorted { $0.displaySize > $1.displaySize }
        guard !items.isEmpty, rect.width >= minSide, rect.height >= minSide else { return }
        let total = items.reduce(0.0) { $0 + Double($1.displaySize) }
        let area = Double(rect.width * rect.height)
        let values = items.map { Double($0.displaySize) / total * area }
        let rects = squarify(values, in: rect)
        for (n, r) in zip(items, rects) {
            let inset = r.insetBy(dx: 1, dy: 1)
            guard inset.width >= minSide, inset.height >= minSide else { continue }
            let canNest = n.isDirectory && !n.isPackage && !n.children.isEmpty && depth < maxDepth
                && inset.width > 24 && inset.height > 24
            out.append(TreemapCell(rect: inset, node: n, depth: depth, isGroup: canNest,
                                   color: canNest ? .clear : Category.dominant(n).color))
            if canNest {
                let header: CGFloat = inset.height > 34 && inset.width > 50 ? 18 : 2
                let inner = CGRect(x: inset.minX + 2, y: inset.minY + header, width: inset.width - 4, height: inset.height - header - 2)
                layoutChildren(of: n, in: inner, depth: depth + 1, into: &out)
            }
        }
    }

    static func squarify(_ values: [Double], in rect: CGRect) -> [CGRect] {
        guard rect.width > 0, rect.height > 0,
              values.allSatisfy({ $0.isFinite && $0 > 0 }) else { return [] }
        var result: [CGRect] = []
        var r = rect
        var i = 0
        while i < values.count {
            let short = Double(min(r.width, r.height))
            // Values are sorted descending: a row's max is its first, its min its last element.
            let first = values[i]
            var sum = first
            var j = i + 1
            while j < values.count {
                let v = values[j]
                if worst(sum + v, first, v, short) > worst(sum, first, values[j - 1], short) { break }
                sum += v; j += 1
            }
            let row = values[i..<j]
            if r.width >= r.height {
                let w = CGFloat(sum / Double(r.height))
                var y = r.minY
                for v in row {
                    let h = CGFloat(v) / w
                    result.append(CGRect(x: r.minX, y: y, width: w, height: h)); y += h
                }
                r = CGRect(x: r.minX + w, y: r.minY, width: max(0, r.width - w), height: r.height)
            } else {
                let h = CGFloat(sum / Double(r.width))
                var x = r.minX
                for v in row {
                    let w = CGFloat(v) / h
                    result.append(CGRect(x: x, y: r.minY, width: w, height: h)); x += w
                }
                r = CGRect(x: r.minX, y: r.minY + h, width: r.width, height: max(0, r.height - h))
            }
            i = j
        }
        return result
    }

    private static func worst(_ s: Double, _ mx: Double, _ mn: Double, _ side: Double) -> Double {
        guard s > 0, side > 0, mn > 0 else { return .infinity }
        return max(side * side * mx / (s * s), (s * s) / (side * side * mn))
    }
}
