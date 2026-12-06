import Foundation
import PulseCore

/// The words of Background items' Disable selected on Windows (T103): one ticked row reads as that row's own Disable,
/// as the Mac's Remove selected does (`manyTitle`), and only two or more take the counted sentences, whose count is
/// "2 or more" for the translators. One row read "Disable 1 background items?" and "1 items disabled".
public enum WinBackgroundWords {
    /// The confirmation's title for the ticked rows' names.
    public static func disableTitle(_ names: [String]) -> String {
        names.count == 1 ? tf(.bgConfirmDisable, ["label": names[0]]) : tf(.bgConfirmDisableMany, ["count": numberText(names.count)])
    }

    /// The result line for the rows disabled; nil when none was.
    public static func disabledLine(_ names: [String]) -> String? {
        switch names.count {
        case 0: nil
        case 1: tf(.bgDoneDisable, ["label": names[0]])
        default: tf(.bgDoneDisableMany, ["count": numberText(names.count)])
        }
    }
}
