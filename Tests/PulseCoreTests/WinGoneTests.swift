import Foundation
import Testing
@testable import PulseCore

/// Leftovers of programs already gone (T96): which top-level folders may be offered, which installed program owns one,
/// how pieces gather per program and which section each group lands in (owner 2026-12-05: a recent write is Check
/// first, never locked; locked needs evidence of use).
@Suite struct WinGoneTests {
    let places = WinPlaces(home: "C:\\Users\\me", roaming: "C:\\Users\\me\\AppData\\Roaming",
                           local: "C:\\Users\\me\\AppData\\Local", programData: "C:\\ProgramData",
                           programFiles: "C:\\Program Files", programFilesX86: "C:\\Program Files (x86)",
                           windows: "C:\\WINDOWS",
                           startMenus: ["C:\\Users\\me\\AppData\\Roaming\\Microsoft\\Windows\\Start Menu\\Programs",
                                        "C:\\ProgramData\\Microsoft\\Windows\\Start Menu\\Programs"],
                           ownFolder: "C:\\Users\\me\\AppData\\Local\\Programs\\Steinra")
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func daysAgo(_ d: Double) -> Date { now.addingTimeInterval(-d * 86_400) }

    /// Only a top-level folder of the six places, never Windows' own, a tool's dot-folder, Steinra's, a protected
    /// folder, or a folder that holds one of Clean up disk's roots.
    @Test func onlyTopLevelProgramFoldersMayBeOffered() {
        #expect(WinGoneRules.mayOffer("C:\\Program Files (x86)\\IObit", places: places))
        #expect(WinGoneRules.mayOffer("C:\\ProgramData\\GHelper", places: places))
        #expect(WinGoneRules.mayOffer("C:\\Users\\me\\AppData\\Roaming\\Rainmeter", places: places))
        #expect(WinGoneRules.mayOffer("C:\\Users\\me\\AppData\\Local\\Programs\\HyperFrames", places: places))
        // One level deeper, or outside the six places.
        #expect(!WinGoneRules.mayOffer("C:\\Program Files (x86)\\IObit\\IObit Uninstaller", places: places))
        #expect(!WinGoneRules.mayOffer("C:\\Users\\me\\Downloads\\GHelper", places: places))
        #expect(!WinGoneRules.mayOffer("D:\\Games", places: places))
        // Windows' own and shared names, in any case.
        for name in ["Unreal Engine", "UnrealEngineLauncher", "Common", "Packages", "Temp", "WindowsApps", "Microsoft", "Microsoft Office", "Windows Defender", "Common Files",
                     "SoftwareDistribution", "USOShared", "npm-cache", "NVIDIA", ".IdentityService"] {
            #expect(!WinGoneRules.mayOffer("C:\\Users\\me\\AppData\\Local\\" + name, places: places), "\(name)")
        }
        // Protected, Steinra's, and Clean up disk's (UnrealEngine holds its DerivedDataCache root).
        #expect(!WinGoneRules.mayOffer("C:\\Users\\me\\AppData\\Local\\Programs", places: places))
        #expect(!WinGoneRules.mayOffer("C:\\Users\\me\\AppData\\Local\\Steinra", places: places))
        #expect(!WinGoneRules.mayOffer("C:\\Users\\me\\AppData\\Local\\Programs\\Steinra", places: places))
        #expect(!WinGoneRules.mayOffer("C:\\Users\\me\\AppData\\Local\\UnrealEngine", places: places))
        #expect(!WinGoneRules.mayOffer("C:\\Users\\me\\AppData\\Local\\uv", places: places))
        #expect(!WinGoneRules.mayOffer("C:\\Users\\me\\AppData\\Local\\Steam", places: places))
    }

