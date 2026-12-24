import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseProbes

/// T204: a new copy takes the old one's place in one step, and the old one comes back when it does not run. Every app here is a
/// folder of the test's own.
@Suite struct UpdateInstallTests {
    let folder = TestFolder("update-install")
    var app: URL { folder.url.appendingPathComponent("Applications/Steinra.app") }
    var work: URL { folder.url.appendingPathComponent("update") }

    init() throws {
        try Self.makeApp(app, version: "0.1.5")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    static func makeApp(_ app: URL, version: String, id: String = ThisApp.bundleID, least: String = "15.0") throws {
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        let info: NSDictionary = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "LSMinimumSystemVersion": least]
        try info.write(to: app.appendingPathComponent("Contents/Info.plist"))
        try Data(version.utf8).write(to: app.appendingPathComponent("Contents/MacOS/Steinra"))
    }
    func version(_ app: URL) -> String? { (NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")))?["CFBundleShortVersionString"] as? String }
    /// Everything in the folder the app stands in: nothing of an update may stay there.
    func beside() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: app.deletingLastPathComponent().path).sorted() }

    // MARK: the exchange

    /// Runs the swap and tells what was asked of the Mac, with the version in place at that moment.
    /// - genuine: whether a copy is the maker's; it may change the disk, as another program could at that moment.
    func swap(closed: Bool = true, closedLate: Bool = false, runs: Bool = true, arguments: [String] = [], genuine: @escaping (URL) -> Bool = { _ in true },
              meanwhile: @escaping () -> Void = {}) -> (UpdateInstall.Outcome, [String]) {
        var asked: [String] = []
        let outcome = UpdateInstall.swap(app, opening: arguments, .init(
            closed: { asked.append("closed"); return closed }, closedLate: { closedLate }, genuine: { _ in genuine },
            open: { asked.append("open " + (self.version($0) ?? "nothing") + $1.map { " " + $0 }.joined()) },
            runs: { asked.append("runs"); meanwhile(); return runs }, end: { asked.append("end " + (self.version($0) ?? "nothing")) }))
        return (outcome, asked)
    }
    var copy: URL { UpdateInstall.other(beside: app) }
    let mine = NewVersion.Number("0.1.5")!
    func replace(_ app: URL, _ version: String) {
        try? FileManager.default.removeItem(at: app)
        try? Self.makeApp(app, version: version)
    }
    func putNewCopyBeside() throws { try Self.makeApp(copy, version: "0.1.6") }

    /// A cleaner or a damaged disk took the new copy's Info.plist during its trial: it counted as a copy he had put there, and the good old one was thrown away (T233).
    @Test func aNewCopyThatCannotBeReadIsExchangedBack() throws {
        try putNewCopyBeside()
        let back = swap(runs: false, meanwhile: { try? FileManager.default.removeItem(at: self.app.appendingPathComponent("Contents/Info.plist")) })
        #expect(back.0 == .wentBack && version(app) == "0.1.5")
        #expect(try beside() == ["Steinra.app"])
    }

    @Test func theNewCopyTakesThePlaceAndTheOldOneGoesOnceItRuns() throws {
        try putNewCopyBeside()
        #expect(swap(arguments: ["--open", "settings"]) == (.updated, ["closed", "open 0.1.6 --open settings", "runs"]))
        #expect(try beside() == ["Steinra.app"] && version(app) == "0.1.6")
    }

    @Test func aCopyThatDoesNotRunMakesWayForTheOldOne() throws {
        try putNewCopyBeside()
        #expect(swap(runs: false, arguments: ["--no-dock"]) == (.wentBack, ["closed", "open 0.1.6 --no-dock", "runs", "end 0.1.6", "open 0.1.5 --no-dock --update-went-back 0.1.6"]))
        #expect(try beside() == ["Steinra.app"] && version(app) == "0.1.5")
    }

    /// T224: Steinra closed for the helper a second after it had given up, and nobody opened it again.
    @Test func oneThatClosesTooLateIsOpenedAsItWas() throws {
        try putNewCopyBeside()
        #expect(swap(closed: false, closedLate: true, arguments: ["--no-dock"]) == (.stillOpen, ["closed", "open 0.1.5 --no-dock"]))
        #expect(try beside() == ["Steinra.app"] && version(app) == "0.1.5")
    }

    /// T224: he put a newer one there himself while the new copy was on trial: it was exchanged for the old one and thrown away.
    @Test func aCopyHePutThereMeanwhileStays() throws {
        try putNewCopyBeside()
        #expect(swap(runs: false, meanwhile: { self.replace(self.app, "0.1.7") }) == (.notSwapped, ["closed", "open 0.1.6", "runs", "end 0.1.7", "open 0.1.7"]))
        #expect(try beside() == ["Steinra.app"] && version(app) == "0.1.7")
    }

