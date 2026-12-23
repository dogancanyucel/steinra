import Testing
@testable import PulseCore
@testable import PulseText

/// Why Update apps does not replace a program now.
@Suite(.serialized) struct UpdateAppsWordsTests {
    init() { English.use() }

    /// T242: "Quit it first" alone said nothing of the render or the chat his quit would end; a render without a window is on no Dock.
    @Test func anUpdateThatWaitsSaysWhatRunsInTheProgram() {
        var use = PackageUse(by: [], place: .init(apps: []), work: [], renders: [], rows: [])
        #expect(UpdateAppsWords.open("blender", use) == "blender is open. Quit it first, then press Update again.")
        use.jobs = ["shot_1", "film"]
        #expect(UpdateAppsWords.open("blender", use) == "blender is open. Quit it first, then press Update again.\nshot_1 is running now\nfilm is running now")
        use = PackageUse(by: [], place: .init(apps: []), work: [], renders: [], rows: [])
        use.holdsSession = true
        #expect(UpdateAppsWords.open("ghostty", use) == "ghostty is open. Quit it first, then press Update again. A Claude Code session runs in it.")
    }
}
