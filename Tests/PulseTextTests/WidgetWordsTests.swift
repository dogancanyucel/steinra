import Foundation
import Testing
@testable import PulseCore
@testable import PulseText
import PulseWidgetData

/// T48: the widget's and "Get Mac status"'s sentences, written by Steinra in its own language.
@Suite struct WidgetWordsTests {
    init() { English.use() }
    let gb: UInt64 = 1 << 30
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func memory(usedGB: UInt64, pressure: PressureLevel) -> MemorySnapshot {
        let pages = VMPages(internalPages: usedGB * gb / 16384, purgeable: 0, external: 0, wired: 0, compressor: 0, free: 0)
        return MemorySnapshot(pages: pages, pageSize: 16384, total: 32 * gb, swapUsed: 0, swapTotal: 0, pressure: pressure,
                              freePercent: nil)
    }

    @Test func freeMemoryIsTheMenuBarsFigureAndAnAmountNotTheVerb() {
        let s = WidgetWords.status(now: now, memory: memory(usedGB: 20, pressure: .warning), diskFree: 158_000_000_000,
                                   slow: .nothingFound, running: [], waiting: 0)
        #expect(s.memoryFree == MenuLabel.short(12 * gb))
        #expect(s.memoryLine.hasPrefix("Free: "))
        #expect(s.pressure == .warning)
        #expect(s.diskLine == "Free disk: 158 GB")
        #expect(s.jobLines == ["No jobs running"])
    }

    @Test func noReadingIsADashAndUnknownNeverZero() {
        let s = WidgetWords.status(now: now, memory: nil, diskFree: nil, slow: .notKnown, running: [], waiting: 0)
        #expect(s.memoryFree == "—")
        #expect(s.pressure == .unknown)
        #expect(s.diskLine == nil)
        #expect(s.slowLine.hasPrefix("Not known"))
    }

    @Test func waitingJobsAlwaysShowEvenWhenThreeRun() {
        let jobs = (1...4).map { WidgetWords.Job(name: "job\($0)", since: now, paused: $0 == 2) }
        let s = WidgetWords.status(now: now, memory: nil, diskFree: nil, slow: .notKnown, running: jobs, waiting: 2)
        #expect(s.jobLines.count == WidgetStatus.maxJobLines)
        #expect(s.jobLines.first?.hasPrefix("job1 · since ") == true)
        #expect(s.jobLines[1].hasSuffix("paused"))
        #expect(s.jobLines.last == "Waiting: 2")
    }

    /// T206: the widget said "No jobs running" beside a My jobs page that listed a build in Terminal.
    @Test func theWidgetNamesWhatMyJobsLists() throws {
        func item(_ kind: WorkItem.Kind, _ name: String, _ detail: String = "", pid: Int32, ago: Double, paused: Bool = false, gate: Bool = false) -> WorkItem {
            WorkItem(kind: kind, name: name, detail: detail, cpuPercent: nil, bytes: 0, started: now - ago, pid: pid, isPaused: paused, viaGate: gate)
        }
        func gate(_ name: String, pid: Int32?, ago: Double) -> GateState.Job {
            GateState.Job(id: name, name: name, pid: pid, gpu: true, needRAM: 0, grantedAt: now - ago, paused: false)
        }
        let command = item(.command, "npm test", "Terminal", pid: 7, ago: 60)
        let alone = WidgetWords.running(gate: [], long: [], listed: [command]) { _ in false }
        let build = try #require(alone.first)
        #expect(alone.count == 1 && build.name.hasPrefix("npm test") && build.since == now - 60 && !build.paused)
        // Each once: a gate job is listed by its own row too, a heavy job by its reservation's name; a session is no job.
        let all = WidgetWords.running(gate: [gate("bake", pid: 20, ago: 300)], long: [LongJob(name: "shot", pid: 30, kind: .render, started: now - 900, finishes: nil)],
                                      listed: [command, item(.render, "blender", pid: 20, ago: 290), item(.command, "sh", pid: 21, ago: 290, gate: true),
                                               item(.command, "shot", pid: 31, ago: 890), item(.claudeSession, "Claude Code", "x", pid: 40, ago: 5000)]) { $0 == 30 }
        #expect(all.map(\.name) == ["shot", "bake", build.name], "oldest first")
        #expect(all.map(\.paused) == [true, false, false])
        #expect(WidgetWords.running(gate: [], long: [], listed: [item(.command, "a", pid: 8, ago: 9, paused: true)]) { _ in false }.first?.paused == true)
    }

    /// T206: a start before the gate's first look, or a list of processes macOS did not give, read "No jobs running".
    @Test func jobsNobodyReadAreADashAndNeverNone() {
        func lines(_ known: Bool, running: [WidgetWords.Job] = [], waiting: Int = 0) -> [String] {
            WidgetWords.status(now: now, memory: nil, diskFree: nil, slow: .notKnown, running: running, waiting: waiting, known: known).jobLines
        }
        #expect(lines(false) == ["—"] && lines(true) == ["No jobs running"])
        #expect(lines(false, waiting: 1) == ["Waiting: 1"] && lines(false, running: [WidgetWords.Job(name: "x", since: nil, paused: false)]).first?.hasPrefix("x") == true)
    }