    @Test func nothingIsExchangedWhileSteinraIsOpenOrForAnotherMakersCopy() throws {
        try putNewCopyBeside()
        #expect(swap(closed: false) == (.stillOpen, ["closed"]))
        #expect(try beside() == ["Steinra.app"] && version(app) == "0.1.5")
        try putNewCopyBeside()
        #expect(swap(genuine: { self.version($0) == "0.1.5" }) == (.notSwapped, ["closed", "open 0.1.5 --update-went-back 0.1.6"]), "closed for it, so it is opened again")
        #expect(try beside() == ["Steinra.app"] && version(app) == "0.1.5")
        #expect(swap() == (.notSwapped, ["closed", "open 0.1.5 --update-went-back"]), "no new copy there")
        #expect(version(app) == "0.1.5")
    }

    /// Steinra could be used to put an old version back, with the faults it had: macOS lets no other program change an app in its place.
    @Test func anOlderVersionIsNeverPutInPlace() throws {
        for version in ["0.1.4", "0.1.5"] {
            replace(copy, version)
            #expect(swap() == (.notSwapped, ["closed", "open 0.1.5 --update-went-back \(version)"]), "\(version)")
        }
        // The old copy is changed for an older one while the new one is on trial, and the new one is ended.
        try putNewCopyBeside()
        #expect(swap(runs: false, meanwhile: { self.replace(self.copy, "0.1.3") }) == (.notSwapped, ["closed", "open 0.1.6", "runs", "end 0.1.6", "open 0.1.6 --update-went-back 0.1.6"]))
        #expect(version(app) == "0.1.6" && version(copy) == "0.1.3", "nothing is thrown away while the old copy is not back")
    }

    /// Another program of the user's changes the copy after it was checked, in the moment before it is put in place.
    @Test func aCopyChangedAfterItsCheckIsTakenOutAgain() throws {
        let mark = "Contents/MacOS/Steinra"
        func isMakers(_ app: URL) -> Bool { (try? String(contentsOf: app.appendingPathComponent(mark), encoding: .utf8)) != "bad" }
        var changed = false
        let result = { (runs: Bool) in
            self.swap(runs: runs, genuine: { here in
                let genuine = isMakers(here)
                if here == self.copy, !changed {
                    changed = true
                    try? Data("bad".utf8).write(to: here.appendingPathComponent(mark))
                }
                return genuine
            })
        }
        try putNewCopyBeside()
        #expect(result(true) == (.notSwapped, ["closed", "open 0.1.5 --update-went-back 0.1.6"]))
        #expect(try beside() == ["Steinra.app"] && version(app) == "0.1.5" && isMakers(app))
        // The same on the way back: the bad one is not opened.
        try putNewCopyBeside()
        changed = true
        let back = swap(runs: false, genuine: isMakers, meanwhile: { try? Data("bad".utf8).write(to: self.copy.appendingPathComponent(mark)) })
        #expect(back == (.notSwapped, ["closed", "open 0.1.6", "runs", "end 0.1.6", "open 0.1.6 --update-went-back 0.1.6"]) && isMakers(app))
    }

    /// macOS itself answers no question about signatures: the app nobody moved is opened again all the same.
    @Test func hisSteinraComesBackWhateverIsAskedAboutIt() throws {
        try putNewCopyBeside()
        #expect(swap(genuine: { _ in false }) == (.notSwapped, ["closed", "open 0.1.5 --update-went-back 0.1.6"]))
        #expect(try beside() == ["Steinra.app"] && version(app) == "0.1.5")
        #expect(UpdateInstall.wentBack(in: ["x", "--update-went-back", "0.1.6"]) == "0.1.6" && UpdateInstall.wentBack(in: ["--update-went-back"]) == "" && UpdateInstall.wentBack(in: ["x"]) == nil)
    }

    // MARK: out of the disk image

    /// An image holding Steinra.app. A hybrid one: made in 0.04 s, where `hdiutil create` takes 5 (2026-12-22).
    func image(_ version: String = "0.1.6") throws -> URL {
        let source = folder.url.appendingPathComponent("source-" + version), image = work.appendingPathComponent(version + "-image.dmg")
        try Self.makeApp(source.appendingPathComponent("Steinra.app"), version: version)
        try #require(Subprocess.run("/usr/bin/hdiutil", ["makehybrid", "-quiet", "-hfs", "-o", image.deletingPathExtension().path, source.path], timeout: 60).succeeded)
        return image
    }

