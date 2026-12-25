// swift-tools-version: 6.0
import PackageDescription

// Four layers (PLAN.md "Architecture"): PulseCore is pure logic (parsers, grouping, maths) and is fully unit tested;
// PulseProbes reads the system (Mach, sysctl, IOKit, libproc) and is the part a store build would trim; PulseText turns
// their facts into words in the app's language (shared-brain §8: a data layer returns facts); Pulse is the UI.
// T48 adds PulseWidgetData, the one file the desktop widget reads (the widget links nothing else), and PulseWidget.
// PulseGateKit is the gate's file protocol, agent texts and MCP server (T27), Foundation only, so the Mac's `steinra`
// and Windows' `steinra.exe` (T51 part 4, PulseGateWin) share them.
// T51 (owner's B, 2026-11-21: one Swift codebase): on Windows the same PulseCore, PulseText and their tests build from
// these folders, with Windows' own two layers in place of the Mac's - PulseWinProbes reads Windows, PulseWin is the
// Win32 app (DECISIONS 2026-11-22 T51 UI). The manifest is Swift compiled for the machine that builds, so `#if os`
// picks the target list there.
#if os(Windows)
// GUI subsystem, so no console window opens; Swift's own main stays the entry point. The embedded manifest asks for
// Common Controls 6, without which the list control draws in Windows 2000's style and ignores the dark themes
// (PLAN.md "UI spike on the laptop"). Steinra.res carries the icon (scripts/windows/make-icon.ps1); the linker is
// given its full path, as it does not run in the package's folder.
let windowsIcon = String(#filePath.dropLast("Package.swift".count)) + "Resources\\windows\\Steinra.res"
// Windows 10/11 declared (Resources/windows/Steinra.manifest), merged with the Common Controls dependency below.
let windowsManifest = String(#filePath.dropLast("Package.swift".count)) + "Resources\\windows\\Steinra.manifest"
let windowsApp: [LinkerSetting] = [
    .linkedLibrary("User32"), .linkedLibrary("Shell32"), .linkedLibrary("Gdi32"), .linkedLibrary("Comctl32"),
    .linkedLibrary("Dwmapi"), .linkedLibrary("UxTheme"), .linkedLibrary("Advapi32"), .linkedLibrary("Ole32"),
    // The sound at a job's end (T300).
    .linkedLibrary("Winmm"),
    .unsafeFlags(["-Xlinker", windowsIcon, "-Xlinker", "/SUBSYSTEM:WINDOWS", "-Xlinker", "/ENTRY:mainCRTStartup",
                  "-Xlinker", "/MANIFEST:EMBED", "-Xlinker", "/MANIFESTINPUT:" + windowsManifest,
                  "-Xlinker", "/MANIFESTDEPENDENCY:type='win32' name='Microsoft.Windows.Common-Controls' version='6.0.0.0' processorArchitecture='*' publicKeyToken='6595b64144ccf1df' language='*'"]),
]
let package = Package(
    name: "Pulse",
    products: [.executable(name: "Steinra", targets: ["PulseWin"]),
               // The gate's command for laptop agents (T51 part 4), a console program unlike Steinra. Windows' file
               // names ignore case, so "steinra" would be Steinra.exe's own file: it builds as steinra-gate.exe and
               // install.ps1 copies it to `~\.local\bin\steinra.exe`, the name agents type.
               .executable(name: "steinra-gate", targets: ["PulseGateWin"])],
    targets: [
        .target(name: "PulseWidgetData"),
        .target(name: "PulseCore", dependencies: ["PulseWidgetData"]),
        .target(name: "PulseText", dependencies: ["PulseCore"]),
        .target(name: "PulseGateKit", dependencies: ["PulseCore"]),
        // The minute log and Steinra's own JSON files, as on the Mac (History's "Memory by kind", T51).
        .target(name: "PulseStore", dependencies: ["PulseCore"]),
        // Windows' readings (PDH, GlobalMemoryStatusEx, the process list): the Mac's PulseProbes on Windows.
        .target(name: "PulseWinProbes", dependencies: ["PulseCore", "PulseGateKit"],
                linkerSettings: [.linkedLibrary("Pdh"), .linkedLibrary("Kernel32"), .linkedLibrary("User32"),
                                 .linkedLibrary("Advapi32"), .linkedLibrary("Shell32"),
                                 // Open at login: program descriptions, Store app names, the Startup folders' paths.
                                 .linkedLibrary("Version"), .linkedLibrary("Shlwapi"), .linkedLibrary("Ole32"),
                                 // Health check: Windows Update's automation objects (BSTR and VARIANT calls).
                                 .linkedLibrary("OleAut32"),
                                 // The strip's band (T201): a window's drawn frame and whether it is cloaked.
                                 .linkedLibrary("Dwmapi")]),
        .executableTarget(name: "PulseWin", dependencies: ["PulseCore", "PulseText", "PulseWinProbes", "PulseGateKit",
                                                          "PulseStore"],
                          linkerSettings: windowsApp),
        .executableTarget(name: "PulseGateWin", dependencies: ["PulseCore", "PulseGateKit", "PulseWinProbes"],
                          linkerSettings: [.linkedLibrary("Kernel32"), .linkedLibrary("User32")]),
        // Tries an update's swap on stand-ins (T204, scripts/windows/update-test.ps1); no installer holds it.
        .executableTarget(name: "PulseUpdateTrial", dependencies: ["PulseCore", "PulseWinProbes"], path: "scripts/update-trial"),
        // What the test bundles share: folders and settings that leave nothing behind. No product holds it.
        .target(name: "TestSupport", path: "Tests/TestSupport"),
        .testTarget(name: "PulseCoreTests", dependencies: ["PulseCore", "PulseWidgetData"]),
        .testTarget(name: "PulseTextTests", dependencies: ["PulseText", "PulseCore", "PulseWidgetData"]),
        .testTarget(name: "PulseWinProbesTests", dependencies: ["PulseWinProbes", "PulseCore", "PulseGateKit", "TestSupport"]),
        .testTarget(name: "PulseGateKitTests", dependencies: ["PulseGateKit", "PulseCore", "TestSupport"]),
        .testTarget(name: "PulseStoreTests", dependencies: ["PulseStore", "PulseCore"]),
    ]
)
#else
// Nothing links against Steinra or its command, so a release exports no name of theirs: the table of those names was
// 246 KB of Steinra and 227 KB of `steinra` (T196, 2026-12-22). Root-package unsafe flags: allowed here, as for the widget.
// The build warns that LD_EXPORT_SYMBOLS should say it, which a manifest cannot; the flag holds (`otool -l`: 8 bytes left).
let exportsNothing: [LinkerSetting] = [.unsafeFlags(["-Xlinker", "-no_exported_symbols"], .when(configuration: .release))]
let package = Package(
    name: "Pulse",
    platforms: [.macOS(.v15)],
    targets: [
        // What the desktop widget reads (T48), alone so the widget links nothing else.
        .target(name: "PulseWidgetData"),
        .target(name: "PulseCore", dependencies: ["PulseWidgetData"]),
        .target(name: "PulseGateKit", dependencies: ["PulseCore"]),
        // The minute log and Steinra's own JSON files, shared with Windows (T51); PulseProbes re-exports it.
        .target(name: "PulseStore", dependencies: ["PulseCore"]),
        .target(name: "PulseProbes", dependencies: ["PulseCore", "PulseGateKit", "PulseStore"]),
        .target(name: "PulseText", dependencies: ["PulseCore", "PulseProbes"]),
        .executableTarget(name: "Pulse", dependencies: ["PulseCore", "PulseProbes", "PulseText", "PulseWidgetData"],
                          linkerSettings: exportsNothing),
        // `steinra`, the command agents reach the gate with (T27); bundle.sh copies it to Contents/Helpers.
        .executableTarget(name: "PulseGate", dependencies: ["PulseCore", "PulseProbes", "PulseGateKit"],
                          linkerSettings: exportsNothing),
        // The desktop widget (T48); bundle.sh packs it as Contents/PlugIns/SteinraWidgets.appex. A widget's process starts
        // in Foundation's extension main, not its own — without `-e _NSExtensionMain` macOS lists it and it dies at once
        // (LESSONS 2026-11-21). Root-package unsafe flags: allowed here, and nothing depends on this package.
        .executableTarget(name: "PulseWidget", dependencies: ["PulseWidgetData"],
                          swiftSettings: [.unsafeFlags(["-application-extension"])],
                          linkerSettings: [.unsafeFlags(["-application-extension", "-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])]),
        // The maker's tool that makes and uses the update key (T204); it signs with the app's own rules, and no bundle holds it.
        .executableTarget(name: "PulseUpdateKey", dependencies: ["PulseCore", "PulseProbes"], path: "scripts/update-key"),
        // What the test bundles share: folders and settings that leave nothing behind. No product holds it.
        .target(name: "TestSupport", path: "Tests/TestSupport"),
        .testTarget(name: "PulseCoreTests", dependencies: ["PulseCore", "PulseWidgetData"]),
        .testTarget(name: "PulseProbesTests", dependencies: ["PulseProbes", "PulseCore", "PulseUpdateKey", "TestSupport"]),
        .testTarget(name: "PulseGateKitTests", dependencies: ["PulseGateKit", "PulseCore", "TestSupport"]),
        .testTarget(name: "PulseStoreTests", dependencies: ["PulseStore", "PulseCore"]),
        .testTarget(name: "PulseTextTests", dependencies: ["PulseText", "PulseCore", "PulseProbes", "PulseWidgetData"]),
    ]
)
#endif