    @Test func theShortcutsAnswerHoldsEveryLineOfTheMediumWidget() {
        let s = WidgetWords.status(now: now, memory: memory(usedGB: 20, pressure: .normal), diskFree: 1_000_000_000,
                                   slow: .nothingFound, running: [], waiting: 1)
        let lines = WidgetWords.summary(s).split(separator: "\n").map(String.init)
        #expect(lines.count == 4)
        #expect(lines[0] == "Memory: " + s.memoryLine)
        #expect(lines[3] == "My jobs: Waiting: 1")
    }

    @Test func theWidgetsPressureCopyFollowsTheKernelsLevel() {
        for (level, copy) in [(PressureLevel.unknown, WidgetStatus.Pressure.unknown), (.normal, .normal), (.warning, .warning),
                              (.critical, .critical)] {
            #expect(WidgetStatus.Pressure(level) == copy)
        }
    }

    /// T196: once old, the widget says the day beside the clock: "16:58" alone reads as today's.
    @Test func theStatusCarriesTheDayItWasWritten() throws {
        let s = WidgetWords.status(now: now, memory: nil, diskFree: nil, slow: .notKnown, running: [], waiting: 0)
        let day = try #require(s.writtenDayText)
        #expect(day.contains(s.writtenText) && day.count > s.writtenText.count && day.contains("Jan"), "\(day)")
    }

    /// T196: `brew uninstall --zap` leaves nothing of Steinra's: the widget keeps its own folders outside the app's.
    @Test func theCasksZapNamesTheWidgetsFoldersToo() throws {
        let cask = try String(contentsOf: ShortcutPhrasesTests.repo.appendingPathComponent("packaging/homebrew/steinra.rb"), encoding: .utf8)
        let zap = try #require(cask.components(separatedBy: "zap trash: [").last?.components(separatedBy: "]").first)
        let widget = ThisApp.bundleID + ".widgets"
        for folder in ["Application Support/\(ThisApp.bundleID)", "Preferences/\(ThisApp.bundleID).plist",
                       "Group Containers/\(WidgetStatus.appGroup)", "Containers/\(widget)",
                       "Application Scripts/\(WidgetStatus.appGroup)", "Application Scripts/\(widget)"] {
            #expect(zap.contains("\"~/Library/\(folder)\""), "\(folder)")
        }
    }

    /// The app group is typed once in the widget's module (it cannot see ThisApp): it must stay the team's prefix plus
    /// the bundle id, or the app writes where the widget does not read.
    @Test func theAppGroupIsTheTeamPlusTheBundleID() {
        #expect(WidgetStatus.appGroup == "9V3ZFD8DXN." + ThisApp.bundleID)
    }
}

/// Siri and Spotlight look a phrase's translation up in AppShortcuts.strings by its English text (strings.py bundle
/// writes the keys from en.json): a phrase reworded in Intents.swift and not in en.json would never be translated.
@Suite struct ShortcutPhrasesTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    @Test func everyPhraseInTheCodeIsAPhraseInTheCatalog() throws {
        let source = try String(contentsOf: Self.repo.appendingPathComponent("Sources/Pulse/Intents.swift"), encoding: .utf8)
        let regex = try NSRegularExpression(pattern: #"phrases: \["([^"]+)"\]"#)
        let inCode = regex.matches(in: source, range: NSRange(source.startIndex..., in: source)).map {
            String(source[Range($0.range(at: 1), in: source)!]).replacingOccurrences(of: #"\(.applicationName)"#, with: "{app}")
        }
        let data = try Data(contentsOf: Self.repo.appendingPathComponent("Resources/Strings/en.json"))
        let english = try JSONDecoder().decode([String: String].self, from: data)
        let inCatalog = ["phraseStatus", "phrasePause", "phraseResume", "phraseOpen"].compactMap { english[$0] }
        #expect(inCode.count == 4)
        #expect(Set(inCode) == Set(inCatalog))
    }

    /// A sentence that sends the reader to "My jobs" or to the "Resume all jobs" action names it as the page and the
    /// action are labelled in that language, or the reader looks for a name that does not exist (i18n-check 3c).
    @Test func everyLanguageNamesThePageAndTheActionAsTheyAreLabelled() throws {
        let folder = Self.repo.appendingPathComponent("Resources/Strings")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".json") && !["notes.json", "en-GB.json", "tl.json"].contains($0) }
        #expect(files.count >= 100)
        for file in files {
            let c = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: folder.appendingPathComponent(file)))
            let resume = try #require(c["intentResumeTitle"], "\(file)"), jobs = try #require(c["sectionJobs"], "\(file)")
            for key in ["intentPaused", "intentPauseDescription"] {
                #expect(c[key]?.precomposedStringWithCanonicalMapping.contains(resume.precomposedStringWithCanonicalMapping) == true,
                        "\(file) \(key)")
            }
            for key in ["intentPauseDescription", "widgetMediumDescription"] {
                #expect(c[key]?.precomposedStringWithCanonicalMapping.contains(jobs.precomposedStringWithCanonicalMapping) == true,
                        "\(file) \(key)")
            }
        }
    }
}
