#if canImport(CoreServices)
import CoreServices
#endif
import Testing
@testable import PulseCore

/// T35 (owner, 2026-11-17, "like Ollama"): only the preview's ⏻ and the end of the session quit Steinra.
@Suite struct QuitPolicyTests {
    @Test func onlyThePowerButtonOrTheSessionsEndQuits() {
        #expect(QuitPolicy.outcome(fromPreviewButton: false, sessionEnding: false) == .keepInMenuBar)
        #expect(QuitPolicy.outcome(fromPreviewButton: true, sessionEnding: false) == .quit)
        #expect(QuitPolicy.outcome(fromPreviewButton: false, sessionEnding: true) == .quit)
    }

    #if canImport(CoreServices)
    @Test func theDocksQuitAndCommandQKeepTheMenuBar() {
        // Neither gives a reason: ⌘Q sends no Apple event, the Dock's Quit sends 'quit' without 'why?'.
        #expect(QuitPolicy.outcome(fromPreviewButton: false, sessionEnding: false, quitReason: nil) == .keepInMenuBar)
    }

    @Test func thePreviewsPowerButtonQuits() {
        #expect(QuitPolicy.outcome(fromPreviewButton: true, sessionEnding: false, quitReason: nil) == .quit)
    }

    @Test func aLogoutRestartOrShutdownQuits() {
        #expect(QuitPolicy.outcome(fromPreviewButton: false, sessionEnding: true, quitReason: nil) == .quit)
        for reason in [kAELogOut, kAEReallyLogOut, kAEShowRestartDialog, kAEShowShutdownDialog, kAERestart, kAEShutDown] {
            #expect(QuitPolicy.outcome(fromPreviewButton: false, sessionEnding: false, quitReason: OSType(reason)) == .quit)
        }
    }

    @Test func anotherReasonDoesNotQuit() {
        // An app or script that names some other reason is still a Quit the owner did not give from the preview.
        #expect(QuitPolicy.outcome(fromPreviewButton: false, sessionEnding: false, quitReason: OSType(kAEQuitApplication)) == .keepInMenuBar)
    }
    #endif
}
