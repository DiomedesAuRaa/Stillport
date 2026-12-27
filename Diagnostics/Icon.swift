import AppKit

for n in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let size = n * scale
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(size) / 1024)
    transform.concat()
    let rect = NSRect(x: 84, y: 84, width: 856, height: 856)
    let shape = NSBezierPath(roundedRect: rect, xRadius: 190, yRadius: 190)
    NSGradient(
      starting: NSColor(red: 0.06, green: 0.24, blue: 0.36, alpha: 1),
      ending: NSColor(red: 0.035, green: 0.62, blue: 0.65, alpha: 1))!.draw(in: shape, angle: 65)
    let config = NSImage.SymbolConfiguration(pointSize: 480, weight: .medium).applying(
      .init(paletteColors: [.white, .systemMint]))
    let symbol = NSImage(
      systemSymbolName: "arrow.down.to.line.circle.fill", accessibilityDescription: nil)!
      .withSymbolConfiguration(config)!
    symbol.draw(in: NSRect(x: 215, y: 215, width: 594, height: 594))
    let suffix = scale == 1 ? "" : "@2x"
    try rep.representation(using: .png, properties: [:])!.write(
      to: URL(fileURLWithPath: ".build/Stillport.iconset/icon_\(n)x\(n)\(suffix).png"))
  }
}
