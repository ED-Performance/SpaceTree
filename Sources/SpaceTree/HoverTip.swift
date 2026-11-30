import SwiftUI
import AppKit

/// Glass tooltip that eases in after a short hover (like macOS 27's own control hints),
/// also exposed to VoiceOver. The hovered view only publishes its frame; a `hoverTipHost()`
/// higher up draws the bubble above everything, so siblings and scroll views can't hide it.
/// In table cells and sidebar rows use `.help` instead.
struct HoverTip: ViewModifier {
    let text: String
    var edge: VerticalEdge = .bottom
    var align: HorizontalAlignment = .center
    var delay: Duration = .milliseconds(800)
    @State private var shown = false
    @State private var watcher: Task<Void, Never>?
    @State private var probe = PointerProbe()

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    if watcher == nil { watch() }
                case .ended:
                    hide()
                }
            }
            .simultaneousGesture(TapGesture().onEnded { hide() })
            .background(ProbeView(probe: probe))
            .anchorPreference(key: HoverTipKey.self, value: .bounds) { anchor in
                shown ? [HoverTipItem(text: text, edge: edge, align: align, anchor: anchor)] : []
            }
            .accessibilityHint(text)
            .onDisappear { hide() }
    }

    /// SwiftUI sometimes drops the hover-exit event (e.g. while views above re-render), so the
    /// tip watches the pointer itself: once it moved and no hover update came for a moment, it hides.
    private func watch() {
        watcher = Task { @MainActor in
            let start = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(80))
                if !pointerInside() { hide(); return }
                if !shown && Date().timeIntervalSince(start) >= delay.seconds {
                    withAnimation(.smooth(duration: 0.22)) { shown = true }
                }
            }
        }
    }

    private func pointerInside() -> Bool { probe.containsPointer() }

    private func hide() {
        watcher?.cancel(); watcher = nil
        if shown { withAnimation(.easeOut(duration: 0.12)) { shown = false } }
    }
}

private extension Duration {
    var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}

struct HoverTipItem: Equatable {
    let text: String
    let edge: VerticalEdge
    let align: HorizontalAlignment
    let anchor: Anchor<CGRect>
    static func == (a: Self, b: Self) -> Bool { a.text == b.text && a.edge == b.edge }
}

struct HoverTipKey: PreferenceKey {
    static let defaultValue: [HoverTipItem] = []
    static func reduce(value: inout [HoverTipItem], nextValue: () -> [HoverTipItem]) {
        value.append(contentsOf: nextValue())
    }
}

/// Draws the active hover tip of everything inside. Apply once per window column.
struct HoverTipHost: ViewModifier {
    func body(content: Content) -> some View {
        content.overlayPreferenceValue(HoverTipKey.self) { items in
            GeometryReader { g in
                if let tip = items.last {
                    let r = g[tip.anchor]
                    bubble(tip.text)
                        .fixedSize()
                        .background(GeometryReader { b in
                            Color.clear.preference(key: BubbleSize.self, value: b.size)
                        })
                        .modifier(Placement(rect: r, container: g.size, edge: tip.edge, align: tip.align))
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
            }
            .allowsHitTesting(false)
            .animation(.smooth(duration: 0.22), value: items.last)
        }
    }

    private func bubble(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .multilineTextAlignment(.center)
            .modifier(TipWidth(long: text.count > 36))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .glassEffect(.regular, in: .rect(cornerRadius: 10))
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            .accessibilityHidden(true)
    }
}

private struct BubbleSize: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

/// Positions the bubble next to the anchor rect and keeps it inside the container.
private struct Placement: ViewModifier {
    let rect: CGRect, container: CGSize, edge: VerticalEdge, align: HorizontalAlignment
    @State private var size: CGSize = .zero
    func body(content: Content) -> some View {
        let w = size.width, h = size.height
        var x: CGFloat = switch align {
        case .leading: rect.minX
        case .trailing: rect.maxX - w
        default: rect.midX - w / 2
        }
        x = min(max(6, x), max(6, container.width - w - 6))
        var y = edge == .bottom ? rect.maxY + 6 : rect.minY - h - 6
        if y < 4 { y = rect.maxY + 6 }                                   // flip if no room above
        if y + h > container.height - 4 { y = rect.minY - h - 6 }         // flip if no room below
        return content
            .onPreferenceChange(BubbleSize.self) { size = $0 }
            .offset(x: x, y: y)
            .opacity(size == .zero ? 0 : 1)
    }
}

/// Short hints stay on one line; long ones wrap at a comfortable width.
private struct TipWidth: ViewModifier {
    let long: Bool
    func body(content: Content) -> some View {
        if long { content.frame(width: 240).fixedSize(horizontal: false, vertical: true) }
        else { content.fixedSize() }
    }
}

extension View {
    func hoverTip(_ text: String, edge: VerticalEdge = .bottom, align: HorizontalAlignment = .center) -> some View {
        modifier(HoverTip(text: text, edge: edge, align: align))
    }
    func hoverTipHost() -> some View { modifier(HoverTipHost()) }
}

/// Tiny AppKit view behind the hovered element: answers "is the pointer over me?" in any
/// hosting view (detail, inspector, popovers) without relying on SwiftUI's exit events.
final class PointerProbe {
    weak var view: NSView?
    func containsPointer() -> Bool {
        guard let v = view, let w = v.window, w.isVisible else { return false }
        let p = v.convert(w.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        return v.bounds.insetBy(dx: -2, dy: -2).contains(p)
    }
}

private struct ProbeView: NSViewRepresentable {
    let probe: PointerProbe
    func makeNSView(context: Context) -> NSView {
        let v = PassThroughView(); probe.view = v; return v
    }
    func updateNSView(_ v: NSView, context: Context) { probe.view = v }
}

private final class PassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
