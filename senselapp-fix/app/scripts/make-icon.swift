// Draws Resources/AppIcon.icns: a Morph-like pad with a check mark.
//   swift scripts/make-icon.swift Resources/AppIcon.icns
import AppKit

let output = CommandLine.arguments[1]
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(getpid()).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func color(_ hex: Int) -> NSColor {
  NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}
func rounded(_ rect: NSRect, _ radius: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius) }

for size in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let pixels = size * scale
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)

    NSGradient(starting: color(0x2F9E8F), ending: color(0x56CDB4))!
      .draw(in: rounded(NSRect(x: 100, y: 100, width: 824, height: 824), 185), angle: 90)
    color(0x20262B).setFill()
    rounded(NSRect(x: 200, y: 310, width: 624, height: 404), 56).fill()
    color(0x3A444B).setFill()
    rounded(NSRect(x: 236, y: 346, width: 552, height: 332), 28).fill()

    let check = NSBezierPath()
    check.move(to: NSPoint(x: 392, y: 512))
    check.line(to: NSPoint(x: 480, y: 424))
    check.line(to: NSPoint(x: 640, y: 600))
    check.lineWidth = 58
    check.lineCapStyle = .round
    check.lineJoinStyle = .round
    NSColor.white.setStroke()
    check.stroke()
    NSGraphicsContext.restoreGraphicsState()

    let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
    try bitmap.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
  }
}
let iconutil = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", "-o", output, iconset.path])
iconutil.waitUntilExit()
try FileManager.default.removeItem(at: iconset)
exit(iconutil.terminationStatus)
