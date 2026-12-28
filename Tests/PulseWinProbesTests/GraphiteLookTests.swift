import Foundation
import Testing

/// T322 (owner, 2026-12-26: not the gamer look, the Mac's): every page of Steinra for Windows' main window has the Mac's Graphite, its colours and shapes from Graphite.swift alone; the
/// strip and its preview keep the Mac's glass and draw with `Ink`. The app target has no test module: its sources are read.
@Suite struct GraphiteLookTests {
    static let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources/PulseWin")
    /// The glass's own files: the strip, its preview (with game mode's frame inside it, T115) and the colours' definition.
    static let glass: Set<String> = ["Strip.swift", "Preview.swift", "GamerFrame.swift", "Glass.swift"]

    static func kit() throws -> String { try String(contentsOf: sources.appendingPathComponent("Graphite.swift"), encoding: .utf8) }
    /// A colour of the kit by its name, 0x1C_2029 as the source writes it.
    static func colour(_ name: String) throws -> UInt32 {
        let found = try #require(try kit().firstMatch(of: try Regex("\\b\(name): UInt32 = 0x([0-9A-F_]+)", as: (Substring, Substring).self)), "\(name)")
        return try #require(UInt32(found.output.1.replacingOccurrences(of: "_", with: ""), radix: 16))
    }

    /// A share of the kit by its name: 0.72.
    static func number(_ name: String) throws -> Double {
        let found = try #require(try kit().firstMatch(of: try Regex("\\b\(name) = ([0-9.]+)", as: (Substring, Substring).self)), "\(name)")
        return try #require(Double(found.output.1))
    }

