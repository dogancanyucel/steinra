import Foundation
import Testing
@testable import PulseCore

/// Game mode on Windows (T114): what it lowers, what it leaves, the games on the wrong GPU, and the laptop's writes on
/// and off.
@Suite struct WinGameModeTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    func process(_ pid: Int32, _ path: String, parent: Int32 = 0, at: Double = 0, suspended: Bool = false) -> WinProcess {
        WinProcess(pid: pid, ppid: parent, path: path, started: t0.addingTimeInterval(at), isSuspended: suspended)
    }

    /// T171: game mode keeps a Claude Code session's processes at their priority, as it keeps renders' and commands':
    /// a lowered session handed below normal to every render it started mid-game. The Claude app's row is not kept.
    @Test func gameModeKeepsSessionsJobsAndTheirProcesses() {
        func row(_ kind: WorkItem.Kind, _ pid: Int32) -> WorkItem {
            WorkItem(kind: kind, name: "x", detail: "", cpuPercent: nil, bytes: 0, started: t0, pid: pid)
        }
        let items = [row(.claudeSession, 10), row(.render, 20), row(.command, 30), row(.claudeApp, 40)]
        let kept = WinGameMode.kept(items) { key in [key, JobKey(pid: key.pid + 1, started: t0)] }
        #expect(kept.map(\.pid).sorted() == [10, 11, 20, 21, 30, 31])
    }

    /// Only windowless processes of the owner's own programs: Windows', Steinra, a taskbar program, a launcher, a voice
    /// program, a paused process, an unreadable path and a job game mode pauses are each left alone.
    @Test func lowersOnlyTheOwnersWindowlessBackgroundProcesses() {
        let processes = [
            process(10, "C:\\Users\\o\\AppData\\Local\\OneDrive\\OneDrive.exe"),
            process(11, "C:\\WINDOWS\\System32\\svchost.exe"),
            process(12, "C:\\Users\\o\\AppData\\Local\\Programs\\Steinra\\Steinra.exe"),
            process(13, "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe"),
            process(14, "C:\\Program Files (x86)\\Steam\\steam.exe"),
            process(15, "C:\\Users\\o\\AppData\\Local\\Discord\\app-1.0\\Discord.exe"),
            process(16, "C:\\Program Files\\VB\\Voicemeeter\\voicemeeter8x64.exe"),
            process(17, "C:\\Tools\\renderer.exe", suspended: true),
            process(18, ""),
            process(19, "C:\\Program Files\\Blender\\blender.exe"),
            process(20, "C:\\Program Files\\nodejs\\node.exe"),
        ]
        let lowered = WinGameMode.lowerable(processes, windowed: [13], windowsFolder: "C:\\WINDOWS", ownPID: 12,
                                            skip: [JobKey(pid: 19, started: t0)])
        #expect(lowered.map(\.pid) == [10, 20])
        // Each key carries the start time read, so a reused pid is never reached.
        #expect(lowered.allSatisfy { $0.started == t0.timeIntervalSince1970 })
    }

    /// A process with no start time cannot be told from a later one holding its pid: never lowered.
    @Test func aProcessWithoutAStartTimeIsLeftAlone() {
        let unread = WinProcess(pid: 30, ppid: 0, path: "C:\\Apps\\sync.exe", started: nil)
        #expect(WinGameMode.lowerable([unread], windowed: [], windowsFolder: "C:\\WINDOWS", ownPID: 1, skip: []).isEmpty)
    }

    /// A child a lowered process started while game mode was on took its class: found down the tree. One started
    /// before, one under an unlowered parent, and one whose parent id belongs to a process started after it are not.
    @Test func childrenStartedDuringGameModeAreFoundDownTheTree() {
        let since = t0.addingTimeInterval(100)
        let lowered = [SlowedProcess(key: JobKey(pid: 1, started: t0), priority: WinGameMode.normalPriority)]
        let processes = [
            process(1, "C:\\a\\host.exe"),
            process(2, "C:\\a\\child.exe", parent: 1, at: 150),
            process(3, "C:\\a\\grandchild.exe", parent: 2, at: 160),
            process(4, "C:\\a\\old.exe", parent: 1, at: 50),
            process(5, "C:\\a\\other.exe", at: 0),
            process(6, "C:\\a\\stranger.exe", parent: 5, at: 170),
            process(7, "C:\\a\\reused.exe", at: 200),
            process(8, "C:\\a\\orphan.exe", parent: 7, at: 180),
            // Started under an earlier holder of pid 2, before the found child 2 itself started: not its child.
            process(9, "C:\\a\\older.exe", parent: 2, at: 140),
        ]
        #expect(Set(WinGameMode.inherited(processes, lowered: lowered, since: since).map(\.pid)) == [2, 3])
    }

    /// T223: the clock set back an hour while game mode is on: by it the child is older than the press. One that was there before is no heir.
    @Test func aClockSetBackHidesNoChild() throws {
        func numbered(_ pid: Int32, parent: Int32 = 0, at: Double, _ order: UInt64) -> WinProcess {
            var p = process(pid, "C:\\a\\\(pid).exe", parent: parent, at: at)
            p.order = order
            return p
        }
        let since = t0.addingTimeInterval(4000), lowered = [SlowedProcess(key: JobKey(pid: 1, started: t0), priority: WinGameMode.normalPriority)]
        let list = [numbered(1, at: 0, 10), numbered(2, parent: 1, at: 500, 21), numbered(3, parent: 1, at: 600, 12)]
        #expect(WinGameMode.inherited(list, lowered: lowered, since: since).isEmpty, "set up: by the clock it is lost")
        #expect(WinGameMode.inherited(list, lowered: lowered, since: since, order: 20).map(\.pid) == [2])
        var state = GameModeState(since: since, lowered: lowered, order: 20)
        #expect(state.toRaise(list).map(\.key.pid) == [1, 2] && state.windowedHeirs(list, windowed: [2, 3]).map(\.pid) == [2])
        let noted = state.noteHeirs(list)
        #expect(noted && state.heirs?.map(\.pid) == [2])
        #expect(try JSONDecoder().decode(GameModeState.self, from: Data(#"{"since":0,"lowered":[],"pausedJobs":[]}"#.utf8)).order == nil, "an older game.json")
    }

    /// A game a lowered launcher starts mid-game took the launcher's class: once it has a window it is found, to be raised
    /// at once; the launcher's windowless helper, and a windowed program the launcher started before game mode, are not.
    @Test func aWindowedProgramALoweredLauncherStartedIsFound() {
        let since = t0.addingTimeInterval(100)
        let lowered = [SlowedProcess(key: JobKey(pid: 1, started: t0), priority: WinGameMode.normalPriority)]
        let processes = [
            process(1, "C:\\Program Files\\Rockstar Games\\Launcher\\Launcher.exe"),
            process(2, "D:\\SteamLibrary\\steamapps\\common\\Red Dead Redemption 2\\RDR2.exe", parent: 1, at: 150),
            process(3, "C:\\Program Files\\Rockstar Games\\Launcher\\LauncherPatcher.exe", parent: 1, at: 160),
            process(4, "C:\\Program Files\\Rockstar Games\\Launcher\\SocialClubHelper.exe", parent: 1, at: 50),
            process(5, "C:\\Apps\\editor.exe", at: 170),
        ]
        #expect(GameModeState(since: since, lowered: lowered).windowedHeirs(processes, windowed: [2, 4, 5]).map(\.pid) == [2])
        #expect(GameModeState(since: since).windowedHeirs(processes, windowed: [2, 4, 5]).isEmpty)
    }

    /// W1 scan: a child of a lowered launcher took its below-normal class, then the launcher ended; at game mode's end
    /// the chain `inherited` follows was gone and the child ran lowered for good. Seen once while game mode was on, it is
    /// kept on game.json and raised at the end, and so is what it started after its parent ended; an heir that ended
    /// leaves the list, and an older game.json without the list still reads.
    @Test func anHeirWhoseLauncherEndedIsStillRaisedAtTheEnd() throws {
        let since = t0.addingTimeInterval(100)
        let lowered = [SlowedProcess(key: JobKey(pid: 1, started: t0), priority: WinGameMode.normalPriority)]
        var state = GameModeState(since: since, lowered: lowered)
        let launcher = process(1, "C:\\a\\launcher.exe")
        let child = process(2, "C:\\a\\child.exe", parent: 1, at: 150)
        let brief = process(4, "C:\\a\\brief.exe", parent: 1, at: 155)
        let first = state.noteHeirs([launcher, child, brief])
        #expect(first, "seen while its launcher runs")
        let again = state.noteHeirs([launcher, child, brief])
        #expect(!again, "nothing new: game.json not written again")
        let grandchild = process(3, "C:\\a\\grandchild.exe", parent: 2, at: 300)
        let later = [child, grandchild]  // the launcher and the brief helper ended
        let changed = state.noteHeirs(later)
        #expect(changed && Set((state.heirs ?? []).map(\.pid)) == [2, 3], "the ended helper leaves the list")
        #expect(Set(state.toRaise(later).map(\.key.pid)) == [1, 2, 3])
        #expect(GameModeState(since: since, lowered: lowered).toRaise(later).map(\.key.pid) == [1], "set up: unseen, it is lost")
        let old = #"{"since":0,"lowered":[],"pausedJobs":[]}"#
        #expect(try JSONDecoder().decode(GameModeState.self, from: Data(old.utf8)).heirs == nil)
    }

    /// Best performance only on mains power and never under Battery Saver; unknown power is not mains.
    @Test func theOverlayGoesToBestPerformanceOnlyOnMains() {
        #expect(WinGameMode.setsOverlay(pluggedIn: true, batterySaver: false))
        #expect(!WinGameMode.setsOverlay(pluggedIn: false, batterySaver: false))
        #expect(!WinGameMode.setsOverlay(pluggedIn: nil, batterySaver: false))
        #expect(!WinGameMode.setsOverlay(pluggedIn: true, batterySaver: true))
        #expect(WinGameMode.bestPerformance == "ded574b5-45a0-4f42-8737-46345c09c238")
    }

    /// Each change is written down before the next one is made, as My jobs writes what it paused: a Steinra that dies
    /// at any step leaves a game.json from which its next start undoes what was done - the laptop's GPU and rate before
    /// its write, the overlay before it is set, the lowered processes before anything after them.
    @Test func eachStepIsWrittenDownBeforeTheNext() {
        var events: [String] = []
        var saved: GameModeState?, savedBeforeLowering: [JobKey] = []
        let lowered = [SlowedProcess(key: JobKey(pid: 7, started: t0), priority: WinGameMode.normalPriority)]
        let hands = GameModeHands(
            overlay: { "961cc777-2547-4f9d-8174-7d86181b8a7a" },
            setOverlay: { _ in
                events.append("overlay set, saved before: \(saved?.overlayBefore ?? "none")")
                return true
            },
            lower: { keys in
                events.append("lowered, saved laptop: \(saved?.gpuEcoBefore.map(String.init) ?? "none")")
                savedBeforeLowering = saved?.lowered.map(\.key) ?? []
                return keys.isEmpty ? [] : lowered
            },
            save: { state in saved = state })
        let state = WinGameMode.start(at: t0, setsOverlay: true, ecoBefore: true, rateBefore: 60,
                                      lowering: [JobKey(pid: 7, started: t0)], hands: hands)
        #expect(events == ["overlay set, saved before: 961cc777-2547-4f9d-8174-7d86181b8a7a", "lowered, saved laptop: true"])
        #expect(savedBeforeLowering == [JobKey(pid: 7, started: t0)], "the programs about to be lowered are written down first (T205)")
        #expect(saved == state && state.lowered == lowered && state.screenRateBefore == 60)
        // No overlay to set (on battery): the overlay is neither read nor written.
        events = []
        let battery = WinGameMode.start(at: t0, setsOverlay: false, ecoBefore: nil, rateBefore: nil, lowering: [], hands: hands)
        #expect(events == ["lowered, saved laptop: none"] && battery.overlayBefore == nil && saved == battery)
    }

    /// The state survives the file: a crash's list reads back whole.
    @Test func theStateReadsBackFromItsFile() throws {
        let state = GameModeState(since: t0, overlayBefore: "00000000-0000-0000-0000-000000000000", screenRateBefore: 60,
                                  gpuEcoBefore: true, lowered: [SlowedProcess(key: JobKey(pid: 9, started: t0), priority: 0x20)],
                                  pausedJobs: [JobKey(pid: 4, started: t0)])
        let back = try JSONDecoder().decode(GameModeState.self, from: JSONEncoder().encode(state))
        #expect(back == state)
    }

    /// T173: when game.json cannot be removed at the end, a state with nothing to undo replaces it, so the next start
    /// does not set the overlay, the rate and the priorities back over the owner's later picks; the quit's GPU-only
    /// state and a crash's full one still undo.
    @Test func onlyAStateWithSomethingToUndoIsUndoneAtTheNextStart() {
        let key = JobKey(pid: 9, started: t0)
        #expect(!GameModeState.ended(at: t0).undoesSomething)
        #expect(GameModeState(since: t0, gpuEcoBefore: false).undoesSomething, "the quit's GPU-only state")
        #expect(GameModeState(since: t0, overlayBefore: "x").undoesSomething)
        #expect(GameModeState(since: t0, screenRateBefore: 60).undoesSomething)
        #expect(GameModeState(since: t0, lowered: [SlowedProcess(key: key, priority: 0x20)]).undoesSomething)
        #expect(GameModeState(since: t0, pausedJobs: [key]).undoesSomething)
    }

    // MARK: - The games on the power-saving GPU

    /// Measured on the owner's laptop: Metro Exodus on power saving is a game; ASUS's key tool on power saving is not;
    /// RDR2 on high performance needs nothing; a game Windows' Game Bar matched outside a store folder is one.
    @Test func gamesOnThePowerSavingGPUAreFound() {
        let values: [(path: String, value: String)] = [
            ("C:\\WINDOWS\\System32\\ASUSACCI\\ArmouryCrateKeyControl.exe", "GpuPreference=1;"),
            ("D:\\SteamLibrary\\steamapps\\common\\Metro Exodus Enhanced Edition\\MetroExodus.exe", "GpuPreference=1;"),
            ("D:\\SteamLibrary\\steamapps\\common\\Red Dead Redemption 2\\RDR2.exe", "GpuPreference=2;"),
            ("D:\\TheLastOfUsPartI\\tlou-i.exe", "SwapEffectUpgradeEnable=1;GpuPreference=1;"),
            ("C:\\Program Files\\Epic Games\\UE_5.8\\Engine\\Binaries\\Win64\\UnrealEditor.exe", "GpuPreference=1;"),
            ("C:\\Program Files\\Epic Games\\Fortnite\\FortniteClient.exe", "GpuPreference=1;"),
            ("D:\\Games\\Something\\game.exe", "GpuPreference=0;"),
        ]
        #expect(GameGPU.powerSaving(values, known: ["d:\\thelastofusparti\\tlou-i.exe"]) == [
            "D:\\SteamLibrary\\steamapps\\common\\Metro Exodus Enhanced Edition\\MetroExodus.exe",
            "D:\\TheLastOfUsPartI\\tlou-i.exe",
            "C:\\Program Files\\Epic Games\\Fortnite\\FortniteClient.exe",
        ])
    }

    /// The fix changes only the preference; another setting in the value stays, and a value with none gains it.
    @Test func theFixKeepsEveryOtherSetting() {
        #expect(GameGPU.highPerformance("GpuPreference=1;") == "GpuPreference=2;")
        #expect(GameGPU.highPerformance("SwapEffectUpgradeEnable=1;GpuPreference=1;") == "SwapEffectUpgradeEnable=1;GpuPreference=2;")
        #expect(GameGPU.highPerformance("SwapEffectUpgradeEnable=1;") == "SwapEffectUpgradeEnable=1;GpuPreference=2;")
        #expect(GameGPU.preference("GpuPreference=2;") == 2 && GameGPU.preference("AutoHDREnable=1;") == nil)
    }

    // MARK: - The laptop

    /// On mains with a mode chosen: Turbo and its overlay, the separate GPU on, the highest rate with overdrive.
    @Test func onMainsGameModeWritesTurboTheGPUAndTheHighestRate() {
        let choices = LaptopChoices(modeOnPower: .balanced, modeOnBattery: .silent, gpu: .eco, screen: .low)
        let plan = choices.gamePlan(pluggedIn: true, batterySaver: false, highRate: 144)
        #expect(plan.mode == .turbo && plan.overlay == LaptopMode.turbo.overlay)
        #expect(plan.gpuEco == false && plan.screenRate == 144 && plan.overdrive == true)
    }

    /// On battery the battery mode stays (Turbo drains it); the GPU and the rate still go to the game. No mains mode
    /// ever chosen: no Turbo, since the undo would have no mode to go back to. No internal screen: no rate.
    @Test func onBatteryOrWithoutAChosenModeTurboIsNotWritten() {
        let choices = LaptopChoices(modeOnPower: .balanced, modeOnBattery: .silent, gpu: .eco)
        let battery = choices.gamePlan(pluggedIn: false, batterySaver: false, highRate: 144)
        #expect(battery.mode == .silent && battery.gpuEco == false && battery.screenRate == 144)
        let unchosen = LaptopChoices(gpu: .optimized).gamePlan(pluggedIn: true, batterySaver: false, highRate: nil)
        #expect(unchosen.mode == nil && unchosen.overlay == nil && unchosen.gpuEco == false && unchosen.screenRate == nil)
        let saver = LaptopChoices(modeOnPower: .silent).gamePlan(pluggedIn: true, batterySaver: true, highRate: nil)
        #expect(saver.mode == .turbo && saver.overlay == nil)
    }

    /// The end goes back to the choices for the power source now in force, and to what was before where nothing was
    /// chosen: Eco and 60 Hz chosen come back; Optimized follows the charger; a fixed rate set in Windows comes back.
    @Test func theEndGoesBackToTheChoicesOrToWhatWasBefore() {
        let chosen = LaptopChoices(modeOnPower: .balanced, gpu: .eco, screen: .low)
        let back = chosen.afterGame(pluggedIn: true, batterySaver: false, highRate: 144, ecoBefore: false, rateBefore: 60)
        #expect(back.mode == .balanced && back.overlay == LaptopMode.balanced.overlay)
        #expect(back.gpuEco == true && back.screenRate == 60 && back.overdrive == false)

        let optimized = LaptopChoices(gpu: .optimized, screen: .auto)
        let unplugged = optimized.afterGame(pluggedIn: false, batterySaver: false, highRate: 144, ecoBefore: false, rateBefore: 144)
        #expect(unplugged.gpuEco == true && unplugged.screenRate == 60)

        let nothing = LaptopChoices().afterGame(pluggedIn: true, batterySaver: false, highRate: 144, ecoBefore: true, rateBefore: 120)
        #expect(nothing.mode == nil && nothing.gpuEco == true && nothing.screenRate == 120 && nothing.overdrive == false)
    }

    /// The owner's pick during game mode wins at its end, as a GPU or mode pick does: 60 Hz before, 144 Hz picked
    /// mid-game, 144 Hz after (it went back to 60 Hz).
    @Test func aRatePickedDuringGameModeIsKeptAtItsEnd() {
        var state = GameModeState(since: t0, screenRateBefore: 60)
        state.ownerPicked(rate: 144)
        let back = LaptopChoices(screen: .high).afterGame(pluggedIn: true, batterySaver: false, highRate: 144, ecoBefore: nil,
                                                          rateBefore: state.screenRateBefore)
        #expect(back.screenRate == 144 && back.overdrive == true)
    }
}