    /// An installed program owns a folder it lives in, one with its name, or one whose name begins with its name (five
    /// letters at least); a maker's name is only a Check-first match.
    @Test func installedProgramsOwnTheirFolders() {
        let entries = [
            WinInstalled(source: .machine, key: "{1D8E6291-B0D5-35EC-8441-6616F567A0F7}", name: "Epic Games Launcher",
                         publisher: "Epic Games, Inc.", installLocation: "C:\\Program Files (x86)\\Epic Games\\"),
            WinInstalled(source: .user, key: "Git_is1", name: "Git version 2.47.1", publisher: "The Git Development Community",
                         uninstallCommand: "\"C:\\Program Files\\Git\\unins000.exe\""),
            WinInstalled(source: .machine, key: "Adobe Reader", name: "Adobe Acrobat Reader 64-bit", publisher: "Adobe Inc."),
            WinInstalled(source: .machine, key: "Unreal", name: "Unreal Engine 5.6", publisher: "Epic Games, Inc.",
                         uninstallCommand: "MsiExec.exe /X{AAAA}"),
        ]
        let owners = WinGoneRules.owners(entries, packages: ["Claude_pzs8sxrjxfjjc", "Microsoft.WindowsTerminal_8wekyb3d8bbwe"])
        func own(_ p: String) -> WinGoneRules.Ownership { WinGoneRules.ownership(p, owners: owners) }
        #expect(own("C:\\Program Files (x86)\\Epic Games") == .owned)             // its install folder
        #expect(own("C:\\Users\\me\\AppData\\Local\\EpicGamesLauncher") == .owned) // its name, written together
        #expect(own("C:\\Program Files\\Git") == .owned)                         // the uninstaller's folder
        #expect(own("C:\\Users\\me\\AppData\\Local\\UnrealEngineLauncher") == .owned) // begins with Unreal Engine
        #expect(own("C:\\Users\\me\\AppData\\Roaming\\Claude-Data") == .owned)   // a Store package's name
        #expect(own("C:\\Users\\me\\AppData\\Local\\WindowsTerminal") == .owned)
        #expect(own("C:\\Users\\me\\AppData\\Roaming\\Adobe") == .vendor(app: "Adobe Acrobat Reader 64-bit"))
        #expect(own("C:\\Users\\me\\AppData\\Roaming\\GitHub Desktop") == .none) // Git is three letters: no prefix claim
        #expect(own("C:\\Program Files (x86)\\IObit") == .none)
        // A word of a program's name: Epic Games Launcher's `Epic`; "Git" is too short to be one.
        #expect(own("C:\\Users\\me\\AppData\\Local\\Epic") == .vendor(app: "Epic Games Launcher"))
        #expect(own("C:\\Users\\me\\AppData\\Local\\Git") == .owned)   // Git's own key name
        #expect(own("C:\\Users\\me\\AppData\\Local\\Gamebar") == .none)
        // MsiExec in C:\WINDOWS says nothing about a folder.
        #expect(!owners.folders.contains { $0.lowercased().hasPrefix("c:\\windows") })
    }

    func folder(_ path: String, written: Date? = nil, exe: Bool = false, saves: Bool = false, open: [String] = [],
                unread: Bool = false, started: String? = nil) -> WinGoneFound {
        WinGoneFound(piece: WinGonePiece(kind: .folder, path: path), bytes: 1000, lastWritten: written ?? daysAgo(90),
                     holdsPrograms: exe, holdsSaves: saves, openIn: open, openUnread: unread, startedBy: started)
    }

    /// GHelper's two folders, its user key and its task whose program is gone are one row; a key alone is never one.
    @Test func piecesGatherPerProgram() {
        let task = WinGoneFound(piece: WinGonePiece(kind: .task, path: "\\GHelper_S-1-5-21",
                                                    program: "C:\\Users\\me\\Downloads\\GHelper\\GHelper.exe"))
        let onenote = WinGoneFound(piece: WinGonePiece(kind: .shortcut, path: "C:\\Users\\me\\Startup\\Send to OneNote.lnk",
                                                       program: "C:\\Program Files\\Microsoft Office\\root\\Office16\\ONENOTEM.EXE"))
        let groups = WinGoneRules.groups(
            folders: [folder("C:\\ProgramData\\GHelper"), folder("C:\\Users\\me\\AppData\\Roaming\\GHelper")],
            keys: [WinGoneFound(piece: WinGonePiece(kind: .userKey, path: "Software\\GHelper")),
                   WinGoneFound(piece: WinGonePiece(kind: .userKey, path: "Software\\Lonely"))],
            registrations: [("GHelper_S-1-5-21", task), ("Send to OneNote", onenote)], vendors: [:], now: now)
        #expect(groups.map(\.name) == ["GHelper", "Send to OneNote"])
        #expect(groups[0].pieces.map(\.piece.kind) == [.folder, .folder, .userKey, .task])
        #expect(groups[0].reason == .programGone)
        #expect(groups[0].tickedByDefault)
        #expect(groups[1].reason == .programGone)
        #expect(groups[0].bytes == 2000)
    }