    /// One place for the look: a page that takes the glass's own accent or levels, or a corner cut as the gamer look's were, would stand apart from the others.
    @Test func thePagesTakeTheirLookFromOnePlace() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.sources.path).filter { $0.hasSuffix(".swift") }
        #expect(files.contains("Graphite.swift") && files.contains("OverviewPage.swift"), "PulseWin sources not found")
        var found: [String] = []
        for name in files where !Self.glass.contains(name) && name != "Graphite.swift" {
            let text = try String(contentsOf: Self.sources.appendingPathComponent(name), encoding: .utf8)
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                let code = line.components(separatedBy: "//").first ?? ""
                if ["Ink.cyan", "Ink.dim", "Ink.level(", "Rog.", "fillCut", "strokeCut", "FW_HEAVY"].contains(where: code.contains) { found.append("\(name):\(index + 1)") }
            }
        }
        #expect(found.isEmpty, "not from Graphite.swift: \(found)")
        let window = try String(contentsOf: Self.sources.appendingPathComponent("MainWindow.swift"), encoding: .utf8)
        #expect(window.contains("        fitted(words, b, 26, FW_BOLD, Ink.white, smallest: 14)\n"), "a page's title in its own letters, as the Mac's")
        #expect(window.contains("? 0xFFFF_FFFE : (Graphite.side & 0xFF) << 16") && window.contains("canvas.ground(page.box(0, 0, width, titleBand), side: true)"), "the band and what Windows paints behind its buttons")
    }

    /// The Mac's own numbers, read from its source: a colour changed there is changed here.
    @Test func theColoursAreTheMacs() throws {
        let mac = try String(contentsOf: Self.sources.deletingLastPathComponent().appendingPathComponent("Pulse/Design.swift"), encoding: .utf8)
        func colours(_ after: String) throws -> [UInt32] {
            let rest = mac[try #require(mac.range(of: after)?.upperBound, "\(after)")...].prefix(200)
            return rest.matches(of: /red: ([\d.]+), green: ([\d.]+), blue: ([\d.]+)/).map { m in
                [m.output.1, m.output.2, m.output.3].reduce(UInt32(0)) { $0 << 8 | UInt32((Double($1)! * 255).rounded()) }
            }
        }
        #expect(try colours("static let background = ").first == Self.colour("ground"))
        #expect(try Array(colours("static let surface = LinearGradient(colors: ").prefix(2)) == [Self.colour("top"), Self.colour("bottom")])
        #expect(try Self.kit().contains("static let accent: UInt32 = Ink.cyan") && mac.contains("#00E5FF"))
        #expect(try String(contentsOf: Self.sources.appendingPathComponent("Glass.swift"), encoding: .utf8).contains("static let cyan: UInt32 = 0x00_E5FF"))
    }

    /// The Mac's shapes, read from its source (T333; owner, 2026-12-27: Uninstall apps is not like the Mac's): a card, a count tile, a row and an answer each have corners of their own,
    /// and a tick is a circle. Every one of them had a card's 20, and the ticks were square.
    @Test func theShapesAreTheMacs() throws {
        let mac = Self.sources.deletingLastPathComponent().appendingPathComponent("Pulse")
        func text(_ folder: URL, _ name: String) throws -> String { try String(contentsOf: folder.appendingPathComponent(name + ".swift"), encoding: .utf8) }
        /// The corner of the first surface drawn after `start`.
        func corner(_ name: String, after start: String) throws -> Double? {
            let source = try text(mac, name), rest = source[try #require(source.range(of: start)?.upperBound, "\(start)")...]
            return rest.firstMatch(of: /pulseSurface\(theme, radius: (\d+)\)/).flatMap { Double($0.output.1) }
        }
        #expect(try corner("Design", after: "struct NeonCard<") == Self.number("corner"))
        #expect(try corner("Design", after: "struct StatTile") == Self.number("tile"))
        #expect(try corner("Design", after: "struct RowCard<") == Self.number("row"))
        #expect(try corner("Design", after: "struct SearchField") == Self.number("control"))
        #expect(try corner("UninstallView", after: "if let m = message {") == Self.number("note"))
        #expect(try text(mac, "UninstallView").contains(#"Image(systemName: on ? "checkmark.circle.fill" : "circle")"#))
        // By the page: how many places draw a row, and an answer.
        let places = ["BackgroundPage": [2, 1], "ChatCards": [1, 0], "CrashesPage": [1, 0], "DiskFilling": [1, 0], "FreeUpMemoryPage": [2, 1], "GonePage": [1, 0], "HealthPage": [1, 0],
                      "JobsPage": [1, 1], "LoginPage": [1, 2], "UninstallPage": [1, 1], "UpdatesApps": [2, 0], "UpdatesMakers": [1, 0], "UpdatesPage": [2, 0]]
        for (page, wanted) in places {
            let source = try text(Self.sources, page)
            #expect(["row", "note"].map { source.components(separatedBy: ", corner: Graphite.\($0))").count - 1 } == wanted, "\(page)")
        }
        #expect(try text(Self.sources, "MainWindow").contains("            card(b, corner: Graphite.tile)\n"))
        // A tile is the Mac's `StatTile`: the colour on a dot before the caption, the value under them in white, and one way to draw it.
        #expect(try text(mac, "Design").contains("Circle().fill(color).frame(width: 7, height: 7)\n                Eyebrow(text: label)"))
        #expect(try text(Self.sources, "MainWindow").contains("TileRow.value), 24, FW_BOLD, Ink.white, smallest: 11)"))
        #expect(try text(Self.sources, "ReportPage").contains("    y += p.tiles(tiles, x: pad, y: y, w: inner, parts: &parts) + gap\n"))
        // Clean up disk's rows, names plain and sizes dim, and its headings.
        let disk = try text(Self.sources, "DiskPage"), drive = try text(Self.sources, "DrivePane")
        for old in ["13, FW_SEMIBOLD, Ink.white", "12, FW_SEMIBOLD, Graphite.accent"] { #expect(!disk.contains(old) && !drive.contains(old), "\(old)") }
        #expect(disk.components(separatedBy: "drawListHeading(p, ").count == 3 && drive.contains("dot: section.group.colour, x: x, y: headTop"))
        #expect(disk.contains("row.pane.sign, p.f(13, FW_NORMAL, Face.icons)"))
        // A job's facts and its end, and why it is slow.
        let macJobs = try text(mac, "ChatCards"), jobs = try text(Self.sources, "ChatCards")
        #expect(macJobs.contains("Text(line.words.facts).font(.system(size: 12)).") && macJobs.contains("Text(end).font(.system(size: 12))."))
        #expect(jobs.contains("textW, factsH), 12, FW_NORMAL, Graphite.dim)") && jobs.contains("drawText(p.context, end, p.f(12, FW_NORMAL),"))
        #expect(try text(mac, "WhySlowCard").contains("Text(cause.text).font(.system(size: 13))."))
        #expect(try text(Self.sources, "OverviewPage").contains("w: room, 13, FW_NORMAL, Ink.white, shrinks: true)\n        parts.append(Drawn(box: button, target: .whySlowAction)"))
        // Every tick is 18 points wide, so corners of 9 make a circle of it.
        var ticks = 0
        for page in try FileManager.default.contentsOfDirectory(atPath: Self.sources.path) where page.hasSuffix(".swift") {
            let source = try text(Self.sources, String(page.dropLast(6))), drawn = source.components(separatedBy: "fillRounded(tick, radius: Graphite.tick * p.k,").count - 1
            #expect(source.matches(of: /let tick = p\.box\(.*, 18, 18\)/).count == drawn, "\(page)")
            ticks += drawn
        }
        let half = try Self.number("tick"), frame = try text(Self.sources, "GamerFrame")
        #expect(ticks == 7 && half == 9)
        #expect(frame.components(separatedBy: "Rounded(tickBox, radius: 7 * k,").count == 3 && frame.contains("let tickBox = box(x, y + 6, 14, 14)"))
    }

    /// Every word reads on what lies under it: 4.5 : 1 at the least.
    @Test func theWordsAreReadable() throws {
        func light(_ c: UInt32) -> Double {
            func part(_ shift: UInt32) -> Double { let v = Double(c >> shift & 0xFF) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
        }
        func ratio(_ a: UInt32, _ b: UInt32) -> Double { (max(light(a), light(b)) + 0.05) / (min(light(a), light(b)) + 0.05) }
        func washed(_ c: UInt32, _ alpha: Double, over: UInt32) -> UInt32 {
            [16, 8, 0].reduce(UInt32(0)) { sum, shift in
                let a = Double(c >> UInt32(shift) & 0xFF), b = Double(over >> UInt32(shift) & 0xFF)
                return sum | UInt32((b + (a - b) * alpha).rounded()) << UInt32(shift)
            }
        }
        let cyan: UInt32 = 0x00E5FF, red: UInt32 = 0xFF3D57, white: UInt32 = 0xFFFFFF, amber: UInt32 = 0xFFB300
        // A chip's words lie on a wash of its own colour (Paused, Waiting, Running, Locked), and what is not picked on a plain button's.
        let chipWash = try Self.number("chipWash"), login = try String(contentsOf: Self.sources.appendingPathComponent("LoginPage.swift"), encoding: .utf8)
        #expect(login.contains("colour, alpha: Graphite.chipWash)") && login.contains("DT_CENTER | DT_VCENTER, Graphite.chipWords(colour))"))
        #expect(try Self.kit().contains("{ colour == Ink.red ? dangerWords : colour }"))
        func chips(_ look: String, on base: UInt32, _ place: String) throws {
            let dim = try Self.colour("dimOn" + look)
            for (name, colour, words) in [("amber", amber, amber), ("accent", cyan, cyan), ("dim", dim, dim), ("red", red, try Self.colour("dangerOn" + look))] {
                #expect(ratio(words, washed(colour, chipWash, over: base)) >= 4.5, "a chip's \(name) words on \(place)")
            }
            #expect(ratio(dim, washed(white, 0.08, over: base)) >= 4.5, "dim on a plain button on \(place)")
        }
        for under in ["ground", "side", "top", "bottom"] {
            let base = try Self.colour(under)
            #expect(ratio(try Self.colour("dimOnGraphite"), base) >= 4.5, "dim on \(under)")
            #expect(ratio(cyan, washed(cyan, 0.16, over: base)) >= 4.5, "a picked one's words on \(under)")
            #expect(ratio(try Self.colour("dangerOnGraphite"), washed(red, 0.16, over: base)) >= 4.5, "Stop's words on \(under)")
            #expect(ratio(white, washed(white, 0.08, over: base)) >= 4.5)
            try chips("Graphite", on: base, under)
        }
        #expect(ratio(white, try Self.colour("dangerFill")) >= 4.5, "Uninstall's words")
        // Glass (T324): over a white window and a black one, as Windows blurs them; what was measured on the screen.
        let wash = try Self.number("wash"), sideWash = try Self.number("sideWash")
        for behind: UInt32 in [0x929292, 0x363636] {
            let page = washed(try Self.colour("ground"), wash, over: behind), card = washed(white, 0.06, over: page), rail = washed(try Self.colour("side"), sideWash, over: behind)
            for (name, base) in [("the page", page), ("a card", card), ("the rail", rail)] {
                #expect(ratio(try Self.colour("dimOnGlass"), base) >= 4.5, "dim on \(name) over \(behind)")
                #expect(ratio(cyan, washed(cyan, 0.16, over: base)) >= 4.5, "a picked one's words on \(name) over \(behind)")
                #expect(ratio(try Self.colour("dangerOnGlass"), washed(red, 0.16, over: base)) >= 4.5, "Stop's words on \(name) over \(behind)")
                try chips("Glass", on: base, "\(name) over \(behind)")
            }
        }
    }

    /// T324 (owner, 2026-12-26: the glass look in Settings too): his pick is kept and drawn at once; Graphite stays the first, and only Glass has Windows blur what lies behind.
    @Test func theLookIsHisPick() throws {
        func source(_ name: String) throws -> String { try String(contentsOf: Self.sources.appendingPathComponent(name), encoding: .utf8) }
        #expect(try Self.kit().contains("(argument(\"--look\") ?? Settings.read(WindowLook.key)).flatMap(WindowLook.init) ?? .graphite\n"))
        let settings = try source("SettingsPage.swift"), window = try source("MainWindow.swift")
        #expect(settings.contains("    Settings.write(WindowLook.key, windowLook.rawValue)\n") && settings.contains("    makeMainGlass(mainWindow)\n    InvalidateRect(mainWindow, nil, false)\n"))
        #expect(settings.contains("names: WindowLook.allCases.map(\\.title), picked: WindowLook.allCases.firstIndex(of: windowLook),"))
        #expect(window.contains("var mainBackdrop: Int32 { windowLook == .glass ? 3 : 1 }") && window.contains("    case .windowLook(let index): pickWindowLook(index)\n"))
        #expect(window.contains("if windowLook == .graphite { canvas.clear(buttons) } else { drawCaptionMarks("), "a clear place is a lighter patch on glass")
    }

    /// A card is opaque, so a button drawn before the card it sits on is hidden (Health's Open Settings
    /// and Review, and the Weekly report's notifications card, were invisible from T88 to T86, 2026-12-05; a screen
    /// reader still found them). A pill drawn only while visible (`draw:`) belongs to a row's card: that card comes
    /// before it, never in the lines after it up to the row's first `parts.append`.
    @Test func aRowsCardIsDrawnBeforeItsButtons() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.sources.path).filter { $0.hasSuffix(".swift") }
        var found: [String] = []
        for name in files where !Self.glass.contains(name) {
            let lines = try String(contentsOf: Self.sources.appendingPathComponent(name), encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where line.contains(".pill(") {
                // The whole call, which may go on over the next lines: up to where its brackets close.
                var call = "", end = index, depth = 0
                for (offset, part) in lines[index...].enumerated() {
                    call += part
                    depth += part.filter { $0 == "(" }.count - part.filter { $0 == ")" }.count
                    end = index + offset
                    if depth <= 0 { break }
                }
                // `draw: false` only measures (Overview's cause card lays its sentence out beside the button, T152).
                guard call.contains("draw: "), !call.contains("draw: false") else { continue }
                for later in lines[(end + 1)...] {
                    if later.contains("parts.append") { break }
                    if later.contains(".card(") { found.append("\(name):\(index + 1)"); break }
                }
            }
        }
        #expect(found.isEmpty, "a button drawn before the card it sits on: \(found)")
    }
}
