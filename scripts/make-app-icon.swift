// Draws the app icon: a relay mesh of person glyphs ending at "you".
// Usage: swift scripts/make-app-icon.swift <output.png>
// Writes an opaque 1024 x 1024 sRGB PNG (no alpha channel).
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-app-icon.swift <output.png>\n".utf8))
    exit(2)
}
let outURL = URL(fileURLWithPath: CommandLine.arguments[1])

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ hex: UInt32) -> CGColor {
    CGColor(colorSpace: srgb, components: [
        CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, 1,
    ])!
}
let blue = rgb(0x2F5FE3), navy = rgb(0x0B1033), lineColor = rgb(0xB4C2F2), white = rgb(0xFFFFFF)

// noneSkipLast: opaque pixels, no alpha channel in the output file.
guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                          space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { exit(1) }
// Flip to a top-left origin so the layout reads top to bottom.
ctx.translateBy(x: 0, y: CGFloat(size))
ctx.scaleBy(x: 1, y: -1)
ctx.setFillColor(white)
ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

// Layout (all inside the central 76 percent: 123...901 on both axes).
let cx: CGFloat = 512
let topY: CGFloat = 225, midY: CGFloat = 505, youY: CGFloat = 790
let dx: CGFloat = 290
let upperScale: CGFloat = 170, youScale: CGFloat = 215
let top = [CGPoint(x: cx - dx, y: topY), CGPoint(x: cx, y: topY), CGPoint(x: cx + dx, y: topY)]
let mid = [CGPoint(x: cx - dx / 2, y: midY), CGPoint(x: cx + dx / 2, y: midY)]
let you = CGPoint(x: cx, y: youY)

// Mesh edges. Each edge stops a little short of the glyphs it joins (caps are round).
let lineWidth = CGFloat(size) * 0.024
let pad: CGFloat = 6 + lineWidth / 2
ctx.setStrokeColor(lineColor)
ctx.setLineWidth(lineWidth)
ctx.setLineCap(.round)

func headCenter(_ c: CGPoint, _ s: CGFloat) -> CGPoint { CGPoint(x: c.x, y: c.y - 0.29 * s) }
func stroke(_ a: CGPoint, _ b: CGPoint) {
    ctx.move(to: a)
    ctx.addLine(to: b)
    ctx.strokePath()
}
/// Horizontal link at neck height, between the heads' sides.
func level(_ a: CGPoint, _ b: CGPoint, _ s: CGFloat) {
    let y = a.y - 0.07 * s
    let inset = 0.25 * s + pad + 6
    stroke(CGPoint(x: a.x + inset, y: y), CGPoint(x: b.x - inset, y: y))
}
/// Link from the underside of an upper glyph's shoulders to the head of a lower one.
func down(_ upper: CGPoint, _ us: CGFloat, _ lower: CGPoint, _ ls: CGFloat) {
    let sign: CGFloat = lower.x < upper.x ? -1 : 1
    let start = CGPoint(x: upper.x + sign * 0.2 * us, y: upper.y + 0.5 * us + pad)
    let target = headCenter(lower, ls)
    let dxv = target.x - start.x, dyv = target.y - start.y
    let len = (dxv * dxv + dyv * dyv).squareRoot()
    let back = 0.25 * ls + pad
    stroke(start, CGPoint(x: target.x - dxv / len * back, y: target.y - dyv / len * back))
}

level(top[0], top[1], upperScale)
level(top[1], top[2], upperScale)
level(mid[0], mid[1], upperScale)
for (u, l) in [(top[0], mid[0]), (top[1], mid[0]), (top[1], mid[1]), (top[2], mid[1])] {
    down(u, upperScale, l, upperScale)
}
down(mid[0], upperScale, you, youScale)
down(mid[1], upperScale, you, youScale)

/// Head circle above a rounded-shoulders shape, centred on `c`.
func glyph(at c: CGPoint, scale s: CGFloat, color: CGColor) {
    let head = CGRect(x: c.x - 0.25 * s, y: c.y - 0.54 * s, width: 0.5 * s, height: 0.5 * s)
    let w = 0.92 * s, h = 0.38 * s
    let bottom = c.y + 0.5 * s
    let shoulders = CGMutablePath()
    shoulders.move(to: CGPoint(x: c.x - w / 2, y: bottom))
    shoulders.addLine(to: CGPoint(x: c.x - w / 2, y: bottom - h * 0.45))
    shoulders.addCurve(to: CGPoint(x: c.x, y: bottom - h),
                       control1: CGPoint(x: c.x - w / 2, y: bottom - h),
                       control2: CGPoint(x: c.x - w * 0.25, y: bottom - h))
    shoulders.addCurve(to: CGPoint(x: c.x + w / 2, y: bottom - h * 0.45),
                       control1: CGPoint(x: c.x + w * 0.25, y: bottom - h),
                       control2: CGPoint(x: c.x + w / 2, y: bottom - h))
    shoulders.addLine(to: CGPoint(x: c.x + w / 2, y: bottom))
    shoulders.closeSubpath()

    ctx.setFillColor(color)
    ctx.addEllipse(in: head)
    ctx.fillPath()
    ctx.addPath(shoulders)
    ctx.fillPath()
}

for p in top + mid { glyph(at: p, scale: upperScale, color: blue) }
glyph(at: you, scale: youScale, color: navy)

guard let image = ctx.makeImage(),
      let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil)
else { exit(1) }
CGImageDestinationAddImage(dest, image, nil)
guard CGImageDestinationFinalize(dest) else { exit(1) }