    /// Evidence of use locks a group; reasons to look first leave it unticked; only what nothing owns and nothing wrote
    /// to for 30 days starts ticked.
    @Test func sectionsFollowTheEvidence() {
        func one(_ f: WinGoneFound, vendor: String? = nil) -> WinGoneGroup {
            let name = f.piece.path.split(separator: "\\").last.map(String.init)!
            return WinGoneRules.groups(folders: [f], keys: [], registrations: [],
                                       vendors: vendor.map { [WinGoneRules.normalized(name): $0] } ?? [:], now: now)[0]
        }
        #expect(one(folder("C:\\ProgramData\\A", open: ["a.exe", "b.exe", "a.exe"])).reason == .running(["a.exe", "b.exe"]))
        #expect(one(folder("C:\\ProgramData\\A", started: "A Updater")).reason == .started(by: "A Updater"))
        #expect(one(folder("C:\\ProgramData\\A")).section == .unused)
        #expect(one(folder("C:\\ProgramData\\A", written: daysAgo(6))).reason == .recentlyWritten(days: 6))
        #expect(one(folder("C:\\ProgramData\\A", written: daysAgo(6))).section == .check)   // owner 2026-12-05: not locked
        #expect(one(folder("C:\\ProgramData\\A", written: daysAgo(6))).canTick)
        #expect(!one(folder("C:\\ProgramData\\A", written: daysAgo(6))).tickedByDefault)
        #expect(one(folder("C:\\ProgramData\\A", exe: true)).reason == .holdsPrograms)
        #expect(one(folder("C:\\ProgramData\\BendGame", saves: true)).reason == .holdsSaves)
        #expect(one(folder("C:\\Users\\me\\AppData\\Roaming\\Adobe"), vendor: "Acrobat").reason == .vendorInstalled(app: "Acrobat"))
        #expect(one(folder("C:\\ProgramData\\A", open: ["a.exe"])).section == .inUse)
        #expect(!one(folder("C:\\ProgramData\\A", open: ["a.exe"])).canTick)
        #expect(one(folder("C:\\ProgramData\\A", written: daysAgo(31))).reason == .nothingOwns)
        // T108: no process list from Windows is Check first, never Not used and ticked; seen evidence still wins.
        #expect(one(folder("C:\\ProgramData\\A", written: daysAgo(31), unread: true)).reason == .openUnread)
        #expect(one(folder("C:\\ProgramData\\A", written: daysAgo(31), unread: true)).section == .check)
        #expect(!one(folder("C:\\ProgramData\\A", written: daysAgo(31), unread: true)).tickedByDefault)
        #expect(one(folder("C:\\ProgramData\\A", unread: true, started: "A Updater")).reason == .started(by: "A Updater"))
        // A program on a drive that is not connected is not a removed program.
        let service = WinGoneFound(piece: WinGonePiece(kind: .service, path: "Rockstar Service",
                                                       program: "E:\\SteamLibrary\\RockstarService.exe"), driveMissing: "E:")
        let g = WinGoneRules.groups(folders: [], keys: [], registrations: [("Rockstar Service", service)], vendors: [:], now: now)[0]
        #expect(g.reason == .driveMissing("E:"))
        #expect(!g.tickedByDefault)
    }

    @Test func groupsComeBackBySectionThenName() {
        let groups = WinGoneRules.groups(folders: [folder("C:\\ProgramData\\Zeta"), folder("C:\\ProgramData\\beta", exe: true),
                                                   folder("C:\\ProgramData\\Alpha"), folder("C:\\ProgramData\\Busy", open: ["x.exe"])],
                                         keys: [], registrations: [], vendors: [:], now: now)
        #expect(groups.map(\.name) == ["Alpha", "Zeta", "beta", "Busy"])
    }

