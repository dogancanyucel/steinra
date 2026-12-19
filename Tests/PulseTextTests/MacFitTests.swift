#if canImport(AppKit)
import AppKit
import Testing
@testable import PulseCore
@testable import PulseText

/// The Mac window's words in their room at its 820 pt minimum, in every language, measured with the fonts the app draws
/// (T190, the laptop's dfe5e86b and b70df7b1 tickets).
@Suite struct MacFitTests {
    init() { Strings.directory = LanguageListTests.repo.appendingPathComponent("Resources/Strings") }

    static func width(_ text: String, _ size: CGFloat, rounded: Bool) -> Double {
        let plain = NSFont.systemFont(ofSize: size, weight: .semibold)
        let font = rounded ? plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? plain : plain
        return Double((text as NSString).size(withAttributes: [.font: font]).width.rounded(.up))
    }
    static func pill(_ key: StringKey, _ l: Language) -> Double { width(Strings.text(key, language: l), 11, rounded: true) + 22 }

    /// A row's inside at 820 pt: the rail 64, the page's 24 and the row's 14 on both sides.
    static func row(_ window: Double) -> Double { window - 64 - 48 - 28 }
    static func idle(_ l: Language) -> Double { pill(.commonPause, l) + pill(.orderStart, l) + pill(.stopEllipsis, l) + 12 }
    static func arriving(_ l: Language) -> Double {
        let chip = width(Strings.format(.orderJoinsIn, ["time": "10 s"], language: l), 10, rounded: true) + 16
        return chip + pill(.orderAddNow, l) + pill(.orderLeaveRunning, l) + pill(.stopEllipsis, l) + 18
    }
    static func inline(_ controls: Double, window: Double = 820) -> Bool {
        RowControls(widths: [controls], left: 0, end: row(window), minimum: RowControls.macMinimum, gap: 10).inline
    }

    @Test func aJobsButtonsStayBesideItsFactsOnlyWhereTheFactsFit() {
        #expect(!Self.inline(Self.idle(.ru)), "Russian's cut every row's memory and age")
        let under = Language.offered.filter { !Self.inline(Self.idle($0), window: 1040) }
        #expect(under.isEmpty, "one line at the width the window opens with: \(under.map(\.rawValue))")
        #expect(!Self.inline(Self.arriving(.en)), "an arriving job's four controls left the facts 264 pt")
    }

    @Test func aJobsButtonsFitALineOfTheirOwnInEveryLanguage() {
        let over = Language.offered.filter { max(Self.idle($0), Self.arriving($0)) > Self.row(820) }
        #expect(over.isEmpty, "\(over.map(\.rawValue))")
        #expect(Language.offered.count >= 100)
    }

    @Test func theSidebarOpensWideEnoughForEveryTitleAndNeverPastHalfTheWindow() {
        let keys: [StringKey] = [.sectionOverview, .sectionHealth, .sectionUpdateApps, .sectionCrashes, .sectionHistory, .sectionReport, .sectionJobs,
                                 .sectionOptimize, .sectionDisk, .sectionBackground, .sectionLogin, .sectionUninstall, .sidebarSettings,
                                 .sidebarSponsor, .sidebarUpdates, .sidebarReportBug]
        func widest(_ l: Language) -> Double { keys.map { Self.width(Strings.text($0, language: l), 13, rounded: false) }.max()! }
        #expect(RailFit.open(widest: widest(.en)) == RailFit.usual)
        #expect(RailFit.open(widest: widest(.bg)) - RailFit.beside >= widest(.bg), "Bulgarian's Uninstall apps was cut at 144 pt")
        let wide = Language.offered.filter { RailFit.open(widest: widest($0)) > 410 }
        #expect(wide.isEmpty, "\(wide.map(\.rawValue))")
    }

    @Test func aCaptionSpacesOnlyCapitals() {
        #expect(captionTracking("Jobs running", 1.6) == 1.6 && captionTracking("Выполняется задач: 2", 1.6) == 1.6)
        #expect(captionTracking("Ελεύθερα", 1.6) == 1.6 && captionTracking("12 % · 3", 1.6) == 1.6)
        for joined in ["مهام قيد التشغيل", "جلسات Claude Code: 5", "चल रहे काम", "চলমান কাজ"] { #expect(captionTracking(joined, 1.6) == 0, "\(joined)") }
    }

    @Test func aRightToLeftLineOfFactsStartsFromTheRightWithEachFactWhole() {
        #expect(factLine(["CPU 1%", nil, "371 MB", ""], language: .en) == "CPU 1% · 371 MB")
        let arabic = factLine(["CPU 1%", "371 م.ب", "18د"], language: .ar)
        #expect(arabic == "\u{200F}\u{2068}CPU 1%\u{2069} · \u{2068}371 م.ب\u{2069} · \u{2068}18د\u{2069}")
        #expect(factLine(["18د", nil], language: .ar) == "18د")
    }

    /// A translated sentence held to one line with no way to shrink is cut in some language: the leftovers row was, in 42.
    @Test func noTranslatedSentenceIsHeldToOneLineWithoutAWayToFit() throws {
        let folder = LanguageListTests.repo.appendingPathComponent("Sources/Pulse")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        #expect(files.count > 20)
        var held: [String] = []
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8).replacing(/\n\s*\./, with: ".")
            for line in text.split(separator: "\n") where line.contains(/Text\((capitals\()?tf?\(/) && line.contains("lineLimit(1)")
                && !line.contains("minimumScaleFactor") && !line.contains("truncationMode") {
                held.append("\(f.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces).prefix(90))")
            }
        }
        #expect(held.isEmpty, "\(held)")
    }
}
#endif
