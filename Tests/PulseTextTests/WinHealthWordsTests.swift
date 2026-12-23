import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T51: what the Windows health check's rows say. An unread fact says so, never the healthy sentence.
@Suite(.serialized) struct WinHealthWordsTests {
    init() { English.use() }

    @Test func unreadFactsSayTheyWereNotRead() {
        #expect(WinHealthWords.disk(nil) == "Could not be read.")
        #expect(WinHealthWords.battery(percent: nil, cycles: nil) == "Could not be read.")
        #expect(WinHealthWords.backup(nil) == "Could not be read.")
        #expect(WinHealthWords.updates(nil) == "Windows Update's last check could not be read.")
        #expect(WinHealthWords.login(on: nil, off: nil) == "Starting at sign-in: — · Kept off: —")
    }

    @Test func diskGivesItsVerdictThenItsLifeLeft() {
        #expect(WinHealthWords.disk(.init(smart: .verified, lifeLeft: 92)) == "The disk reports no faults.\nEstimated remaining life: 92%")
        #expect(WinHealthWords.disk(.init(smart: .verified, lifeLeft: nil)) == "The disk reports no faults.")
        #expect(WinHealthWords.disk(.init(smart: .notReported, lifeLeft: nil)) == "This disk does not report its health.")
    }

    @Test func batteryExplainsAWornOne() {
        #expect(WinHealthWords.battery(percent: 69.66, cycles: nil)
                == "The battery holds 70% of the charge it was made to hold.\nBelow 80%, a battery is worn: it runs out sooner and may need replacing.")
        #expect(WinHealthWords.battery(percent: 95, cycles: 312) == "The battery holds 95% of the charge it was made to hold.\ncycles: 312")
    }

    @Test func backupNamesWhatIsKept() {
        #expect(WinHealthWords.backup(.notSetUp) == "Windows Backup is not set up. Without another backup, your files exist only on this computer.")
        #expect(WinHealthWords.backup(.oneDrive(folders: 3)) == "OneDrive backs up your Desktop, Documents and Pictures folders.")
        #expect(WinHealthWords.backup(.oneDrive(folders: 2)) == "OneDrive backs up 2 of your Desktop, Documents and Pictures folders.")
        #expect(WinHealthWords.backup(.fileHistory).hasPrefix("File History is set up, but"))
    }

    @Test func updatesNameTheRestartWaitingOptionalAndTheDay() throws {
        let day = try #require(ISO8601DateFormatter().date(from: "2026-11-27T12:00:00Z"))
        let u = WinHealth.Updates(waiting: ["2026-11 Cumulative Update"], optional: ["Apple USB Driver"], checked: day, restart: true)
        #expect(WinHealthWords.updates(u) == "Restart to finish installing updates.\nWaiting: 2026-11 Cumulative Update\n"
                + "Optional updates: Apple USB Driver\nWindows last checked on \(Format.day(day)).")
        #expect(WinHealthWords.updates(.init(waiting: [], optional: [], checked: nil, restart: false)) == "No update is waiting.\nWindows last checked on \u{2014}.")
        #expect(WinHealthWords.updates(.init(waiting: ["A"], optional: [], checked: nil, restart: false)) == "Waiting: A")
        // "None waits" only over a whole answer (T223).
        for (restart, partly) in [(nil, false), (false, true)] as [(Bool?, Bool)] {
            #expect(WinHealthWords.updates(.init(waiting: [], optional: [], checked: day, restart: restart, partly: partly)) == "Could not be read.\nWindows last checked on \(Format.day(day)).")
        }
        #expect(WinHealthWords.updates(.init(waiting: ["A"], optional: [], checked: nil, restart: nil, partly: true)) == "Waiting: A")
    }
}
