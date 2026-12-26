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

    /// T196: /Users/Shared is every account's. The Launcher's vault there, made a link to the owner's Documents by another
    /// one, passed as a cache whose children may go.
    @Test func theSharedVaultMadeALinkIsNoCache() {
        let vault = DiskRules.epicVaultCache
        #expect(removable(vault + "/PackA"))
        #expect(!removable(vault + "/taxes", links: [vault: home + "/Documents"]))
        #expect(removable(dd + "/App-x", links: [dd: "/Volumes/Ext/DerivedData"]), "the owner's own cache may live on another disk")
    }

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
        let s = try #require(DiskRules.simulators(json: Data(json.utf8)))
        #expect(s.map(\.udid) == ["11111111-1111-1111-1111-111111111111", "22222222-2222-2222-2222-222222222222"])
        #expect(s.map(\.runtime) == ["iOS 18.2", "watchOS 11.0"])
        #expect(s.map(\.booted) == [true, false])
        #expect(s.map(\.available) == [true, false])
        #expect(s.map(\.runtimeID) == ["com.apple.CoreSimulator.SimRuntime.iOS-18-2", "com.apple.CoreSimulator.SimRuntime.watchOS-11-0"])
        #expect(DiskRules.simulators(json: Data("nonsense".utf8)) == nil, "not read is not none")
        #expect(DiskRules.simulators(json: Data(#"{"devices":{}}"#.utf8)) == [])
        let runtimes = #"{"A":{"runtimeIdentifier":"com.apple.CoreSimulator.SimRuntime.iOS-18-2","state":"Verifying"},"B":{"state":"Ready"}}"#
        #expect(DiskRules.runtimeIDs(json: Data(runtimes.utf8)) == ["com.apple.CoreSimulator.SimRuntime.iOS-18-2"] && DiskRules.runtimeIDs(json: Data("x".utf8)) == nil)
    }

    /// After a removal the touched categories are scanned again: what the owner unticked stays unticked.
    @Test func aRescanKeepsTheOwnersTicksAndDefaultsOnlyNewItems() {
        let before = Self.group([("/kept", true), ("/unticked", true), ("/gone", true)])
        let ticked: Set<String> = ["derivedData:/kept", "derivedData:/gone", "npm:/other"]
        let g = Self.group([("/kept", true), ("/unticked", true), ("/new", true)])
        #expect(DiskRules.ticks(ticked, rescanned: g, before: before) == ["derivedData:/kept", "derivedData:/new", "npm:/other"])
        #expect(DiskRules.ticks([], rescanned: g, before: nil) == Set(g.items.map(\.id)), "a first scan takes the defaults")
    }
    static func group(_ rows: [(String, Bool)], _ c: DiskCategory = .derivedData, note: DiskNote? = nil) -> DiskGroup {
        DiskGroup(category: c, items: rows.map { DiskItem(category: c, target: $0.0, label: .plain($0.0), paths: [$0.0], bytes: 1, ticked: $0.1) }, note: note)
    }

    /// T206: a tick the scan had set stayed when the next scan said In use; a category unread once gave back the ticks he had
    /// taken off; and the Trash's tick stayed while it filled with what had just been moved there, for the next press to erase.
    @Test func aTickTheScanSetGoesWhenTheScanTakesItBack() {
        let old = Self.group([("/his", false), ("/default", true)])
        let now = Self.group([("/his", false), ("/default", false)])
        #expect(DiskRules.ticks(["derivedData:/his", "derivedData:/default"], rescanned: now, before: old) == ["derivedData:/his"])
        // Unread once: nothing is known of his ticks and unticks until it is read again.
        let unread = Self.group([], note: .folderUnread), his: Set<String> = ["derivedData:/his"]
        #expect(DiskRules.ticks(his, rescanned: unread, before: old) == his)
        #expect(DiskRules.ticks(his, rescanned: old, before: old) == his, "what he had unticked stays so")
        var trash = Self.group([("/t", false)], .trash), again = trash
        trash.items[0].numbers = [1]; again.items[0].numbers = [1]
        #expect(DiskRules.ticks(["trash:/t"], rescanned: again, before: trash) == ["trash:/t"])
        again.items[0].numbers = [2]
        #expect(DiskRules.ticks(["trash:/t"], rescanned: again, before: trash).isEmpty, "other things under the same names")
        again.items[0].paths = ["/t", "/moved"]
        #expect(DiskRules.ticks(["trash:/t"], rescanned: again, before: trash).isEmpty)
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
        #expect(Set(DiskCategory.allCases.filter(\.permanent)) == [.simulators, .androidEmulators, .crashSymbols, .snapshots, .trash])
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

    /// T197: a second watchOS 27.0 of the same build, "Unusable", held 3.8 GB no page named. It is offered beside its working
    /// copy; alone at the newest version it stays (it may be the one Xcode puts right), and so does any other state.
    @Test func aBrokenCopyOfARuntimeIsOfferedBesideItsWorkingOne() throws {
        func rt(_ n: Int, _ rid: String, _ version: String, build: String, state: String) -> String {
            let id = String(format: "00000000-0000-0000-0000-%012d", n)
            return """
            "\(id)": {"identifier": "\(id)", "runtimeIdentifier": "com.apple.CoreSimulator.SimRuntime.\(rid)", "build": "\(build)",
            "platformIdentifier": "com.apple.platform.watchsimulator", "version": "\(version)", "state": "\(state)",
            "deletable": true, "sizeBytes": 3814435665}
            """
        }
        func offered(_ rows: [String]) -> [DiskRules.SimRuntime] { DiskRules.oldRuntimes(json: Data(("{" + rows.joined(separator: ",") + "}").utf8)) }
        let ready = rt(1, "watchOS-27-0", "27.0", build: "24R362", state: "Ready")
        let twin = offered([ready, rt(2, "watchOS-27-0", "27.0", build: "24R362", state: "Unusable")])
        #expect(twin.map(\.id) == ["00000000-0000-0000-0000-000000000002"] && twin.first?.isBroken == true && twin.first?.bytes == 3_814_435_665)
        #expect(offered([ready, rt(2, "watchOS-27-2", "27.2", build: "24S118", state: "Unusable")]).isEmpty,
                "the newest, with no working copy: neither it nor the older one that works")
        #expect(offered([ready, rt(2, "watchOS-26-5", "26.5", build: "23T570", state: "Unusable")]).map(\.isBroken) == [true], "an old one goes as any old one")
        for state in ["Downloading", "Verifying", "Unknown"] {
            #expect(offered([ready, rt(2, "watchOS-27-0", "27.0", build: "24R362", state: state)]).isEmpty, "\(state)")
        }
    }

    @Test func aRuntimeOfOneDeviceNamesItsModel() {
        #expect(DiskRules.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4") == "iOS 27.2 (iPhone19,4)")
        #expect(DiskRules.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-18-2") == "iOS 18.2")
        #expect(DiskRules.runtimeName("com.apple.CoreSimulator.SimRuntime.visionOS") == "visionOS")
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

    /// T310: one that starts or shuts down writes to its folder too.
    @Test func aSimulatorThatStartsOrShutsDownIsNotShutDown() throws {
        func booted(_ state: String) throws -> Bool? {
            let json = #"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-2":[{"udid":"169D5469-E019-4C3A-BF88-A6AF70ECF74C","name":"iPhone","state":"\#(state)"}]}}"#
            return try #require(DiskRules.simulators(json: Data(json.utf8))).first?.booted
        }
        #expect(try ["Booted", "Booting", "Shutting Down"].allSatisfy { try booted($0) == true } && (try booted("Shutdown")) == false && (try booted("Creating")) == false)
    }
}
