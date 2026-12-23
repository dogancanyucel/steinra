import Foundation
import Testing
@testable import PulseCore

/// A folder line cut in its middle keeps its last folder whole (T176: the vault's row ran under its chip, and an end cut
/// lost the folder's name). Width here is the character count.
@Suite struct PathCutTests {
    func fits(_ room: Int) -> (String) -> Bool { { $0.count <= room } }

    @Test func aLineThatFitsIsLeftAlone() {
        #expect(PathCut.middle("%LOCALAPPDATA%\\pip\\Cache", fits: fits(40)) == "%LOCALAPPDATA%\\pip\\Cache")
    }

    @Test func aLongLineKeepsItsStartAndItsLastFolderWhole() {
        let label = "Epic Games Launcher · %PROGRAMDATA%\\Epic\\EpicGamesLauncher\\VaultCache"
        let cut = PathCut.middle(label, fits: fits(40))
        #expect(cut.count <= 40)
        #expect(cut.hasSuffix("…\\VaultCache"))
        #expect(cut.hasPrefix("Epic Games Launcher · %PROG"))
        // As long as the room allows: one more character would not fit.
        #expect(cut.count == 40)
    }

    @Test func noFolderOrNoRoomForTheLastFolderLeavesTheEndCutToTheCaller() {
        #expect(PathCut.middle("Unreal Engine 5.8 and more words", fits: fits(10)) == "Unreal Engine 5.8 and more words")
        let label = "C:\\Users\\me\\AVeryLongFolderNameThatCannotFit"
        #expect(PathCut.middle(label, fits: fits(20)) == label)
    }
}
