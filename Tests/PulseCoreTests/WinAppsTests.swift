import Foundation
import Testing
@testable import PulseCore

/// T94 part 2: winget's upgrade table read by column positions in any language, its exit codes, and the install's
/// command line.
@Suite struct WinAppsTests {
    /// `winget upgrade` on the laptop, 2026-11-29 (winget v1.29.380): header, rule, five of its 20 rows and the
    /// summary, as printed, CRLF kept.
    static let measured = "Name                                                         Id                                 Version             Available           Source\r\n-----------------------------------------------------------------------------------------------------------------------------------------------\r\nAntigravity 2.28.2                                           Google.Antigravity                 2.28.2              2.36.0              winget\r\nApp Installer                                                Microsoft.AppInstaller             1.29.379.0          1.29.380            winget\r\nAudacity 3.7.6                                               XP8K0J757HHRDW                     3.7.6               3.7.9               msstore\r\nMicrosoft Teams                                              Microsoft.Teams                    26198.304.4946.9672 26304.1207.5384.858 winget\r\nNotepad++ (64-bit x64)                                       Notepad++.Notepad++                8.9.8.1             8.9.9.1             winget\r\n20 upgrades available.\r\n"

    @Test func theMeasuredTableIsRead() throws {
        let apps = try #require(WinApps.parse(Self.measured))
        #expect(apps.count == 5)
        #expect(apps[0] == WinAppUpdate(name: "Antigravity 2.28.2", id: "Google.Antigravity", version: "2.28.2", available: "2.36.0", source: "winget"))
        #expect(apps[2] == WinAppUpdate(name: "Audacity 3.7.6", id: "XP8K0J757HHRDW", version: "3.7.6", available: "3.7.9", source: "msstore"))
        #expect(apps.contains { $0.id == "Microsoft.Teams" && $0.version == "26198.304.4946.9672" && $0.available == "26304.1207.5384.858" })
        #expect(apps.contains { $0.id == "Notepad++.Notepad++" && $0.name == "Notepad++ (64-bit x64)" })
        #expect(!apps.contains { $0.name.contains("upgrades available") })
    }

