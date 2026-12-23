import Foundation
import Testing
@testable import PulseCore

/// T211: what the Mac's second scan found, as Windows had it too - the rules; the disk's side is `MacScanProbeTests`.
@Suite struct MacScanRulesTests {
    let home = "C:\\Users\\me", local = "C:\\Users\\me\\AppData\\Local"

    /// Two versions of one program, as `RunningPrograms.summed` gives them: one name, two places.
    var editors: WinProgram {
        var p = WinProgram(name: "launcher.exe", path: "C:\\A\\launcher.exe", pids: [1, 2, 3], bytes: 60, hasWindow: true, isForeground: false)
        p.starts = [1: 10, 2: 20, 3: 30]
        p.each = [1: .init(path: "C:\\A\\launcher.exe", bytes: 10, hasWindow: false), 2: .init(path: "D:\\B\\Launcher.exe", bytes: 20, hasWindow: true),
                  3: .init(path: "", bytes: 30, hasWindow: false)]
        return p
    }

    @Test func aQuitFoundByAPlaceReachesOnlyTheProcessesThere() throws {
        #expect(editors.places == ["C:\\A\\launcher.exe", "D:\\B\\Launcher.exe"])
        let b = try #require(editors.part { $0.lowercased() == "d:\\b\\launcher.exe" })
        #expect(b.pids == [2] && b.path == "D:\\B\\Launcher.exe" && b.bytes == 20 && b.hasWindow && b.starts == [2: 20] && b.others == [1, 3])
        let a = try #require(editors.part { $0.hasPrefix("C:\\A") })
        #expect(a.pids == [1] && !a.hasWindow, "no window of its own: no Quit")
        #expect(editors.part { $0.hasPrefix("E:") } == nil)
        // The same through each page's own match.
        let entry = WinStartupItem(source: .userRun, key: "B", name: "B", command: "D:\\B\\launcher.exe", program: "D:\\B\\launcher.exe", state: .on, fileFound: true)
        #expect(WinStartup.running(entry, among: [editors], windowsFolder: "C:\\WINDOWS")?.pids == [2])
        #expect(WinApps.running(in: "D:\\B", [editors], othersInside: []).map(\.pids) == [[2]])
        #expect(WinApps.running(in: "D:\\B", [editors], othersInside: ["d:\\b"]).isEmpty)
    }

    /// The other version still running is not this one come back.
    @Test func theOthersOfItsNameDoNotAnswerForIt() throws {
        let b = try #require(editors.part { $0.hasPrefix("D:") })
        func now(_ pids: [UInt32]) -> [UInt32] {
            WinFreeUp.runningNow(b, in: [WinProgram(name: "Launcher.exe", path: "x", pids: pids, bytes: 0, hasWindow: false, isForeground: false)])
        }
        #expect(WinFreeUp.outcome(asked: b.pids, runningNow: now([1, 3])) == .gone)
        #expect(WinFreeUp.outcome(asked: b.pids, runningNow: now([1, 2, 3])) == .stillOpen)
        #expect(WinFreeUp.outcome(asked: b.pids, runningNow: now([1, 3, 9])) == .cameBack)
        #expect(WinFreeUp.runningNow(b, in: []).isEmpty)
    }

    /// Free up memory is only ever seen with Steinra in front: the program under it is the one in use.
    @Test func behindSteinraTheProgramBelowIsTheOneInUse() {
        let below: [(pid: UInt32, onScreen: Bool, onTop: Bool)] = [(7, true, false), (4, false, false), (5, true, false), (6, true, false)]
        #expect(WinFreeUp.inUse(7, own: 7, below: below) == [5], "4 is minimized")
        #expect(WinFreeUp.inUse(6, own: 7, below: below) == [6])
        #expect(WinFreeUp.inUse(7, own: 7, below: [(7, true, false)]).isEmpty)
        // T223: a video that stays on top is listed before the program he came from; and nobody is in front while the focus changes hands.
        #expect(WinFreeUp.inUse(7, own: 7, below: [(9, true, true), (8, false, true)] + below) == [9, 5])
        #expect(WinFreeUp.inUse(nil, own: 7, below: below) == [5])
    }

