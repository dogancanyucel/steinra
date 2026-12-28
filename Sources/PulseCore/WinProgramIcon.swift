import Foundation

/// A program's own icon on Uninstall apps (T333, the Mac's 24 pt and 56 pt `FileIcons`): where it is looked for, and which of a Store app's many logo files is taken. Reading the
/// files is `ProgramIcons`' in PulseWinProbes.
public enum WinProgramIcon {
    /// An icon in a file that may hold several: `index` counts them from 0, below 0 it is a resource's number.
    public struct Place: Equatable, Sendable {
        public var file: String, index: Int32
        public init(file: String, index: Int32 = 0) { (self.file, self.index) = (file, index) }
    }

    /// DisplayIcon and Windows Installer's ProductIcon: `"C:\…\app.exe",0`, quoted or not, with an index or without. Only a file under a drive's letter: an address on another
    /// computer (`\\server\…`) would be asked for over the network.
    public static func place(_ raw: String) -> Place? {
        guard let file = WinApps.iconFile(raw), isOnDrive(file) else { return nil }
        let after = raw.lastIndex(of: ",").map { raw[raw.index(after: $0)...].trimmingCharacters(in: .whitespaces) }
        return Place(file: file, index: after.flatMap { Int32($0) } ?? 0)
    }

    public static func isOnDrive(_ path: String) -> Bool {
        let u = Array(path.unicodeScalars.prefix(3))
        return u.count == 3 && u[0].isASCII && u[0].properties.isAlphabetic && u[1] == ":" && u[2] == "\\"
    }

    /// The keys where Windows Installer keeps a product's ProductIcon: below HKEY_LOCAL_MACHINE for everyone's, below HKEY_CURRENT_USER for this user's own; nil for an entry that is
    /// no product's. Node.js, Azure CLI and others name no DisplayIcon and have one here (laptop, 2026-12-27).
    public static func productKeys(_ entry: WinInstalled) -> (machine: String, user: String)? {
        guard let code = WinApps.msiProductCode(entry).flatMap(WinApps.packedCode) else { return nil }
        return (#"SOFTWARE\Classes\Installer\Products\"# + code, #"Software\Microsoft\Installer\Products\"# + code)  // not words: registry keys
    }

    /// The small logo a Store package's AppxManifest.xml names, relative to the package's folder; nil when it names none, or one outside that folder.
    public static func logo(inManifest text: String) -> String? {
        for name in ["Square44x44Logo=\"", "SmallLogo=\"", "<Logo>"] {  // not words: the manifest's own names
            guard let start = text.range(of: name)?.upperBound,
                  let end = text[start...].firstIndex(where: { $0 == "\"" || $0 == "<" }) else { continue }
            let path = text[start..<end].trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "\\")
            let steps = path.split(separator: "\\", omittingEmptySubsequences: false)
            if !path.contains(":"), !steps.contains(""), !steps.contains("..") { return path }
        }
        return nil
    }

