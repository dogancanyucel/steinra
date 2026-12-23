import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T96: each leftover group says why it sits where it does; each piece reads as Registry Editor, Task Scheduler or
/// File Explorer shows it, so the owner can find it again.
@Suite(.serialized) struct WinGoneWordsTests {
    init() { English.use() }

    func group(_ reason: WinGoneGroup.Reason, program: String? = nil) -> WinGoneGroup {
        WinGoneGroup(name: "GHelper", pieces: [WinGoneFound(piece: WinGonePiece(kind: .task, path: "\\GHelper", program: program))],
                     reason: reason)
    }

    @Test func eachReasonHasItsLine() {
        #expect(WinGoneWords.reason(group(.running(["a.exe", "b.exe"]))) == "Open in: a.exe, b.exe")
        #expect(WinGoneWords.reason(group(.started(by: "Rockstar Service"))) == "Rockstar Service starts a program in it")
        #expect(WinGoneWords.reason(group(.driveMissing("E:"))) == "Its program is on drive E:, which is not connected")
        #expect(WinGoneWords.reason(group(.vendorInstalled(app: "Adobe Acrobat"))) == "Adobe Acrobat is installed — this may still be its")
        #expect(WinGoneWords.reason(group(.holdsSaves)) == "Holds a game's saves")
        // T223, C1-10: it read "Matched by name", of a folder known for its editor's: why it is not ticked stood nowhere.
        #expect(WinGoneWords.reason(group(.holdsHistory)) == "Holds old versions of your files (Local History)")
        #expect(WinGoneWords.reason(group(.openUnread)) == "Windows did not say which programs have a file in it open.")
        #expect(WinGoneWords.reason(group(.unread)) == "Could not be read.")
        #expect(WinGoneWords.reason(group(.nothingOwns)) == "No installed program owns it")
        #expect(WinGoneWords.reason(group(.programGone, program: "C:\\Users\\me\\Downloads\\GHelper\\GHelper.exe"))
                == "Starts C:\\Users\\me\\Downloads\\GHelper\\GHelper.exe, which is gone")
        #expect(WinGoneWords.reason(group(.recentlyWritten(days: 6))).hasPrefix("last written "))
    }

    /// Counted back from now in whole days, the date moved on a day every day (T202, G8-1).
    @Test func theLastWrittenDateIsTheDayItself() {
        // Nine in the morning, and eleven a week before: six whole days, and two dates in every time zone (T223: one and the same at UTC+4 to +5:30).
        let today = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_800_208_800)), now = today.addingTimeInterval(9 * 3600)
        let written = today.addingTimeInterval(-7 * 86_400 + 11 * 3600)
        let pieces = [written.addingTimeInterval(-86_400), written].map {
            WinGoneFound(piece: WinGonePiece(kind: .folder, path: "C:\\ProgramData\\A"), lastWritten: $0)
        }
        let line = WinGoneWords.reason(WinGoneGroup(name: "A", pieces: pieces, reason: .recentlyWritten(days: 6)), now: now)
        #expect(line == "last written " + Format.day(written), "\(line)")
        #expect(Format.day(written) != Format.day(now.addingTimeInterval(-6 * 86_400)), "the setup: the two dates differ")
    }

    @Test func piecesReadAsWindowsShowsThem() {
        #expect(WinGoneWords.label(WinGonePiece(kind: .userKey, path: "Software\\GHelper")) == "HKEY_CURRENT_USER\\Software\\GHelper")
        #expect(WinGoneWords.label(WinGonePiece(kind: .machineKey, path: "SOFTWARE\\WOW6432Node\\IObit"))
                == "HKEY_LOCAL_MACHINE\\SOFTWARE\\WOW6432Node\\IObit")
        #expect(WinGoneWords.label(WinGonePiece(kind: .runValue, path: "HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Run", value: "GHelper"))
                == "HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Run\\GHelper")
        #expect(WinGoneWords.label(WinGonePiece(kind: .task, path: "\\GHelper")) == "Scheduled task: \\GHelper")
        #expect(WinGoneWords.label(WinGonePiece(kind: .service, path: "Rockstar Service")) == "Service: Rockstar Service")
        #expect(WinGoneWords.label(WinGonePiece(kind: .folder, path: "C:\\ProgramData\\GHelper")) == "C:\\ProgramData\\GHelper")
    }

    @Test func theResultNamesWhatStayed() {
        #expect(WinGoneWords.result(moved: 3, failures: []) == "Leftovers removed: 3.")
        let line = WinGoneWords.result(moved: 1, failures: [(WinGonePiece(kind: .service, path: "Rockstar Service"), .cancelled)])
        #expect(line.hasPrefix("Leftovers removed: 1. Not moved: Service: Rockstar Service"))
    }

    @Test func sectionsHaveTheirWords() {
        #expect(WinGoneWords.sectionTitle(.check) == "Check first")
        #expect(WinGoneWords.sectionBody(.unused).contains("30 days"))
    }
}
