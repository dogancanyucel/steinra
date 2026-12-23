import Foundation
import PulseCore

/// The About window's privacy paragraph. It names every way out: Steinra's own updates (T204; NoNetworkTests holds the rest of the
/// code to none) and Homebrew, which Update apps runs on the owner's press (owner, 2026-12-05, DECISIONS), so the public release
/// claims nothing the app does not hold.
public enum AboutWords {
    /// - updatesItself: a developer's build never looks for its own updates and has no switch for them: the window named one in Settings (T206).
    public static func privacy(folder: String, updatesItself: Bool = true) -> String {
        sentences(tf(.aboutPrivacy, ["app": ThisApp.name, "folder": folder]),
                  tf(updatesItself ? .aboutPrivacyHomebrew : .aboutPrivacyNoUpdates,
                     ["app": ThisApp.name, "settings": t(.sidebarSettings), "page": t(.sectionUpdateApps)]))
    }

    /// Chinese and Japanese end a sentence with a full-width stop and put no space after it.
    static func sentences(_ first: String, _ second: String) -> String {
        first + (first.hasSuffix("。") ? "" : " ") + second
    }
}