    @Test func theNewCopyIsTakenOutBesideTheOldOne() throws {
        let wanted = try #require(NewVersion.Number("0.1.6")), good = try image()
        var asked: [String] = []
        #expect(UpdateInstall.prepare(good, version: wanted, beside: app, running: mine, work: work) { old in { asked = [$0.path, old.path]; return true } } == nil)
        #expect(asked == [copy.path, app.path], "its signature is asked for where it will be swapped from")
        // T224: on the disk itself before it is put in place, not in the Mac's memory: a power cut lost what was in it.
        var flushed: [String?] = []
        #expect(UpdateInstall.prepare(good, version: wanted, beside: app, running: mine, work: work, genuine: { _ in { _ in true } }, flush: { flushed.append(self.version($0)) }) == nil)
        #expect(flushed == ["0.1.6"])
        UpdateInstall.flush(copy)
        #expect(version(copy) == "0.1.6")
        #expect(version(copy) == "0.1.6" && version(app) == "0.1.5" && copy.pathExtension == "" && !copy.path.dropFirst(app.deletingLastPathComponent().path.count).contains(".app"),
                "macOS must not take the copy for a second Steinra")
        #expect(!FileManager.default.fileExists(atPath: work.appendingPathComponent("mount").path), "the image is let go")

        // Steinra was ended with an earlier image mounted.
        let mount = work.appendingPathComponent("mount")
        // A failing check must not leave a volume on the Mac.
        defer { while UpdateInstall.isMounted(mount), Subprocess.run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", mount.path], timeout: 60).succeeded {} }
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        try #require(Subprocess.run("/usr/bin/hdiutil", ["attach", "-quiet", "-readonly", "-nobrowse", "-mountpoint", mount.path, try image("0.1.4").path], timeout: 60).succeeded)
        #expect(UpdateInstall.isMounted(mount) && !UpdateInstall.isMounted(work))
        #expect(UpdateInstall.prepare(good, version: wanted, beside: app, running: mine, work: work) { _ in { _ in true } } == nil)
        #expect(!UpdateInstall.isMounted(mount) && version(copy) == "0.1.6")

        #expect(UpdateInstall.prepare(good, version: wanted, beside: app, running: mine, work: work) { _ in { _ in false } } == .wrongApp, "another maker's signature")
        #expect(try beside() == ["Steinra.app"])
    }

    /// Installed, each of these would start as something else than was offered, or not at all: Steinra would close for it again and again.
    @Test func anAppThatIsNotWhatWasOfferedIsRefused() throws {
        let wanted = try #require(NewVersion.Number("0.1.6")), next = try #require(NewVersion.Number("0.1.7")), good = try image()
        #expect(UpdateInstall.prepare(good, version: next, beside: app, running: mine, work: work) { _ in { _ in true } } == .wrongApp, "0.1.6 in 0.1.7's file")
        #expect(try beside() == ["Steinra.app"])
        let mac = OperatingSystemVersion(majorVersion: 15, minorVersion: 4, patchVersion: 1), copy = folder.url.appendingPathComponent("copy")
        for (id, least, fits) in [(ThisApp.bundleID, "15.0", true), (ThisApp.bundleID, "15.4.1", true), (ThisApp.bundleID, "15.5", false), (ThisApp.bundleID, "26.0", false), ("com.example.other", "15.0", false)] {
            try Self.makeApp(copy, version: "0.1.6", id: id, least: least)
            #expect(UpdateInstall.fits(copy, version: wanted, system: mac) == fits, "\(id) \(least)")
        }
        let broken = work.appendingPathComponent("broken.dmg")
        try Data("no image".utf8).write(to: broken)
        #expect(UpdateInstall.prepare(broken, version: wanted, beside: app, running: mine, work: work) { _ in { _ in true } } == .notNow)
        #expect(try beside() == ["Steinra.app"])
        #expect(UpdateInstall.prepare(good, version: wanted, beside: app, running: mine, work: work, genuine: { _ in { _ in true } }, notarized: { _, _ in false }) == .notNow, "Apple's ticket is not here yet")
        #expect(try beside() == ["Steinra.app"])
        replace(app, "0.1.6")
        #expect(UpdateInstall.prepare(good, version: next, beside: app, running: mine, work: work) { _ in { _ in true } } == .notNow, "replaced by hand while this Steinra ran")
        replace(app, "0.1.5")
        #expect(version(app) == "0.1.5")
    }

    /// T223 on Windows: his press said "try again" for ever, and half a copy stayed beside the app. What `copyItem` throws on a full volume was
    /// measured on a real one (Cocoa's 640, 2026-12-23).
    @Test func aDiskWithoutRoomIsSaidAndNothingHalfTakenOutStays() throws {
        let wanted = try #require(NewVersion.Number("0.1.6")), good = try image(), full = CocoaError(.fileWriteOutOfSpace), files = FileManager.default
        for (error, trouble) in [(full as Error, UpdateInstall.Trouble.diskFull), (CocoaError(.fileWriteUnknown), .notNow)] {
            var half = false
            let said = UpdateInstall.prepare(good, version: wanted, beside: app, running: mine, work: work, genuine: { _ in { _ in true } }, take: { _, copy in
                try files.createDirectory(at: copy.appendingPathComponent("Contents"), withIntermediateDirectories: true)
                half = files.fileExists(atPath: copy.path)
                throw error
            })
            #expect(half && said == trouble)
            #expect(try beside() == ["Steinra.app"] && !UpdateInstall.isMounted(work.appendingPathComponent("mount")))
        }
    }

