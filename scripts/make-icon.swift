// Draws Steinra's app icon from one S: Resources/AppIcon.icon for the Mac and Resources/AppIcon.ico for Windows.
// Run: swift scripts/make-icon.swift — then commit both; bundle.sh compiles the .icon with actool.
//
// The mark (owner, 2026-11-27: like Cairn: Skill Tree's icon, but an S; then: its background glass, like macOS's; then
// option 2, frosted blue glass): Cairn's construction — one stroke dim at its foot, bright at its top, an amber light at
// its upper end — as an S on frosted blue glass. The Mac gets an Icon Composer icon (`.icon`): macOS 26+ draws the glass itself (rim light, the glass
// S, the dark, clear and tinted looks), and actool adds flat pictures for macOS 15–25. Windows has no system glass, so
// its .ico is drawn here with the colours measured from macOS's own rendering of the .icon (2026-11-27).
// The S path is Cairn's early S trail (Cairn MacOS/Scripts/make-icon.swift, `drawTrail`) at its C's proportions.
import AppKit

// MARK: - The S, in the icon's 1024 canvas (y down, as in SVG)

/// Centreline of the S (Cairn's 48-unit trail, scaled 0.86 about the letter's centre: about 0.68 of the canvas tall).
let sPath: CGPath = {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 671.6, y: 317.7))
    p.addCurve(to: CGPoint(x: 352.4, y: 385.6), control1: CGPoint(x: 671.6, y: 180.1), control2: CGPoint(x: 352.4, y: 180.1))
    p.addCurve(to: CGPoint(x: 671.6, y: 659.0), control1: CGPoint(x: 352.4, y: 567.2), control2: CGPoint(x: 671.6, y: 453.5))
    p.addCurve(to: CGPoint(x: 352.4, y: 704.8), control1: CGPoint(x: 671.6, y: 840.6), control2: CGPoint(x: 352.4, y: 840.6))
    return p
}()
let head = CGPoint(x: 671.6, y: 317.7)  // the S's upper end, where the light sits
let sTop: CGFloat = 223, sFoot: CGFloat = 801  // outer extent of the letter, for its gradient
let lightRadius: CGFloat = 80

/// The S as a filled outline, not a stroke: macOS's glass drew a hairline seam through a stroked SVG path (seen
/// 2026-11-27). `width` 120 = 0.117 of the canvas; 108 at 32 px and below keeps the S's two counters open.
func sOutline(width: CGFloat) -> CGPath {
    sPath.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10).normalized()
}

/// Cairn's stroke colours, dim to bright, and its amber light.
let strokeStops: [(CGFloat, String)] = [(0, "#35516F"), (0.55, "#7FB6FF"), (1, "#EAF4FF")]
let amberHex = "#FFB454"

func color(_ hex: String, _ alpha: CGFloat = 1) -> CGColor {
    let v = Int(hex.dropFirst(), radix: 16)!
    return CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255,
                   blue: CGFloat(v & 255) / 255, alpha: alpha)
}

// MARK: - The Mac: an Icon Composer .icon

func svgPathData(_ path: CGPath) -> String {
    var d: [String] = []
    func f(_ p: CGPoint) -> String { String(format: "%.1f,%.1f", p.x, p.y) }
    path.applyWithBlock { e in
        let p = e.pointee.points
        switch e.pointee.type {
        case .moveToPoint: d.append("M" + f(p[0]))
        case .addLineToPoint: d.append("L" + f(p[0]))
        case .addQuadCurveToPoint: d.append("Q" + f(p[0]) + " " + f(p[1]))
        case .addCurveToPoint: d.append("C" + f(p[0]) + " " + f(p[1]) + " " + f(p[2]))
        case .closeSubpath: d.append("Z")
        @unknown default: break
        }
    }
    return d.joined(separator: " ")
}

