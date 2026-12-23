import Foundation
import Testing
@testable import PulseCore

/// T204: what a look at GitHub leads to, when Steinra may close for an update, and when a new copy counts as running.
@Suite struct SelfUpdateTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    /// He moved Steinra to where it may not replace itself, or took its folder's access away, with the new version already here (T233).
    @Test func aVersionThatWaitsGoesWhereSteinraMayNotReplaceItself() throws {
        var record = UpdateRecord()
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        record.fetched(try offer(), now: day)
        #expect(record.looked(.newer(try offer()), now: day, wanted: true, replaceable: true) == nil && record.ready?.version == "0.1.6", "set up: it waits")
        #expect(record.looked(.newer(try offer()), now: day, wanted: true, replaceable: false) == nil)
        #expect(record.ready == nil && record.news == .cannotReplace("0.1.6"))
    }

    /// Offline there, his press tried it again and again: a look without an answer leaves what waits (T235).
    @Test func aVersionThatWaitsIsNotInstalledWhereSteinraMayNotReplaceItself() throws {
        var record = UpdateRecord()
        #expect(record.toInstall(replaceable: false) == nil && record.news == nil, "nothing waits")
        record.fetched(try offer(), now: now)
        #expect(record.looked(.unknown, now: now, wanted: true, replaceable: false) == nil && record.ready != nil, "set up: no answer")
        #expect(record.toInstall(replaceable: true)?.version == "0.1.6" && record.ready != nil)
        #expect(record.toInstall(replaceable: false) == nil && record.ready == nil && record.news == .cannotReplace("0.1.6"))
    }

    func offer(_ version: String = "0.1.6") throws -> NewVersion.Offer {
        NewVersion.Offer(version: try #require(NewVersion.Number(version)), system: .mac, bytes: 9)
    }

    @Test func itAsksOnceADayAndSoonerAfterNoAnswer() throws {
        func due(_ age: TimeInterval, misses: Int = 0) -> Bool {
            var record = UpdateRecord()
            (record.lastLook, record.misses) = (now - age, misses)
            return record.isDue(now: now)
        }
        #expect(UpdateRecord().isDue(now: now) && due(86_400) && !due(86_399))
        #expect(due(-30 * 86_400), "a clock set back does not hold it")
        // A laptop opened once a day for an hour: asked at waking, before its Wi-Fi is back.
        #expect(!due(3599, misses: 1) && due(3600, misses: 1) && !due(7199, misses: 2) && due(7200, misses: 2))
        #expect(!due(86_399, misses: 6) && due(86_400, misses: 6) && due(86_400, misses: 5000), "never rarer than once a day")
        var record = UpdateRecord()
        for _ in 0..<3 { #expect(record.looked(.unknown, now: now, wanted: true, replaceable: true) == nil) }
        #expect(record.misses == 3 && record.news == .noAnswer)
        record.missed()
        #expect(record.misses == 4 && record.looked(.nothingNewer, now: now, wanted: true, replaceable: true) == nil && record.misses == 0)
    }

    @Test func aNewVersionIsFetchedOnceWhenHeWantsIt() throws {
        var record = UpdateRecord()
        #expect(record.looked(.newer(try offer()), now: now, wanted: false, replaceable: true) == nil && record.news == .out("0.1.6"), "his switch is off")
        #expect(record.looked(.newer(try offer()), now: now, wanted: true, replaceable: false) == nil && record.news == .cannotReplace("0.1.6"))
        #expect(record.looked(.newer(try offer()), now: now, wanted: true, replaceable: true) == (try offer()) && record.lastLook == now)
        record.fetched(try offer(), now: now)
        #expect(record.ready?.version == "0.1.6" && record.news == nil)
        #expect(record.looked(.newer(try offer()), now: now, wanted: true, replaceable: true) == nil && record.ready != nil, "already here")
        #expect(record.looked(.newer(try offer("0.1.7")), now: now, wanted: true, replaceable: true) == (try offer("0.1.7")) && record.ready == nil, "a newer one takes its place")
    }

    /// The maker can take a bad release back before it is installed; no answer takes nothing back.
    @Test func aVersionTakenBackIsNotInstalled() throws {
        var record = UpdateRecord()
        record.fetched(try offer(), now: now)
        #expect(record.looked(.unknown, now: now, wanted: true, replaceable: true) == nil && record.news == .noAnswer && record.ready != nil)
        #expect(record.looked(.nothingNewer, now: now, wanted: true, replaceable: true) == nil && record.news == .newest && record.ready == nil)
    }

    @Test func theNextStartSaysWhatBecameOfIt() throws {
        var record = UpdateRecord()
        record.fetched(try offer(), now: now)
        record.closes(for: "0.1.6", from: "0.1.5")
        var ran = record, back = record, cut = record
        #expect(ran.started("0.1.6", wentBack: nil) == .updated(from: "0.1.5", to: "0.1.6") && ran.ready == nil && ran.installing == nil)
        #expect(ran.started("0.1.6", wentBack: nil) == nil && ran.news == .updated(from: "0.1.5", to: "0.1.6"), "told once, and still to be read")

        #expect(back.started("0.1.5", wentBack: "", now: now) == .wentBack("0.1.6") && back.ready == nil, "the helper could not read the version: the one it closed for")
        #expect(back.looked(.newer(try offer()), now: now, wanted: true, replaceable: true) == nil && back.news == .wentBack("0.1.6"), "not tried again")
        #expect(back.looked(.newer(try offer("0.1.7")), now: now, wanted: true, replaceable: true) != nil, "the next one is")
        #expect(back.started("0.1.7", wentBack: nil) == nil && back.failed == [], "forgotten once it is past")

        #expect(cut.started("0.1.5", wentBack: nil) == nil && cut.ready?.version == "0.1.6" && cut.failed == [], "shut down before the swap: tried again")
        #expect(record.started("0.1.7", wentBack: nil) == .updated(from: "0.1.5", to: "0.1.7"), "a newer one put there by hand")
        #expect(cut.started("0.2", wentBack: nil) == nil && cut.ready == nil, "installed by hand")
        #expect(UpdateRecord().ready == nil && cut.started("", wentBack: "9.9") == nil)
    }

    /// T224: a full disk, or a computer too busy to answer for a minute, had cost him a healthy version until the next release.
    @Test func aVersionThatWentBackIsTriedOnceMoreAWeekLater() throws {
        var record = UpdateRecord()
        func offered(_ days: Double) throws -> Bool { record.looked(.newer(try offer()), now: now.addingTimeInterval(days * 86_400), wanted: true, replaceable: true) != nil }
        #expect(record.started("0.1.5", wentBack: "0.1.6", now: now) == .wentBack("0.1.6"))
        #expect(try !offered(1) && !offered(6.9) && record.news == .wentBack("0.1.6"))
        record = try JSONDecoder().decode(UpdateRecord.self, from: JSONEncoder().encode(record))
        #expect(try offered(7))
        record.fetched(try offer(), now: now)
        #expect(record.started("0.1.5", wentBack: "0.1.6", now: now.addingTimeInterval(7 * 86_400)) == .wentBack("0.1.6"))
        #expect(try !offered(15) && !offered(400), "the second time for good")
        #expect(record.started("0.1.6", wentBack: nil) == nil && record.failed.isEmpty && record.again?.isEmpty == true)
        // Kept by an older Steinra, with no word of when.
        let old = try JSONDecoder().decode(UpdateRecord.self, from: Data(#"{"misses":0,"failed":["0.1.6"]}"#.utf8))
        #expect(old.failed == ["0.1.6"] && old.again == nil)
    }

    /// The new copy starts, takes `installing`, says "updated" - and dies. The old one learns of it from the helper alone: without its word
    /// the same bad release was fetched and Steinra closed for it every day (fresh reader, 2026-12-22).
    @Test func aCopyThatDiedAfterItsStartIsNotTriedAgain() throws {
        var record = UpdateRecord()
        record.fetched(try offer(), now: now)
        record.closes(for: "0.1.6", from: "0.1.5")
        #expect(record.started("0.1.6", wentBack: nil) == .updated(from: "0.1.5", to: "0.1.6"))
        #expect(record.started("0.1.5", wentBack: "0.1.6", now: now) == .wentBack("0.1.6") && record.news == .wentBack("0.1.6") && record.failed == ["0.1.6"])
        #expect(record.looked(.newer(try offer()), now: now, wanted: true, replaceable: true) == nil)
        #expect(record.started("0.1.6", wentBack: "0.1.6") == nil && record.failed == [], "put there by hand after all: it is this copy now")
    }

    /// A release whose file breaks off or does not fit is asked for ever more rarely, though the list itself answers every time.
    @Test func aDownloadThatFailsEveryTimeIsTriedMoreRarely() throws {
        var record = UpdateRecord()
        for miss in 1...6 {
            #expect(record.looked(.newer(try offer()), now: now, wanted: true, replaceable: true) != nil && record.news == .out("0.1.6"), "said before it is here")
            record.missed(.diskFull("0.1.6"))
            #expect(record.misses == miss && record.news == .diskFull("0.1.6"))
        }
        #expect(!record.isDue(now: now + 86_399) && record.isDue(now: now + 86_400))
        record.missed(nil)
        #expect(record.news == .diskFull("0.1.6"), "held back by Steinra itself: nothing new to tell")
        record.fetched(try offer(), now: now)
        #expect(record.misses == 0)
    }

    @Test func aRefusedFileIsNotFetchedTwice() throws {
        var record = UpdateRecord()
        let this = try offer(), next = try offer("0.1.7"), bad = Data("bad".utf8)
        record.refuse(this, signature: bad)
        #expect(record.news == .refused("0.1.6") && record.hasRefused(this, signature: bad))
        #expect(!record.hasRefused(next, signature: bad) && !record.hasRefused(this, signature: Data("signed again".utf8)))
        record.fetched(this, now: now)
        #expect(record.refused == nil)
    }

    /// After "Download it yourself" he did: nothing of it may stand in Settings any more.
    @Test func whatWasSaidOfAVersionThatIsHereNowIsOver() {
        for news in [UpdateRecord.News.out("0.1.6"), .refused("0.1.6"), .cannotReplace("0.1.6"), .wentBack("0.1.6"), .diskFull("0.1.6")] {
            var record = UpdateRecord()
            (record.news, record.lastLook) = (news, now)
            var older = record
            #expect(record.started("0.1.6", wentBack: nil) == nil && record.news == nil, "\(news)")
            #expect(older.started("0.1.5", wentBack: nil) == nil && older.news == news, "\(news)")
            #expect((older.lastLook == nil) == (news == .out("0.1.6")), "a file on its way when Steinra closed is asked for again at once")
        }
    }

    @Test func theRecordIsReadBackAsItWasWritten() throws {
        var record = UpdateRecord()
        record.fetched(try offer(), now: now)
        record.closes(for: "0.1.6", from: "0.1.5")
        record.gaveUp("0.1.4")
        record.refuse(try offer(), signature: Data([1, 2]))
        for news in [UpdateRecord.News.newest, .noAnswer, .out("1.0"), .refused("1.0"), .cannotReplace("1.0"), .diskFull("1.0"), .wentBack("1.0"), .updated(from: "0.9", to: "1.0")] {
            record.news = news
            #expect(try JSONDecoder().decode(UpdateRecord.self, from: JSONEncoder().encode(record)) == record)
        }
    }

    /// T206: a power cut, an empty battery and a Force Quit leave no word either: each such start asked GitHub after 10 s.
    @Test func onlyAReportOfMacOSMakesItACrash() {
        #expect(UpdateRecord.followsCrash(closedBy: nil, lastLook: now, crashes: [now - 86_400, now + 3]))
        #expect(UpdateRecord.followsCrash(closedBy: nil, lastLook: now + 0.6, crashes: [now]), "macOS stamps a report in whole seconds")
        #expect(!UpdateRecord.followsCrash(closedBy: nil, lastLook: now, crashes: []) && !UpdateRecord.followsCrash(closedBy: nil, lastLook: now, crashes: [now - 60]), "an older crash was answered by its own start")
        for word in [GateState.ClosedBy.owner, .backSoon] { #expect(!UpdateRecord.followsCrash(closedBy: word, lastLook: now, crashes: [now + 3]), "\(word)") }
    }

    @Test func anInstallWaitsForWorkAndForHim() {
        #expect(UpdateMoment(busy: false, inUse: false).allows(pressed: false))
        #expect(!UpdateMoment(busy: false, inUse: true).allows(pressed: false) && UpdateMoment(busy: false, inUse: true).allows(pressed: true), "his press does not wait for a quiet moment")
        #expect(!UpdateMoment(busy: true, inUse: false).allows(pressed: true), "a clean-up is never cut in half")
    }

    /// Every page's work that closing Steinra would cut or lose is asked for before an update: a store with such a flag that the Mac's
    /// `SelfUpdater.moment` does not name would let an update end its removal half way.
    @Test func everyPagesWorkHoldsAnUpdate() throws {
        let sources = ThisAppTests.repo.appendingPathComponent("Sources/Pulse")
        let moment = try String(contentsOf: sources.appendingPathComponent("SelfUpdater.swift"), encoding: .utf8)
        let from = try #require(moment.range(of: "private var moment: UpdateMoment {")).upperBound
        let asked = moment[from..<(try #require(moment.range(of: "return UpdateMoment(", range: from..<moment.endIndex)).lowerBound)]
        var flags: [String] = []
        for file in try FileManager.default.contentsOfDirectory(atPath: sources.path) where file.hasSuffix(".swift") {
            var store: Substring?
            for line in try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8).split(whereSeparator: \.isNewline) {
                if let found = line.firstMatch(of: /^final class (\w+)/) { store = found.1 }
                guard let flag = line.firstMatch(of: /private\(set\) var (removing|scanning|measuring|busy|checking)\b/)?.1, let store else { continue }
                flags.append("\(store).\(flag)")
                #expect(asked.contains("\(store).shared") && asked.contains(".\(flag)"), "\(store).\(flag) does not hold an update")
            }
        }
        #expect(flags.count >= 10, "\(flags)")
    }

    // MARK: the new copy's first minute

    func state(_ second: Int, closedBy: GateState.ClosedBy? = nil) -> GateState {
        GateState(time: now.addingTimeInterval(Double(second)), availableRAM: nil, pressure: .unknown, gpuBusy: nil, waiting: [], running: [], closedBy: closedBy)
    }
    /// The verdict and the second it came in. - states: what Steinra had written by each second.
    func judge(_ states: (Int) -> GateState?, alive: (Int) -> Bool = { _ in true }) -> (UpdateTrial.Verdict?, Int, again: [Int]) {
        var trial = UpdateTrial(before: now), again: [Int] = []
        for second in 1...300 {
            if let verdict = trial.second(state: states(second), alive: alive(second)) { return (verdict, second, again) }
            if trial.mayOpenAgain { again.append(second) }
        }
        return (nil, 300, again)
    }

    @Test func aCopyThatLooksForAMinuteRuns() {
        #expect(judge { self.state($0 / 5 * 5) } == (.runs, 60, again: []))
        #expect(judge({ self.state($0 < 40 ? 0 : $0 / 5 * 5) }) == (.runs, 60, again: []), "a slow start on a busy computer")
        #expect(judge({ $0 < 12 ? self.state(0) : self.state(12, closedBy: .owner) }) == (.runs, 12, again: []), "he quit it")
    }

    @Test func aCopyThatDiesHangsOrNeverStartsDoesNot() {
        let old = state(0, closedBy: .backSoon)
        #expect(judge({ _ in old }, alive: { _ in false }) == (.doesNot, 20, again: [5, 10, 15]), "never started: opened again meanwhile; the old copy's own closing is no sign of life")
        #expect(judge({ self.state(min($0 / 5 * 5, 10)) }, alive: { $0 < 13 }) == (.doesNot, 32, again: []), "crashed: not opened again")
        #expect(judge({ _ in old }) == (.doesNot, 60, again: []), "alive and never looking")
        #expect(judge({ self.state(min($0 / 5 * 5, 40)) }) == (.doesNot, 100, again: []), "hung after 40 s: silent at the minute, so not taken")
        #expect(judge({ _ in nil }) == (.doesNot, 60, again: []), "no state at all")
    }
}
