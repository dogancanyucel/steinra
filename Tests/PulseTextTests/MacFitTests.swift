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

    /// A row's inside at 820 pt: the rail 64, the page's 24 and the card's 14 on both sides.
    static func row(_ window: Double) -> Double { window - 64 - 48 - 28 }
    /// Its Order button with the arrow (T290), Pause and Stop.
    static func idle(_ l: Language) -> Double { pill(.orderButton, l) + 12 + pill(.commonPause, l) + pill(.stopEllipsis, l) + 12 }
    /// One that waits its turn: "waiting", its place and Stop.
    static func queued(_ l: Language) -> Double { width(Strings.text(.orderWaiting, language: l), 10, rounded: true) + 16 + width("#12", 11, rounded: true) + 34 + pill(.stopEllipsis, l) + 12 }
    static func arriving(_ l: Language) -> Double {
        let chip = width(Strings.format(.orderJoinsIn, ["time": "10 s"], language: l), 10, rounded: true) + 16
        return chip + pill(.orderAddNow, l) + pill(.orderLeaveRunning, l) + pill(.stopEllipsis, l) + 18
    }
    /// 15: the scroll bar of a Mac that always shows it.
    @MainActor static func inline(_ controls: Double, _ minimum: Double, window: Double = 820) -> Bool {
        RowControls(widths: [controls], left: 0, end: row(window) - 15, minimum: minimum, gap: 10).inline
    }

    /// T226: name over facts, the time left at the right, then the buttons. One line in English at the smallest window and in every language at the one it
    /// opens with; under the words, which then have the row to themselves, where a language needs more.
    @MainActor @Test func aJobsButtonsStayBesideItsWordsOnlyWhereBothFit() {
        #expect(Self.inline(Self.idle(.en), JobRowRoom.row(.en)))
        let under = Language.offered.filter { !Self.inline(Self.idle($0), JobRowRoom.row($0), window: 1040) }
        #expect(under.isEmpty, "one line at the width the window opens with: \(under.map(\.rawValue))")
        let cut = Language.offered.filter { JobRowRoom.row($0) > Self.row(820) - 15 }
        #expect(cut.isEmpty, "the words have a line of their own: \(cut.map(\.rawValue))")
        let page = Language.offered.filter { Self.inline(Self.idle($0), JobRowRoom.row($0)) }
        // 51 since the Order button is a word (T290); over 60 with the icon before it.
        #expect(page.count > 48, "\(page.count) languages on one line at 820 pt")
    }

    @MainActor @Test func aJobsButtonsFitALineOfTheirOwnInEveryLanguage() {
        let over = Language.offered.filter { max(Self.idle($0), Self.arriving($0), Self.queued($0)) > Self.row(820) - 15 }
        #expect(over.isEmpty, "\(over.map(\.rawValue))")
        #expect(Language.offered.count >= 100)
    }

    /// A card's head: the chat's name may be cut in its middle, its state and what it uses are read whole, beside "Put first" and the menu.
    @MainActor @Test func aCardsHeadIsReadWholeInEveryLanguage() {
        func buttons(_ l: Language) -> Double { Self.pill(.firstPut, l) + 26 + 6 }
        #expect(Self.inline(buttons(.en), JobRowRoom.head(.en)))
        let cut = Language.offered.filter { JobRowRoom.head($0) > Self.row(820) - 15 || buttons($0) > Self.row(820) - 15 }
        #expect(cut.isEmpty, "\(cut.map(\.rawValue))")
    }

    /// The four tiles at 820 pt: a label wraps, and none of its words may be wider than its tile.
    @Test func theTilesLabelsHaveRoomForEveryWordInEveryLanguage() {
        let tile = (Self.row(820) + 28 - 15 - 36) / 4 - 28 - 13
        var tight: [String] = []
        for l in Language.offered {
            for key in [StringKey.jobsTileRunning, .orderWaiting, .workPaused, .jobsMacFreeIn] {
                let text = capitals(Strings.text(key, language: l), language: l)
                // Capitals are drawn 1.6 pt apart; a script without them breaks inside its words too.
                let space = captionTracking(text, 1.6)
                let piece = space == 0 ? Self.widestPiece(text, 10, l) : text.split(separator: " ").map { Self.width(String($0), 10, rounded: true) + space * Double($0.count) }.max() ?? 0
                if piece > tile { tight.append("\(l.rawValue): \(text) \(Int(piece)) in \(Int(tile))") }
            }
        }
        #expect(tight.isEmpty, "\(tight)")
    }

    @Test func theSidebarOpensWideEnoughForEveryTitleAndNeverPastHalfTheWindow() throws {
        let keys: [StringKey] = [.sectionOverview, .sectionHealth, .sectionUpdateApps, .sectionCrashes, .sectionHistory, .sectionReport, .sectionJobs,
                                 .sectionOptimize, .sectionDisk, .sectionBackground, .sectionLogin, .sectionUninstall, .sidebarSettings,
                                 .sidebarSponsor, .sidebarUpdates, .sidebarReportBug]
        func widest(_ l: Language) -> Double { keys.map { Self.width(Strings.text($0, language: l), 13, rounded: false) }.max()! }
        #expect(RailFit.open(widest: widest(.en)) == RailFit.usual)
        // The row's own sum (MainWindow.railRow), not the rule's constant: 8 + 12 padding on both sides, the 24 pt icon, and
        // 12 pt after the icon and after the title.
        let around = 2.0 * (8 + 12) + 24 + 12 + 12
        let short = Language.offered.filter { RailFit.open(widest: widest($0)) < widest($0) + around }
        #expect(short.isEmpty, "\(short.map(\.rawValue))")
        let source = try String(contentsOf: LanguageListTests.repo.appendingPathComponent("Sources/Pulse/MainWindow.swift"), encoding: .utf8)
        #expect(source.contains("HStack(spacing: 12) {\n            Image(systemName: symbol)") && source.contains(".padding(.horizontal, 12).frame(height: rowHeight)"))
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

    /// A text's widest piece no line may break: a word, or what the script's own line breaking keeps together.
    static func widestPiece(_ text: String, _ size: CGFloat, _ l: Language) -> Double {
        let whole = CFRange(location: 0, length: (text as NSString).length)
        guard let pieces = CFStringTokenizerCreate(nil, text as CFString, whole, kCFStringTokenizerUnitLineBreak, l.locale as CFLocale) else { return width(text, size, rounded: false) }
        var widest = 0.0
        while !CFStringTokenizerAdvanceToNextToken(pieces).isEmpty {
            let r = CFStringTokenizerGetCurrentTokenRange(pieces)
            let piece = (text as NSString).substring(with: NSRange(location: r.location, length: r.length)).trimmingCharacters(in: .whitespaces)
            widest = max(widest, width(piece, size, rounded: false))
        }
        return widest
    }

    /// T196 (the laptop's f769a00c): the Weekly report as made-up weeks hold it (`ReportSamples`), since a Mac's own week lacks
    /// most groups, disk categories and periods. A card's figures stand whole on the right and its title wraps in what
    /// they leave: no word of a title may need more than that.
    @Test func theWeeklyReportsTitlesHaveRoomForEveryWordInEveryLanguage() throws {
        English.use()
        // Two cards beside each other at 820 pt: the rail 64, the page's 24, 12 between, a card's 16 inside; 15 for a scroll bar.
        let card = (Self.row(820) + 28 - 15 - 12) / 2 - 32
        let titles = StringKey.allCases.filter { $0.rawValue.hasPrefix("group") || $0.rawValue.hasPrefix("diskTitle") }
        func key(_ english: String) throws -> StringKey { try #require(titles.first { Strings.text($0, language: .en) == english }, "\(english)") }
        let weeks = ReportSamples.reports(now: Date(timeIntervalSince1970: 1_800_000_000), groups: AppGroup.allCases,
                                          categories: DiskCategory.allCases.map(\.rawValue))
        var lines: [String: (title: StringKey, figures: (Language) -> (String, String))] = [:]
        for r in weeks {
            for g in r.groups.prefix(6) {
                lines["\(g.group) \(g.p95GB) \(g.maxGB)"] = (try key(g.group.title), { l in
                    (Format.gigabytes(g.p95GB, language: l), Strings.format(.reportMax, ["size": Format.gigabytes(g.maxGB, language: l)], language: l)) })
            }
            for (k, bytes) in r.disk.lastScan?.bytes ?? [:] {
                let grown = r.disk.scanGrowth[k] ?? 0
                lines["\(k) \(bytes) \(grown)"] = (try key(#require(DiskCategory(rawValue: k)).title), { l in
                    (Format.diskBytes(bytes, language: l), (grown > 0 ? "+" : "−") + Format.diskBytes(UInt64(abs(grown)), language: l)) })
            }
        }
        #expect(lines.count >= AppGroup.allCases.count + DiskCategory.allCases.count)
        let source = try JobsRedrawTests.source("Sources/Pulse/ReportView.swift")
        let kept = try #require(source.firstMatch(of: /titleRoom: CGFloat = (\d+)/).flatMap { Double($0.1) })
        #expect(source.contains("title.frame(idealWidth: Self.titleRoom, maxWidth: .infinity, alignment: .leading)"))
        var tight: [String] = [], under: Set<String> = []
        for l in Language.offered {
            for line in lines.values {
                let (value, note) = line.figures(l), title = Strings.text(line.title, language: l)
                let beside = card - Self.width(value, 13, rounded: true) - Self.width(note, 11, rounded: false) - 16
                if beside < kept { under.insert(l.rawValue) }
                let room = beside < kept ? card : beside, piece = Self.widestPiece(title, 13, l)
                if piece > room { tight.append("\(l.rawValue): \(title) \(Int(piece)) in \(Int(room))") }
            }
        }
        #expect(tight.isEmpty, "\(tight.count): \(tight.sorted().prefix(20))")
        #expect(under.count < 30 && !under.contains("en"), "beside each other nearly everywhere, as English reads: \(under.sorted())")
    }

    /// T196 (the laptop's 0e5929ba): "Why is it slow?" with a stuck reporter, the longest sentence beside the longest button. The
    /// sentence wraps, so what it needs is a column wide enough to read: 220 pt, and every word whole.
    @Test func theSlowCardsLongestSentenceWrapsBesideItsButtonInEveryLanguage() throws {
        let app = try #require(StuckWatch.reporters.max { $0.count < $1.count })
        var tight: [String] = []
        for l in Language.offered {
            // The card at 820 pt: 14 inside on both sides, the 24 pt icon, 12 on each side of the text and at least 8 before the button.
            let button = Self.width(Strings.format(.commonQuitApp, ["app": app], language: l), 11, rounded: true) + 22
            let room = Self.row(820) + 28 - 15 - 28 - 24 - 24 - 8 - button
            let text = Strings.format(.alertStuckTitle, ["app": app], language: l) + ": " + Strings.format(.alertStuckBody, [
                "percent": percentText(98, language: l), "time": Format.duration(2160 * 60, language: l)], language: l)
            let piece = Self.widestPiece(text, 13, l)
            if room < max(220, piece) { tight.append("\(l.rawValue): \(Int(room)) pt, button \(Int(button)), word \(Int(piece))") }
        }
        #expect(tight.isEmpty, "\(tight)")
        let card = try JobsRedrawTests.source("Sources/Pulse/WhySlowCard.swift")
        #expect(card.contains("Text(cause.text).font(.system(size: 13)).foregroundStyle(theme.text)\n                        .fixedSize(horizontal: false, vertical: true)"))
    }

    /// T196: at its smallest (820 x 580) the window cut the rail's last rows off: Updates, Report a bug and the version.
    /// T206: a chart's value labels had 44 pt; a language that writes the unit out was cut (Georgian's "20 გიგაბაიტი").
    @Test func aChartsValueLabelsHaveTheRoomTheyNeedAndLeaveThePlotTheRest() throws {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        let widest = Language.offered.map { l in Double((Format.gigabytes(120, digits: 0, language: l) as NSString).size(withAttributes: [.font: font]).width) }.max()!
        #expect(widest > 44 && widest < 110, "\(widest)")
        let frame = try JobsRedrawTests.source("Sources/Pulse/PlotFrame.swift")
        #expect(frame.contains("NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)") && frame.contains("Text(valueText(v)).font(.system(size: 10)).monospacedDigit()"), "measured with the font it is drawn in")
        #expect(frame.contains("return max(44, (values.map { (valueText($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0).rounded(.up) + 2)"))
    }

    @Test func theRailsRowsAllFitTheSmallestWindow() throws {
        let source = try String(contentsOf: LanguageListTests.repo.appendingPathComponent("Sources/Pulse/MainWindow.swift"), encoding: .utf8)
        let pages = try #require(source.firstMatch(of: /case (overview, .*settings)\n/)?.1).split(separator: ",").count
        let links = source.components(separatedBy: "\n            railLink(\"").count - 1
        #expect(pages == 13 && links == 3, "\(pages) pages, \(links) links")
        let rows = pages + links
        #expect(RailFit.row(height: 580, rows: rows) < RailFit.usualRow, "16 usual rows do not fit 580 pt")
        #expect(RailFit.row(height: 580, rows: rows) >= 26, "a row the pointer still finds")
        #expect(RailFit.needed(rows: rows, row: RailFit.row(height: 580, rows: rows)) <= 580)
        #expect(RailFit.row(height: 1000, rows: rows) == RailFit.usualRow && RailFit.row(height: 0, rows: rows) == RailFit.usualRow,
                "an unread height draws the usual rows")
        #expect(source.contains("minHeight: 580") && source.contains(".frame(height: rowHeight)"))
        // The height read is the window's, not the rows' own: a frame with a maximum alone is as tall as what it holds.
        #expect(source.contains(".frame(minHeight: 0, maxHeight: .infinity, alignment: .top)\n        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.down) } action: { railHeight = $0 }"))
    }

    /// Facts are joined by `factLine`, or a right-to-left line reads them in each other's place.
    @Test func noPageJoinsFactsByHand() throws {
        var found: [String] = []
        // The sentences the pages take whole from here (a job's Latin name first in the widget swapped the rest in Arabic).
        for name in ["WidgetWords", "LongJob", "CrashWords", "JobRowWords"] {
            let text = try String(contentsOf: LanguageListTests.repo.appendingPathComponent("Sources/PulseText/\(name).swift"), encoding: .utf8)
            #expect(text.contains("factLine(") && !text.contains(#"separator: " · ""#), "\(name)")
        }
        for folder in ["Sources/Pulse", "Sources/PulseWidget"] {
            let url = LanguageListTests.repo.appendingPathComponent(folder)
            for f in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) where f.pathExtension == "swift" {
                for line in try String(contentsOf: f, encoding: .utf8).split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//")
                    && line.contains(" · ") && line.contains(/(\+ " · "|" · " \+|separator: " · ")/) { found.append("\(f.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces).prefix(80))") }
            }
        }
        // A job's name with its tag, for the order: a name, not facts.
        #expect(found.count == 1 && found.first?.hasPrefix("WorkControl.swift") == true, "\(found)")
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