    /// Removing a piece needs an administrator outside the user's own folders and hive; a task tries the user's own
    /// rights first.
    @Test func adminOnlyOutsideTheUsersOwn() {
        func admin(_ kind: WinGonePiece.Kind, _ path: String) -> Bool { WinGoneRules.needsAdmin(WinGonePiece(kind: kind, path: path), places: places) }
        #expect(admin(.folder, "C:\\Program Files (x86)\\IObit"))
        #expect(admin(.folder, "C:\\ProgramData\\IObit"))
        #expect(!admin(.folder, "C:\\Users\\me\\AppData\\Roaming\\IObit"))
        #expect(admin(.machineKey, "SOFTWARE\\IObit"))
        #expect(!admin(.userKey, "Software\\IObit"))
        #expect(admin(.service, "Rockstar Service"))
        #expect(!admin(.task, "\\GHelper"))
        #expect(admin(.runValue, "HKEY_LOCAL_MACHINE\\Software\\Microsoft\\Windows\\CurrentVersion\\Run"))
        #expect(!admin(.runValue, "HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Run"))
        #expect(admin(.shortcut, "C:\\ProgramData\\Microsoft\\Windows\\Start Menu\\Programs\\A.lnk"))
        #expect(!admin(.shortcut, "C:\\Users\\me\\AppData\\Roaming\\Microsoft\\Windows\\Start Menu\\Programs\\A.lnk"))
    }

    /// Keys, services and tasks the elevated copy may touch: one vendor name below SOFTWARE, never Windows' own.
    @Test func onlyAProgramsOwnKeysServicesAndTasks() {
        #expect(WinGoneRules.isOfferedMachineKey("SOFTWARE\\IObit"))
        #expect(WinGoneRules.isOfferedMachineKey("SOFTWARE\\WOW6432Node\\IObit"))
        for bad in ["SOFTWARE", "SOFTWARE\\Microsoft", "SOFTWARE\\WOW6432Node", "SOFTWARE\\Classes", "SOFTWARE\\Policies",
                    "SOFTWARE\\IObit\\Sub", "SYSTEM\\IObit", "SOFTWARE\\..", "SOFTWARE\\", "SOFTWARE\\WOW6432Node\\Microsoft",
                    "SOFTWARE\\a/b"] {
            #expect(!WinGoneRules.isOfferedMachineKey(bad), "\(bad)")
        }
        #expect(WinGoneRules.isOfferedUserKey("Software\\GHelper"))
        #expect(!WinGoneRules.isOfferedUserKey("Software\\GHelper\\Sub"))
        #expect(!WinGoneRules.isOfferedUserKey("Software\\Microsoft"))
        #expect(WinGoneRules.isSafeServiceName("Rockstar Service"))
        #expect(!WinGoneRules.isSafeServiceName("a\"; sc delete b"))
        #expect(!WinGoneRules.isSafeServiceName(""))
        #expect(WinGoneRules.isOfferedTask("\\GHelper_S-1-5-21"))
        #expect(WinGoneRules.isOfferedTask("\\Vendor\\Updater"))
        #expect(!WinGoneRules.isOfferedTask("\\Microsoft\\Windows\\Defrag\\ScheduledDefrag"))
        #expect(!WinGoneRules.isOfferedTask("GHelper"))
        #expect(!WinGoneRules.isOfferedTask("\\..\\x"))
    }

    /// The elevated copy acts only on asked ids its own scan offers and can tick: a locked group or an id its scan
    /// does not hold is never touched.
    @Test func elevatedCopyTrustsOnlyItsOwnScan() {
        let scan = WinGoneRules.groups(folders: [folder("C:\\ProgramData\\Gone"), folder("C:\\ProgramData\\Busy", open: ["x.exe"])],
                                       keys: [], registrations: [], vendors: [:], now: now)
        let gone = WinGonePiece(kind: .folder, path: "C:\\ProgramData\\Gone").id
        let busy = WinGonePiece(kind: .folder, path: "C:\\ProgramData\\Busy").id
        let windows = WinGonePiece(kind: .folder, path: "C:\\WINDOWS").id
        #expect(WinGoneRules.confirmed(asked: [gone, busy, windows], byHand: [], scan: scan).map(\.id) == [gone])
        // T223: ticked by the page's scan, "Check first" by this one's: a program of its maker was installed meanwhile. His own tick was put on such a row.
        let adobe = WinGoneFound(piece: WinGonePiece(kind: .folder, path: "C:\\ProgramData\\Adobe")), key = WinGoneFound(piece: WinGonePiece(kind: .task, path: "\\Adobe Tool"))
        let check = [WinGoneGroup(name: "Adobe", pieces: [adobe, key], reason: .vendorInstalled(app: "Adobe Reader"))]
        #expect(WinGoneRules.confirmed(asked: [adobe.id, key.id], byHand: [], scan: check).map(\.id) == [key.id])
        #expect(WinGoneRules.confirmed(asked: [adobe.id], byHand: [adobe.id], scan: check).map(\.id) == [adobe.id])
    }

