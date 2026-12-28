import Foundation
import Testing
@testable import PulseCore

/// T204 on Windows: what is Windows' own beside the shared rules (`SelfUpdateTests`).
@Suite struct WinUpdateTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// Windows' own shutdown writes no closing mark either: a sign-in the next morning is no crash, nor is a clock set back.
    @Test func onlyASteinraThatJustDiedCountsAsACrash() {
        func state(_ ago: TimeInterval, _ by: GateState.ClosedBy? = nil) -> GateState {
            GateState(time: now - ago, availableRAM: nil, pressure: .unknown, gpuBusy: nil, waiting: [], running: [], closedBy: by)
        }
        #expect(WinUpdate.followsCrash(state(5), now: now) && !WinUpdate.followsCrash(state(3600), now: now))
        #expect(!WinUpdate.followsCrash(state(5, .backSoon), now: now) && !WinUpdate.followsCrash(state(5, .owner), now: now))
        #expect(!WinUpdate.followsCrash(state(-7200), now: now) && !WinUpdate.followsCrash(nil, now: now))
    }

    /// The strip steps every two seconds.
    @Test func timesAreCountedInTheStripsSteps() {
        #expect(WinUpdate.steps(in: UpdateMoment.quiet) == 30 && WinUpdate.steps(in: UpdateMoment.afterStart) == 150 && WinUpdate.steps(in: UpdateMoment.afterCrash) == 5)
    }

    @Test func onlyASetupThatEndedWellAndASteinraThatStayedIsInstalled() {
        #expect(WinUpdate.outcome(setup: 0, stayed: true) == .installed && WinUpdate.outcome(setup: 0, stayed: false) == .putBack)
        for code: Int32? in [7, 8] { #expect(WinUpdate.outcome(setup: code, stayed: false) == .busy, "refused before anything was changed") }
        for code: Int32? in [nil, 1, 3, 4, 5, -1] { #expect(WinUpdate.outcome(setup: code, stayed: true) == .putBack, "\(String(describing: code))") }
    }

    /// The plan is a file any program of his could change: it never makes an older version or another file acceptable.
    @Test func aPlanOffersOnlyANewerVersion() throws {
        func offer(_ from: String, _ to: String, _ bytes: Int = 10) -> NewVersion.Offer? { WinUpdate.Plan(from: from, to: to, bytes: bytes, app: "C:\\x").offer }
        #expect(offer("0.1.3", "0.1.4") == NewVersion.Offer(version: try #require(NewVersion.Number("0.1.4")), system: .windows, bytes: 10))
        #expect(offer("0.1.4", "0.1.4") == nil && offer("0.1.10", "0.1.9") == nil && offer("0.1.3", "..\\x") == nil && offer("", "0.1.4") == nil)
        #expect(offer("0.1.3", "0.1.4", 0) == nil && offer("0.1.3", "0.1.4", NewVersion.maxFile + 1) == nil)
    }

    /// Only the maker's own Setup marks a copy as released; install.ps1, which agents use, does not.
    @Test func aCopyBuiltHereIsNoReleasedOne() throws {
        #expect(WinUpdate.isReleased(versionFile: "CFBundleShortVersionString=0.1.4\r\nCFBundleVersion=1\r\nSteinraRelease=1\r\n"))
        #expect(!WinUpdate.isReleased(versionFile: "CFBundleShortVersionString=0.1.4\r\nCFBundleVersion=1\r\n") && !WinUpdate.isReleased(versionFile: nil))
        let scripts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/windows")
        let maker = try String(contentsOf: scripts.appendingPathComponent("make-installer.ps1"), encoding: .utf8)
        #expect(maker.contains("$out = Join-Path $repo $(if ($Draft) { 'build\\draft' } else { 'dist' })"), "a draft never stands where a release does")
        #expect(maker.contains("if (-not $Draft) { Add-Content -Path (Join-Path $stage 'version.txt') -Encoding ascii -Value '\(WinUpdate.releaseLine)' }"))
        #expect(!(try String(contentsOf: scripts.appendingPathComponent("install.ps1"), encoding: .utf8)).contains("SteinraRelease"))
    }
}