    @Test func aTickTheScanSetGoesWhenItWouldNotSetItAndTheBinsWithItsContents() {
        func row(_ name: String, _ ticked: Bool) -> WinDiskItem { WinDiskItem(category: .devCaches, label: .plain(name), paths: ["C:/" + name], bytes: 1, ticked: ticked) }
        func bin(_ n: Int, _ bytes: UInt64) -> WinDiskItem { WinDiskItem(category: .recycleBin, label: .trashEntries(n), paths: [], bytes: bytes, ticked: false) }
        func after(_ ticked: Set<String>, _ before: [WinDiskItem], _ now: [WinDiskItem]) -> Set<String> {
            WinDiskRules.ticks(ticked, rescanned: WinDiskGroup(category: .devCaches, items: now), seen: Dictionary(uniqueKeysWithValues: before.map { ($0.tickKey, $0) }))
        }
        let a = row("a", true).tickKey, trash = bin(1, 1).tickKey
        #expect(after([], [], [row("a", true), row("b", false)]) == [a], "a new row takes the scan's")
        #expect(after([a], [row("a", true)], [row("a", false)]) == [], "in use by now")
        #expect(after([a], [row("a", false)], [row("a", false)]) == [a], "his own tick stays")
        #expect(after([], [row("a", true)], [row("a", true)]) == [], "his untick stays")
        #expect(after([trash], [bin(3, 90)], [bin(3, 90)]) == [trash])
        #expect(after([trash], [bin(3, 90)], [bin(4, 95)]) == [], "it holds what was just moved there")
        #expect(after([trash], [bin(3, 90)], [bin(3, 95)]) == [])
    }

    @Test func aFolderInsideAListedOneIsNotAddedNorOneAroundIt() {
        let places = WinOwnFolders.Places(home: home, systemDrive: "C:", offered: [])
        func why(_ path: String, _ saved: [String]) -> OwnFolderRefusal? { WinOwnFolders.refusal(path, real: path, places: places, saved: saved, holdsProject: { _ in false }) }
        #expect(why("D:\\Renders\\Old", ["d:\\renders"]) == .alreadyOffered)
        #expect(why("D:\\Renders", ["D:\\renders\\old"]) == .alreadyOffered)
        #expect(why("D:\\Renders 2", ["D:\\Renders"]) == nil)
    }

    /// LM Studio and GPT4All load a model into themselves: no argument names it.
    @Test func aModelsOwnAppHoldsItWhileItRuns() {
        func holder(_ app: AIModelApp, _ path: String) -> String? {
            WinAIModels.holder(AIModels.Model(app: app, name: "m", target: "C:\\m", files: ["C:\\m"], paths: ["C:\\m"]), processes: [AIModels.RunningCommand(path: path, args: [])])
        }
        #expect(holder(.lmStudio, local + "\\Programs\\LM Studio\\LM Studio.exe") == AIModelApp.lmStudio.name)
        #expect(holder(.gpt4All, home + "\\gpt4all\\bin\\chat.exe") == AIModelApp.gpt4All.name)
        #expect(holder(.gpt4All, "C:\\Other\\chat.exe") == nil && holder(.lmStudio, home + "\\gpt4all\\bin\\chat.exe") == nil)
        #expect(holder(.ollama, local + "\\Programs\\Ollama\\ollama app.exe") == nil, "Ollama's own server says by an argument what it has loaded")
    }

    @Test func aModelIsWholeOnlyWhileNobodyElseNamesItsFiles() {
        func model(_ name: String, _ paths: [String], files: [String] = []) -> AIModels.Model { AIModels.Model(app: .ollama, name: name, target: paths[0], files: files, paths: paths) }
        let row = ["s\\manifests\\gemma4\\26b", "s\\blobs\\1"]
        func whole(_ now: [AIModels.Model], unread: Bool = false) -> Bool { WinAIModels.isStillWhole(paths: row, now: now, unread: unread) }
        #expect(whole([model("gemma4", row), model("other", ["s\\manifests\\o", "s\\blobs\\2"])]))
        #expect(!whole([model("gemma4, mine", row + ["s\\manifests\\mine\\latest"])]), "copied: one more manifest on the same weights")
        #expect(!whole([model("gemma4", [row[0]], files: [row[1]]), model("other", ["s\\manifests\\o"], files: [row[1]])]), "its weights are another's too by now")
        #expect(!whole([model("other", ["s\\manifests\\o"], files: [row[1]])]), "its weights are another's too")
        #expect(whole([model("other", ["s\\manifests\\o", "s\\blobs\\2"])]), "removed in Ollama itself since: what is left of it may go")
        #expect(whole([model("gemma4", row + ["s\\blobs\\3"])]), "the ticked model it shared a file with has just gone (T213)")
        #expect(!whole([], unread: true) && whole([model("gemma4", row)], unread: true))
    }