    /// Which of a folder's `files` is the logo `named` (`Logo.png`) best drawn `pixels` wide on a dark ground. Windows keeps one logo as many files,
    /// `Logo.targetsize-48_altform-unplated.png`: the ones without a plate come first, then those of a size, then the tile's at a scale (its 44 points at 200 are 88 pixels), then
    /// the plain file. The smallest that is large enough, else the largest there is; never one for a light ground, high contrast or a language.
    public static func bestLogo(named: String, files: [String], pixels: Int) -> String? {
        guard let dot = named.lastIndex(of: ".") else { return nil }
        let stem = named[..<dot].lowercased(), ending = named[dot...].lowercased()
        let fits = files.compactMap { file -> (file: String, rank: Int, size: Int)? in
            let low = file.lowercased()
            guard low.hasPrefix(stem), low.hasSuffix(ending), low.count >= stem.count + ending.count else { return nil }
            let middle = low.dropFirst(stem.count).dropLast(ending.count)
            if middle.isEmpty { return (file, 3, 44) }
            guard middle.hasPrefix(".") else { return nil }  // another picture whose name begins alike
            var rank = 3, size = 44
            // A number in a file's name is anybody's: one past any logo's would overflow the sum below and end Steinra.
            func number(_ part: Substring, after name: String) -> Int? {
                guard part.hasPrefix(name), let n = Int(part.dropFirst(name.count)), (1...2048).contains(n) else { return nil }
                return n
            }
            for part in middle.dropFirst().split(separator: "_") {
                if let n = number(part, after: "targetsize-") { size = n; rank = min(rank, 1) }
                else if let n = number(part, after: "scale-") { size = 44 * n / 100; rank = min(rank, 2) }
                else if part == "altform-unplated" { rank = 0 }
                else { return nil }
            }
            return (file, rank, size)
        }
        let enough = fits.filter { $0.size >= pixels }
        return (enough.min { ($0.rank, $0.size) < ($1.rank, $1.size) } ?? fits.min { (-$0.size, $0.rank) < (-$1.size, $1.rank) })?.file
    }
}

/// A square picture as Windows' bitmaps hold it: rows from the top, each pixel 0xAARRGGBB with its colours already multiplied by its alpha.
public struct ProgramPicture: Equatable, Sendable {
    public let side: Int
    public let pixels: [UInt32]
    /// nil when the count is not a square's, or when nothing in it can be seen: an empty place in a row says less than the page's own sign.
    public init?(side: Int, pixels: [UInt32]) {
        guard side > 0, pixels.count == side * side, pixels.contains(where: { $0 >> 24 > 8 }) else { return nil }
        (self.side, self.pixels) = (side, pixels)
    }

    /// An icon as GDI draws it on black and on white, which answers alike for one that keeps its shape in a mask and one that keeps it in an alpha channel: what white adds is what
    /// lets the ground through.
    public init?(side: Int, onBlack: [UInt32], onWhite: [UInt32]) {
        guard onBlack.count == onWhite.count else { return nil }
        self.init(side: side, pixels: zip(onBlack, onWhite).map { black, white in
            let through = max(0, Int(white >> 8 & 0xFF) - Int(black >> 8 & 0xFF)), alpha = UInt32(255 - through)
            func part(_ shift: UInt32) -> UInt32 { min(black >> shift & 0xFF, alpha) << shift }
            return alpha << 24 | part(16) | part(8) | part(0)
        })
    }

    /// The picture `to` pixels wide, each new pixel the average of what it covers; one that is no larger stays as it is and is drawn in the middle of its place.
    public func shrunk(to: Int) -> ProgramPicture {
        guard to > 0, to < side else { return self }
        let step = Double(side) / Double(to)
        // A row's shares and a column's are the same: worked out once.
        let shares: [[(at: Int, share: Double)]] = (0..<to).map { n in
            let from = Double(n) * step, end = min(Double(side), from + step)
            return (Int(from)..<min(side, Int(end.rounded(.up)))).map { ($0, (min(end, Double($0 + 1)) - max(from, Double($0))) / step) }
        }
        var out = [UInt32](repeating: 0, count: to * to)
        for y in 0..<to {
            for x in 0..<to {
                var a = 0.0, r = 0.0, g = 0.0, b = 0.0
                for (row, tall) in shares[y] {
                    for (column, wide) in shares[x] {
                        let p = pixels[row * side + column], share = tall * wide
                        a += Double(p >> 24) * share; r += Double(p >> 16 & 0xFF) * share; g += Double(p >> 8 & 0xFF) * share; b += Double(p & 0xFF) * share
                    }
                }
                func byte(_ v: Double) -> UInt32 { UInt32(min(255, max(0, v.rounded()))) }
                out[y * to + x] = byte(a) << 24 | byte(r) << 16 | byte(g) << 8 | byte(b)
            }
        }
        return ProgramPicture(side: to, pixels: out) ?? self
    }
}
