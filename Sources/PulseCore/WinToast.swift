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
        case .selftest: .report
        // Windows has no stuck-reporter watch yet; Overview is where the Mac offers its Quit.
        case .stuckReporter: .overview
        }
    }

    /// Windows' generic toast: a bold title and the body under it, in the app's language (`lang` lets Windows pick the
    /// script's font and direction); a click hands Steinra `launch(page)`.
    public static func xml(title: String, body: String, language: String, opens page: RailPage) -> String {
        "<toast launch=\"\(escaped(launch(page)))\"><visual lang=\"\(escaped(language))\">"  // not words: toast markup
            + "<binding template=\"ToastGeneric\"><text>\(escaped(title))</text><text>\(escaped(body))</text></binding>"
            + "</visual></toast>"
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
    /// Windows then drops without a word.
    public static func escaped(_ text: String) -> String {
        var out = ""
        for c in text {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default: out.append(c)
            }
        }
        return out
    }
}
