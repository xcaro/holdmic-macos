import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

typealias Point = CGPoint
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let c = CGContext(
  data: nil, width: 2048, height: 2048, bitsPerComponent: 8, bytesPerRow: 0,
  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
c.scaleBy(x: 2, y: 2)
c.translateBy(x: 0, y: 1024)
c.scaleBy(x: 1, y: -1)
func p(_ x: CGFloat, _ y: CGFloat) -> Point { Point(x: x, y: y) }
func color(_ rgb: Int) -> CGColor {
  CGColor(
    colorSpace: space,
    components: [
      CGFloat(rgb >> 16) / 255, CGFloat(rgb >> 8 & 255) / 255, CGFloat(rgb & 255) / 255, 1,
    ])!
}
func tile(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
  let q = CGMutablePath()
  let k: CGFloat = 0.67
  q.move(to: p(x + r, y))
  q.addLine(to: p(x + w - r, y))
  q.addCurve(
    to: p(x + w, y + r), control1: p(x + w - r + r * k, y), control2: p(x + w, y + r - r * k))
  q.addLine(to: p(x + w, y + h - r))
  q.addCurve(
    to: p(x + w - r, y + h), control1: p(x + w, y + h - r + r * k),
    control2: p(x + w - r + r * k, y + h))
  q.addLine(to: p(x + r, y + h))
  q.addCurve(
    to: p(x, y + h - r), control1: p(x + r - r * k, y + h), control2: p(x, y + h - r + r * k))
  q.addLine(to: p(x, y + r))
  q.addCurve(to: p(x + r, y), control1: p(x, y + r - r * k), control2: p(x + r - r * k, y))
  q.closeSubpath()
  return q
}
func pill(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGPath {
  let r = min(w, h) / 2
  return CGPath(
    roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r,
    transform: nil)
}
func fill(_ shape: CGPath, _ col: CGColor) {
  c.addPath(shape)
  c.setFillColor(col)
  c.fillPath()
}

let indigo = color(0x433ef2)
let mint = color(0x68f7d6)
let white = color(0xffffff)
fill(tile(100, 100, 824, 824, 238), indigo)

// Align the capsule to the pixel grid and simplify the waveform at small sizes.
let style = CommandLine.arguments.last
let small = style == "--small" || style == "--tiny"
let center: Point
let width: CGFloat
let heights: [CGFloat]
switch style {
case "--tiny": // 16 px
  center = p(512, 448)
  width = 256
  heights = []
case "--small": // 32 px
  center = p(512, 480)
  width = 320
  heights = [96, 224, 96]
default:
  center = p(512, 472)
  width = 280
  heights = [64, 140, 208, 120, 60]
}

// The capsule and cradle share the center of their lower arcs.
let radius: CGFloat = small ? 240 : 224
let stroke: CGFloat = small ? 96 : 72
let bow = CGMutablePath()
bow.move(to: p(center.x - radius, center.y - 32))
bow.addArc(center: center, radius: radius, startAngle: .pi, endAngle: 0, clockwise: true)
bow.addLine(to: p(center.x + radius, center.y - 32))
fill(bow.copy(strokingWithWidth: stroke, lineCap: .round, lineJoin: .round, miterLimit: 10), mint)
fill(pill(center.x - stroke / 2, center.y + radius - stroke / 2, stroke, stroke * 2), mint)

let top: CGFloat = small ? 224 : 220
let height = center.y + width / 2 - top
fill(pill(center.x - width / 2, top, width, height), white)

let barWidth: CGFloat = small ? 54 : 32
let spacing: CGFloat = small ? 84 : 48
for (index, h) in heights.enumerated() {
  let x = center.x + CGFloat(index - heights.count / 2) * spacing
  fill(pill(x - barWidth / 2, top + (height - h) / 2, barWidth, h), indigo)
}

let out = URL(fileURLWithPath: ".build/icon-master.png")
let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, c.makeImage()!, nil)
guard CGImageDestinationFinalize(dest) else { fatalError() }
