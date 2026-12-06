import Foundation

/// A maker whose parts may be in the PC and whose own updater reaches its newest drivers before Windows Update does
/// (T94 part 3, DECISIONS "T94": Intel Driver & Support Assistant, NVIDIA App, MyASUS).
public enum WinMaker: String, CaseIterable, Sendable {
    case intel, nvidia, asus
}

/// One maker's updater: how to find it on the PC and open it, and the winget package that installs it when missing.
public struct WinMakerUpdater: Equatable, Sendable {
    public enum Launch: Equatable, Sendable {
        /// A Microsoft Store app: present when its package family is installed for the user; opened through
        /// `shell:AppsFolder`.
        case storeApp(family: String, app: String)
        /// A desktop program: present when a Start menu shortcut's name holds every one of these words.
        case shortcut(words: [String])
    }

    public var maker: WinMaker
    /// The program's own name, as its maker writes it (never translated).
    public var name: String
    public var packageID: String
    public var source: String
    public var launch: Launch
}

public enum WinMakers {
    /// Measured on the laptop 2026-12-05 (winget v1.29.380): Intel's updater is in winget's own source; NVIDIA App and
    /// MyASUS only in the Microsoft Store's (`winget search`), both listed installed by `winget list --id`.
    public static let updaters: [WinMakerUpdater] = [
        WinMakerUpdater(maker: .intel, name: "Intel® Driver & Support Assistant",  // not words: a program's name
                        packageID: "Intel.IntelDriverAndSupportAssistant", source: "winget",  // not words: a package id and source
                        launch: .shortcut(words: ["Driver", "Support Assistant"])),  // not words: a shortcut's name
        // Start menu: "NVIDIA Corporation\NVIDIA App.lnk" (AppID com.nvidia.nvapp), measured 2026-12-05.
        WinMakerUpdater(maker: .nvidia, name: "NVIDIA App",  // not words: a program's name
                        packageID: "XP8CLZL93F5Z4P", source: "msstore",  // not words: a package id and source
                        launch: .shortcut(words: ["NVIDIA App"])),  // not words: a shortcut's name
        // Get-AppxPackage: B9ECED6F.ASUSPCAssistant_qmba6cd70vzyy 4.0.82.0, AppID "...!App", measured 2026-12-05.
        WinMakerUpdater(maker: .asus, name: "MyASUS",  // not words: a program's name
                        packageID: "9N7R5S6B0ZZH", source: "msstore",  // not words: a package id and source
                        launch: .storeApp(family: "B9ECED6F.ASUSPCAssistant_qmba6cd70vzyy", app: "App")),  // not words: a package family
    ]

    /// The makers whose parts this PC has: Intel for an Intel processor or Intel graphics (its updater also covers
    /// Intel Wi-Fi and Bluetooth), NVIDIA for an NVIDIA graphics driver, ASUS for an ASUS-made PC. Read from the
    /// processor's VendorIdentifier, the display adapters' ProviderName and the BIOS's SystemManufacturer.
    public static func makers(processorVendor: String?, displayProviders: [String], systemMaker: String?) -> [WinMaker] {
        let providers = displayProviders.map { $0.lowercased() }
        return WinMaker.allCases.filter { maker in
            switch maker {
            case .intel: processorVendor == "GenuineIntel" || providers.contains { $0.hasPrefix("intel") }  // not words: a CPUID vendor
            case .nvidia: providers.contains { $0.hasPrefix("nvidia") }  // not words: a driver provider
            case .asus: systemMaker?.lowercased().hasPrefix("asus") ?? false  // not words: a maker's name
            }
        }
    }

    /// The Start menu shortcut (a `.lnk` path) whose file name holds every word, case ignored; an uninstaller's
    /// shortcut never counts. The shortest name wins, so "NVIDIA App" beats "NVIDIA App Help".
    public static func shortcut(_ words: [String], among paths: [String]) -> String? {
        paths.filter { path in
            let name = fileName(path)
            guard name.lowercased().hasSuffix(".lnk"), !name.lowercased().contains("uninstall") else { return false }  // not words: a file ending
            return words.allSatisfy { name.range(of: $0, options: .caseInsensitive) != nil }
        }
        .min { fileName($0).count < fileName($1).count }
    }

    private static func fileName(_ path: String) -> String {
        String(path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last ?? "")
    }

    /// What `ShellExecute` opens for a Store app: its entry in the Apps folder.
    public static func appsFolderAddress(family: String, app: String) -> String {
        #"shell:AppsFolder\"# + family + "!" + app  // not words: a shell address
    }

    /// The missing updater's install. `--exact` and `--source` so no other package can match; the terms are accepted by
    /// the person's Install after the confirmation that says so (DECISIONS "Agent, T94 part 2"); never `--force`.
    /// `--no-upgrade`: an updater installed meanwhile (or one the page's look missed) answers `alreadyInstalled`; without
    /// it winget upgrades the installed one instead and, with nothing newer, answers "no applicable update" (T113).
    public static func installArguments(_ updater: WinMakerUpdater) -> [String] {
        ["install", "--id", updater.packageID, "--exact", "--source", updater.source, "--no-upgrade",  // not words: winget flags
         "--accept-source-agreements", "--accept-package-agreements", "--disable-interactivity"]  // not words: winget flags
    }

    /// winget's "package already installed" (returnCodes.md; only with `--no-upgrade`): the updater is there.
    public static let alreadyInstalled = Int32(bitPattern: 0x8A15_0061)

    /// An install's exit code: installed, a restart to finish, cancelled, or failed with winget's own code (an "in use"
    /// or "not offered" answer means nothing here but that the install did not happen, so it shows its code).
    public static func outcome(exitCode: Int32) -> WinAppOutcome {
        if exitCode == alreadyInstalled { return .installed }
        switch WinApps.outcome(exitCode: exitCode) {
        case .installed: return .installed
        case .needsRestart: return .needsRestart
        case .cancelled: return .cancelled
        case .inUse, .notOffered, .failed: return .failed(code: exitCode)
        }
    }
}
