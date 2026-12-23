import Foundation
import PulseCore

/// The words of Uninstall apps' Leftovers of removed programs on Windows (T96): each section's title and body, why a
/// group sits where it does, each piece by where it lives, and the result after a move.
public enum WinGoneWords {
    public static func sectionTitle(_ section: Orphan.Section) -> String {
        switch section {
        case .unused: t(.lfSectionUnused)
        case .check: t(.lfSectionCheck)
        case .inUse: t(.lfSectionInUse)
        }
    }

    public static func sectionBody(_ section: Orphan.Section) -> String {
        switch section {
        case .unused: tf(.lfSectionUnusedBodyWindows, ["days": numberText(WinGoneRules.quietDays)])
        case .check: t(.lfSectionCheckBodyWindows)
        case .inUse: t(.lfSectionInUseBodyWindows)
        }
    }

    /// Why the group sits in its section, one line under its name.
    public static func reason(_ group: WinGoneGroup, now: Date = Date()) -> String {
        switch group.reason {
        case .running(let programs): tf(.unOpenInTagWindows, ["programs": programs.joined(separator: ", ")])
        case .started(let by): tf(.lfStartedByWindows, ["name": by])
        case .openUnread: t(.lfOpenUnreadWindows)
        case .driveMissing(let drive): tf(.lfDriveMissingWindows, ["drive": drive])
        case .vendorInstalled(let app): tf(.lfVendor, ["app": app])
        case .recentlyWritten(let days):
            // The day it was written: counted back from now in whole days, the line moved on a day every day (T202, G8-1).
            tf(.lfLastWritten, ["date": Format.day(group.pieces.compactMap(\.lastWritten).max()
                                                       ?? now.addingTimeInterval(-Double(days) * 86_400))])
        case .holdsPrograms: t(.unHoldsProgramsWindows)
        case .holdsSaves: t(.lfSavesWindows)
        case .holdsHistory: t(.lfHistoryWindows)
        case .unread: t(.healthNotRead)
        case .programGone:
            tf(.lfProgramGoneWindows, ["program": group.pieces.compactMap(\.piece.program).first ?? group.name])
        case .nothingOwns: t(.lfNoOwnerWindows)
        }
    }

    /// A piece as the owner finds it again: a folder or shortcut by its path, a key by its full name as Registry Editor
    /// shows it, a Run value after its key, a task or service after its kind.
    public static func label(_ piece: WinGonePiece) -> String {
        switch piece.kind {
        case .folder, .shortcut: piece.path
        case .userKey: "HKEY_CURRENT_USER\\" + piece.path
        case .machineKey: "HKEY_LOCAL_MACHINE\\" + piece.path
        case .runValue: piece.path + "\\" + (piece.value ?? "")
        case .task: labelledText(t(.bgKindTaskWindows), piece.path)
        case .service: labelledText(t(.bgKindServiceWindows), piece.path)
        }
    }

    /// How many went, then each piece that stayed with its reason, as Uninstall apps' result reads.
    public static func result(moved: Int, failures: [(WinGonePiece, Refusal)]) -> String {
        var line = tf(.lfResultWindows, ["moved": numberText(moved)])
        if !failures.isEmpty {
            line += " " + t(.unNotMovedWindows) + " " + failures.map { labelledText(label($0.0), $0.1.text) }.joined(separator: " ")
        }
        return line
    }
}
