import Darwin
import Foundation
import Testing
@testable import PulseProbes

/// T230: Steinra closes for an update only once its helper has said that it stands ready.
@Suite struct HelperProcessTests {
    private func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

    @Test func oneThatSaysItIsReadyGoesOnUntilItIsEnded() throws {
        let pid = try #require(HelperProcess.startReady(["-c", "printf r; exec sleep 60"], program: "/bin/sh"))
        #expect(isAlive(pid))
        #expect(getsid(pid) == pid, "a session of its own: it is not ended with Steinra")
        HelperProcess.end(pid)
        #expect(!isAlive(pid))
    }

    /// The one that waited for his answer to a question of macOS's: Steinra had closed for it.
    @Test func oneThatDoesNotGetToWorkIsEndedAndSteinraStaysOpen() throws {
        let note = FileManager.default.temporaryDirectory.appendingPathComponent("helper-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: note) }
        // On a full Mac the shell may not have begun in two seconds: asked once more with thirty.
        for seconds in [2, 30] where !FileManager.default.fileExists(atPath: note.path) {
            #expect(HelperProcess.startReady(["-c", "echo $$ > '\(note.path)'; exec sleep 60"], within: seconds, program: "/bin/sh") == nil)
        }
        let pid = try #require(pid_t(String(contentsOf: note, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(!isAlive(pid))
    }

    @Test func oneThatEndsWithoutAWordIsNotWaitedFor() {
        let began = Date()
        #expect(HelperProcess.startReady(["-c", "exit 3"], within: 30, program: "/bin/sh") == nil)
        #expect(HelperProcess.startReady([], within: 30, program: "/nowhere/steinra") == nil)
        #expect(Date().timeIntervalSince(began) < 15)
    }
}
