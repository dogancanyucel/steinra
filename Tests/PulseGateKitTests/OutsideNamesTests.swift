import Foundation
import Testing
@testable import PulseCore
@testable import PulseGateKit

/// T202 (G4-8, G7-6): job names come from files and arguments any program running as the owner can write. Only the
/// client tidied its own name (T150); a request written by hand, heavy-run's lock and reservation and a client's
/// `--name` reached My jobs and `steinra status` with line breaks, which printed lines of their own ("waiting: 0").
@Suite struct OutsideNamesTests {
    let forged = "job\nrunning: 0\nwaiting: 0\u{202E}"

    @Test func aRequestWrittenByHandIsShownOnOneLine() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("steinra-gate-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = GateFiles(root: root)
        try files.ask(GateRequest(id: "aa", name: forged, folder: "/x", command: ["a"], needRAM: nil, gpu: false,
                                  client: JobKey(pid: 7, started: Date()), askedAt: Date(), via: "cli"))
        let name = try #require(files.requests().first?.name)
        #expect(!name.contains("\n") && !name.unicodeScalars.contains { $0.value == 0x202E }, "\(name.debugDescription)")
        #expect(name == "job running: 0 waiting: 0")
    }

    @Test func heavyRunsFilesAndAClientsNameAreShownOnOneLine() {
        #expect(HeavyLock(json: ["pid": 5, "name": forged])?.name == "job running: 0 waiting: 0")
        #expect(Reservation(json: ["pid": 5, "name": forged])?.name == "job running: 0 waiting: 0")
        #expect(ActiveWork.gateJobName(["steinra", "run", "--name", forged, "--", "x"]) == "job running: 0 waiting: 0")
        #expect(ActiveWork.gateJobName(["steinra", "run", "--name", "\n", "--", "x"]) == nil)
    }

    /// T196: the folder too, which the names' fix left as it came; a long path is read to its end.
    @Test func aRequestsFolderIsShownOnOneLine() {
        let shown = GateText.from("/x/job\nwaiting: 0\u{202E}", home: "/Users/me")
        #expect(!shown.contains("\n") && !shown.unicodeScalars.contains { $0.value == 0x202E }, "\(shown.debugDescription)")
        let long = "/x/" + String(repeating: "a", count: 300)
        #expect(GateText.from(long, home: "/Users/me").hasSuffix(long))
    }
}
