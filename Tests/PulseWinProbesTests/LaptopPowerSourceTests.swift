import Foundation
import Testing

/// `laptopPluggedIn` is the power source the Laptop page's choices were last written for: each strip tick compares it
/// with Windows' answer and writes every choice again on a difference (`watchLaptopPower`). A step of the dimming level
/// stored "mains power" for Windows' unknown answer, so the next tick took unknown for a change and wrote mode, lighting
/// and the rest again (T113 part 11, 2026-12-06). This reads the PulseWin sources: every assignment keeps Windows'
/// answer as it is.
@Suite struct LaptopPowerSourceTests {
    static let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources/PulseWin")

    @Test func theKeptPowerSourceIsWindowsAnswerUnchanged() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.sources.path).filter { $0.hasSuffix(".swift") }
        var assignments: [String] = []
        for name in files {
            let text = try String(contentsOf: Self.sources.appendingPathComponent(name), encoding: .utf8)
            for line in text.components(separatedBy: "\n") {
                let code = (line.components(separatedBy: "//").first ?? "").trimmingCharacters(in: .whitespaces)
                if code.hasPrefix("laptopPluggedIn = ") { assignments.append(name + ": " + code) }
            }
        }
        #expect(assignments.count >= 2, "assignments not found: \(assignments)")
        let coerced = assignments.filter { !$0.hasSuffix("laptopPluggedIn = power.pluggedIn") }
        #expect(coerced.isEmpty, "laptopPluggedIn set to something other than Windows' answer: \(coerced)")
    }
}
