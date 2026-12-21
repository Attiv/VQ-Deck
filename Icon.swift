import AppKit

let dir = CommandLine.arguments[1]
for n in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let px = n * scale
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let g = NSGraphicsContext.current!.cgContext
    g.scaleBy(x: Double(px) / 1024, y: Double(px) / 1024)
    let tile = NSBezierPath(
      roundedRect: NSRect(x: 90, y: 90, width: 844, height: 844), xRadius: 198, yRadius: 198)
    func color(_ r: Double, _ g: Double, _ b: Double) -> NSColor {
      NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }
    NSGradient(colors: [color(9, 14, 37), color(22, 29, 68), color(51, 61, 111)])!.draw(
      in: tile, angle: 72)
    NSColor.white.withAlphaComponent(0.17).setStroke()
    tile.lineWidth = 5
    tile.stroke()
    // Two folded routes meet in a single V.
    let left = NSBezierPath()
    left.move(to: CGPoint(x: 215, y: 720))
    left.curve(
      to: CGPoint(x: 246, y: 772), controlPoint1: CGPoint(x: 203, y: 746),
      controlPoint2: CGPoint(x: 217, y: 772))
    left.line(to: CGPoint(x: 345, y: 772))
    left.curve(
      to: CGPoint(x: 423, y: 723), controlPoint1: CGPoint(x: 384, y: 772),
      controlPoint2: CGPoint(x: 408, y: 754))
    left.line(to: CGPoint(x: 607, y: 335))
    left.curve(
      to: CGPoint(x: 412, y: 311), controlPoint1: CGPoint(x: 562, y: 213),
      controlPoint2: CGPoint(x: 456, y: 215))
    left.close()
    NSGradient(colors: [color(84, 64, 212), color(163, 161, 255), color(243, 244, 255)])!.draw(
      in: left, angle: 110)
    let wing = NSBezierPath()
    wing.move(to: CGPoint(x: 404, y: 329))
    wing.curve(
      to: CGPoint(x: 504, y: 463), controlPoint1: CGPoint(x: 437, y: 323),
      controlPoint2: CGPoint(x: 467, y: 380))
    wing.line(to: CGPoint(x: 622, y: 714))
    wing.curve(
      to: CGPoint(x: 713, y: 772), controlPoint1: CGPoint(x: 642, y: 757),
      controlPoint2: CGPoint(x: 669, y: 772))
    wing.line(to: CGPoint(x: 780, y: 772))
    wing.curve(
      to: CGPoint(x: 812, y: 720), controlPoint1: CGPoint(x: 811, y: 772),
      controlPoint2: CGPoint(x: 825, y: 747))
    wing.line(to: CGPoint(x: 617, y: 315))
    wing.curve(
      to: CGPoint(x: 404, y: 329), controlPoint1: CGPoint(x: 572, y: 216),
      controlPoint2: CGPoint(x: 447, y: 220))
    wing.close()
    NSGradient(colors: [color(65, 91, 255), color(44, 182, 253), color(103, 253, 234)])!.draw(
      in: wing, angle: 62)
    let node = NSBezierPath(ovalIn: NSRect(x: 461, y: 642, width: 104, height: 104))
    NSGradient(starting: color(177, 224, 255), ending: .white)!.draw(in: node, angle: 71)
    NSGraphicsContext.restoreGraphicsState()
    let file = "icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png"
    try bitmap.representation(using: .png, properties: [:])!.write(
      to: URL(fileURLWithPath: dir + "/" + file))
  }
}
