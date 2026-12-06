import Foundation
import Testing
@testable import PulseCore

/// T94 part 3: which makers' updaters a PC is offered, how each is found and opened, and the install's command line and
/// answers.
@Suite struct WinMakersTests {
    /// The owner's laptop, read 2026-12-05: Intel processor, NVIDIA and Intel display drivers, ASUS BIOS.
    @Test func theLaptopGetsAllThree() {
        let makers = WinMakers.makers(processorVendor: "GenuineIntel", displayProviders: ["NVIDIA", "Intel Corporation"],
                                      systemMaker: "ASUSTeK COMPUTER INC.")
        #expect(makers == [.intel, .nvidia, .asus])
    }

    @Test func anAMDDesktopWithItsOwnGraphicsGetsNone() {
        #expect(WinMakers.makers(processorVendor: "AuthenticAMD", displayProviders: ["Advanced Micro Devices, Inc."],
                                 systemMaker: "Micro-Star International Co., Ltd.").isEmpty)
    }

    /// Intel graphics alone (an AMD processor beside an Intel Arc card) still brings Intel's updater.
    @Test func intelGraphicsAloneBringsIntel() {
        #expect(WinMakers.makers(processorVendor: "AuthenticAMD", displayProviders: ["Intel Corporation"], systemMaker: nil) == [.intel])
    }

    /// Unread facts offer nothing rather than a guess.
    @Test func nothingReadOffersNothing() {
        #expect(WinMakers.makers(processorVendor: nil, displayProviders: [], systemMaker: nil).isEmpty)
        #expect(WinMakers.makers(processorVendor: nil, displayProviders: [], systemMaker: "ASUS").contains(.asus))
    }

    @Test func everyUpdaterIsOnePackageWordAndEachMakerHasOne() {
        for updater in WinMakers.updaters {
            #expect(WinApps.isPackageID(updater.packageID))
            #expect(WinApps.isPackageID(updater.source))
        }
        #expect(Set(WinMakers.updaters.map(\.maker)) == Set(WinMaker.allCases))
        #expect(WinMakers.updaters.count == WinMaker.allCases.count)
    }

    /// The NVIDIA shortcut measured on the laptop is found; its uninstaller and a longer name are not chosen.
    @Test func theShortcutIsFoundByItsWords() {
        let paths = [
            #"C:\ProgramData\Microsoft\Windows\Start Menu\Programs\NVIDIA Corporation\Uninstall NVIDIA App.lnk"#,
            #"C:\ProgramData\Microsoft\Windows\Start Menu\Programs\NVIDIA Corporation\NVIDIA App Help.lnk"#,
            #"C:\ProgramData\Microsoft\Windows\Start Menu\Programs\NVIDIA Corporation\NVIDIA App.lnk"#,
            #"C:\ProgramData\Microsoft\Windows\Start Menu\Programs\NVIDIA Corporation\NVIDIA App.url"#,
        ]
        #expect(WinMakers.shortcut(["NVIDIA App"], among: paths) == paths[2])
    }

    @Test func intelsShortcutIsFoundUnderEitherSpelling() {
        let words = ["Driver", "Support Assistant"]
        let amp = #"C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Intel® Driver & Support Assistant.lnk"#
        let and = #"C:\Users\x\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Intel\Intel Driver and Support Assistant.lnk"#
        #expect(WinMakers.shortcut(words, among: [amp]) == amp)
        #expect(WinMakers.shortcut(words, among: [and]) == and)
        #expect(WinMakers.shortcut(words, among: [#"C:\x\Intel Graphics Command Center.lnk"#]) == nil)
        #expect(WinMakers.shortcut(words, among: []) == nil)
    }

    @Test func aStoreAppOpensThroughTheAppsFolder() {
        #expect(WinMakers.appsFolderAddress(family: "B9ECED6F.ASUSPCAssistant_qmba6cd70vzyy", app: "App")
                == #"shell:AppsFolder\B9ECED6F.ASUSPCAssistant_qmba6cd70vzyy!App"#)
    }

    /// `install`, never `upgrade` (an upgrade of a missing package does nothing), pinned to one package of one source,
    /// never `--force`. `--no-upgrade`: without it winget turns an install of an installed package into an upgrade and,
    /// with no newer version, answers 0x8A15002B, never `alreadyInstalled` (winget-cli UpdateFlow.cpp,
    /// SelectSinglePackageVersionForInstallOrUpgrade, read 2026-12-06) - an updater installed meanwhile read as failed.
    @Test func theInstallIsExactAndPinned() throws {
        let nvidia = try #require(WinMakers.updaters.first { $0.maker == .nvidia })
        let arguments = WinMakers.installArguments(nvidia)
        #expect(arguments == ["install", "--id", "XP8CLZL93F5Z4P", "--exact", "--source", "msstore", "--no-upgrade",
                              "--accept-source-agreements", "--accept-package-agreements", "--disable-interactivity"])
        #expect(!arguments.contains("--force"))
    }

    @Test func installAnswers() {
        #expect(WinMakers.outcome(exitCode: 0) == .installed)
        // Installed meanwhile (by hand, or another copy): the updater is there all the same.
        #expect(WinMakers.outcome(exitCode: WinMakers.alreadyInstalled) == .installed)
        #expect(WinMakers.outcome(exitCode: Int32(bitPattern: 0x8A15_0109)) == .needsRestart)
        #expect(WinMakers.outcome(exitCode: Int32(bitPattern: 0x8A15_010C)) == .cancelled)
        // "No applicable update" and "in use" mean only that nothing was installed: shown with winget's own code.
        let notOffered = Int32(bitPattern: 0x8A15_002B)
        #expect(WinMakers.outcome(exitCode: notOffered) == .failed(code: notOffered))
        let inUse = Int32(bitPattern: 0x8A15_0101)
        #expect(WinMakers.outcome(exitCode: inUse) == .failed(code: inUse))
        let hash = Int32(bitPattern: 0x8A15_0006)
        #expect(WinMakers.outcome(exitCode: hash) == .failed(code: hash))
    }
}
