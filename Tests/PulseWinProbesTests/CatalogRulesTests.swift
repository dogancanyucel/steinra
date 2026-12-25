import Foundation
import PulseCore
import Testing
@testable import PulseWinProbes

/// `strings.py check-all` holds each language's own rules (French spacing, endings glued to a name, the systems' own
/// names, Uzbek's letters). The Mac's suite runs it (CatalogTests) through `/usr/bin/python3`; the laptop's ran it only
/// by hand, so a sentence added here in 103 languages that broke one passed the Windows suite (T113 part 14,
/// 2026-12-06). This runs the same check with the laptop's Python.
@Suite struct CatalogRulesTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    /// The first python.exe on PATH that is a real interpreter: the Store's `WindowsApps\python.exe` only offers to
    /// install Python.
    static func python(path: String) -> String? {
        path.split(separator: ";")
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\" ")).replacingOccurrences(of: "/", with: #"\"#) }
            .filter { !$0.isEmpty && !$0.lowercased().contains(#"\microsoft\windowsapps"#) }
            .map { ($0.hasSuffix(#"\"#) ? $0 : $0 + #"\"#) + "python.exe" }
            .first { FileManager.default.fileExists(atPath: $0) }
    }

    @Test func theStoresStubIsNotPython() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("py-\(UUID().uuidString)")
        let stub = folder.appendingPathComponent(#"Microsoft\WindowsApps"#)
        let real = folder.appendingPathComponent("Python315")
        defer { try? FileManager.default.removeItem(at: folder) }
        for dir in [stub, real] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            // Retried until it is there: Defender holds a fresh .exe while it scans it, and under a full Defender scan
            // the write failed unseen and the test read nil (failed once in 1156, 2026-12-06; passed 3 of 3 alone).
            let file = dir.appendingPathComponent("python.exe").path
            let deadline = Date().addingTimeInterval(10)
            while !FileManager.default.fileExists(atPath: file), Date() < deadline {
                if !FileManager.default.createFile(atPath: file, contents: Data("MZ".utf8)) { Thread.sleep(forTimeInterval: 0.2) }
            }
            try #require(FileManager.default.fileExists(atPath: file), "the test's own \(file) could not be written")
        }
        #expect(Self.python(path: stub.path + ";" + real.path) == real.path.replacingOccurrences(of: "/", with: #"\"#) + #"\python.exe"#)
        #expect(Self.python(path: stub.path) == nil)
    }

    /// T275: Windows' Setup carries no sentence that only the Mac says. What Windows' app may ask for is counted here anew, from the sources Package.swift builds on Windows; one left out would stand
    /// on the screen as its key.
    @Test func theSetupsCatalogsHoldEverySentenceWindowsCanAskFor() throws {
        let path = ProcessInfo.processInfo.environment["Path"] ?? ProcessInfo.processInfo.environment["PATH"] ?? ""
        let python = try #require(Self.python(path: path)), out = FileManager.default.temporaryDirectory.appendingPathComponent("catalogs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let run = InstalledApps.captured(python, "-I \"\(Self.repo.appendingPathComponent("scripts/strings.py").path)\" windows \"\(out.path)\"", tool: "strings.py", seconds: 60, folder: Self.repo.path)
        guard case .success(let result) = run, result.code == 0 else { Issue.record("strings.py windows did not run: \(run)"); return }
        func table(_ file: URL) throws -> [String: String] { try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file)) }
        let whole = Self.repo.appendingPathComponent("Resources/Strings"), english = try table(whole.appendingPathComponent("en.json")), kept = try table(out.appendingPathComponent("en.json"))
        var asked: Set<String> = []
        for target in ["PulseWin", "PulseWinProbes", "PulseGateWin", "PulseCore", "PulseText", "PulseStore", "PulseGateKit", "PulseWidgetData"] {
            let folder = Self.repo.appendingPathComponent("Sources/" + target)
            for case let file as URL in try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)) where file.pathExtension == "swift" && file.lastPathComponent != "StringKey.swift" {
                for word in try String(contentsOf: file, encoding: .utf8).matches(of: /\.([a-z][A-Za-z0-9]+)/) where english[String(word.output.1)] != nil { asked.insert(String(word.output.1)) }
            }
        }
        #expect(asked.count > 900 && asked.subtracting(kept.keys).isEmpty, "left out: \(asked.subtracting(kept.keys).sorted().prefix(5))")
        #expect(kept.count <= english.count - 100 && kept.allSatisfy { english[$0.key] == $0.value }, "\(kept.count) of \(english.count)")
        let files = try FileManager.default.contentsOfDirectory(atPath: out.path).sorted()
        #expect(try files == FileManager.default.contentsOfDirectory(atPath: whole.path).filter { $0.hasSuffix(".json") && $0 != "notes.json" }.sorted())
        let turkish = try table(whole.appendingPathComponent("tr.json")), keptTurkish = try table(out.appendingPathComponent("tr.json"))
        #expect(keptTurkish == turkish.filter { kept[$0.key] != nil })
    }

    @Test func everyCatalogPassesItsLanguagesRules() throws {
        let path = ProcessInfo.processInfo.environment["Path"] ?? ProcessInfo.processInfo.environment["PATH"] ?? ""
        let python = try #require(Self.python(path: path), "no Python on PATH: the catalogs' rules cannot be checked")
        let script = Self.repo.appendingPathComponent("scripts/strings.py").path
        let run = InstalledApps.captured(python, "-I \"\(script)\" check-all", tool: "strings.py", seconds: 180,
                                         folder: Self.repo.path)
        guard case .success(let result) = run else {
            Issue.record("strings.py check-all did not run: \(run)")
            return
        }
        let faults = result.output.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("FAULT") || $0.hasPrefix("check-all") }
        #expect(result.code == 0, "\(faults.prefix(10))")
        #expect(faults.contains { $0.hasPrefix("check-all: ") && $0.hasSuffix(" OK") }, "check-all said: \(faults.prefix(3))")
    }
}