func writeIconComposer(to folder: URL) throws {
    try? FileManager.default.removeItem(at: folder)
    let assets = folder.appendingPathComponent("Assets")
    try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    let stops = strokeStops.map { "<stop offset=\"\($0.0)\" stop-color=\"\($0.1)\"/>" }.joined()
    let s = """
    <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
    <defs><linearGradient id="g" x1="0" y1="\(sFoot)" x2="0" y2="\(sTop)" gradientUnits="userSpaceOnUse">\(stops)</linearGradient></defs>
    <path d="\(svgPathData(sOutline(width: 120)))" fill="url(#g)"/>
    </svg>

    """
    let light = """
    <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
    <defs><radialGradient id="a" cx="\(head.x - 22)" cy="\(head.y - 22)" r="\(lightRadius * 1.4)" gradientUnits="userSpaceOnUse">
    <stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="\(amberHex)"/></radialGradient></defs>
    <circle cx="\(head.x)" cy="\(head.y)" r="\(lightRadius)" fill="url(#a)"/>
    </svg>

    """
    // Groups run top to bottom. The background is frosted blue glass (#CCDBF0; "automatic-gradient" lets macOS light
    // it). It cannot be see-through: in macOS's default look an empty or translucent fill renders white (measured with
    // ictool, 2026-11-27); a see-through icon is only the Clear icon style, which the user sets for every icon.
    let json = """
    {
      "fill" : {
        "automatic-gradient" : "extended-srgb:0.80000,0.86000,0.94000,1.00000"
      },
      "groups" : [
        {
          "layers" : [ { "glass" : true, "image-name" : "Light.svg", "name" : "Light" } ],
          "shadow" : { "kind" : "layer-color", "opacity" : 0.5 },
          "translucency" : { "enabled" : false, "value" : 0.5 }
        },
        {
          "layers" : [ { "glass" : true, "image-name" : "S.svg", "name" : "S" } ],
          "shadow" : { "kind" : "neutral", "opacity" : 0.5 },
          "translucency" : { "enabled" : true, "value" : 0.4 }
        }
      ],
      "supported-platforms" : { "squares" : [ "macOS" ] }
    }

    """
    try s.write(to: assets.appendingPathComponent("S.svg"), atomically: false, encoding: .utf8)
    try light.write(to: assets.appendingPathComponent("Light.svg"), atomically: false, encoding: .utf8)
    try json.write(to: folder.appendingPathComponent("icon.json"), atomically: false, encoding: .utf8)
}

// MARK: - Windows: the glass drawn into an .ico

/// One size of the Windows icon as PNG data: the body edge to edge but for a 1/32 margin, no shadow (Windows draws its
/// icons so). Colours measured from macOS's rendering of the .icon (ictool, Default, 512 px): body #D0DBED at the top to
/// #C3CFE6 at the foot, a white rim along the top and foot edges, a darker #B7C3D7 edge at the sides.
func drawWindows(_ px: Int) -> Data {
    // Drawn at 16 bits a sample, then cut to 8 without noise: drawn straight into 8 bits, CoreGraphics dithers every
    // gradient by ±1, and the noise made the PNGs twice as big (measured 2026-11-27).
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 16, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: px, height: px)  // one point is one pixel, on a Retina screen too
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    let space = CGColorSpaceCreateDeviceRGB()
    let small = px <= 32
    let margin = CGFloat(px) / 32
    let body = CGRect(x: margin, y: margin, width: CGFloat(px) - 2 * margin, height: CGFloat(px) - 2 * margin)
    let shape = CGPath(roundedRect: body, cornerWidth: body.width * 0.2237, cornerHeight: body.width * 0.2237, transform: nil)

    // The body: a vertical gradient, lit from the top.
    c.saveGState()
    c.addPath(shape)
    c.clip()
    let fill = CGGradient(colorsSpace: space, colors: [color("#D7E3F7"), color("#C9D5EA"), color("#C3CFE6")] as CFArray,
                          locations: [0, 0.5, 1])!
    c.drawLinearGradient(fill, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])

    // The glass rim: a band just inside the edge, white along the top and foot, darker down the sides. At 32 px and
    // below it is a solid #6E7E9C edge all round (owner, 2026-11-27): the light glass met Explorer's white page at
    // 1.1–1.6:1 and the square vanished at 16 px; with the edge it stands at 2.1–4.1:1 (measured on white).
    c.addPath(shape)
    c.setLineWidth(small ? 2 : max(1, body.width * 0.022))
    c.replacePathWithStrokedPath()
    c.clip()
    let side = small ? color("#6E7E9C") : color("#B7C3D7", 0.70)
    let rim = CGGradient(colorsSpace: space, colors: [small ? side : color("#FFFFFF", 0.95), side,
                                                      side, small ? side : color("#FFFFFF", 0.90)] as CFArray,
                         locations: [0, 0.2, 0.8, 1])!
    c.drawLinearGradient(rim, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
    c.restoreGState()

    // The S and the light, mapped from the 1024 canvas (y down) onto the body.
    let k = body.width / 1024
    var toBody = CGAffineTransform(a: k, b: 0, c: 0, d: -k, tx: body.minX, ty: body.maxY)
    let outline = sOutline(width: small ? 108 : 120).copy(using: &toBody)!
    // A soft shadow under the S, as macOS gives its glass layers: the S's bright top would otherwise melt into the
    // light glass.
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -body.width * 0.012), blur: body.width * 0.03,
                color: color("#1C2A44", 0.45))
    c.addPath(outline)
    c.setFillColor(color(strokeStops[1].1))
    c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(outline)
    c.clip()
    let letter = CGGradient(colorsSpace: space, colors: strokeStops.map { color($0.1) } as CFArray,
                            locations: strokeStops.map { $0.0 })!
    c.drawLinearGradient(letter, start: CGPoint(x: 0, y: CGPoint(x: 0, y: sFoot).applying(toBody).y),
                         end: CGPoint(x: 0, y: CGPoint(x: 0, y: sTop).applying(toBody).y),
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // Glass on the letter: a soft white sheen from its top.
    let sheen = CGGradient(colorsSpace: space, colors: [color("#FFFFFF", 0.35), color("#FFFFFF", 0)] as CFArray,
                           locations: [0, 1])!
    c.drawLinearGradient(sheen, start: CGPoint(x: 0, y: CGPoint(x: 0, y: sTop).applying(toBody).y),
                         end: CGPoint(x: 0, y: body.midY), options: [])
    c.restoreGState()

    let centre = head.applying(toBody), r = lightRadius * k
    let core = CGGradient(colorsSpace: space, colors: [color("#FFFFFF"), color(amberHex)] as CFArray, locations: [0, 1])!
    c.saveGState()
    c.addEllipse(in: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2))
    c.clip()
    c.drawRadialGradient(core, startCenter: CGPoint(x: centre.x - r * 0.3, y: centre.y + r * 0.3), startRadius: 0,
                         endCenter: centre, endRadius: r * 1.4, options: [])
    c.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return eightBit(rep).representation(using: .png, properties: [:])!
}

