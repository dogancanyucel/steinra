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

    /// T344: 5,225 empty folders of SwiftPM's in the temporary folder. Only an empty one of its own kind goes, and not one that a build beside this may still use.
    @Test func whatSwiftLeavesInTheTemporaryFolderGoes() throws {
        let fm = FileManager.default, folder = fm.temporaryDirectory.appendingPathComponent("t344-" + UUID().uuidString)
        defer { try? fm.removeItem(at: folder) }
        let names = ["Other.aB3dE1", "TemporaryDirectory.aB3dE1", "TemporaryDirectory.full01", "TemporaryDirectory.kept01", "TemporaryDirectory.longer01", "TemporaryDirectory.young1"]
        for name in names { try fm.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true) }
        for (file, text) in [("TemporaryDirectory.kept01/.keep-directory", ""), ("TemporaryDirectory.full01/manifest.swift", "x")] { try Data(text.utf8).write(to: folder.appendingPathComponent(file)) }
        try fm.createSymbolicLink(at: folder.appendingPathComponent("TemporaryDirectory.link01"), withDestinationURL: folder.appendingPathComponent("Other.aB3dE1"))
        for name in names where !name.hasSuffix("young1") { try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -7_200)], ofItemAtPath: folder.appendingPathComponent(name).path) }
        let python = Process()
        python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        python.arguments = ["-I", Self.repo.appendingPathComponent("scripts/swift-leftovers.py").path, folder.path]
        try python.run()
        try #require(Subprocess.waitForExit(python, seconds: 60))
        let left = try fm.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(python.terminationStatus == 0 && left == ["Other.aB3dE1", "TemporaryDirectory.full01", "TemporaryDirectory.link01", "TemporaryDirectory.longer01", "TemporaryDirectory.young1"], "\(left)")
        for script in ["bundle.sh", "test-suite.sh"] {
            #expect(try String(contentsOf: Self.repo.appendingPathComponent("scripts/" + script), encoding: .utf8).contains("trap 'python3 -I \"$PWD/scripts/swift-leftovers.py\" || true' EXIT"), "\(script)")
        }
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
