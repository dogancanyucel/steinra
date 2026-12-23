import Foundation
import PulseCore
import Testing
@testable import PulseWinProbes

/// The public copy's leak scan (`scripts/public.py`, T31) on the laptop's Python. The Mac's PublicCopyTests sits in
/// PulseProbesTests, which Windows does not build, so the laptop's commits were never scanned: T181's tests put the
/// laptop's own user name in 13 lines and the export found it only on the day of a public push (2026-12-21).
@Suite struct PublicCopyWinTests {
    static func run(_ arguments: String) throws -> (code: UInt32, output: String) {
        let path = ProcessInfo.processInfo.environment["Path"] ?? ProcessInfo.processInfo.environment["PATH"] ?? ""
        let python = try #require(CatalogRulesTests.python(path: path), "no Python on PATH: the leak scan cannot run")
        let script = CatalogRulesTests.repo.appendingPathComponent("scripts/public.py").path
        let run = InstalledApps.captured(python, "-I \"\(script)\" \(arguments)", tool: "public.py", seconds: 180,
                                         folder: CatalogRulesTests.repo.path)
        guard case .success(let result) = run else { throw PublicCopyRunFailed(said: "\(run)") }
        return (result.code, result.output)
    }

    @Test func theLeakScanCatchesEveryPlantedLeak() throws {
        let (code, said) = try Self.run("selftest")
        #expect(code == 0, "\(said)")
        let counts = said.firstMatch(of: /(\d+) leaks planted, (\d+) caught/).map { (Int($0.1) ?? 0, Int($0.2) ?? -1) }
        #expect(counts.map { $0.0 >= 11 && $0.0 == $0.1 } == true, "\(said)")
    }

    @Test func theRepositoryHasNoLeakToday() throws {
        let (code, said) = try Self.run("scan --work")
        #expect(code == 0 && said.contains("public: clean"), "\(said.prefix(2000))")
    }
}

struct PublicCopyRunFailed: Error, CustomStringConvertible {
    let said: String
    var description: String { "public.py did not run: \(said)" }
}