    /// Windows in another language: the titles change and one has two words; the columns stay where the rule puts them.
    @Test func headerWordsDoNotMatterOnlyTheirPlaces() throws {
        let text = """
        Name           ID            Version  Verfügbare Version Quelle
        ---------------------------------------------------------------
        Größe Äpfel    Acme.Apples   1.0      2.0                winget
        Breite Birnen  Acme.Pears    10.0.1   10.2               winget
        2 Aktualisierungen verfügbar.
        """
        let apps = try #require(WinApps.parse(text))
        #expect(apps == [WinAppUpdate(name: "Größe Äpfel", id: "Acme.Apples", version: "1.0", available: "2.0", source: "winget"),
                         WinAppUpdate(name: "Breite Birnen", id: "Acme.Pears", version: "10.0.1", available: "10.2", source: "winget")])
    }

    /// A Chinese name takes two console cells per letter, as winget pads it: "微信" is 4 cells, then 6 spaces to the Id
    /// column at cell 10.
    @Test func wideLettersCountTwoCells() throws {
        let text = "Name      Id             Version Available Source\n"
            + "--------------------------------------------------\n"
            + "微信      Tencent.WeChat 3.9     4.0       winget\n"
        let apps = try #require(WinApps.parse(text))
        #expect(apps == [WinAppUpdate(name: "微信", id: "Tencent.WeChat", version: "3.9", available: "4.0", source: "winget")])
    }

    /// A spinner before the table, and the second table winget prints for packages that need an explicit upgrade.
    @Test func spinnerAndSecondTable() throws {
        let text = "   - \r   | \r"
            + "Name  Id     Version Available Source\r\n"
            + "-------------------------------------\r\n"
            + "One   A.One  1.0     1.1       winget\r\n"
            + "1 upgrades available.\r\n"
            + "\r\n"
            + "The following packages have an upgrade available, but require explicit targeting for upgrade:\r\n"
            + "Name  Id     Version Available Source\r\n"
            + "-------------------------------------\r\n"
            + "Two   B.Two  2.0     2.5       winget\r\n"
        let apps = try #require(WinApps.parse(text))
        #expect(apps.map(\.id) == ["A.One", "B.Two"])
    }

    /// No table is unknown, never "nothing to update"; that is told by winget's own exit code.
    @Test func noTableIsUnknown() {
        #expect(WinApps.parse("") == nil)
        #expect(WinApps.parse("No available upgrade found.\r\nNo newer package versions are available from the configured sources.\r\n") == nil)
        #expect(WinApps.nothingToUpgrade == Int32(bitPattern: 0x8A15_002B))
    }

    @Test func onlyAPackageIDIsOne() {
        for id in ["Git.Git", "XP8K0J757HHRDW", "Notepad++.Notepad++", "Microsoft.VCRedist.2013.x64", "Some_Vendor.App-Beta"] {
            #expect(WinApps.isPackageID(id))
        }
        for id in ["", "--force", "-h", "Git Git", "a;b", "x\"y", "Ünicode.App", "a&b"] {
            #expect(!WinApps.isPackageID(id))
        }
    }

    @Test func exitCodesBecomeOutcomes() {
        #expect(WinApps.outcome(exitCode: 0) == .installed)
        #expect(WinApps.outcome(exitCode: Int32(bitPattern: 0x8A15_0109)) == .needsRestart)
        #expect(WinApps.outcome(exitCode: Int32(bitPattern: 0x8A15_010C)) == .cancelled)
        #expect(WinApps.outcome(exitCode: Int32(bitPattern: 0x8A15_0101)) == .inUse)
        #expect(WinApps.outcome(exitCode: Int32(bitPattern: 0x8A15_002B)) == .notOffered)
        // The measured Git run: its installer ended with 1, winget answered SHELLEXEC_INSTALL_FAILED.
        #expect(WinApps.outcome(exitCode: Int32(bitPattern: 0x8A15_0006)) == .failed(code: Int32(bitPattern: 0x8A15_0006)))
    }

    static let places = WinPlaces(home: "C:\\Users\\me", roaming: "C:\\Users\\me\\AppData\\Roaming",
                                  local: "C:\\Users\\me\\AppData\\Local", programData: "C:\\ProgramData",
                                  programFiles: "C:\\Program Files", programFilesX86: "C:\\Program Files (x86)",
                                  windows: "C:\\WINDOWS", startMenus: [], ownFolder: "C:\\Users\\me\\AppData\\Local\\Programs\\Steinra")
    func row(_ name: String) -> WinAppUpdate { WinAppUpdate(name: name, id: "X.Y", version: "1", available: "2") }
    func folder(_ name: String, _ installed: [WinInstalled], msi: [String: [String]] = [:]) -> String? {
        WinApps.folder(for: row(name), among: installed, msiExes: msi, places: Self.places)?.folder
    }

    /// A row finds its program's folder by its Uninstall entry's name (whole, or cut with "…"), and only one folder.
    @Test func aRowFindsItsProgramsFolder() {
        let installed = [
            WinInstalled(source: .machine, key: "Git_is1", name: "Git", installLocation: "C:\\Program Files\\Git\\"),
            WinInstalled(source: .machine, key: "VS", name: "Visual Studio Community 2026", installLocation: "\"C:\\VS\\Community\""),
            WinInstalled(source: .user, key: "A", name: "Twin", installLocation: "C:\\A\\Twin"),
            WinInstalled(source: .machine, key: "B", name: "Twin", installLocation: "C:\\B\\Twin"),
            WinInstalled(source: .machine, key: "R", name: "Rooted", installLocation: "C:\\"),
            WinInstalled(source: .machine, key: "S", name: "Same", installLocation: "C:\\S\\App"),
            WinInstalled(source: .machine32, key: "S2", name: "Same", installLocation: "c:\\s\\app\\"),
        ]
        #expect(folder("git", installed) == "C:\\Program Files\\Git")
        #expect(folder("Visual Studio Commun…", installed) == "C:\\VS\\Community")
        #expect(folder("Twin", installed) == nil)
        #expect(folder("Rooted", installed) == nil)
        #expect(folder("Gi", installed) == nil)
        #expect(folder("Same", installed)?.lowercased() == "c:\\s\\app", "one folder written in two cases is one folder")
    }

    /// T110, the laptop's own entries (2026-12-05): with no InstallLocation the folder comes from the icon and the
    /// uninstaller, then from Windows Installer's records, then a Store package's folder; a folder many programs share
    /// - Program Files, the installer cache, Windows - is nobody's.
    @Test func aFolderComesFromEveryClueAnEntryHas() {
        let node = "{00E7FE65-2A5B-42F9-844F-E6CF421A59BA}", azure = "{7D82F772-C4C9-400C-85E5-8311E5CCDF04}"
        let installed = [
            WinInstalled(source: .user, key: "121a0be4-63bd-531e-acf8-fc3924c7e984", name: "Antigravity 2.37.0",
                         uninstallCommand: "\"C:\\Users\\me\\AppData\\Local\\Programs\\antigravity\\Uninstall Antigravity.exe\" /currentuser",
                         displayIcon: "C:\\Users\\me\\AppData\\Local\\Programs\\antigravity\\Antigravity.exe,0"),
            WinInstalled(source: .machine, key: "OBS Studio", name: "OBS Studio",
                         uninstallCommand: "\"C:\\Program Files\\obs-studio\\uninstall.exe\"",
                         displayIcon: "C:\\Program Files\\obs-studio\\bin\\64bit\\obs64.exe"),
            WinInstalled(source: .machine, key: "Notepad++", name: "Notepad++ (64-bit x64)",
                         uninstallCommand: "\"C:\\Program Files\\Notepad++\\uninstall.exe\"",
                         displayIcon: "C:\\Program Files\\Notepad++\\notepad++.exe"),
            WinInstalled(source: .machine, key: "Split", name: "Split",
                         uninstallCommand: "\"C:\\Program Files\\Split Uninstaller\\u.exe\"", displayIcon: "\"C:\\Program Files\\Split\\s.exe\",-2"),
            WinInstalled(source: .machine, key: node, name: "Node.js", uninstallCommand: "MsiExec.exe /I" + node),
            WinInstalled(source: .machine, key: azure, name: "Microsoft Azure CLI (64-bit)", uninstallCommand: "MsiExec.exe /X" + azure),
            WinInstalled(source: .machine, key: "{050d4fc8-5d48-4b8f-8972-47c82c46020f}",
                         name: "Microsoft Visual C++ 2013 Redistributable (x64) - 12.0.30501",
                         uninstallCommand: "\"C:\\ProgramData\\Package Cache\\{050d4fc8-5d48-4b8f-8972-47c82c46020f}\\vcredist_x64.exe\"  /uninstall",
                         displayIcon: "C:\\ProgramData\\Package Cache\\{050d4fc8-5d48-4b8f-8972-47c82c46020f}\\vcredist_x64.exe,0"),
            WinInstalled(source: .store, key: "MSTeams_26198.304.4946.9672_x64__8wekyb3d8bbwe", name: "Microsoft Teams",
                         installLocation: "C:\\Program Files\\WindowsApps\\MSTeams_26198.304.4946.9672_x64__8wekyb3d8bbwe"),
            WinInstalled(source: .machine, key: "Shared", name: "Shared", installLocation: "C:\\Program Files\\",
                         displayIcon: "C:\\WINDOWS\\System32\\shared.exe"),
        ]
        let msi = [node.uppercased(): ["C:\\Program Files\\nodejs\\node.exe"],
                   azure.uppercased(): ["C:\\Program Files\\Microsoft SDKs\\Azure\\CLI2\\python.exe",
                                        "C:\\Program Files\\Microsoft SDKs\\Azure\\CLI2\\Scripts\\pygrun.exe"]]
        #expect(folder("Antigravity 2.37.0", installed) == "C:\\Users\\me\\AppData\\Local\\Programs\\antigravity")
        #expect(folder("OBS Studio", installed) == "C:\\Program Files\\obs-studio", "the icon's bin folder and the uninstaller share it")
        #expect(folder("Notepad++ (64-bit x64)", installed) == "C:\\Program Files\\Notepad++")
        #expect(folder("Split", installed) == "C:\\Program Files\\Split", "they share only Program Files: the icon's folder")
        #expect(folder("Node.js", installed, msi: msi) == "C:\\Program Files\\nodejs")
        #expect(folder("Node.js", installed) == nil, "no Windows Installer record read: no folder")
        #expect(folder("Microsoft Azure CLI (64-bit)", installed, msi: msi) == "C:\\Program Files\\Microsoft SDKs\\Azure\\CLI2")
        #expect(folder("Microsoft Visual C++ 2013 Redistributable (x64) - 12.0.30501", installed, msi: msi) == nil,
                "a runtime's installer cache is no program's folder")
        #expect(folder("Microsoft Teams", installed)?.hasSuffix("\\MSTeams_26198.304.4946.9672_x64__8wekyb3d8bbwe") == true)
        #expect(folder("Shared", installed) == nil, "Program Files itself and Windows' folders are nobody's")
    }

    /// T112, the laptop's Swift toolchain (2026-12-05): a per-user WiX Burn bundle whose icon and uninstaller sit in the
    /// user's own Package Cache, and whose programs come from its nine per-user MSI parts. The cache is nobody's folder;
    /// the parts' programs are the bundle's. A bundle naming only itself, or no part with a program, gets none.
    @Test func anInstallerBundlesFolderComesFromItsParts() {
        let swift = "{55F3A983-FE53-4F57-8052-097AF51FAAF6}", toolchain = "{349313B4-81CF-4121-BE62-544CFAE29AB8}"
        let runtime = "{3F094EE8-BE13-4084-A1B7-A5ACF0B146F3}", python = "{DF666E2E-F8C3-47C9-8FA6-D247D55F1A72}"
        let alone = "{530CC87A-B97C-4BF8-A797-06CAD4250DE8}"
        let cache = "C:\\Users\\me\\AppData\\Local\\Package Cache\\"
        let installed = [
            WinInstalled(source: .user, key: swift, name: "Swift Developer Toolkit 6.4.3",
                         uninstallCommand: "\"" + cache + swift + "\\installer.exe\" /burn.clean.room  /uninstall",
                         displayIcon: cache + swift + "\\installer.exe,0", bundleProvider: swift),
            WinInstalled(source: .user, key: alone.lowercased(), name: "Python 3.15.2 (64-bit)",
                         uninstallCommand: "\"" + cache + alone + "\\python-3.15.2-amd64.exe\"  /uninstall",
                         displayIcon: cache + alone + "\\python-3.15.2-amd64.exe,0", bundleProvider: "CPython-3.15"),
        ]
        // As read on the laptop: Python's provider `CPython-3.15` names the bundle's id as its dependent, nothing names it.
        let parts = [swift: [toolchain, runtime, python, swift].sorted(), alone: [alone]]
        #expect(WinApps.msiCodes(installed, parts: parts) == [swift, toolchain, runtime, python, alone])
        let programs = "C:\\Users\\me\\AppData\\Local\\Programs\\Swift\\"
        let records = [toolchain: [programs + "Toolchains\\6.4.3+Asserts\\usr\\bin\\swift.exe"],
                       runtime: [programs + "Runtimes\\6.4.3\\usr\\libexec\\swift\\swift-backtrace.exe"],
                       python: [programs + "Python-3.10.1\\usr\\bin\\python.exe"]]
        let msi = WinApps.withBundles(records, installed: installed, parts: parts)
        #expect(msi[swift]?.count == 3)
        #expect(folder("Swift Developer Toolkit 6.4.3", installed, msi: msi) == "C:\\Users\\me\\AppData\\Local\\Programs\\Swift")
        #expect(folder("Swift Developer Toolkit 6.4.3", installed, msi: records) == nil,
                "the parts not joined to the bundle: the user's installer cache is still no program's folder")
        #expect(folder("Python 3.15.2 (64-bit)", installed, msi: msi) == nil, "a bundle no part names has no programs")
        let selfOnly = [WinInstalled(source: .user, key: alone, name: "Self", bundleProvider: alone)]
        #expect(WinApps.withBundles([alone: []], installed: selfOnly, parts: parts) == [alone: []], "naming itself is no part")
    }

    @Test func aProductCodeIsPackedAsWindowsInstallerWritesIt() {
        #expect(WinApps.packedCode("{00E7FE65-2A5B-42F9-844F-E6CF421A59BA}") == "56EF7E00B5A29F2448F46EFC24A195AB")
        #expect(WinApps.packedCode("{7d82f772-c4c9-400c-85e5-8311e5ccdf04}") == "277F28D79C4CC004585E38115ECCFD40")
        #expect(WinApps.packedCode("Git_is1") == nil)
        #expect(WinApps.packedCode("{00E7FE65-2A5B-42F9-844F-E6CF421A59B}") == nil)
        #expect(WinApps.msiProductCode(WinInstalled(source: .store, key: "{00E7FE65-2A5B-42F9-844F-E6CF421A59BA}", name: "x")) == nil)
    }

    /// A program runs from the folder only when its executable is inside it, not in a folder whose name starts alike.
    @Test func runningMeansInsideTheFolder() {
        func program(_ path: String) -> WinProgram {
            WinProgram(name: "p", path: path, pids: [1], bytes: 0, hasWindow: true, isForeground: false)
        }
        let programs = [program("C:\\Program Files\\Git\\cmd\\git.exe"), program("C:\\Program Files\\GitHub\\gh.exe"), program("")]
        #expect(WinApps.running(in: "C:\\Program Files\\Git", programs, othersInside: []).map(\.path) == ["C:\\Program Files\\Git\\cmd\\git.exe"])
        #expect(WinApps.running(in: "c:\\program files\\git", programs, othersInside: []).count == 1)
    }

    /// T223: "Quit it first" with no Quit to press kept a program without a window from ever being updated; Claude is his to quit.
    @Test func anUpdateWaitsOnlyForAProgramSomeoneCanQuit() {
        func rows(_ programs: [(name: String, window: Bool)]) -> [WinFreeUp.Row] {
            WinFreeUp.rows(programs.map { WinProgram(name: $0.name, path: "D:\\Apps\\" + $0.name, pids: [1], bytes: 0, hasWindow: $0.window, isForeground: false) },
                           windowsFolder: "C:\\Windows", ownName: "Steinra.exe")
        }
        let docker = rows([("com.docker.backend.exe", false), ("Docker Desktop.exe", true)])
        func open(_ rows: [WinFreeUp.Row], sessions: Set<UInt32>? = [], jobs: Set<UInt32>? = []) -> WinApps.Open { WinApps.open(rows, sessions: sessions, jobs: jobs) }
        #expect(open(docker) == .quitHere(docker[1]))
        #expect(open(rows([("ollama.exe", false)])) == .inBackground(rows([("ollama.exe", false)])))
        #expect(open([]) == .inBackground([]))
        #expect(open(rows([("claude.exe", true)])) == .quitFirst && open(rows([("claude.exe", false)])) == .quitFirst)
        #expect(open(rows([("helper.exe", false), ("claude.exe", false)])) == .quitFirst, "an update may end the agents' sessions")
        // G3-2: npm's Claude Code is node.exe, a render's python.exe has no window either.
        let node = rows([("node.exe", false)])
        #expect(node[0].note == .noWindow && open(node, sessions: [1, 9], jobs: [1, 9]) == .quitFirst, "an update of Node.js ends the session in it")
        #expect(WinApps.holdsSession(node, [1, 9]) && WinApps.holdsSession(docker, [1]), "said of one with a window too: its Quit ends the session")
        #expect(!WinApps.holdsSession(node, [9]) && !WinApps.holdsSession(node, nil) && !WinApps.holdsSession([], [1]))
        func notes(_ found: WinApps.Open) -> [WinFreeUp.Note?]? { if case .inBackground(let rows) = found { rows.map(\.note) } else { nil } }
        #expect(notes(open(node, sessions: [9], jobs: [1, 9])) == [.mayRunAJob], "the question says so")
        #expect(notes(open(node, sessions: [9], jobs: [9])) == [.noWindow])
        #expect(notes(open(node, sessions: nil, jobs: nil)) == [.mayRunAJob], "not read is not no job")
        #expect(open(docker, sessions: [1], jobs: [1]) == .quitHere(docker[1]), "one with a window is quit first in any case")
    }

    /// T110: Rockstar's launcher names `D:\SteamLibrary`, where Steam's games have their own folders (laptop 2026-12-05):
    /// a running game is the game's, not Rockstar's, so Rockstar's update never offers to quit it.
    @Test func aProgramInAnotherProgramsFolderInsideIsNotThisApps() throws {
        let game = "D:\\SteamLibrary\\steamapps\\common\\Red Dead Redemption 2"
        let installed = [
            WinInstalled(source: .machine, key: "Rockstar Games Launcher", name: "Rockstar Games Launcher",
                         installLocation: "D:\\SteamLibrary", displayIcon: "\"D:\\SteamLibrary\\Launcher.exe\""),
            WinInstalled(source: .machine, key: "Steam App 1174180", name: "Red Dead Redemption 2", installLocation: game),
            WinInstalled(source: .machine, key: "Elsewhere", name: "Elsewhere", installLocation: "E:\\SteamLibrary\\x"),
        ]
        let found = try #require(WinApps.folder(for: row("Rockstar Games Launcher"), among: installed, msiExes: [:], places: Self.places))
        #expect(found.folder == "D:\\SteamLibrary" && found.othersInside == [game])
        func program(_ path: String) -> WinProgram {
            WinProgram(name: "p", path: path, pids: [1], bytes: 0, hasWindow: true, isForeground: false)
        }
        let programs = [program(game + "\\RDR2.exe"), program("D:\\SteamLibrary\\Launcher.exe")]
        #expect(WinApps.running(in: found.folder, programs, othersInside: found.othersInside).map(\.path) == ["D:\\SteamLibrary\\Launcher.exe"])
    }

    /// The install names one package exactly, from its own source, and never turns winget's checks off.
    @Test func theInstallNamesOnePackageExactly() {
        let app = WinAppUpdate(name: "Git", id: "Git.Git", version: "2.56.0.2", available: "2.56.1", source: "winget")
        let arguments = WinApps.installArguments(app)
        #expect(arguments.starts(with: ["upgrade", "--id", "Git.Git", "--exact", "--source", "winget"]))
        #expect(arguments.contains("--disable-interactivity"))
        #expect(!arguments.contains("--force") && !arguments.contains("--all"))
        var noSource = app
        noSource.source = nil
        #expect(!WinApps.installArguments(noSource).contains("--source"))
    }

    /// The list asks with --include-unknown, so it holds apps whose installed version winget cannot read; winget refuses
    /// to upgrade such a package without the same flag (its message, read from its resources.pri 2026-12-06: "This
    /// package's version number cannot be determined. To upgrade it anyway, add the argument --include-unknown"), and
    /// the page would show "no longer offered" for a row it had just offered.
    @Test func theInstallTakesAnAppTheListOffered() {
        #expect(WinApps.listArguments.contains("--include-unknown"))
        let unknown = WinAppUpdate(name: "Tool", id: "Maker.Tool", version: "Unknown", available: "2.0", source: "winget")
        #expect(WinApps.installArguments(unknown).contains("--include-unknown"))
    }
}
