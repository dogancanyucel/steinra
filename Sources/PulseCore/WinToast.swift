import Foundation

/// Steinra's notifications on Windows (T51; the Mac's `Notifier`, DECISIONS "T51 notifications on Windows"): what a
/// toast says and where a click on it leads. Windows draws the toast; Steinra hands it this XML.
public enum WinToast {
    /// The name Windows files Steinra's notifications under (its AppUserModelID): `scripts/windows/install.ps1` puts it
    /// on the Start menu entry, which Windows needs to list them (a registry-only id was taken but never listed).
    public static let appID = ThisApp.bundleID

    /// The page a click opens, as the Mac's: memory alerts and a leak at Free up memory (the app is listed there and
    /// quitting asks first), a full disk at Clean up disk, a job's alert at My jobs, the test at Weekly report.
    public static func page(for kind: AlertKind) -> RailPage {
        switch kind {
        case .pressure, .jobMemory, .leak: .freeUp
        case .disk: .disk
        case .jobTime, .timedJob, .memoryWait: .jobs
        // The week's list has it, with the crashes and warnings beside it.
        case .selftest, .systemCrash: .report
        // Overview's "Why is it slow?" card names it with its Quit, as on the Mac (T145).
        case .stuckReporter: .overview
        }
    }

    /// While the disk fills up he looks for who writes; full, for what can go (the Mac's T299).
    public static func page(for alert: Alert) -> RailPage {
        if case .diskFilling = alert.facts { .jobs } else { page(for: alert.kind) }
    }

    /// Windows' generic toast: a bold title and the body under it, in the app's language (`lang` lets Windows pick the
    /// script's font and direction); a click hands Steinra `launch(page)`.
    public static func xml(title: String, body: String, language: String, opens page: RailPage) -> String {
        xml(title: title, body: body, language: language, launch: launch(page))
    }

    /// - isSilent: without Windows' own sound: news that asks nothing of him at once, as the Mac's have none.
    public static func xml(title: String, body: String, language: String, launch: String, isSilent: Bool = false) -> String {
        "<toast launch=\"\(escaped(launch))\"><visual lang=\"\(escaped(language))\">"  // not words: toast markup
            + "<binding template=\"ToastGeneric\"><text>\(escaped(title))</text><text>\(escaped(body))</text></binding>"
            + "</visual>\(isSilent ? "<audio silent=\"true\"/>" : "")</toast>"  // not words: toast markup
    }

    /// The COM class Windows calls (or starts Steinra.exe for) when a toast is clicked: the Start menu entry's
    /// `ToastActivatorCLSID` and its `LocalServer32`, both written by install.ps1 (a test ties the two copies). A click in
    /// the notification centre reaches no in-process event of an unpackaged app, and a `steinra:` address made Windows
    /// ask which app should open it (both seen 2026-11-28).
    public static let activatorCLSID = "8730AE2B-F5D4-4D38-BD97-87D3BEFA7BC0"

    /// Windows Settings' notifications page, where the user turns Steinra's toasts back on.
    public static let settingsAddress = "ms-settings:notifications"  // not words: a Settings address

    /// Weekly report's "notifications are off" card, the Mac's permission card (DECISIONS 2026-11-13 T4), from Windows'
    /// answer `IToastNotifier.Setting` (NotificationSetting): 0 shows toasts; 1 off for Steinra, 2 off for every app,
    /// 3 off by group policy, 4 off by the app's manifest - each one means nothing pops up, so each gets the card. nil (the
    /// answer could not be read) gets none: the card would claim "off" with nothing behind it, and the alerts stay on the
    /// page either way.
    public static func showsOffCard(setting: Int32?) -> Bool {
        guard let setting else { return false }
        return setting != 0
    }

    /// What a toast hands back on a click: its page's name.
    public static func launch(_ page: RailPage) -> String { "\(page)" }

    /// The page a click names; nil for anything else (only a page's own name is taken).
    public static func page(launch: String) -> RailPage? {
        let name = launch.trimmingCharacters(in: .whitespacesAndNewlines)
        return RailPage.allCases.first { "\($0)" == name }
    }

    /// Text made safe inside XML: an app or job name with `&` or `<` would otherwise break the whole toast, which
    /// Windows then drops without a word. A character XML allows in no form (U+0000-U+001F but tab and line ends, U+FFFE,
    /// U+FFFF) becomes a space for the same reason (T202, G5-7).
    public static func escaped(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for c in text.unicodeScalars {
            switch c {
            case "&": out.append(contentsOf: "&amp;".unicodeScalars)
            case "<": out.append(contentsOf: "&lt;".unicodeScalars)
            case ">": out.append(contentsOf: "&gt;".unicodeScalars)
            case "\"": out.append(contentsOf: "&quot;".unicodeScalars)
            case "'": out.append(contentsOf: "&apos;".unicodeScalars)
            case "\t", "\n", "\r": out.append(c)
            default: out.append(c.value < 0x20 || c.value == 0xFFFE || c.value == 0xFFFF ? " " : c)
            }
        }
        return String(out)
    }
}
