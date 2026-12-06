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
        #expect(WinGoneWords.reason(group(.openUnread)) == "Windows did not say which programs have a file in it open.")
        #expect(WinGoneWords.reason(group(.nothingOwns)) == "No installed program owns it")
        #expect(WinGoneWords.reason(group(.programGone, program: "C:\\Users\\me\\Downloads\\GHelper\\GHelper.exe"))
                == "Starts C:\\Users\\me\\Downloads\\GHelper\\GHelper.exe, which is gone")
        #expect(WinGoneWords.reason(group(.recentlyWritten(days: 6))).hasPrefix("last written "))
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
