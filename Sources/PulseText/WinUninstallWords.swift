import PulseCore

/// Uninstall apps on Windows (T51): each kind of piece by its heading, a piece by its place, and what did not move.
public enum WinUninstallWords {
    public static func kind(_ kind: WinPiece.Kind) -> String {
        switch kind {
        case .installFolder: t(.unKindInstallFolderWindows)
        case .roaming: t(.unKindRoamingWindows)
        case .local: t(.unKindLocalWindows)
        case .programData: t(.unKindProgramDataWindows)
        case .startMenu: t(.unKindStartMenuWindows)
        case .registry, .machineRegistry: t(.unKindRegistryWindows)
        case .startup: t(.sectionLogin)
        case .task: t(.bgKindTaskWindows)
        case .service: t(.bgKindServiceWindows)
        case .packageData: t(.unKindPackageDataWindows)
        }
    }

    /// A folder or file by its path; a registry key by its full name, as Registry Editor shows it.
    public static func label(_ piece: WinPiece) -> String {
        if let registration = piece.registration { return WinGoneWords.label(registration) }
        return piece.kind == .registry ? "HKEY_CURRENT_USER\\" + piece.path : piece.path
    }

    /// The tags a piece carries, in the order the row shows them. Programs inside a folder, and what holds it, matter
    /// only once the uninstaller has run (`after`): before it, the install folder holds its running program by nature.
    /// What holds it comes first: the row's one line cuts the end off a long list.
    public static func tags(_ found: WinFoundPiece, after: Bool) -> [String] {
        var out: [String] = []
        if after, let hold = found.hold {
            if hold.restartDeletes > 0 { out.append(tf(.unRestartDeletesTagWindows, ["count": numberText(hold.restartDeletes)])) }
            if hold.openUnread { out.append(t(.lfOpenUnreadWindows)) }
            if !hold.openIn.isEmpty { out.append(tf(.unOpenInTagWindows, ["programs": hold.openIn.joined(separator: ", ")])) }
        }
        // Before the uninstaller the program is installed by nature; after it, still being so is why nothing is ticked.
        if after, let app = found.stillInstalled { out.append(tf(.lfVendor, ["app": app])) }
        if after, let by = found.startedBy { out.append(tf(.lfStartedByWindows, ["name": by])) }
        if found.piece.match == .name { out.append(t(.unMatchedByName)) }
        if after && found.holdsPrograms { out.append(t(.unHoldsProgramsWindows)) }
        if found.unread { out.append(t(.healthNotRead)) }
        if found.needsAdmin { out.append(t(.unAdminTag)) }
        return out
    }

    /// The result line after a move: how many went, then each piece that stayed with its reason. Each reason is a
    /// sentence with its own full stop, so the pieces follow one another with a space ("changed.; C:\..." read on the
    /// laptop, 2026-11-29).
    public static func result(program: String, moved: Int, failures: [(WinPiece, Refusal)]) -> String {
        var line = tf(.unResultWindows, ["program": program, "moved": numberText(moved)])
        if !failures.isEmpty {
            line += " " + t(.unNotMovedWindows) + " "
                + failures.map { labelledText(label($0.0), $0.1.text) }.joined(separator: " ")
        }
        return line
    }
}