/// Each 16-bit sample rounded to 8 bits — rounding, not dithering, so a gradient becomes even one-step bands.
func eightBit(_ wide: NSBitmapImageRep) -> NSBitmapImageRep {
    let px = wide.pixelsWide
    let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    out.size = wide.size
    let from = UnsafeRawPointer(wide.bitmapData!), to = out.bitmapData!
    for y in 0..<px {
        for x in 0..<px * 4 {
            let sample = from.load(fromByteOffset: y * wide.bytesPerRow + x * 2, as: UInt16.self)
            to[y * out.bytesPerRow + x] = UInt8((UInt32(sample) + 128) / 257)
        }
    }
    return out
}

/// A Windows .ico holding PNG images (read by Windows since Vista): a 6-byte header, a 16-byte entry per image,
/// then the images. All numbers little-endian; a width or height of 256 is written as 0.
func ico(_ images: [(px: Int, png: Data)]) -> Data {
    var d = Data()
    func u16(_ v: Int) { d.append(contentsOf: [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)]) }
    func u32(_ v: Int) { u16(v & 0xFFFF); u16(v >> 16 & 0xFFFF) }
    u16(0); u16(1); u16(images.count)
    var offset = 6 + 16 * images.count
    for image in images {
        d.append(UInt8(image.px >= 256 ? 0 : image.px)); d.append(UInt8(image.px >= 256 ? 0 : image.px))
        d.append(0); d.append(0)    // no palette, reserved
        u16(1); u16(32)             // one plane, 32 bits per pixel
        u32(image.png.count); u32(offset)
        offset += image.png.count
    }
    images.forEach { d.append($0.png) }
    return d
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let resources = root.appendingPathComponent("Resources")
try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)

let iconFolder = resources.appendingPathComponent("AppIcon.icon")
try writeIconComposer(to: iconFolder)
print("wrote \(iconFolder.path)")

// The sizes Windows 11 asks for: taskbar and title bar at 100–250 % scaling, Explorer's views, the Start menu.
let icoFile = resources.appendingPathComponent("AppIcon.ico")
try ico([16, 20, 24, 32, 40, 48, 64, 256].map { (px: $0, png: drawWindows($0)) }).write(to: icoFile)
print("wrote \(icoFile.path)")
