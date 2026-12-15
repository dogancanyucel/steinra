import Foundation
import Testing
@testable import PulseCore

@Suite struct DiskCleanTests {
    let home = "/Users/x"
    var dd: String { home + "/Library/Developer/Xcode/DerivedData" }
    let noFinished: (String) -> Bool = { _ in false }

    private func removable(_ path: String, finished: Set<String> = [], links: [String: String] = [:]) -> Bool {
        DiskRules.isRemovable(path, home: home, hasFinishedFile: { finished.contains($0) },
                              resolve: { p in links.first { p == $0.key || p.hasPrefix($0.key + "/") }
                                  .map { $0.value + p.dropFirst($0.key.count) } ?? p })
    }

    // MARK: the path guard

    @Test func aChildOfACategoryRootIsRemovableButNeverTheRootItself() {
        #expect(removable(dd + "/Pulse-abcdefghijklmnopqrstuvwxyzab"))
        #expect(removable(home + "/Library/Developer/Xcode/Archives/2026-10-10/Turquoise-1.0.13.xcarchive"))
        #expect(!removable(dd))
        #expect(!removable(dd + "/"))
        #expect(!removable(dd + "//"))
    }

    @Test func pathsOutsideTheRootsOrWrittenToEscapeThemAreRefused() {
        #expect(!removable(home + "/Documents/thesis"))
        #expect(!removable(dd + "X/foo"), "a sibling whose name only starts like a root")
        #expect(!removable(dd + "/../../../../Documents"))
        #expect(!removable(dd + "/./foo"))
        #expect(!removable("Library/Developer/Xcode/DerivedData/foo"), "relative path")
        #expect(!removable("/"))
        #expect(!removable(home))
        #expect(!removable(home + "/.Trash/foo"), "the Trash is emptied by its own step, never through the cache guard")
    }

    @Test func aSymlinkInsideARootThatPointsOutIsRefused() {
        #expect(!removable(dd + "/evil", links: [dd + "/evil": home + "/Documents"]))
        #expect(!removable(dd + "/evil", links: [dd + "/evil": home + "/Desktop/Projects/Foo"]))
        // A root that is itself a link (a cache moved to another disk) keeps its children removable.
        #expect(removable(dd + "/Pulse-a", links: [dd: "/Volumes/Big/DerivedData"]))
    }

