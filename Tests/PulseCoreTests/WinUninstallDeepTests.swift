import Foundation
import Testing
@testable import PulseCore

/// Uninstall apps as deep as IObit (T83): a program's machine keys, its startup entries, tasks and services whose program
/// is gone and its broken machine Uninstall key are offered unticked; what needs an administrator goes to the one elevated
/// copy, which checks every piece again against what it reads itself and refuses whatever an installed program owns.
@Suite struct WinUninstallDeepTests {
    let places = WinPlaces(home: "C:\\Users\\me", roaming: "C:\\Users\\me\\AppData\\Roaming",
                           local: "C:\\Users\\me\\AppData\\Local", programData: "C:\\ProgramData",
                           programFiles: "C:\\Program Files", programFilesX86: "C:\\Program Files (x86)",
                           windows: "C:\\WINDOWS",
                           startMenus: ["C:\\Users\\me\\AppData\\Roaming\\Microsoft\\Windows\\Start Menu\\Programs",
                                        "C:\\ProgramData\\Microsoft\\Windows\\Start Menu\\Programs"],
                           ownFolder: "C:\\Users\\me\\AppData\\Local\\Programs\\Steinra")
    let iobit = WinInstalled(source: .machine32, key: "IObitUninstall", name: "IObit Uninstaller 15", publisher: "IObit",
                             installLocation: "C:\\Program Files (x86)\\IObit\\IObit Uninstaller",
                             uninstallCommand: "\"C:\\Program Files (x86)\\IObit\\IObit Uninstaller\\unins000.exe\"")
    let booster = WinInstalled(source: .machine32, key: "Booster_is1", name: "Driver Booster 12", publisher: "IObit",
                               installLocation: "C:\\Program Files (x86)\\IObit\\Driver Booster")
    let notepad = WinInstalled(source: .machine, key: "Notepad++", name: "Notepad++ (64-bit x64)", publisher: "Notepad++ Team",
                               installLocation: "C:\\Program Files\\Notepad++")

    /// The machine's keys by the program's names, 64- and 32-bit, with its maker's key in front (laptop 2026-12-05:
    /// Notepad++ has both `SOFTWARE\Notepad++` and its WOW6432Node twin, Steam `SOFTWARE\Valve\Steam`).
    @Test func machineKeysAreCandidatesByTheProgramsNames() {
        let keys = WinUninstallRules.candidates(iobit, places: places).filter { $0.kind == .machineRegistry }.map(\.path)
        #expect(keys.contains("SOFTWARE\\IObit Uninstaller"))
        #expect(keys.contains("SOFTWARE\\WOW6432Node\\IObit Uninstaller"))
        #expect(keys.contains("SOFTWARE\\IObit\\IObit Uninstaller"))
        #expect(keys.contains("SOFTWARE\\WOW6432Node\\IObit\\IObit Uninstaller"))
        #expect(!keys.contains("SOFTWARE\\IObit"), "the maker's key holds its other programs")
        #expect(WinUninstallRules.candidates(iobit, places: places).filter { $0.kind == .machineRegistry }.allSatisfy { $0.match == .name })
        let store = WinInstalled(source: .store, key: "A.B_1_x64__x", name: "B", packageFamily: "A.B_x")
        #expect(!WinUninstallRules.candidates(store, places: places).contains { $0.kind == .machineRegistry })
    }

