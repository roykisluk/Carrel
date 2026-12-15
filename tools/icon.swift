import AppKit
// Carrel's icon (run: swift tools/icon.swift app/Carrel/Assets.xcassets/AppIcon.appiconset/icon.png): a stack of index cards on library green, the top one a checklist of items, two ticked.
let S = 1024.0
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.translateBy(x: 0, y: S); ctx.scaleBy(x: 1, y: -1)   // top-left origin
func c(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(srgbRed: r/255, green: g/255, blue: b/255, alpha: a) }
func rr(_ r: CGRect, _ k: Double) -> CGPath { CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil) }
// background: library green, lighter at the top
let grad = CGGradient(colorsSpace: nil, colors: [c(40, 104, 76), c(18, 60, 44)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: S), options: [])
// two cards: the one underneath turned a little, both with a soft shadow
let card = CGRect(x: -320, y: -250, width: 640, height: 500)   // drawn around the card's centre
for (angle, centre, fill) in [(-0.13, CGPoint(x: 530, y: 470), c(214, 204, 178)), (0.0, CGPoint(x: 512, y: 548), c(250, 247, 240))] {
  ctx.saveGState(); ctx.translateBy(x: centre.x, y: centre.y); ctx.rotate(by: angle)
  ctx.setShadow(offset: CGSize(width: 0, height: 18), blur: 40, color: c(0, 0, 0, 0.35))
  ctx.setFillColor(fill); ctx.addPath(rr(card, 30)); ctx.fillPath()
  ctx.restoreGState()
}
// the top card's red rule, as on an index card
ctx.setFillColor(c(214, 84, 70)); ctx.fill(CGRect(x: 192, y: 382, width: 640, height: 12))
// three items: a box and a line each, the first two ticked
let gold = c(232, 170, 40)
for i in 0..<3 {
  let y = 436 + Double(i) * 108
  let box = CGRect(x: 258, y: y, width: 72, height: 72)
  ctx.setStrokeColor(c(120, 128, 138)); ctx.setLineWidth(12); ctx.addPath(rr(box, 14)); ctx.strokePath()
  ctx.setFillColor(c(170, 176, 186)); ctx.addPath(rr(CGRect(x: 372, y: y + 23, width: [380, 320, 360][i], height: 26), 13)); ctx.fillPath()
  if i < 2 {
    ctx.setStrokeColor(gold); ctx.setLineWidth(24); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: box.minX + 10, y: box.minY + 34)); ctx.addLine(to: CGPoint(x: box.minX + 34, y: box.minY + 60))
    ctx.addLine(to: CGPoint(x: box.minX + 84, y: box.minY - 6)); ctx.strokePath()
  }
}
let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
