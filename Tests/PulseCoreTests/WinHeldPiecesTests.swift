import Foundation
import Testing
@testable import PulseCore

/// T95 (owner 2026-11-29: IObit Uninstaller's leftovers would not delete): a leftover folder Windows deletes parts of at
/// restart, or a running program has a file in open, is named, starts unticked and is not tried.
@Suite struct WinHeldPiecesTests {
    static let iobit = "C:\\Program Files (x86)\\IObit\\IObit Uninstaller"

    /// The owner's PendingFileRenameOperations of 2026-11-29 (trimmed): `*<n>` markers, empty targets for deletes, a
    /// rename with `!`, and the closing terminators' empty strings.
    static let pending = [
        "*1\\??\\C:\\Program Files (x86)\\Microsoft\\EdgeUpdate\\1.3.319.41", "",
        "*2\\??\\C:\\Users\\me\\AppData\\Local\\Temp\\_iu14D2N.tmp", "",
        "\\??\\C:\\Temp\\old.dll", "!\\??\\C:\\Temp\\new.dll",
        "*1\\??\\" + iobit + "\\Pub\\iuip_IObitDel.exe", "",
        "*1\\??\\" + iobit + "\\UninstallExplorer_IObitDel.dll", "",
        "", "", "",
    ]

    @Test func restartDeletesAreTheSourcesWithEmptyTargets() {
        #expect(WinRestartDeletes.deletes(Self.pending) == [
            "C:\\Program Files (x86)\\Microsoft\\EdgeUpdate\\1.3.319.41",
            "C:\\Users\\me\\AppData\\Local\\Temp\\_iu14D2N.tmp",
            Self.iobit + "\\Pub\\iuip_IObitDel.exe",
            Self.iobit + "\\UninstallExplorer_IObitDel.dll",
        ])
        #expect(WinRestartDeletes.deletes([]) == [])
        #expect(WinRestartDeletes.deletes(["\\??\\C:\\x"]) == [])  // a source with no target is no pair
        #expect(WinRestartDeletes.deletes(["C:\\no-prefix", ""]) == [])
    }

    @Test func insideIsTheFolderOrBelowItCaseBlind() {
        #expect(WinUninstallRules.isInside(Self.iobit + "\\Pub\\a.exe", Self.iobit))
        #expect(WinUninstallRules.isInside(Self.iobit.uppercased(), Self.iobit + "\\"))
        #expect(!WinUninstallRules.isInside(Self.iobit + " 2\\a.exe", Self.iobit))
        #expect(!WinUninstallRules.isInside("C:\\Program Files (x86)\\IObit", Self.iobit))
    }

    /// The owner's case: two restart deletes and File Explorer holding the shell extension.
    @Test func theHoldCountsRestartDeletesAndNamesEachProgramOnce() throws {
        let open = [(program: "explorer.exe", path: Self.iobit + "\\UninstallExplorer.dll"),
                    (program: "explorer.exe", path: Self.iobit + "\\webres.dll"),
                    (program: "Code.exe", path: "C:\\Program Files\\VS Code\\Code.exe")]
        let hold = try #require(WinUninstallRules.hold(Self.iobit, restartDeletes: WinRestartDeletes.deletes(Self.pending), openFiles: open))
        #expect(hold == WinPieceHold(restartDeletes: 2, openIn: ["explorer.exe"]))
        // The folder's parent holds the same files; another program's folder holds none.
        #expect(WinUninstallRules.hold("C:\\Program Files (x86)\\IObit", restartDeletes: [], openFiles: open)?.openIn == ["explorer.exe"])
        #expect(WinUninstallRules.hold("C:\\Users\\me\\AppData\\Roaming\\IObit", restartDeletes: WinRestartDeletes.deletes(Self.pending), openFiles: open) == nil)
    }

    /// A held folder starts unticked even when its own entry names it; the same folder free is ticked as before.
    @Test func aHeldPieceStartsUnticked() {
        let piece = WinPiece(kind: .installFolder, path: Self.iobit, match: .exact)
        let free = WinFoundPiece(piece: piece, bytes: 1, holdsPrograms: false, needsAdmin: true)
        #expect(free.tickedByDefault)
        var held = free
        held.hold = WinPieceHold(restartDeletes: 7, openIn: ["explorer.exe"])
        #expect(!held.tickedByDefault)
    }

    /// T108: no process list from Windows is unknown, which holds the folder (unticked, refused before a move); before
    /// it, an empty list let a folder a running program had open go Not used and pass the check.
    @Test func noProcessListHoldsTheFolder() throws {
        let hold = try #require(WinUninstallRules.hold(Self.iobit, restartDeletes: [], openFiles: nil))
        #expect(hold.openUnread && hold.openIn.isEmpty && hold.restartDeletes == 0)
        #expect(WinUninstallRules.hold(Self.iobit, restartDeletes: WinRestartDeletes.deletes(Self.pending), openFiles: nil)?.restartDeletes == 2)
        #expect(WinUninstallRules.hold(Self.iobit, restartDeletes: [], openFiles: []) == nil)
        var found = WinFoundPiece(piece: WinPiece(kind: .installFolder, path: Self.iobit, match: .exact), bytes: 1,
                                  holdsPrograms: false, needsAdmin: true)
        found.hold = hold
        #expect(!found.tickedByDefault)
    }
}
