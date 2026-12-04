import AppKit

// Renders the RingApp icon (1024x1024 PNG): a dark background, a gold ring
// seen from the front, a white microphone "stone" on top of the band, and
// small white sound arcs beside it.
// Run on the macOS build runner before XcodeGen generates the project:
//   swift Tools/render_icon.swift
// The PNG is a build artifact and is intentionally not committed.

let size = 1024
let out = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Sources/RingApp/Assets.xcassets/AppIcon.appiconset/icon-1024.png"

guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0),
      let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
    FileHandle.standardError.write("failed to create bitmap context\n".data(using: .utf8)!)
    exit(1)
}
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = ctx

let bounds = NSRect(x: 0, y: 0, width: size, height: size)
let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.13, green: 0.10, blue: 0.16, alpha: 1),
    NSColor(calibratedRed: 0.04, green: 0.03, blue: 0.06, alpha: 1),
])
gradient?.draw(in: bounds, angle: -90)

// The ring band (gold, thick stroke).
let gold = NSColor(calibratedRed: 0.98, green: 0.72, blue: 0.25, alpha: 1)
let center = NSPoint(x: 472, y: 452)
let band = NSBezierPath(ovalIn: NSRect(x: center.x - 238, y: center.y - 238,
                                      width: 476, height: 476))
gold.setStroke()
band.lineWidth = 64
band.stroke()

// The microphone "stone" on top of the band (white pill with a grille dot).
let stoneRect = NSRect(x: center.x - 62, y: center.y + 208, width: 124, height: 168)
let stone = NSBezierPath(roundedRect: stoneRect, xRadius: 62, yRadius: 62)
NSColor.white.setFill()
stone.fill()
let grille = NSBezierPath(ovalIn: NSRect(x: center.x - 14, y: center.y + 268,
                                         width: 28, height: 28))
NSColor(calibratedRed: 0.10, green: 0.08, blue: 0.14, alpha: 1).setFill()
grille.fill()

// Sound arcs (white), upper right of the stone.
NSColor.white.setStroke()
for radius: CGFloat in [120, 190] {
    let arc = NSBezierPath()
    arc.appendArc(withCenter: NSPoint(x: center.x + 40, y: center.y + 260),
                  radius: radius, startAngle: 25, endAngle: 75, clockwise: false)
    arc.lineWidth = 30
    arc.lineCapStyle = .round
    arc.stroke()
}

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write("png encode failed\n".data(using: .utf8)!)
    exit(1)
}
let url = URL(fileURLWithPath: out)
try! FileManager.default.createDirectory(
    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
try! png.write(to: url)
print("wrote \(out)")
