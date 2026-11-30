import AppKit
let S: CGFloat = 1024
let img = NSImage(size: NSSize(width: S, height: S))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
// macOS icon grid: 824x824 body, centered, radius ~185
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let path = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.35).cgColor)
ctx.addPath(path); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState(); ctx.addPath(path); ctx.clip()
let cs = CGColorSpaceCreateDeviceRGB()
let g = CGGradient(colorsSpace: cs, colors: [
  NSColor(srgbRed: 0.20, green: 0.16, blue: 0.62, alpha: 1).cgColor,
  NSColor(srgbRed: 0.27, green: 0.38, blue: 0.98, alpha: 1).cgColor,
  NSColor(srgbRed: 0.18, green: 0.80, blue: 0.92, alpha: 1).cgColor] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(g, start: CGPoint(x: 100, y: 100), end: CGPoint(x: 924, y: 924), options: [])
// soft top highlight
let hl = CGGradient(colorsSpace: cs, colors: [NSColor.white.withAlphaComponent(0.28).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(hl, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 560), options: [])
// treemap tiles
func tile(_ r: CGRect, _ a: CGFloat, _ c: NSColor = .white) {
  let p = CGPath(roundedRect: r, cornerWidth: 34, cornerHeight: 34, transform: nil)
  ctx.addPath(p); ctx.setFillColor(c.withAlphaComponent(a).cgColor); ctx.fillPath()
  ctx.addPath(p); ctx.setStrokeColor(NSColor.white.withAlphaComponent(min(1, a + 0.25)).cgColor); ctx.setLineWidth(3); ctx.strokePath()
}
let m: CGFloat = 214, gap: CGFloat = 22, W: CGFloat = 596
let x0 = m, y0 = m
tile(CGRect(x: x0, y: y0, width: 340, height: W), 0.92)
tile(CGRect(x: x0 + 340 + gap, y: y0 + 300 + gap, width: W - 340 - gap, height: W - 300 - gap), 0.62)
tile(CGRect(x: x0 + 340 + gap, y: y0 + 140 + gap, width: W - 340 - gap, height: 160), 0.42)
tile(CGRect(x: x0 + 340 + gap, y: y0, width: 120, height: 140), 0.30)
tile(CGRect(x: x0 + 340 + gap + 120 + gap, y: y0, width: W - 340 - 2*gap - 120, height: 140), 0.22)
// bar on the big tile (like a size bar)
let bar = CGPath(roundedRect: CGRect(x: x0 + 48, y: y0 + 64, width: 244, height: 30), cornerWidth: 15, cornerHeight: 15, transform: nil)
ctx.addPath(bar); ctx.setFillColor(NSColor(srgbRed: 0.27, green: 0.38, blue: 0.98, alpha: 0.9).cgColor); ctx.fillPath()
let bar2 = CGPath(roundedRect: CGRect(x: x0 + 48, y: y0 + 120, width: 170, height: 30), cornerWidth: 15, cornerHeight: 15, transform: nil)
ctx.addPath(bar2); ctx.setFillColor(NSColor(srgbRed: 0.20, green: 0.16, blue: 0.62, alpha: 0.55).cgColor); ctx.fillPath()
ctx.restoreGState()
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
