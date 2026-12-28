// The programs' own icons on Uninstall apps (T333), as the Mac's page shows its apps': read once each on a worker thread (`ProgramIcons`), kept by the program and the size drawn, painted by
// hand as every shape here is. Until a program's is read, and for one that has none, the row carries the page's own sign.
import Foundation
import PulseCore
import PulseWinProbes
import WinSDK

typealias WantedPicture = (key: String, entry: WinInstalled, pixels: Int)

/// The icons read, by program and size; nil under a key: the program has none, and is not asked again.
nonisolated(unsafe) var programPictures: [String: ProgramPicture?] = [:]
/// What this paint missed, asked for when it ends (`askForPictures`): what is in sight, and after it the rows he may scroll to, or each would show the sign for a moment as it comes.
nonisolated(unsafe) var wantedPictures: [WantedPicture] = []
nonisolated(unsafe) var laterPictures: [WantedPicture] = []
nonisolated(unsafe) var picturesReading = false
/// So many at a time, a tenth of a second's work: what he picks meanwhile is next, not behind the whole list.
let picturesAtOnce = 24
/// The scale the kept ones were read at; at another every size is another.
nonisolated(unsafe) private var pictureScale = 0.0

/// The program's icon as read, `side` points wide; nil while it is not read yet, which asks for it, or when it has none.
private func programPicture(_ p: Painter, _ entry: WinInstalled, side: Double, inSight: Bool) -> ProgramPicture? {
    if pictureScale != p.k { programPictures = [:]; pictureScale = p.k }
    let pixels = Int((side * p.k).rounded())
    // An update may bring another icon, so the version belongs to the key.
    let key = [entry.id, entry.version ?? "", entry.displayIcon ?? "", String(pixels)].joined(separator: "|")
    if let known = programPictures[key] { return known }
    if inSight { wantedPictures.append((key, entry, pixels)) } else { laterPictures.append((key, entry, pixels)) }
    return nil
}

/// The program's icon at (x, y), `side` points wide, or the page's sign, `sign` points tall, while there is none; paler in a row that is not to be picked.
func drawProgramPicture(_ p: Painter, _ entry: WinInstalled, x: Double, y: Double, side: Double, sign: Int32, isPale: Bool) {
    guard !drawsNothing else { return }
    let b = p.box(x, y, side, side)
    if let picture = programPicture(p, entry, side: side, inSight: true) { return p.canvas.picture(picture, in: b, alpha: isPale ? 0.6 : 1) }
    drawText(p.context, "\u{ECAA}", p.f(sign, FW_NORMAL, Face.icons), b, DT_CENTER | DT_VCENTER, isPale ? Graphite.dim : Graphite.accent)  // not words: Segoe Fluent's app
}

/// The icon of a row out of sight: read behind those in sight.
func expectProgramPicture(_ p: Painter, _ entry: WinInstalled, side: Double) {
    guard !drawsNothing else { return }
    _ = programPicture(p, entry, side: side, inSight: false)
}

/// Reads the next of what the paint missed, one worker at a time; its answer paints the page again, which asks for what is still missing.
func askForPictures() {
    let wanted = Array((wantedPictures + laterPictures).prefix(picturesAtOnce))
    (wantedPictures, laterPictures) = ([], [])
    guard !picturesReading, !wanted.isEmpty, let mainWindow else { return }
    picturesReading = true
    let window = UInt(bitPattern: mainWindow)
    Thread {
        let read = withCOMApartment { wanted.map { ($0.key, ProgramIcons.read($0.entry, pixels: $0.pixels)) } }
        uninstallInbox.post(.pictures(read), to: window)
    }.start()
}

func takePictures(_ read: [(String, ProgramPicture?)]) {
    for (key, picture) in read { programPictures.updateValue(picture, forKey: key) }
    picturesReading = false
}

extension GlassPixels {
    /// A picture in the middle of `box`, on whole pixels; a mirrored page moves it and does not turn it round.
    func picture(_ picture: ProgramPicture, in box: Box, alpha: Double = 1) {
        guard !drawsNothing else { return }
        let side = Int32(picture.side), x0 = Int32((box.x + (box.w - Double(side)) / 2).rounded()), y0 = Int32((box.y + (box.h - Double(side)) / 2).rounded())
        let share = UInt32((min(max(alpha, 0), 1) * 255).rounded())
        func times(_ v: UInt32, _ by: UInt32) -> UInt32 { (v * by + 127) / 255 }
        keepingLeftToRight(Box(x: Double(x0), y: Double(y0), w: Double(side), h: Double(side))) {
            for row in 0..<side {
                let y = y0 + row
                guard y >= top, y < bottom, y >= clipTop, y < clipBottom else { continue }
                for column in 0..<side {
                    let source = picture.pixels[Int(row * side + column)]
                    guard source != 0 else { continue }
                    let x = paintMirror?.pixel(x0 + column) ?? x0 + column
                    guard x >= left, x < right else { continue }
                    let at = Int((y - top) * width + (x - left)), old = pixels[at], keep = 255 - times(source >> 24, share)
                    func part(_ shift: UInt32) -> UInt32 { min(255, times(source >> shift & 0xFF, share) + times(old >> shift & 0xFF, keep)) << shift }
                    pixels[at] = part(24) | part(16) | part(8) | part(0)
                }
            }
        }
    }
}
