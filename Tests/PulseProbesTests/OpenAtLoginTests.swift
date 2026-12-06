import ServiceManagement
import Testing
@testable import PulseProbes

/// Steinra's own open-at-login switch (owner, 2026-11-28).
@Suite struct OpenAtLoginTests {
    /// The switch reads "on" only when macOS will really open Steinra at login.
    @Test func onlyEnabledReadsOn() {
        #expect(OpenAtLogin.state(of: .enabled) == .on)
        #expect(OpenAtLogin.state(of: .notRegistered) == .off)
    }

    /// Registered but not yet allowed opens nothing at login, yet is not "off" either: the owner is sent to Login Items &
    /// Extensions instead of being shown a switch that looks done.
    @Test func awaitingApprovalIsNeitherOnNorOff() {
        #expect(OpenAtLogin.state(of: .requiresApproval) == .waitingForApproval)
    }

    /// macOS answers `.notFound` for an app that never registered; the switch must stay usable (off), not locked — the
    /// first build showed it greyed out with "macOS did not accept the change" on a fresh install.
    @Test func neverRegisteredIsOff() {
        #expect(OpenAtLogin.state(of: .notFound) == .off)
    }
}
