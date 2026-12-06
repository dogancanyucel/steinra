import Testing
@testable import PulseCore
@testable import PulseText

/// T95 (owner 2026-11-29: IObit Uninstaller's leftovers would not delete): a held leftover says what holds it, on its
/// row and in the result line, instead of Windows' Folder In Use question.
@Suite(.serialized) struct WinUninstallWordsTests {
    init() { English.use() }

    static let folder = WinPiece(kind: .installFolder, path: "C:\\Program Files (x86)\\IObit\\IObit Uninstaller", match: .exact)
    static let data = WinPiece(kind: .programData, path: "C:\\ProgramData\\IObit\\IObit Uninstaller", match: .name)

    @Test func aHeldRowSaysWhatHoldsItFirstOnceUninstalled() {
        var found = WinFoundPiece(piece: Self.folder, bytes: 7, holdsPrograms: true, needsAdmin: true)
        found.hold = WinPieceHold(restartDeletes: 7, openIn: ["explorer.exe"])
        let tags = WinUninstallWords.tags(found, after: true)
        #expect(Array(tags.prefix(2)) == ["Files Windows deletes at the next restart: 7", "Open in: explorer.exe"])
        // Before the uninstaller runs, the install folder holds its own running program by nature: no hold tag.
        #expect(!WinUninstallWords.tags(found, after: false).contains { $0.hasPrefix("Open in") || $0.contains("restart") })
    }

    /// A restart clears both holds, so it is the advice whenever Windows has deletes waiting; otherwise the programs.
    @Test func theReasonNamesARestartOrThePrograms() {
        #expect(Refusal.held(WinPieceHold(restartDeletes: 2, openIn: ["explorer.exe"])).text.hasPrefix("Windows deletes some of its files at the next restart"))
        #expect(Refusal.held(WinPieceHold(restartDeletes: 0, openIn: ["CloseProbe.exe", "explorer.exe"])).text
                == "A running program has a file in it open: CloseProbe.exe, explorer.exe. Quit it, or restart Windows, then try again.")
        // T108: unknown is said as unknown, never as a list of no programs.
        #expect(Refusal.held(WinPieceHold(restartDeletes: 0, openIn: [], openUnread: true)).text
                == "Windows did not say which programs have a file in it open.")
        var found = WinFoundPiece(piece: Self.data, bytes: 7, holdsPrograms: false, needsAdmin: true)
        found.hold = WinPieceHold(restartDeletes: 0, openIn: [], openUnread: true)
        #expect(WinUninstallWords.tags(found, after: true).first == "Windows did not say which programs have a file in it open.")
    }

    /// After the uninstaller, a program Windows still lists says so on each row, the reason nothing is ticked.
    @Test func aStillInstalledProgramSaysSoOnlyAfterItsUninstaller() {
        var found = WinFoundPiece(piece: Self.folder, bytes: 7, holdsPrograms: false, needsAdmin: true)
        found.stillInstalled = "IObit Uninstaller 15"
        #expect(WinUninstallWords.tags(found, after: true).first == "IObit Uninstaller 15 is installed — this may still be its")
        #expect(!WinUninstallWords.tags(found, after: false).contains { $0.contains("is installed") })
    }

    /// Each reason ends in its own full stop; two in a row read "changed. C:\...", never "changed.; C:\...".
    @Test func theResultLineSeparatesReasonsWithASpace() {
        let line = WinUninstallWords.result(program: "IObit Uninstaller 15", moved: 1,
                                            failures: [(Self.folder, .held(WinPieceHold(restartDeletes: 7, openIn: []))), (Self.data, .cancelled)])
        #expect(!line.contains(".;"))
        #expect(line.contains("then move what is left. C:\\ProgramData\\IObit\\IObit Uninstaller: "))
    }
}
