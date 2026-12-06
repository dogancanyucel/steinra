import Foundation
import PulseCore
import Testing
@testable import PulseWinProbes

/// T110: Windows Installer's component records are read on this PC: a product nobody installed has no programs, a key
/// that is no product code is not looked for, and the walk ends with an answer, never nil, where the records exist.
@Suite struct MsiComponentsTests {
    @Test func aProductNobodyInstalledHasNoProgramsAndNoCodeIsNoWalk() throws {
        let nobody = "{00000000-1111-2222-3333-444455556666}"
        let found = try #require(MsiComponents.exes(of: [nobody]), "the records are readable without admin")
        #expect(found.isEmpty)
        #expect(MsiComponents.exes(of: ["Git_is1"]) == [:])
        #expect(MsiComponents.exes(of: []) == [:])
    }

    /// T112: every bundle part the dependency records name is a product code, and an installed bundle's programs come
    /// from its parts - the laptop's Swift toolchain, a per-user bundle whose parts sit under the user's SID, gets its
    /// `Programs\Swift` folder; a PC without it passes with nothing to check.
    @Test func anInstalledBundleFindsItsPartsPrograms() throws {
        let parts = MsiBundles.parts()
        for code in parts.values.flatMap({ $0 }) { #expect(WinApps.productCode(code) == code, "\(code)") }
        let desktop = InstalledApps.desktop()
        let found = try #require(MsiComponents.exes(of: WinApps.msiCodes(desktop, parts: parts)))
        let msi = WinApps.withBundles(found, installed: desktop, parts: parts)
        let places = try #require(InstalledApps.places())
        for swift in desktop where swift.bundleProvider != nil && swift.name.hasPrefix("Swift Developer Toolkit") {
            let folder = WinApps.programFolder(swift, msiExes: msi, places: places)
            #expect(folder?.lowercased() == (places.local + "\\Programs\\Swift").lowercased(), "\(folder ?? "-")")
        }
    }

    /// Every program the records name for an installed MSI product is a full .exe path (the laptop: Node.js names
    /// C:\Program Files\nodejs\node.exe, 2026-12-05); a PC with no MSI product passes with nothing to check.
    @Test func everyRecordedProgramIsAFullExePath() throws {
        let codes = Set(InstalledApps.desktop().compactMap(WinApps.msiProductCode))
        let found = try #require(MsiComponents.exes(of: codes))
        #expect(Set(found.keys).isSubset(of: codes))
        for file in found.values.flatMap({ $0 }) {
            #expect(file.lowercased().hasSuffix(".exe") && file.dropFirst().hasPrefix(":\\"), "\(file)")
        }
    }
}
