import Foundation
import Testing
@testable import PulseProbes

/// The public copy's leak scan (`scripts/public.py`, T31) plants each kind of leak — a private record, a home folder,
/// an e-mail address, the owner's Turkish, a token, a binary certificate — and checks it is caught. It ran only by hand;
/// a rule loosened by mistake would have gone unnoticed until something leaked (T39 section 11, 2026-11-20).
@Suite struct PublicCopyTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    @Test func theLeakScanCatchesEveryPlantedLeak() throws {
        let python = Process()
        python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        python.arguments = ["-I", Self.repo.appendingPathComponent("scripts/public.py").path, "selftest"]
        let out = Pipe()
        python.standardOutput = out
        try python.run()
        try #require(Subprocess.waitForExit(python, seconds: 60), "public.py selftest ended")
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(python.terminationStatus == 0, "\(said)")
        // Every planted leak caught, however many the selftest plants: a fixed "10 of 10" failed the suite when 0.1.4's
        // export added an eleventh kind (2026-12-13).
        let counts = said.firstMatch(of: /(\d+) leaks planted, (\d+) caught/).map { (Int($0.1) ?? 0, Int($0.2) ?? -1) }
        #expect(counts.map { $0.0 >= 11 && $0.0 == $0.1 } == true, "\(said)")
    }

    /// T224: a line of the app was changed, and the live rehearsal of a self-update, run only before a release, could not have started.
    @Test func theUpdateRehearsalStillFindsEveryLineItChanges() throws {
        let python = Process(), out = Pipe()
        python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        python.arguments = ["-I", Self.repo.appendingPathComponent("scripts/update-rehearsal.py").path, "--check"]
        (python.standardOutput, python.standardError) = (out, out)
        try python.run()
        try #require(Subprocess.waitForExit(python, seconds: 60))
        #expect(python.terminationStatus == 0, "\(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))")
    }

    /// The code itself, not only the scanner: the files the next commit would hold pass the same scan the export runs.
    /// Without this, T45's made-up home folders and a Turkish example in a comment sat in HEAD until a release.
    @Test func theRepositoryHasNoLeakToday() throws {
        let python = Process()
        python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        python.arguments = ["-I", Self.repo.appendingPathComponent("scripts/public.py").path, "scan", "--work"]
        let out = Pipe()
        python.standardOutput = out
        try python.run()
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        try #require(Subprocess.waitForExit(python, seconds: 120), "public.py scan ended")
        #expect(python.terminationStatus == 0 && said.contains("public: clean"), "\(said)")
    }
}
