import Foundation
import PulseCore

/// The About window's privacy paragraph. Steinra's own code opens no connection (NoNetworkTests), but Update apps runs
/// Homebrew on the owner's press, and Homebrew goes online (owner, 2026-12-05, DECISIONS); the paragraph names that
/// one way out, so the public release claims nothing the app does not hold.
public enum AboutWords {
    public static func privacy(folder: String) -> String {
        sentences(tf(.aboutPrivacy, ["app": ThisApp.name, "folder": folder]),
                  tf(.aboutPrivacyHomebrew, ["page": t(.sectionUpdateApps)]))
    }

    /// One paragraph, not two: as a second paragraph the Homebrew sentence pushed the About panel's links below its
    /// fixed credits box (seen on 663). Chinese and Japanese end a sentence with a full-width stop and put no space after it.
    static func sentences(_ first: String, _ second: String) -> String {
        first + (first.hasSuffix("。") ? "" : " ") + second
    }
}
