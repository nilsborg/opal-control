// Renders the app icon to a 1024×1024 PNG: a lens inside a warm-to-cool color-temperature ring.
import AppKit

let size = 1024.0
let out = CommandLine.arguments[1]
let cs = CGColorSpace(name: CGColorSpace.displayP3)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(colorSpace: cs, components: [r, g, b, a])! }
let c = CGPoint(x: size / 2, y: size / 2)
func circle(_ r: Double) -> CGPath { CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil) }
func radial(_ colors: [CGColor], _ locs: [CGFloat], from: CGPoint, _ r0: Double, to: CGPoint, _ r1: Double) {
    ctx.drawRadialGradient(CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locs)!,
                           startCenter: from, startRadius: r0, endCenter: to, endRadius: r1, options: [.drawsAfterEndLocation])
}

// Squircle body (macOS grid: 824 pt with ~185 pt corners), soft drop shadow.
let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: rgb(0, 0, 0, 0.35))
ctx.addPath(body); ctx.setFillColor(rgb(0.13, 0.14, 0.17)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState(); ctx.addPath(body); ctx.clip()
ctx.drawLinearGradient(CGGradient(colorsSpace: cs, colors: [rgb(0.25, 0.26, 0.31), rgb(0.09, 0.09, 0.12)] as CFArray, locations: [0, 1])!,
                       start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
ctx.restoreGState()

// Color-temperature ring: warm amber → white → cool blue, going round.
let ringOuter = 330.0, ringInner = 282.0
ctx.saveGState()
ctx.addPath(circle(ringOuter)); ctx.addPath(circle(ringInner)); ctx.clip(using: .evenOdd)
// Hand-rolled conic gradient: thin wedges, warm at the bottom-left, cool at the top-right.
let stops: [(Double, [Double])] = [(0, [1.0, 0.60, 0.20]), (0.25, [1.0, 0.93, 0.82]), (0.5, [0.42, 0.68, 1.0]), (0.75, [1.0, 0.93, 0.82]), (1, [1.0, 0.60, 0.20])]
func color(at t: Double) -> CGColor {
    let i = max(1, stops.firstIndex { $0.0 >= t } ?? 1)
    let (t0, a) = stops[i - 1], (t1, b) = stops[i], f = (t - t0) / (t1 - t0)
    return rgb(a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f)
}
let steps = 720
for i in 0..<steps {
    let t = Double(i) / Double(steps)
    let a0 = -3 * .pi / 4 + t * 2 * .pi, a1 = a0 + 2 * .pi / Double(steps) + 0.004
    ctx.move(to: c); ctx.addArc(center: c, radius: ringOuter + 2, startAngle: a0, endAngle: a1, clockwise: false); ctx.closePath()
    ctx.setFillColor(color(at: t)); ctx.fillPath()
}
ctx.restoreGState()

// Lens barrel.
ctx.saveGState(); ctx.addPath(circle(262)); ctx.clip()
radial([rgb(0.20, 0.21, 0.25), rgb(0.05, 0.05, 0.07)], [0, 1], from: CGPoint(x: c.x, y: c.y + 120), 0, to: c, 262)
ctx.restoreGState()
for (r, w, a) in [(262.0, 4.0, 0.16), (214.0, 3.0, 0.10), (178.0, 2.0, 0.08)] {
    ctx.addPath(circle(r - w / 2)); ctx.setStrokeColor(rgb(1, 1, 1, a)); ctx.setLineWidth(w); ctx.strokePath()
}

// Glass with a hexagonal aperture.
ctx.saveGState(); ctx.addPath(circle(170)); ctx.clip()
radial([rgb(0.18, 0.30, 0.55), rgb(0.06, 0.08, 0.16), rgb(0.02, 0.02, 0.04)], [0, 0.55, 1],
       from: CGPoint(x: c.x + 40, y: c.y - 40), 0, to: c, 170)
let hex = CGMutablePath()
for i in 0..<6 {
    let a = Double(i) * .pi / 3 + .pi / 6
    let p = CGPoint(x: c.x + 92 * cos(a), y: c.y + 92 * sin(a))
    i == 0 ? hex.move(to: p) : hex.addLine(to: p)
}
hex.closeSubpath()
// Aperture blades: thin lines from each corner, like overlapping blade edges.
for i in 0..<6 {
    let a = Double(i) * .pi / 3 + .pi / 6
    let p = CGPoint(x: c.x + 92 * cos(a), y: c.y + 92 * sin(a))
    let q = CGPoint(x: p.x + 200 * cos(a + .pi / 2.6), y: p.y + 200 * sin(a + .pi / 2.6))
    ctx.move(to: p); ctx.addLine(to: q)
}
ctx.setStrokeColor(rgb(1, 1, 1, 0.10)); ctx.setLineWidth(3); ctx.strokePath()
ctx.addPath(hex); ctx.setFillColor(rgb(0.01, 0.01, 0.02)); ctx.fillPath()
ctx.restoreGState()

// Highlights on the glass.
ctx.saveGState(); ctx.addPath(circle(170)); ctx.clip()
radial([rgb(1, 1, 1, 0.55), rgb(1, 1, 1, 0)], [0, 1], from: CGPoint(x: c.x - 70, y: c.y + 78), 0, to: CGPoint(x: c.x - 70, y: c.y + 78), 62)
radial([rgb(1, 0.75, 0.45, 0.35), rgb(1, 0.75, 0.45, 0)], [0, 1], from: CGPoint(x: c.x + 82, y: c.y - 86), 0, to: CGPoint(x: c.x + 82, y: c.y - 86), 40)
ctx.restoreGState()

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
