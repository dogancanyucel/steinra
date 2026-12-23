import Foundation
import Testing
@testable import PulseCore

/// T223 (G3-3, G3-4, G3-8): the way back of a service Steinra disabled lives as long as that disabling, and a maker's folder is found below the shared ones.
@Suite struct WinBackgroundKeptTests {
    func service(_ key: String, _ start: WinServiceStart?) -> WinBackgroundItem {
        WinBackgroundItem(kind: .service, key: key, name: key, program: nil, isMicrosoft: false, running: false, start: start, enabled: start != .disabled, canStop: false)
    }

    @Test func aWayBackGoesWithItsDisabling() {
        let map: [String: WinServiceStart] = ["RemoteRegistry": .automatic, "A": .manual, "B": .delayed, "Gone": .manual]
        let kept = WinBackground.kept(map, after: [service("RemoteRegistry", .automatic), service("A", .disabled), service("B", nil)])
        #expect(kept == ["A": .manual, "B": .delayed], "enabled now, or not there at all: nothing to give back")
        // Weeks later he disables it himself: its Enable opened the PC to the network after a question that says nothing of it.
        let his = service("RemoteRegistry", .disabled)
        #expect(WinBackground.actions(for: his, before: map["RemoteRegistry"]) == [.enable] && WinBackground.actions(for: his, before: kept["RemoteRegistry"]).isEmpty)
    }

    @Test func aDisableWritesFirstAndTakesBackOnlyWhatWasSurelyRefused() {
        func run(_ write: Refusal?, _ act: Refusal?) -> (why: Refusal?, did: [String]) {
            var did: [String] = []
            let why = WinBackground.disabled(write: { did.append("write"); return write }, act: { did.append("act"); return act }, takeBack: { did.append("back") })
            return (why, did)
        }
        #expect(run(nil, nil).did == ["write", "act"] && run(nil, nil).why == nil)
        #expect(run(.diskFull, nil).did == ["write"] && run(.diskFull, nil).why == .diskFull, "no way back written: not disabled")
        #expect(run(nil, .cancelled).did == ["write", "act", "back"])
        #expect(run(nil, .timedOut(tool: "sc.exe", seconds: 30)).did == ["write", "act"], "it may have happened: the way back stays")
    }

    /// T223: Disable was not done in its time, the read at once after it still showed the service running, and its way back went: done a moment later, Enable gave
    /// Manual in place of Automatic.
    @Test func aDisableWithoutAnAnswerKeepsItsWayBack() {
        let map: [String: WinServiceStart] = ["Slow": .automatic, "His": .automatic]
        let running = ["Slow", "His"].map { service($0, .automatic) }
        #expect(WinBackground.kept(map, after: running).isEmpty && WinBackground.kept(map, after: running, unsure: ["Slow"]) == ["Slow": .automatic])
    }

    @Test func twoMakersBelowASharedFolderAreTwo() {
        let local = "C:\\Users\\me\\AppData\\Local\\"
        #expect(WinBackground.vendorFolder(local + "Microsoft\\WinGet\\Packages\\Gyan.FFmpeg_x\\bin\\ffmpeg.exe") == (local + "Microsoft\\WinGet\\Packages\\Gyan.FFmpeg_x").lowercased())
        #expect(WinBackground.vendorFolder("C:\\Program Files\\WinGet\\Packages\\A.B\\b.exe") == "c:\\program files\\winget\\packages\\a.b")
        #expect(WinBackground.vendorFolder("C:\\ProgramData\\Package Cache\\{1}\\s.exe") == "c:\\programdata\\package cache\\{1}")
        #expect(WinBackground.vendorFolder(local + "Temp\\x\\y.exe") == (local + "Temp\\x").lowercased() && WinBackground.vendorFolder(local + "Temp\\y.exe") == nil)
        #expect(WinBackground.vendorFolder(local + "Microsoft\\OneDrive\\OneDrive.exe") == (local + "Microsoft").lowercased(), "Microsoft's own stays one")
        #expect(WinBackground.vendorFolder("C:\\Program Files\\Docker\\Docker\\x.exe") == "c:\\program files\\docker")
    }
}
