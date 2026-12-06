import Foundation
import OSLog
import PulseCore
import ServiceManagement

/// Steinra's own "open when the owner logs in" (owner, 2026-11-28: the menu bar app should start by itself when macOS
/// starts). Registered through SMAppService.mainApp, macOS's own list since macOS 13: no helper, no launchd plist, no
/// System Events prompt, and the owner can switch it off in System Settings › Login Items & Extensions too. macOS is the
/// one source of truth — Steinra keeps no copy of the choice, so a switch flipped in System Settings shows here as is.
public enum OpenAtLogin {
    public enum State: Equatable, Sendable {
        case on
        /// Registered, but macOS waits for the owner to allow it in Login Items & Extensions: neither on nor off, so the
        /// switch must not read "on" (the app would not open) nor "off" (a second register would change nothing).
        case waitingForApproval
        case off
    }

    /// `.notFound` is off: for `mainApp` macOS answers it until the app has registered once (seen 2026-11-28 on the
    /// installed /Applications copy, macOS 26.6), so reading it as "cannot work" locked the switch for every new install.
    /// A bundle that really cannot register (a `swift run` binary) is caught where it fails: `register()` throws.
    public static func state(of status: SMAppService.Status) -> State {
        switch status {
        case .enabled: .on
        case .requiresApproval: .waitingForApproval
        case .notRegistered, .notFound: .off
        @unknown default: .off
        }
    }

    public static var current: State { state(of: SMAppService.mainApp.status) }

    /// Turns it on or off and returns what macOS holds afterwards. A refused call is not reported as done: the state
    /// read back after it is what the switch shows, and `false` tells the caller to show the "macOS did not accept" note.
    @discardableResult
    public static func set(_ on: Bool) -> (state: State, accepted: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return (current, true)
        } catch {
            // Logged, not shown raw: the owner sees the translated note; the code tells a later reader why (a code from
            // SMAppServiceErrorDomain or an OSStatus), never a path.
            log.error("open at login \(on ? "on" : "off", privacy: .public) refused: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
            return (current, false)
        }
    }

    private static let log = Logger(subsystem: ThisApp.bundleID, category: "login")
}
