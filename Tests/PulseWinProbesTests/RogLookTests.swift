import Foundation
import Testing

/// T88 (owner 2026-11-29, DECISIONS "T88"): every page of Steinra for Windows' main window draws in the ROG look, its
/// picked, normal and emphasised colours from `Rog` (RogKit.swift); only the strip and its preview keep the Mac's glass
/// and its cyan. A page written or changed with the Mac's `Ink.cyan` or `Ink.level` would bring the glass's colours back
/// onto one page, so this reads every PulseWin source.
@Suite struct RogLookTests {
    static let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources/PulseWin")
    /// The glass's own files: the strip, its preview (with game mode's frame inside it, T115) and the colours' definition.
    static let glass: Set<String> = ["Strip.swift", "Preview.swift", "GamerFrame.swift", "Glass.swift"]

    @Test func mainWindowPagesDrawNoMacCyan() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.sources.path).filter { $0.hasSuffix(".swift") }
        #expect(files.contains("RogKit.swift") && files.contains("OverviewPage.swift"), "PulseWin sources not found")
        var found: [String] = []
        for name in files where !Self.glass.contains(name) {
            let text = try String(contentsOf: Self.sources.appendingPathComponent(name), encoding: .utf8)
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                let code = line.components(separatedBy: "//").first ?? ""
                if code.contains("Ink.cyan") || code.contains("Ink.level(") { found.append("\(name):\(index + 1)") }
            }
        }
        #expect(found.isEmpty, "the Mac's cyan on a Windows page (use Rog.accent, Rog.warm, Rog.charge or Rog.level): \(found)")
    }

    /// A card is opaque in the ROG look, so a button drawn before the card it sits on is hidden (Health's Open Settings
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