    // MARK: who may update what

    @Test func onlyAReleasedCopyInAFolderItMayChangeUpdatesItself() throws {
        #expect(UpdateInstall.place(of: app) { _ in false } == .developmentBuild)
        #expect(UpdateInstall.place(of: app) { _ in true } == .replaceable)
        #expect(UpdateInstall.place(of: app, isReleased: { _ in true }, isOpen: { _ in false }) == .notReplaceable, "macOS would ask him about the helper")
        #expect(UpdateInstall.place(of: folder.url) { _ in true } == .developmentBuild, "run from the source folder: no app")
        let around = app.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: around)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: around) }
        #expect(UpdateInstall.place(of: app) { _ in true } == .notReplaceable)
    }

    /// In his Downloads macOS asked whether the helper may read there while Steinra was closed for it, and nobody was there to answer (T230).
    @Test func whereMacOSAsksFirstSteinraDoesNotReplaceItself() {
        func isOpen(_ path: String, access: Bool? = false, granted: Set<String> = []) -> Bool {
            UpdateInstall.isOpen(URL(fileURLWithPath: path), home: "/Users/me", fullDiskAccess: { access }, granted: { granted })
        }
        for folder in ["Desktop", "Documents", "Downloads"] {
            #expect(!isOpen("/Users/me/\(folder)/Steinra.app") && !isOpen("/Users/me/\(folder)/Tools/Steinra.app", access: nil))
            #expect(isOpen("/Users/me/\(folder)/Steinra.app", granted: [folder]) && isOpen("/Users/me/\(folder)/Steinra.app", access: true))
        }
        #expect(!isOpen("/Users/me/Downloads/Steinra.app", granted: ["Desktop"]))
        for path in ["/Applications/Steinra.app", "/Users/me/Applications/Steinra.app", "/Users/me/Downloads-2025/Steinra.app", "/Users/you/Downloads/Steinra.app"] { #expect(isOpen(path)) }
    }

    @Test func theHelperIsReadyOnceItHasReadBothCopies() throws {
        #expect(!UpdateInstall.readsBoth(app))
        try Self.makeApp(UpdateInstall.other(beside: app), version: "0.1.6")
        #expect(UpdateInstall.readsBoth(app))
    }

    /// Signed here without a certificate, which asks of a later copy that it is the very same: a copy passes, anything else does not.
    /// (A released copy asks for the maker's certificate instead, and `later` for Apple's notarization.)
    @Test func aCopyIsTakenOnlyUnderTheSameSignature() throws {
        let files = FileManager.default, copy = folder.url.appendingPathComponent("copy"), other = folder.url.appendingPathComponent("Other.app")
        try Self.makeApp(other, version: "0.1.6")
        #expect(!AppSignature.later(than: app)(app), "not signed at all")
        for signed in [app, other] {
            let program = signed.appendingPathComponent("Contents/MacOS/Steinra")
            try files.removeItem(at: program)
            try files.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: program)
            let info = try #require(NSMutableDictionary(contentsOf: signed.appendingPathComponent("Contents/Info.plist")))
            info["CFBundleExecutable"] = "Steinra"
            try info.write(to: signed.appendingPathComponent("Contents/Info.plist"))
            try #require(Subprocess.run("/usr/bin/codesign", ["--force", "--sign", "-", signed.path], timeout: 60).succeeded)
        }
        try files.copyItem(at: app, to: copy)
        #expect(AppSignature.later(than: app)(copy), "also under a name that is no app's")
        #expect(!AppSignature.later(than: app)(other) && !AppSignature.isReleased(app))
        // A file put beside its Contents (Finder's own .DS_Store and icon file macOS lets pass) must not cost him the way back to his copy.
        #expect(AppSignature.strictlyLater(than: app)(copy))
        let stray = copy.appendingPathComponent("note.txt")
        try Data("x".utf8).write(to: stray)
        #expect(AppSignature.later(than: app)(copy))
        #expect(!AppSignature.strictlyLater(than: app)(copy))
        try files.removeItem(at: stray)
        try files.createDirectory(at: copy.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: copy.appendingPathComponent("Contents/Resources/added.txt"))
        #expect(!AppSignature.later(than: app)(copy), "something was added to it")
    }
}