    /// T129: a crash folder under an engine version's `Saved/Crashes` may go; the folder itself, the version's other
    /// folders and Unreal's own data beside them never.
    @Test func anUnrealCrashReportIsRemovableButNothingElseOfUnrealsData() {
        let unreal = home + "/Library/Application Support/Epic/UnrealEngine"
        #expect(removable(unreal + "/5.8/Saved/Crashes/CrashReport-UE-Sinew-pid-1341-E23B"))
        #expect(removable(unreal + "/5.5/Saved/Crashes/CrashReport-UE-History-pid-1-A"))
        #expect(!removable(unreal + "/5.8/Saved/Crashes"), "the crash folder itself")
        #expect(!removable(unreal + "/5.8/Saved/Config/MacEditor"), "the editor's settings")
        #expect(!removable(unreal + "/5.8/Saved"))
        #expect(!removable(unreal + "/5.8"))
        #expect(!removable(unreal + "/Editor/EditorLayout.json"))
        #expect(!removable(unreal + "/5.8/Saved/CrashesX/a"), "a sibling whose name only starts like the folder")
        #expect(!removable(unreal + "/5.8/Saved/Crashes/../Config"))
        #expect(!removable(unreal + "/5.8/Saved/Crashes/evil", links: [unreal + "/5.8/Saved/Crashes/evil": home + "/Documents"]))
        #expect(DiskRules.unrealCrashes(of: home + "/Library/Application Support/Epic/UnrealEngineX/5.8/Saved/Crashes/a",
                                        home: home) == nil)
    }

    @Test func aRenderFolderNeedsItsFinishedFileAndTwoLevelsUnderProjects() {
        let projects = home + "/Desktop/Projects"
        let shot = projects + "/Film/renders/shot1"
        #expect(removable(shot, finished: [shot]))
        #expect(!removable(shot), "no FINISHED file")
        #expect(removable(projects + "/Film/renders", finished: [projects + "/Film/renders"]))
        #expect(!removable(projects + "/Film", finished: [projects + "/Film"]), "the project folder itself")
        #expect(!removable(projects, finished: [projects]))
        #expect(!removable(projects + "/", finished: [projects + "/"]))
    }

    /// A link two levels down that leads back to a project folder would hand the whole project to the Trash.
    @Test func aRenderLinkThatLeadsBackToAProjectFolderIsRefused() {
        let projects = home + "/Desktop/Projects"
        let link = projects + "/Film/out"
        #expect(!removable(link, finished: [link], links: [link: projects + "/Game"]))
        #expect(!removable(link, finished: [link], links: [link: home + "/Documents/stuff"]))
    }

    @Test func emptyingTheTrashTouchesOnlyItsDirectChildren() {
        #expect(DiskRules.isTrashChild(home + "/.Trash/old.zip", home: home))
        #expect(DiskRules.isTrashChild(home + "/.Trash/Folder 1763000000", home: home))
        #expect(!DiskRules.isTrashChild(home + "/.Trash", home: home))
        #expect(!DiskRules.isTrashChild(home + "/.Trash/", home: home))
        #expect(!DiskRules.isTrashChild(home + "/.Trash/..", home: home))
        #expect(!DiskRules.isTrashChild(home + "/.Trash/a/b", home: home), "inside a trashed folder: the folder goes whole")
        #expect(!DiskRules.isTrashChild(home + "/.Trash//x", home: home))
        #expect(!DiskRules.isTrashChild(home + "/.TrashX/y", home: home))
        #expect(!DiskRules.isTrashChild("/Users/y/.Trash/z", home: home))
    }

    @Test func snapshotDatesMustHaveTmutilsExactShape() {
        #expect(DiskRules.isSnapshotDate("2026-11-12-010203"))
        for bad in ["2026-11-12", "2026-11-12-01020", "2026-11-12-0102034", "2026-1-12-010203", "2026-11-12-01O203",
                    "-2026-11-12-010203", "2026-11-12--010203", "２０２６-11-12-010203", ""] {
            #expect(!DiskRules.isSnapshotDate(bad), "\(bad)")
        }
    }

    // MARK: labels and default ticks

    @Test func derivedDataFoldersShowTheProjectName() {
        #expect(DiskRules.derivedDataName("Turquoise-aftmaatipfbbzrbjbdiahsafdszy") == "Turquoise")
        #expect(DiskRules.derivedDataName("Sinew_(Mac)-aalaitboxuiofpeevfojjbphqtjl") == "Sinew_(Mac)")
        #expect(DiskRules.derivedDataName("My-App-aalaitboxuiofpeevfojjbphqtjl") == "My-App")
        #expect(DiskRules.derivedDataName("ModuleCache.noindex") == "ModuleCache.noindex", "shared caches keep their name")
        #expect(DiskRules.derivedDataName("Pulse-short") == "Pulse-short", "no 28-letter hash, no trimming")
    }

    @Test func huggingFaceEntriesBecomeRepoNamesAndEverythingElseIsSkipped() {
        #expect(DiskRules.huggingFaceName("models--Qwen--Qwen2.5-0.5B-Instruct") == "Qwen/Qwen2.5-0.5B-Instruct")
        #expect(DiskRules.huggingFaceName("models--gpt2") == "gpt2")
        #expect(DiskRules.huggingFaceName("datasets--squad") == "squad")
        for other in ["blobs", "CACHEDIR.TAG", "version.txt", ".locks"] { #expect(DiskRules.huggingFaceName(other) == nil, "\(other)") }
    }

    @Test func aSharedHubFileGoesWithTheOnlyModelLinkingToIt() {
        let own = DiskRules.ownShared([
            "qwen": ["blobs/bb/w1", "blobs/aa/tok"],
            "gpt2": ["blobs/aa/tok"],
            "empty": [],
        ])
        #expect(own["qwen"] == ["blobs/bb/w1"], "the tokenizer gpt2 also links to stays")
        #expect(own["gpt2"] == [])
        #expect(own["empty"] == [])
    }

    @Test func trellisWeightsCarryAWarning() {
        #expect(DiskRules.huggingFaceWarning("microsoft/TRELLIS.2-image-large") != nil)
        #expect(DiskRules.huggingFaceWarning("gpt2") == nil)
    }

    @Test func snapshotDatesAreParsedAndJunkIsRefused() {
        let out = """
        Snapshots for disk /:
        com.apple.TimeMachine.2026-11-12-010203.local
          com.apple.TimeMachine.2026-11-13-020304.local
        com.apple.TimeMachine.2026-11-13; rm -rf ~.local
        com.apple.os.update-ABCDEF
        """
        #expect(DiskRules.snapshotDates(out) == ["2026-11-12-010203", "2026-11-13-020304"])
        #expect(DiskRules.snapshotDates("Snapshots for disk /:\n").isEmpty)
    }

    @Test func simulatorsAreReadWithReadableRuntimesAndTheirBootState() throws {
        let json = """
        {"devices": {
          "com.apple.CoreSimulator.SimRuntime.iOS-18-2": [
            {"udid": "11111111-1111-1111-1111-111111111111", "name": "iPhone 16", "isAvailable": true, "dataPath": "/d/1",
             "state": "Booted"},
            {"udid": "not-a-uuid", "name": "Broken", "isAvailable": true}],
          "com.apple.CoreSimulator.SimRuntime.watchOS-11-0": [
            {"udid": "22222222-2222-2222-2222-222222222222", "name": "Watch", "isAvailable": false, "dataPath": "/d/2",
             "lastBootedAt": "2026-01-01T00:00:00Z"}]
        }}
        """
        let s = DiskRules.simulators(json: Data(json.utf8))
        #expect(s.map(\.udid) == ["11111111-1111-1111-1111-111111111111", "22222222-2222-2222-2222-222222222222"])
        #expect(s.map(\.runtime) == ["iOS 18.2", "watchOS 11.0"])
        #expect(s.map(\.booted) == [true, false])
        #expect(s.map(\.available) == [true, false])
        #expect(DiskRules.simulators(json: Data("nonsense".utf8)).isEmpty)
    }

    /// After a removal the touched categories are scanned again: what the owner unticked stays unticked.
    @Test func aRescanKeepsTheOwnersTicksAndDefaultsOnlyNewItems() {
        func item(_ t: String, _ ticked: Bool) -> DiskItem {
            DiskItem(category: .derivedData, target: t, label: .plain(t), paths: [t], bytes: 1, ticked: ticked)
        }
        let before: Set<String> = ["derivedData:/kept", "derivedData:/unticked", "derivedData:/gone"]
        let ticked: Set<String> = ["derivedData:/kept", "npm:/other"]
        let g = DiskGroup(category: .derivedData, items: [item("/kept", true), item("/unticked", true), item("/new", true)])
        #expect(DiskRules.ticks(ticked, rescanned: g, seenBefore: before) == ["derivedData:/kept", "derivedData:/new", "npm:/other"])
    }

    /// A category that could not be read has an unknown size — never 0, which the weekly record would compare.
    @Test func anUnreadCategoryHasNoSizeAndAnEmptyOneHasZero() {
        for note in [DiskNote.trashPrivate, .simulatorsUnread, .snapshotsUnread] {
            #expect(DiskGroup(category: .trash, items: [], note: note).bytes == nil, "\(note)")
        }
        for note in [DiskNote.trashEmpty, .nothingCached, .noSimulators, .noSnapshots] {
            #expect(DiskGroup(category: .trash, items: [], note: note).bytes == 0, "\(note)")
        }
        let one = DiskItem(category: .pip, target: "/p", label: "p", paths: ["/p"], bytes: 5, ticked: true)
        #expect(DiskGroup(category: .pip, items: [one]).bytes == 5)
    }

    // MARK: categories

    @Test func theRebuiltCachesAreTheWeeklyIdeasAndOnlyNonTrashOnesArePermanent() {
        #expect(Set(DiskCategory.allCases.filter(\.isRebuiltCache)) == [.derivedData, .pip, .npm, .homebrew, .appCaches])
        #expect(Set(DiskCategory.allCases.filter(\.permanent)) == [.simulators, .androidEmulators, .snapshots, .trash])
    }

    @Test func noCategoryRootSitsInsideProjectsOrTheTrash() {
        for root in DiskRules.roots(home: home) {
            #expect(!root.hasPrefix(home + "/Desktop/Projects"), "\(root)")
            #expect(!root.hasPrefix(home + "/.Trash"), "\(root)")
            // The Launcher's vault is the one root outside home: Epic keeps it in /Users/Shared (T134, owner 2026-12-15).
            #expect(root.hasPrefix(home + "/") || root == DiskRules.epicVaultCache, "\(root)")
        }
        #expect(DiskRules.epicVaultCache.hasPrefix("/Users/Shared/UnrealEngine/"))
    }

    // MARK: the empty archive date folder (T17)

    @Test func anArchiveDateFolderIsOfferedOnlyOnceNothingButDSStoreIsLeft() {
        let day = home + "/Library/Developer/Xcode/Archives/2026-10-22"
        #expect(DiskRules.emptiedArchiveDay(of: day + "/A.xcarchive", home: home, left: []) == day)
        #expect(DiskRules.emptiedArchiveDay(of: day + "/A.xcarchive", home: home, left: [day + "/.DS_Store"]) == day)
        #expect(DiskRules.emptiedArchiveDay(of: day + "/A.xcarchive", home: home, left: [day + "/B.xcarchive"]) == nil)
    }

    @Test func onlyADateFolderDirectlyUnderArchivesIsEverOffered() {
        let archives = home + "/Library/Developer/Xcode/Archives"
        #expect(DiskRules.emptiedArchiveDay(of: archives + "/A.xcarchive", home: home, left: []) == nil, "never Archives itself")
        #expect(DiskRules.emptiedArchiveDay(of: archives + "/2026-10-22/x/A.xcarchive", home: home, left: []) == nil)
        #expect(DiskRules.emptiedArchiveDay(of: dd + "/Pulse-abc/A.xcarchive", home: home, left: []) == nil)
        #expect(DiskRules.emptiedArchiveDay(of: archives + "X/2026-10-22/A.xcarchive", home: home, left: []) == nil)
    }

    /// T134: from `simctl runtime list -j`, the deletable, ready runtimes older than their own platform's newest; the
    /// newest (two builds of one version included) and one Xcode will not delete are never offered.
    @Test func onlyOlderDeletableRuntimesAreOffered() throws {
        func rt(_ id: String, _ rid: String, _ platform: String, _ version: String, deletable: Bool = true,
                used: String = "2026-11-21T21:27:34Z") -> String {
            """
            "\(id)": {"identifier": "\(id)", "runtimeIdentifier": "com.apple.CoreSimulator.SimRuntime.\(rid)",
            "platformIdentifier": "com.apple.platform.\(platform)", "version": "\(version)", "state": "Ready",
            "deletable": \(deletable), "sizeBytes": 8494282293, "lastUsedAt": "\(used)"}
            """
        }
        let ids = (1...6).map { String(format: "00000000-0000-0000-0000-%012d", $0) }
        let json = "{" + [rt(ids[0], "iOS-26-5", "iphonesimulator", "26.5"), rt(ids[1], "iOS-27-2", "iphonesimulator", "27.2"),
                          rt(ids[2], "iOS-27-2", "iphonesimulator", "27.2"), rt(ids[3], "iOS-27-0", "iphonesimulator", "27.0", deletable: false),
                          rt(ids[4], "watchOS-26-5", "watchsimulator", "26.5"), rt(ids[5], "watchOS-27-2", "watchsimulator", "27.2")]
            .joined(separator: ",") + "}"
        let old = DiskRules.oldRuntimes(json: Data(json.utf8))
        #expect(old.map(\.name) == ["iOS 26.5", "watchOS 26.5"])
        #expect(old.first?.bytes == 8_494_282_293)
        #expect(old.first?.lastUsed == ISO8601DateFormatter().date(from: "2026-11-21T21:27:34Z"))
        #expect(DiskRules.oldRuntimes(json: Data("nonsense".utf8)).isEmpty)
    }

    /// T134: Zen's store and the vault come unticked out of every scan, even when unused for months; other rows keep
    /// their own tick.
    @Test func zenAndTheVaultAreNeverTickedByAScan() {
        let zen = DiskRules.unrealZen(home: home)
        let group = DiskGroup(category: .appCaches, items: [
            DiskItem(category: .appCaches, target: zen, label: "zen", paths: [zen + "/cas"], bytes: 1, ticked: true),
            DiskItem(category: .appCaches, target: DiskRules.epicVaultCache, label: "vault", paths: [], bytes: 1, ticked: true),
            DiskItem(category: .appCaches, target: home + "/Library/Caches/org.blenderfoundation.blender", label: "b", paths: [], bytes: 1, ticked: true)])
        #expect(DiskRules.untickAskedFirst(group, home: home).items.map(\.ticked) == [false, false, true])
    }
}
