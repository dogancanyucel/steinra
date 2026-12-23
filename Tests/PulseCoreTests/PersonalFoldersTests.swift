import Testing
@testable import PulseCore

/// T202 (G1-3, G2-3): the owner's own folders are never offered for removal, wherever Windows keeps them. An uninstall
/// entry could name Documents, the Desktop, Public or another account's folder as its install folder, ticked when it held
/// no program; Your folders took Documents moved by OneDrive's backup (`home\OneDrive\Documents`) or to another drive.
@Suite struct PersonalFoldersTests {
    let home = "C:\\Users\\me"
    var moved: [String] { [home + "\\OneDrive\\Documents", "D:\\Desktop", home + "\\OneDrive", home + "\\Downloads"] }

    var winPlaces: WinPlaces {
        WinPlaces(home: home, roaming: home + "\\AppData\\Roaming", local: home + "\\AppData\\Local",
                  programData: "C:\\ProgramData", programFiles: "C:\\Program Files", programFilesX86: "C:\\Program Files (x86)",
                  windows: "C:\\Windows", startMenus: [], ownFolder: home + "\\AppData\\Local\\Programs\\Steinra", personal: moved)
    }

    func offered(_ path: String) -> Bool { WinUninstallRules.isOffered(path, resolved: path, places: winPlaces, others: []) }

    @Test func anInstallFolderIsNeverAPersonalFolderOrAnotherProfile() {
        for path in [home + "\\Documents", home + "\\Desktop", home + "\\Downloads", home + "\\OneDrive",
                     home + "\\OneDrive\\Documents", "D:\\Desktop", "D:\\", "C:\\Users\\Public", "C:\\Users\\Public\\Documents",
                     "C:\\Users\\" + "Other\\AppData\\Local\\Foo", "C:\\Users\\" + "Other"] {
            #expect(!offered(path), "\(path)")
        }
        // A program's own folder, in the home folder or below a personal one, is still offered.
        for path in [home + "\\miniconda3", home + "\\AppData\\Local\\Foo", home + "\\Documents\\My Game", "D:\\Games\\Foo"] {
            #expect(offered(path), "\(path)")
        }
    }

    @Test func yourFoldersRefuseAKnownFolderWhereverItWasMoved() {
        let places = WinOwnFolders.Places(home: home, systemDrive: "C:", offered: [],
                                          personal: [home + "\\OneDrive\\Documents", "D:\\Desktop"])
        func why(_ p: String) -> OwnFolderRefusal? {
            WinOwnFolders.refusal(p, real: p, places: places, saved: [], holdsProject: { _ in false })
        }
        #expect(why(home + "\\OneDrive\\Documents") == .personal)
        #expect(why("D:\\Desktop") == .personal)
        #expect(why(home + "\\OneDrive") == .personal, "a folder above one")
        #expect(why(home + "\\OneDrive\\Documents\\Old exports") == nil, "a folder inside it may still go")
        #expect(why(home + "\\Downloads") == nil, "Downloads is offered on purpose (T178)")
    }
}
