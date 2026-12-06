import Foundation

/// A drawn part's name as its native Win32 button must carry it (Reachable.swift). A BUTTON's text marks its keyboard
/// shortcut with "&", and two readers see that text:
/// - the dialog manager, on Steinra's own thread: the letter after a single "&" would press the button on a plain key,
///   so it gets `literal` - every "&" doubled, no shortcut (Steinra's buttons have none of their own);
/// - UI Automation's button proxy, asked from the screen reader's process: it removes the first "&" of the text and
///   nothing more ("Update drivers & apps" was read as "Update drivers  apps", T94, 2026-11-29; with every "&" doubled
///   "Cars & Trucks ... Cars & Trucks" was read as "Cars & Trucks ... Cars && Trucks", T102, 2026-12-05), so it gets
///   `forReader` - only the first "&" doubled - and says the name as written.
public enum WinButtonName {
    public static func literal(_ name: String) -> String {
        name.replacingOccurrences(of: "&", with: "&&")
    }

    public static func forReader(_ name: String) -> String {
        guard let first = name.firstIndex(of: "&") else { return name }
        var out = name
        out.insert("&", at: first)
        return out
    }

    /// What UI Automation's button proxy makes of a button's text: its first "&" removed (measured, see above). Used by
    /// the tests to check that `forReader` round-trips.
    static func proxyName(_ text: String) -> String {
        guard let first = text.firstIndex(of: "&") else { return text }
        var out = text
        out.remove(at: first)
        return out
    }
}
