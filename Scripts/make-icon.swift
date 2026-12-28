// Draws Resources/AppIcon.icns. Run with `make icon`.
import AppKit

let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("Hopdeck.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func draw(_ side: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = NSAffineTransform()
    scale.scale(by: CGFloat(side) / 1024)
    scale.concat()
    NSGradient(starting: NSColor(srgbRed: 0.13, green: 0.17, blue: 0.25, alpha: 1),
               ending: NSColor(srgbRed: 0.06, green: 0.08, blue: 0.13, alpha: 1))!
        .draw(in: NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                               xRadius: 185, yRadius: 185), angle: -90)
    // Three cards in a deck; the one in front has hopped up.
    for (x, y, color) in [(230.0, 330.0, NSColor(white: 1, alpha: 0.22)),
                          (574.0, 330.0, NSColor(white: 1, alpha: 0.22)),
                          (372.0, 420.0, NSColor(srgbRed: 1, green: 0.72, blue: 0.2, alpha: 1))] {
        color.setFill()
        let side = x == 372 ? 280.0 : 220.0
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: side, height: side), xRadius: 58, yRadius: 58).fill()
    }
    NSColor(srgbRed: 1, green: 0.72, blue: 0.2, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 432, y: 300, width: 160, height: 36), xRadius: 18, yRadius: 18).fill()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! draw(size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try! draw(size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try! tool.run()
tool.waitUntilExit()
exit(tool.terminationStatus)