    @Test func machineKeysAreOneOrTwoNamesBelowSoftwareNeverWindowsOwn() {
        for good in ["SOFTWARE\\Notepad++", "SOFTWARE\\WOW6432Node\\Notepad++", "SOFTWARE\\Valve\\Steam",
                     "SOFTWARE\\WOW6432Node\\Valve\\Steam",
                     "SOFTWARE\\WOW6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\IObitUninstall"] {
            #expect(WinUninstallRules.isOfferedMachineKey(good), "\(good)")
        }
        for bad in ["SOFTWARE", "SOFTWARE\\Microsoft\\Edge", "SOFTWARE\\Microsoft", "SOFTWARE\\Classes\\x",
                    "SOFTWARE\\Valve\\Steam\\Apps", "SOFTWARE\\WOW6432Node", "SOFTWARE\\Valve\\WOW6432Node",
                    "SOFTWARE\\Intel\\x", "SYSTEM\\CurrentControlSet\\Services\\x", "SOFTWARE\\..\\SYSTEM", "SOFTWARE\\a/b",
                    "SOFTWARE\\\\x", "SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall",
                    "SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\a\\b"] {
            #expect(!WinUninstallRules.isOfferedMachineKey(bad), "\(bad)")
        }
    }

    @Test func theMachineUninstallKeyFollowsWhereWindowsKeepsTheEntry() {
        #expect(WinUninstallRules.machineUninstallKey(iobit)
                == "SOFTWARE\\WOW6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\IObitUninstall")
        #expect(WinUninstallRules.machineUninstallKey(notepad) == "SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\Notepad++")
        var user = notepad; user.source = .user
        #expect(WinUninstallRules.machineUninstallKey(user) == nil, "the user's key is T51's own piece")
        var odd = notepad; odd.key = "a\\b"
        #expect(WinUninstallRules.machineUninstallKey(odd) == nil)
    }

    /// A machine Uninstall key is a leftover only when its uninstaller file is gone or it names none: Settings would list
    /// it for ever. Windows Installer's products and bare commands are never guessed at.
    @Test func aMachineUninstallKeyIsALeftoverOnlyWhenItsUninstallerIsGone() {
        let none: (String) -> Bool = { _ in false }, all: (String) -> Bool = { _ in true }
        #expect(WinUninstallRules.uninstallKeyRefusal(uninstallCommand: iobit.uninstallCommand, name: "IObit", exists: none) == nil)
        #expect(WinUninstallRules.uninstallKeyRefusal(uninstallCommand: iobit.uninstallCommand, name: "IObit", exists: all)
                == .stillInstalled("IObit"))
        #expect(WinUninstallRules.uninstallKeyRefusal(uninstallCommand: nil, name: "x", exists: all) == nil)
        #expect(WinUninstallRules.uninstallKeyRefusal(uninstallCommand: "MsiExec.exe /X{AB}", name: "x", exists: none)
                == .stillInstalled("x"))
        #expect(WinUninstallRules.uninstallKeyRefusal(uninstallCommand: "winget uninstall x", name: "x", exists: none)
                == .stillInstalled("x"))
    }

    /// The user's own Uninstall key is the piece held to that rule; another key, or a machine entry, is not.
    @Test func onlyAUserEntrysOwnUninstallKeyIsHeldToItsUninstaller() {
        var user = notepad; user.source = .user
        let own = WinPiece(kind: .registry, path: WinUninstallRules.uninstallKey + "\\Notepad++", match: .exact)
        #expect(WinUninstallRules.isOwnUninstallKey(own, entry: user))
        #expect(WinUninstallRules.isOwnUninstallKey(WinPiece(kind: .registry, path: own.path.uppercased(), match: .exact), entry: user))
        #expect(!WinUninstallRules.isOwnUninstallKey(own, entry: notepad), "a machine entry's key is T83's")
        #expect(!WinUninstallRules.isOwnUninstallKey(WinPiece(kind: .registry, path: "Software\\Notepad++", match: .name), entry: user))
        #expect(!WinUninstallRules.isOwnUninstallKey(WinPiece(kind: .registry, path: own.path + "x", match: .exact), entry: user))
    }

    /// The elevated copy refuses a program key an installed program goes by: its name, or a word of it.
    @Test func aProgramKeyStaysWhileAnInstalledProgramGoesByItsName() {
        let owners = WinGoneRules.owners([booster], packages: [])
        #expect(WinUninstallRules.programKeyRefusal("SOFTWARE\\WOW6432Node\\IObit\\IObit Uninstaller", owners: owners) == nil)
        #expect(WinUninstallRules.programKeyRefusal("SOFTWARE\\IObit\\Driver Booster", owners: owners) == .stillInstalled("Driver Booster 12"))
        #expect(WinUninstallRules.programKeyRefusal("SOFTWARE\\Booster", owners: owners) == .stillInstalled("Driver Booster 12"))
        #expect(WinUninstallRules.programKeyRefusal("SOFTWARE\\Microsoft\\Edge", owners: owners) == .unsafeLabel)
        #expect(WinUninstallRules.programKeyRefusal("SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\x", owners: owners)
                == .unsafeLabel, "an Uninstall key goes only by its own rule")
    }

    /// A folder the elevated copy takes: in one of the six program places, below a top folder T96 may offer, reached
    /// without a junction, owned by no installed program and started by no live registration.
    @Test func theElevatedCopyTakesOnlyAFolderNothingOwnsOrStarts() {
        let owners = WinGoneRules.owners([booster], packages: [])
        let others = [booster.installLocation!]
        func refusal(_ path: String, resolved: String? = nil, live: [(name: String, program: String)] = []) -> Refusal? {
            WinUninstallRules.elevatedFolderRefusal(path, resolved: resolved ?? path, places: places, others: others,
                                                    owners: owners, live: live)
        }
        #expect(refusal("C:\\Program Files (x86)\\IObit\\IObit Uninstaller") == nil)
        #expect(refusal("C:\\ProgramData\\IObit\\IObit Uninstaller") == nil)
        #expect(refusal("C:\\Program Files\\Notepad++") == nil)
        #expect(refusal("C:\\Program Files (x86)\\IObit\\IObit Uninstaller", resolved: "D:\\Elsewhere") == .unsafeLabel)
        // An installed program's folder, or one holding it, names the program: the reason the owner can act on.
        #expect(refusal("C:\\Program Files (x86)\\IObit") == .stillInstalled("Driver Booster 12"), "it holds Driver Booster's folder")
        #expect(refusal("C:\\Program Files (x86)\\IObit\\Driver Booster") == .stillInstalled("Driver Booster 12"))
        #expect(refusal("C:\\Games\\Notepad++") == .unsafeLabel, "outside the six places: Windows' own question")
        #expect(refusal("C:\\ProgramData\\Microsoft\\Windows\\Start Menu\\Programs\\Notepad++") == .unsafeLabel)
        #expect(refusal("C:\\Program Files\\Booster Tools") == .stillInstalled("Driver Booster 12"))
        #expect(refusal("C:\\Program Files\\Notepad++", live: [(name: "NppShell", program: "C:\\Program Files\\Notepad++\\x.exe")])
                == .stillInstalled("NppShell"))
    }

    /// A registration whose program is gone is the program's when its program lay in the install folder, or a name on
    /// its path is one of the program's.
    @Test func registrationsAreTheProgramsByFolderOrName() {
        #expect(WinUninstallRules.registrationMatch(program: "C:\\Program Files (x86)\\IObit\\IObit Uninstaller\\IUService.exe",
                                                    entry: iobit) == .exact)
        #expect(WinUninstallRules.registrationMatch(program: "C:\\ProgramData\\IObit Uninstaller\\Updater.exe", entry: iobit) == .name)
        #expect(WinUninstallRules.registrationMatch(program: "C:\\Program Files (x86)\\IObit\\Driver Booster\\DB.exe", entry: iobit) == nil)
        #expect(WinUninstallRules.registrationMatch(program: "C:\\Tools\\other.exe", entry: iobit) == nil)
    }

    /// T83's kinds start unticked even when the program's own entry names them, and go by T96's id, which the elevated
    /// copy answers for.
    @Test func newKindsStartUntickedAndGoByT96sId() {
        let key = WinPiece(kind: .machineRegistry, path: "SOFTWARE\\IObit\\IObit Uninstaller", match: .exact)
        let task = WinPiece(kind: .task, path: "\\IObit\\Update", match: .exact, program: "C:\\x\\u.exe")
        let run = WinPiece(kind: .startup, path: "HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Run",
                           match: .exact, value: "IObit", program: "C:\\x\\i.exe")
        let service = WinPiece(kind: .service, path: "IUService", match: .exact, program: "C:\\x\\s.exe")
        for piece in [key, task, run, service] {
            #expect(!WinUninstallRules.ticked(piece, holdsPrograms: false), "\(piece.kind)")
            #expect(piece.id == piece.registration?.id)
            #expect(!piece.isOnDisk)
        }
        #expect(run.id == "runValue:hkey_current_user\\software\\microsoft\\windows\\currentversion\\run|iobit")
        #expect(WinUninstallRules.needsAdmin(key, places: places) && WinUninstallRules.needsAdmin(service, places: places))
        #expect(!WinUninstallRules.needsAdmin(run, places: places) && !WinUninstallRules.needsAdmin(task, places: places))
        let folder = WinPiece(kind: .installFolder, path: "C:\\Program Files\\Notepad++", match: .exact)
        #expect(folder.registration == nil && folder.isOnDisk && folder.id == "c:\\program files\\notepad++")
    }

    /// Which pieces T96's pass removes: every T83 kind, and a folder only when the elevated copy takes it.
    @Test func onlyT83KindsAndElevatedFoldersGoThroughT96() {
        let folder = WinPiece(kind: .installFolder, path: "C:\\Program Files\\Notepad++", match: .exact)
        let shortcut = WinPiece(kind: .startMenu, path: "C:\\ProgramData\\Microsoft\\Windows\\Start Menu\\Programs\\N.lnk", match: .exact)
        let task = WinPiece(kind: .task, path: "\\N", match: .name, program: "C:\\x.exe")
        #expect(WinUninstallRules.gonePiece(WinFoundPiece(piece: folder, bytes: 1, holdsPrograms: false, needsAdmin: true, elevated: true))
                == WinGonePiece(kind: .folder, path: folder.path))
        #expect(WinUninstallRules.gonePiece(WinFoundPiece(piece: folder, bytes: 1, holdsPrograms: false, needsAdmin: true)) == nil)
        #expect(WinUninstallRules.gonePiece(WinFoundPiece(piece: shortcut, bytes: 1, holdsPrograms: false, needsAdmin: true, elevated: true)) == nil)
        #expect(WinUninstallRules.gonePiece(WinFoundPiece(piece: task, bytes: nil, holdsPrograms: false, needsAdmin: false))
                == task.registration)
    }

    /// The request keeps Windows' spelling, so a key the copy writes back keeps its case; the copy reads it back to the
    /// same id and refuses a line it cannot read.
    @Test func requestLinesKeepTheirCaseAndReadBack() {
        let pieces = [WinGonePiece(kind: .machineKey, path: "SOFTWARE\\WOW6432Node\\Valve\\Steam"),
                      WinGonePiece(kind: .runValue, path: "HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Run",
                                   value: "A|B"),
                      WinGonePiece(kind: .folder, path: "C:\\Program Files\\Notepad++")]
        for piece in pieces {
            let back = WinGonePiece.parse(piece.requestLine)
            #expect(back == WinGonePiece(kind: piece.kind, path: piece.path, value: piece.value))
            #expect(back?.id == piece.id)
        }
        #expect(pieces[0].requestLine == "machineKey:SOFTWARE\\WOW6432Node\\Valve\\Steam")
        for bad in ["", "folder:", "drive:C:\\x", "nocolon", "folder:C:\\a\rb"] { #expect(WinGonePiece.parse(bad) == nil, "\(bad)") }
    }

    @Test func anInstalledOwnerTravelsBackInTheReport() {
        let back = WinGoneRules.decode(WinGoneRules.encode([(id: "folder:c:\\x", why: .stillInstalled("A\tB\nC=D"))]))
        #expect(back["folder:c:\\x"] == .some(.stillInstalled("ABC=D")))
    }
}
