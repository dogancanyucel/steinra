import Foundation
import Testing
@testable import PulseCore

/// T81: which crash reports are Steinra's, what of them is kept, and the stored list's merge and "seen" mark.
/// The reports are cut down from real ones on the owner's Mac (2026-11-27), paths replaced.
@Suite struct CrashesTests {
    static func report(name: String = "Steinra", bundleID: String? = ThisApp.bundleID, bugType: String = "309",
                       incident: String = "D9C58C65-C36C-4556-ACF1-7B243B8F5373",
                       timestamp: String = "2026-11-22 00:25:17.00 +0100",
                       procPath: String = "/Applications/Steinra.app/Contents/MacOS/Steinra",
                       exception: String = #"{"type":"EXC_BREAKPOINT","signal":"SIGTRAP"}"#) -> String {
        let id = bundleID.map { #","bundleID":"\#($0)""# } ?? ""
        let header = #"{"app_name":"\#(name)","timestamp":"\#(timestamp)","app_version":"0.1.0"\#(id),"bug_type":"\#(bugType)","incident_id":"\#(incident)"}"#
        let info = bundleID == nil ? "" : #""bundleInfo":{"CFBundleShortVersionString":"0.1.0","CFBundleVersion":"585"},"#
        let body = "{\n  \"procPath\" : \"\(procPath)\",\n  \(info)\"exception\" : \(exception),\n  \"threads\" : []\n}"
        return header + "\n" + body
    }

    @Test func theAppsCrashKeepsItsDateVersionAndException() throws {
        let r = try #require(Crashes.parse(Self.report(), fileName: "Steinra-2026-11-22-002517.ips"))
        #expect(r.id == "D9C58C65-C36C-4556-ACF1-7B243B8F5373")
        #expect(r.date == Date(timeIntervalSince1970: 1_795_303_517))  // 2026-11-21 23:25:17 UTC
        #expect(r.part == .app && r.version == "0.1.0 (585)" && r.kind == "EXC_BREAKPOINT (SIGTRAP)")
        #expect(r.file == "Steinra-2026-11-22-002517.ips")
    }

    /// The owner's Mac held `Steinra-…ips` from the cancelled iPhone app in the simulator: same name, other bundle ID.
    @Test func anotherAppWithTheSameNameIsNotOurs() {
        #expect(Crashes.parse(Self.report(bundleID: "com.stonefoldstudio.steinra"), fileName: "Steinra-x.ips") == nil)
    }

    @Test func theWidgetAndTheHelperAreTheirOwnParts() throws {
        let w = try #require(Crashes.parse(Self.report(name: "SteinraWidgets", bundleID: ThisApp.bundleID + ".widgets"), fileName: "w.ips"))
        #expect(w.part == .widget)
        let h = try #require(Crashes.parse(Self.report(name: "steinra", bundleID: nil,
                                                       procPath: "/Applications/Steinra.app/Contents/Helpers/steinra"), fileName: "h.ips"))
        #expect(h.part == .helper && h.version == nil)
    }

    /// A tool named steinra outside an app bundle (someone else's, or a `swift build` copy) is not the shipped helper.
    @Test func aCommandNamedSteinraOutsideTheAppIsNotOurs() {
        #expect(Crashes.parse(Self.report(name: "steinra", bundleID: nil, procPath: "/usr/local/bin/steinra"), fileName: "h.ips") == nil)
        #expect(Crashes.parse(Self.report(name: "steinra", bundleID: nil, procPath: "/x/.build/debug/steinra"), fileName: "h.ips") == nil)
    }

    @Test func aHangOrABrokenReportIsNotACrash() {
        #expect(Crashes.parse(Self.report(bugType: "298"), fileName: "a.ips") == nil)
        #expect(Crashes.parse(String(Self.report().prefix(200)), fileName: "a.ips") == nil)
        #expect(Crashes.parse(Self.report(timestamp: "yesterday"), fileName: "a.ips") == nil)
        #expect(Crashes.parse(Self.report(incident: ""), fileName: "a.ips") == nil)
    }

    @Test func onlyNamesStartingWithTheAppsNameAreOpened() {
        #expect(Crashes.mightBeOurs(fileName: "Steinra-2026-11-22-002517.ips"))
        #expect(Crashes.mightBeOurs(fileName: "SteinraWidgets-2026-11-22-002517.ips"))
        #expect(Crashes.mightBeOurs(fileName: "steinra-2026-11-22-002517.ips"))
        #expect(!Crashes.mightBeOurs(fileName: "Blender-2026-11-22-002517.ips"))
        #expect(!Crashes.mightBeOurs(fileName: "Steinra-2026-11-22-002517.diag"))
    }

    static func record(_ id: String, _ t: TimeInterval) -> Crashes.Record {
        Crashes.Record(id: id, date: Date(timeIntervalSince1970: t), part: .app, version: nil, kind: nil, file: id + ".ips")
    }

    /// Read again a week later the same report adds nothing; one macOS deleted stays in Steinra's list.
    @Test func mergeKeepsEachIncidentOnceNewestFirstAndOutlivesMacOS() {
        let now = Date(timeIntervalSince1970: 5_000)
        let first = Crashes.merge(.empty, found: [Self.record("a", 100), Self.record("b", 300)], now: now)
        #expect(first.records.map(\.id) == ["b", "a"] && first.watchingSince == now)
        let later = Crashes.merge(first, found: [Self.record("c", 400), Self.record("b", 300)], now: Date(timeIntervalSince1970: 9_000))
        #expect(later.records.map(\.id) == ["c", "b", "a"])
        #expect(later.watchingSince == now)
    }

    @Test func theListStaysBounded() {
        let many = (0..<(Crashes.kept + 30)).map { Self.record("i\($0)", TimeInterval($0)) }
        let log = Crashes.merge(.empty, found: many, now: Date())
        #expect(log.records.count == Crashes.kept && log.records.first?.id == "i\(Crashes.kept + 29)")
    }

    /// Never "none ever": an empty list before the first read has no `watchingSince`, so the page says nothing.
    @Test func anEmptyFirstReadStillRecordsSinceWhen() {
        let now = Date(timeIntervalSince1970: 7)
        #expect(Crashes.merge(.empty, found: [], now: now).watchingSince == now)
        #expect(Crashes.Log.empty.watchingSince == nil)
    }

    @Test func aNewCrashIsUnseenUntilThePageIsOpened() {
        var log = Crashes.merge(.empty, found: [Self.record("a", 100)], now: Date())
        #expect(Crashes.unseen(log) == 1)
        log = Crashes.markSeen(log)
        #expect(Crashes.unseen(log) == 0)
        log = Crashes.merge(log, found: [Self.record("b", 200)], now: Date())
        #expect(Crashes.unseen(log) == 1)
        #expect(Crashes.unseen(Crashes.markSeen(.empty)) == 0)
    }

    /// A report written late can carry an earlier time than one already seen; it is still new.
    @Test func aLateReportWithAnEarlierTimeIsStillUnseen() {
        let seen = Crashes.markSeen(Crashes.merge(.empty, found: [Self.record("b", 200)], now: Date()))
        #expect(Crashes.unseen(Crashes.merge(seen, found: [Self.record("a", 100)], now: Date())) == 1)
    }

    @Test func theReportLineNamesWhenWhatAndTheIncident() {
        let r = Crashes.Record(id: "D9C5", date: Date(timeIntervalSince1970: 1_795_303_517), part: .widget,
                               version: "0.1.0 (585)", kind: "EXC_BAD_ACCESS (SIGSEGV)", file: "x.ips")
        #expect(Crashes.reportLine(r, timeZone: TimeZone(identifier: "Europe/Warsaw")!)
                == "2026-11-22 00:25 +01:00 · 0.1.0 (585) · widget · EXC_BAD_ACCESS (SIGSEGV) · incident D9C5")
    }
}