    /// A registration is offered only for a program outside Windows' folder and Steinra's.
    @Test func registrationsOutsideWindowsOnly() {
        #expect(WinGoneRules.isOfferedProgram("C:\\Users\\me\\Downloads\\GHelper\\GHelper.exe", places: places))
        #expect(WinGoneRules.isOfferedProgram("E:\\SteamLibrary\\RockstarService.exe", places: places))
        #expect(!WinGoneRules.isOfferedProgram("C:\\WINDOWS\\System32\\drivers\\gone.sys", places: places))
        #expect(!WinGoneRules.isOfferedProgram("C:\\Users\\me\\AppData\\Local\\Programs\\Steinra\\Steinra.exe", places: places))
        #expect(!WinGoneRules.isOfferedProgram("rundll32.exe", places: places))
    }

    /// The elevated copy reads only its two fixed files from one folder; anything else removes nothing.
    @Test func elevatedCopyFilesHaveFixedNames() {
        let folder = "C:\\Users\\me\\AppData\\Local\\Steinra\\"
        // The digest and report id are right in every case below, so each refusal is the paths' own.
        let tie = ElevatedFiles.tie(sha: Sha256.hex([]), reportID: "0a1b2c3d-00000000000012ab")
        let good = WinGoneRules.elevatedArguments(request: folder + WinGoneRules.requestName, report: folder + WinGoneRules.reportName,
                                                  sha: Sha256.hex([]), reportID: "0a1b2c3d-00000000000012ab")
        #expect(WinGoneRules.elevatedFiles(["Steinra.exe"] + good)?.report == folder + WinGoneRules.reportName)
        #expect(WinGoneRules.elevatedFiles(["--remove-leftovers", folder + "other.txt", "--leftovers-report", folder + WinGoneRules.reportName] + tie) == nil)
        #expect(WinGoneRules.elevatedFiles(["--remove-leftovers", folder + WinGoneRules.requestName,
                                            "--leftovers-report", "C:\\Windows\\" + WinGoneRules.reportName] + tie) == nil)
        #expect(WinGoneRules.elevatedFiles(["--remove-leftovers", "..\\" + WinGoneRules.requestName,
                                            "--leftovers-report", "..\\" + WinGoneRules.reportName] + tie) == nil)
        #expect(WinGoneRules.elevatedFiles(["--remove-leftovers", folder + WinGoneRules.requestName] + tie) == nil)
    }

    /// Each outcome comes back as it went, a held folder with its programs; an unknown word is never read as done.
    @Test func outcomesRoundTrip() {
        let hold = WinPieceHold(restartDeletes: 2, openIn: ["explorer.exe", "a.exe"])
        let unread = WinPieceHold(restartDeletes: 1, openIn: [], openUnread: true)
        let sent: [(id: String, why: Refusal?)] = [("folder:c:\\programdata\\iobit", nil), ("service:rockstar service", .notPermitted),
                                                   ("task:\\ghelper", .systemCode(5)), ("folder:c:\\x", .held(hold)),
                                                   ("machinekey:software\\iobit", .gone), ("shortcut:c:\\a.lnk", .cancelled),
                                                   ("folder:c:\\z", .held(unread))]
        let back = WinGoneRules.decode(WinGoneRules.encode(sent))
        #expect(back.count == 7)
        #expect(back["folder:c:\\z"] == .some(.held(unread)))
        #expect(back["folder:c:\\programdata\\iobit"] == .some(nil))
        #expect(back["service:rockstar service"] == .some(.notPermitted))
        #expect(back["task:\\ghelper"] == .some(.systemCode(5)))
        #expect(back["folder:c:\\x"] == .some(.held(hold)))
        #expect(back["machinekey:software\\iobit"] == .some(.gone))
        let odd = WinGoneRules.decode("done\tfolder:c:\\y\nnotab\n")
        #expect(odd.count == 1)
        #expect(odd["folder:c:\\y"] != .some(nil))
    }

    /// T223: these came back from the elevated copy as "Steinra", the row's whole reason.
    @Test func theElevatedCopysOwnRefusalsKeepTheirWords() {
        let sent: [(id: String, why: Refusal?)] = [("a", .unsafeLabel), ("b", .timedOut(tool: "schtasks", seconds: 15)), ("c", .couldNotStart(tool: "schtasks")),
                                                   ("d", .exitedSilently(tool: "sc.exe", code: -3)), ("e", .stillInstalled("a=b"))]
        let back = WinGoneRules.decode(WinGoneRules.encode(sent))
        for (id, why) in sent { #expect(back[id] == .some(why), "\(id)") }
    }

    /// T223: "no programs, no saves" of a folder that could not be read whole says nothing; and with one of Windows' lists unread nobody can say
    /// whose any folder is.
    @Test func whatCouldNotBeReadIsNeverNobodys() {
        let piece = WinGonePiece(kind: .folder, path: "C:\\ProgramData\\Vendor")
        func group(_ found: WinGoneFound) -> WinGoneGroup? { WinGoneRules.groups(folders: [found], keys: [], registrations: [], vendors: [:], now: now).first }
        #expect(group(WinGoneFound(piece: piece, bytes: 9, lastWritten: daysAgo(90)))?.reason == .nothingOwns)
        let closed = group(WinGoneFound(piece: piece, lastWritten: daysAgo(90), unread: true))
        #expect(closed?.reason == .unread && closed?.tickedByDefault == false && closed?.canTick == true)
        #expect(WinGoneRules.ownership(piece.path, owners: WinGoneRules.owners([], packages: [])) == .none)
        #expect(WinGoneRules.ownership(piece.path, owners: WinGoneRules.owners([], packages: [], isWhole: false)) == .owned)
    }

    /// The whole line a Run value holds as it reads right before it goes, the way the scan read it.
    @Test func whatARegistrationStartsNowIsReadAsTheScanReadIt() {
        func utf16(_ s: String) -> [UInt8] { s.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] } + [0, 0] }
        let expand: (String) -> String = { $0.replacingOccurrences(of: "%LOCALAPPDATA%", with: "C:\\Users\\me\\AppData\\Local") }
        #expect(WinGoneRules.runCommand(type: 1, bytes: utf16("\"C:\\A\\a.exe\" --background"), expand: expand) == "\"C:\\A\\a.exe\" --background")
        #expect(WinGoneRules.runCommand(type: 2, bytes: utf16("%LOCALAPPDATA%\\G\\G.exe -m"), expand: expand)
                == "C:\\Users\\me\\AppData\\Local\\G\\G.exe -m")
        #expect(WinGoneRules.runCommand(type: 1, bytes: utf16("%LOCALAPPDATA%\\G\\G.exe"), expand: expand) == "%LOCALAPPDATA%\\G\\G.exe",
                "REG_SZ is not expanded")
        #expect(WinGoneRules.runCommand(type: 3, bytes: [1, 2], expand: expand) == nil)
        #expect(WinGoneRules.runCommand(type: 1, bytes: [], expand: expand) == nil)
    }

    @Test func drivesAndNames() {
        #expect(WinGoneRules.drive("E:\\SteamLibrary\\RockstarService.exe") == "E:")
        #expect(WinGoneRules.drive("e:\\x") == "E:")
        #expect(WinGoneRules.drive("\\\\server\\share\\x.exe") == nil)
        #expect(WinGoneRules.normalized("Epic Games-Launcher (x86)") == "epicgameslauncherx86")
        #expect(WinGoneRules.programNames("C:\\Users\\me\\Downloads\\GHelper\\GHelper.exe") == ["users", "downloads", "ghelper"])
    }
}

/// T202 (G1-12): the folders package managers fill for the owner are no program's leftovers.
@Suite struct PackageManagerFolderTests {
    @Test func globallyInstalledToolsAreNeverOffered() {
        let home = "C:\\Users\\me"
        let places = WinPlaces(home: home, roaming: home + "\\AppData\\Roaming", local: home + "\\AppData\\Local",
                               programData: "C:\\ProgramData", programFiles: "C:\\Program Files", programFilesX86: "C:\\Program Files (x86)",
                               windows: "C:\\Windows", startMenus: [], ownFolder: "C:\\Steinra")
        for name in ["npm", "nvm", "Python", "Composer", "pipx"] {
            #expect(!WinGoneRules.mayOffer(places.roaming + "\\" + name, places: places), "\(name)")
        }
        #expect(WinGoneRules.mayOffer(places.roaming + "\\SomeOldGame", places: places))
    }
}