    @Test func theProjectsAnEditorOpenedLastAreReadAsWindowsWritesThem() {
        let ini = "[/Script/UnrealEd.EditorSettings]\r\nRecentlyOpenedProjectFiles=(ProjectName=\"C:/Projects/sinew/Sinew/Sinew.uproject\",LastOpenTime=2026.10.18-07.58.55)\r\n"
            + "RecentlyOpenedProjectFiles=(ProjectName=\"../../Relative.uproject\",LastOpenTime=x)\r\nOther=(ProjectName=\"C:/x/y.uproject\")\r\n"
        #expect(WinDiskRules.recentProjects(editorSettings: ini) == ["C:\\Projects\\sinew\\Sinew\\Sinew.uproject"])
        #expect(DiskRules.recentProjects(editorSettings: ini).isEmpty, "no path of the Mac's")
        let away = "RecentlyOpenedProjectFiles=(ProjectName=\"//nas/games/A.uproject\",LastOpenTime=x)\n"
        #expect(WinDiskRules.recentProjects(editorSettings: away) == ["\\\\nas\\games\\A.uproject"], "left out, its engine read as used by none (T213)")
        #expect(WinDiskRules.isOutOfReach("\\\\nas\\games\\A.uproject") { _ in true })
        #expect(WinDiskRules.isOutOfReach("E:\\x\\A.uproject") { $0 != "E:\\" } && !WinDiskRules.isOutOfReach("E:\\x\\A.uproject") { $0 == "E:\\" })
    }

    @Test func aLargeFileInOneOfHisFoldersLeavesTheList() {
        func file(_ path: String) -> WinDiskItem { WinDiskItem(category: .largeFiles, label: .plain(path), paths: [path], bytes: 1, ticked: false) }
        let listed = [file("D:\\Films\\a.mkv"), file("D:\\Films2\\b.mkv"), file("C:\\x\\c.iso")]
        #expect(WinDiskRules.outside(["d:\\films"], listed) == [listed[1], listed[2]])
        #expect(WinDiskRules.outside(["D:\\"], listed) == [listed[2]], "a whole drive as the picker gives it")
        #expect(WinDiskRules.outside([], listed) == listed)
    }

    /// A tick the scan had set on a leftover stayed after the scan called the same group "Check first".
    @Test func aLeftoversTickTheScanSetGoesWhenItWouldNotSetItAnyMore() {
        func group(_ name: String, _ reason: WinGoneGroup.Reason) -> WinGoneGroup { WinGoneGroup(name: name, pieces: [], reason: reason) }
        let before = [group("Gone", .nothingOwns), group("Back", .nothingOwns), group("His", .holdsPrograms), group("Runs", .holdsPrograms), group("Off", .nothingOwns)]
        let id = { (name: String) in WinGoneRules.normalized(name) }
        let first = WinGoneGroup.ticks([], seen: [], before: [], now: before)
        #expect(first == [id("Gone"), id("Back"), id("Off")])
        let his = first.union([id("His"), id("Runs")]).subtracting([id("Off")])
        let now = [group("Gone", .nothingOwns), group("Back", .recentlyWritten(days: 1)), group("His", .holdsPrograms), group("Runs", .running(["x"])),
                   group("Off", .nothingOwns), group("New", .nothingOwns), group("New check", .holdsSaves)]
        #expect(WinGoneGroup.ticks(his, seen: Set(before.map(\.id)), before: before, now: now) == [id("Gone"), id("His"), id("New")])
    }

    /// Local History lies beside the IDEs' caches here too: no section's root holds it, and as a leftover it starts unticked.
    @Test func localHistoryIsNeverACacheNorTickedAsALeftover() {
        for p in [local + "\\JetBrains\\PyCharm2026.2\\LocalHistory\\changes.storageData", local + "\\Google\\AndroidStudio2026.1.3\\LocalHistory"] {
            #expect(!WinDiskRules.isRemovable(p, resolved: p, local: local, home: home), "\(p)")
        }
        let old = Date(timeIntervalSinceNow: -90 * 86_400)
        let found = WinGoneFound(piece: WinGonePiece(kind: .folder, path: local + "\\JetBrains"), lastWritten: old, holdsHistory: true)
        #expect(WinGoneRules.reason([found], vendor: nil, now: Date()) == .holdsHistory)
        #expect(WinGoneGroup(name: "JetBrains", pieces: [found], reason: .holdsHistory).section == .check)
    }
}
