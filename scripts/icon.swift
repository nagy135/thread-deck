import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let pixels = size * scale
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = context
    let factor = CGFloat(pixels) / 1024
    context.cgContext.scaleBy(x: factor, y: factor)
    let tile = NSBezierPath(
      roundedRect: NSRect(x: 96, y: 96, width: 832, height: 832),
      xRadius: 188, yRadius: 188)
    NSGradient(
      starting: NSColor(srgbRed: 1, green: 0.62, blue: 0.26, alpha: 1),
      ending: NSColor(srgbRed: 0.80, green: 0.16, blue: 0.36, alpha: 1))!
      .draw(in: tile, angle: -65)
    let symbol = NSImage(systemSymbolName: "rectangle.stack.fill", accessibilityDescription: nil)!
      .withSymbolConfiguration(.init(pointSize: 480, weight: .semibold))!
    let height = 560 * symbol.size.height / symbol.size.width
    let bounds = NSRect(x: 232, y: 512 - height / 2, width: 560, height: height)
    context.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
    symbol.draw(in: bounds)
    NSColor.white.setFill()
    bounds.fill(using: .sourceAtop)
    context.cgContext.endTransparencyLayer()
    NSGraphicsContext.restoreGraphicsState()
    let suffix = scale == 2 ? "@2x" : ""
    let file = directory.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
    try bitmap.representation(using: .png, properties: [:])!.write(to: file)
  }
}
