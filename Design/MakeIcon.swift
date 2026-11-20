// Renders the Lens app icon (1024×1024, full-bleed; macOS applies the rounded-square mask).
// Usage: swiftc -O Design/MakeIcon.swift -o /tmp/makeicon && /tmp/makeicon Design/AppIcon-1024.png
//        then regenerate Lens/Assets.xcassets/AppIcon.appiconset with sips -z.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.displayP3)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: cs, components: [r, g, b, a])! }
func radial(_ colors: [CGColor], _ locs: [CGFloat], center: CGPoint, r0: CGFloat = 0, r1: CGFloat, clip: CGRect? = nil) {
    let g = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locs)!
    ctx.saveGState()
    if let clip { ctx.addEllipse(in: clip); ctx.clip() }
    ctx.drawRadialGradient(g, startCenter: center, startRadius: r0, endCenter: center, endRadius: r1, options: [.drawsAfterEndLocation])
    ctx.restoreGState()
}
func circle(_ center: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r) }
let mid = CGPoint(x: S / 2, y: S / 2)

// 1. Full-bleed graphite background (macOS applies the rounded-square mask).
let bg = CGGradient(colorsSpace: cs, colors: [c(0.20, 0.21, 0.23), c(0.07, 0.07, 0.08)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: S), end: CGPoint(x: 0, y: 0), options: [])
radial([c(1, 1, 1, 0.10), c(1, 1, 1, 0)], [0, 1], center: CGPoint(x: S * 0.5, y: S * 0.86), r1: S * 0.6)

// 2. Lens barrel: drop shadow + brushed metal ring.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: c(0, 0, 0, 0.6))
ctx.setFillColor(c(0.12, 0.12, 0.13)); ctx.fillEllipse(in: circle(mid, 330))
ctx.restoreGState()
let metal = CGGradient(colorsSpace: cs, colors: [c(0.86, 0.87, 0.89), c(0.45, 0.46, 0.49), c(0.78, 0.79, 0.81), c(0.30, 0.31, 0.33)] as CFArray,
                       locations: [0, 0.4, 0.62, 1])!
ctx.saveGState(); ctx.addEllipse(in: circle(mid, 330)); ctx.clip()
ctx.drawLinearGradient(metal, start: CGPoint(x: S * 0.2, y: S * 0.85), end: CGPoint(x: S * 0.8, y: S * 0.15), options: [])
ctx.restoreGState()
// Inner bevel
ctx.setFillColor(c(0.05, 0.05, 0.06)); ctx.fillEllipse(in: circle(mid, 292))
ctx.setStrokeColor(c(1, 1, 1, 0.12)); ctx.setLineWidth(3); ctx.strokeEllipse(in: circle(mid, 290))

// 3. Focus-scale ticks around the barrel.
ctx.saveGState()
ctx.translateBy(x: mid.x, y: mid.y)
for i in 0..<60 {
    let long = i % 5 == 0
    ctx.saveGState()
    ctx.rotate(by: CGFloat(i) * .pi * 2 / 60)
    ctx.setFillColor(c(0.1, 0.1, 0.11, long ? 0.85 : 0.55))
    ctx.fill(CGRect(x: -2, y: 300, width: 4, height: long ? 24 : 13))
    ctx.restoreGState()
}
ctx.restoreGState()

// 4. Glass: deep blue-violet with concentric element rings.
radial([c(0.16, 0.20, 0.38), c(0.06, 0.07, 0.14), c(0.01, 0.01, 0.03)], [0, 0.55, 1], center: CGPoint(x: S * 0.47, y: S * 0.53), r1: 262, clip: circle(mid, 262))
for (r, a) in [(220.0, 0.10), (168.0, 0.14), (118.0, 0.18)] as [(CGFloat, CGFloat)] {
    ctx.setStrokeColor(c(0.55, 0.65, 1, a)); ctx.setLineWidth(2.5); ctx.strokeEllipse(in: circle(mid, r))
}
// Pupil
radial([c(0.02, 0.02, 0.05), c(0, 0, 0)], [0, 1], center: mid, r1: 82, clip: circle(mid, 82))
// Coating reflections (magenta/green arcs like real multicoated glass)
ctx.saveGState(); ctx.addEllipse(in: circle(mid, 262)); ctx.clip()
radial([c(0.85, 0.35, 0.95, 0.35), c(0.85, 0.35, 0.95, 0)], [0, 1], center: CGPoint(x: S * 0.62, y: S * 0.38), r1: 150)
radial([c(0.30, 0.95, 0.70, 0.22), c(0.30, 0.95, 0.70, 0)], [0, 1], center: CGPoint(x: S * 0.40, y: S * 0.66), r1: 110)
ctx.restoreGState()
// Specular highlight
ctx.saveGState(); ctx.addEllipse(in: circle(mid, 262)); ctx.clip()
radial([c(1, 1, 1, 0.75), c(1, 1, 1, 0)], [0, 1], center: CGPoint(x: S * 0.40, y: S * 0.64), r1: 58)
radial([c(1, 1, 1, 0.35), c(1, 1, 1, 0)], [0, 1], center: CGPoint(x: S * 0.585, y: S * 0.415), r1: 22)
ctx.restoreGState()

// 5. Yellow accent dot (the app's selection color) on the barrel, like a mount index.
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 10, color: c(1, 0.84, 0.04, 0.8))
ctx.setFillColor(c(1, 0.84, 0.04)); ctx.fillEllipse(in: circle(CGPoint(x: mid.x, y: mid.y + 311), 13))
ctx.restoreGState()

let img = ctx.makeImage()!
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, img, nil)
CGImageDestinationFinalize(dest)
print("wrote", url.path)
