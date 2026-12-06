// Draws the .dmg window's background (T61, owner 2026-11-21: the install's face): a light field with one arrow from
// where the app sits to where the Applications link sits, so "drag it across" needs no words — the picture is the
// same in every language. Run: swift scripts/make-dmg-background.swift — then commit Resources/dmg-background.tiff;
// scripts/release.sh copies it into the .dmg and lays out the window to match the numbers below.
// Light, not graphite: Finder writes the icons' names in dark text on a picture background, which a dark field would
// swallow.
import AppKit

/// The window's content size and the two icon centres, in points from the top left — release.sh uses the same numbers.
let width = 600.0, height = 400.0
let appX = 160.0, linkX = 440.0, iconY = 190.0
let cyanDeep = NSColor(srgbRed: 0.0, green: 0.55, blue: 0.68, alpha: 1)   // Neon.cyan darkened to read on light grey
let top = NSColor(srgbRed: 0.965, green: 0.972, blue: 0.98, alpha: 1)
let bottom = NSColor(srgbRed: 0.91, green: 0.925, blue: 0.94, alpha: 1)

func draw(scale: Double) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)   // points, so the 2x picture is read as the Retina one
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(starting: top, ending: bottom)!.draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: -90)

    // The arrow between the icons (128 pt wide, so it starts and ends 36 pt clear of each), drawn bottom-up.
    let y = height - iconY
    let from = appX + 64 + 36, to = linkX - 64 - 36
    let shaft = NSBezierPath()
    shaft.move(to: NSPoint(x: from, y: y))
    shaft.line(to: NSPoint(x: to - 14, y: y))
    shaft.lineWidth = 5
    shaft.lineCapStyle = .round
    cyanDeep.setStroke()
    shaft.stroke()
    let head = NSBezierPath()
    head.move(to: NSPoint(x: to, y: y))
    head.line(to: NSPoint(x: to - 22, y: y + 14))
    head.line(to: NSPoint(x: to - 22, y: y - 14))
    head.close()
    cyanDeep.setFill()
    head.fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Resources/dmg-background.tiff")
// One TIFF holding the 1x and 2x pictures: Finder picks the one for the screen it is on.
let image = NSImage(size: NSSize(width: width, height: height))
image.addRepresentation(draw(scale: 1))
image.addRepresentation(draw(scale: 2))
guard let tiff = image.tiffRepresentation(using: .lzw, factor: 0) else { fatalError("no TIFF") }
try tiff.write(to: out)
print("wrote \(out.path) (\(tiff.count / 1024) KB)")
