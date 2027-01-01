import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

typealias Point = CGPoint
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let c = CGContext(
  data: nil, width: 2048, height: 2048, bitsPerComponent: 8, bytesPerRow: 0,
  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// Draw on a 128-point grid with the origin at the top left.
let scale = CGFloat(c.width) / 128
c.translateBy(x: 0, y: CGFloat(c.height))
c.scaleBy(x: scale, y: -scale)
func p(_ x: CGFloat, _ y: CGFloat) -> Point { Point(x: x, y: y) }
func color(_ rgb: Int) -> CGColor {
  CGColor(
    colorSpace: space,
    components: [
      CGFloat(rgb >> 16) / 255, CGFloat(rgb >> 8 & 255) / 255, CGFloat(rgb & 255) / 255, 1,
    ])!
}
func tile() -> CGPath {
  let q = CGMutablePath()
  q.move(to: p(42, 12.5))
  q.addLine(to: p(86, 12.5))
  q.addCurve(to: p(115.5, 42), control1: p(105.8, 12.5), control2: p(115.5, 22.2))
  q.addLine(to: p(115.5, 86))
  q.addCurve(to: p(86, 115.5), control1: p(115.5, 105.8), control2: p(105.8, 115.5))
  q.addLine(to: p(42, 115.5))
  q.addCurve(to: p(12.5, 86), control1: p(22.2, 115.5), control2: p(12.5, 105.8))
  q.addLine(to: p(12.5, 42))
  q.addCurve(to: p(42, 12.5), control1: p(12.5, 22.2), control2: p(22.2, 12.5))
  q.closeSubpath()
  return q
}
func shield() -> CGPath {
  // The notch between the two rounded tips forms the microphone stem.
  let q = CGMutablePath()
  q.move(to: p(60, 80.7))
  q.addLine(to: p(60, 96.8))
  q.addQuadCurve(to: p(55.4, 100.2), control: p(60, 102.6))
  q.addCurve(to: p(29, 59), control1: p(39.4, 91.8), control2: p(29, 78.5))
  q.addLine(to: p(29, 43.2))
  q.addQuadCurve(to: p(34.5, 35.3), control: p(29, 37.3))
  q.addLine(to: p(60.3, 25.9))
  q.addQuadCurve(to: p(67.7, 25.9), control: p(64, 24.55))
  q.addLine(to: p(93.5, 35.3))
  q.addQuadCurve(to: p(99, 43.2), control: p(99, 37.3))
  q.addLine(to: p(99, 59))
  q.addCurve(to: p(72.6, 100.2), control1: p(99, 78.5), control2: p(88.6, 91.8))
  q.addQuadCurve(to: p(68, 96.8), control: p(68, 102.6))
  q.addLine(to: p(68, 80.7))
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

let navy = color(0x101e36)
let white = color(0xffffff)
fill(tile(), navy)
fill(shield(), white)

let bow = CGMutablePath()
bow.move(to: p(43, 58))
bow.addArc(center: p(64, 59.7), radius: 21, startAngle: .pi, endAngle: 0, clockwise: true)
bow.addLine(to: p(85, 58))
fill(bow.copy(strokingWithWidth: 8, lineCap: .round, lineJoin: .round, miterLimit: 10), navy)

// Omit the waveform at 16 and 32 px. At 16 px, also leave a pixel
// between the bottom of the capsule and the cradle.
switch CommandLine.arguments.last {
case "--tiny":
  fill(pill(55, 38, 18, 26), navy)
case "--small":
  fill(pill(52.7, 38.5, 22.6, 32.5), navy)
default:
  fill(pill(51.75, 37.75, 24.5, 34), navy)
  fill(pill(57.1, 50.5, 3, 8.5), white)
  fill(pill(62.5, 46.75, 3, 16), white)
  fill(pill(67.9, 50.5, 3, 8.5), white)
}

let out = URL(fileURLWithPath: ".build/icon-master.png")
let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, c.makeImage()!, nil)
guard CGImageDestinationFinalize(dest) else { fatalError() }
