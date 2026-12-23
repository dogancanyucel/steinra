import Foundation

/// Game mode on Windows (T114; owner 2026-12-06, DECISIONS "T114": option B, Windows only, on the owner's press only).
/// One press turns the PC toward the game: Turbo on mains power, the separate GPU on, the screen's highest rate,
/// Windows' Best performance power mode, My jobs' renders and commands paused, and every background process of this
/// sign-in at below-normal priority. Nothing is closed: heavy programs are offered, unticked, and quit only after the
/// owner's confirmation (his first rule, 2026-11-12). A second press, Steinra's quit, or its next start after a crash
/// undoes every change from `GameModeState`, kept on disk while game mode is on. Pure rules here, tested; Windows'
/// calls are `Sources/PulseWinProbes/GameModeProbe.swift`, the button and the card `Sources/PulseWin/GameMode.swift`.
public enum WinGameMode {
    /// Windows' "Best performance" power mode overlay (Settings > Power mode), the one Turbo sets.
    public static let bestPerformance = LaptopMode.turbo.overlay
    /// NORMAL_PRIORITY_CLASS and BELOW_NORMAL_PRIORITY_CLASS (winbase.h).
    public static let normalPriority: UInt32 = 0x20, belowNormalPriority: UInt32 = 0x4000, idlePriority: UInt32 = 0x40

    /// Programs that stay at their own priority: voice, capture, overlay and audio programs (a lowered one stutters
    /// in the owner's call or recording), and game launchers and anti-cheat - Windows gives a below-normal or idle
    /// process's children its class (CreateProcess's documented rule), so a game a lowered Steam starts would run
    /// lowered itself.
    static let keepNormal: Set<String> = [
        "discord.exe", "discordptb.exe", "discordcanary.exe", "teamspeak.exe", "ts3client_win64.exe", "ts3client_win32.exe",
        "mumble.exe", "skype.exe", "zoom.exe", "ms-teams.exe", "teams.exe",
        "obs64.exe", "obs32.exe", "obs-ffmpeg-mux.exe", "streamlabs obs.exe", "medal.exe", "overwolf.exe",  // not words: file names
        "nvcontainer.exe", "nvidia share.exe", "nvidia overlay.exe", "nvsphelper64.exe", "rtss.exe",  // not words: file names
        "rtsshooksloader64.exe", "msiafterburner.exe", "gamebar.exe", "gamebarftserver.exe", "xboxpcapp.exe",
        "spotify.exe", "steelseriesgg.exe", "steelseriessonar.exe",
        "steam.exe", "steamwebhelper.exe", "steamservice.exe", "epicgameslauncher.exe", "epicwebhelper.exe",
        "battle.net.exe", "eadesktop.exe", "eabackgroundservice.exe", "galaxyclient.exe", "galaxyclient helper.exe",  // not words: file names
        "upc.exe", "uplaywebcore.exe", "ubisoftconnect.exe", "riotclientservices.exe", "riotclientux.exe",
        "rockstarservice.exe", "socialclubhelper.exe", "playnite.desktopapp.exe", "playnite.fullscreenapp.exe",
        "easyanticheat.exe", "easyanticheat_eos.exe", "beservice.exe", "vgtray.exe",
    ]
    /// Voicemeeter ships one executable per edition and bitness (voicemeeter8x64.exe...).
    static let keepNormalPrefixes = ["voicemeeter"]

    /// What game mode never lowers among My jobs' rows: each render's and command's processes (their priority is the
    /// conductor's to set) and each Claude Code session's (T171: a lowered session gave below-normal priority to every
    /// render it started mid-game, and only windowed heirs are raised back). `members`: a row's processes.
    public static func kept(_ items: [WorkItem], members: (JobKey) -> [JobKey]) -> Set<JobKey> {
        var out = Set<JobKey>()
        for item in items where item.kind.joinsOrder || item.kind == .claudeSession { out.formUnion(members(item.key)) }
        return out
    }

    /// The background processes game mode lowers: this sign-in's processes (the walk keeps to it) with a readable path
    /// outside Windows' own folder, without a visible window (a program on the taskbar - the game among them - keeps its
    /// priority), not Steinra, not paused, not one of `keepNormal`, not a job game mode pauses (`skip`), and with a start
    /// time, so the change reaches only the process read.
    public static func lowerable(_ processes: [WinProcess], windowed: Set<Int32>, windowsFolder: String, ownPID: Int32,
                                 skip: Set<JobKey>) -> [JobKey] {
        processes.compactMap { p in
            guard p.pid != ownPID, !p.path.isEmpty, !p.isSuspended, let started = p.started,
                  !windowed.contains(p.pid), !WinFreeUp.isInside(p.path, folder: windowsFolder) else { return nil }
            let name = (p.path.split(separator: "\\").last.map(String.init) ?? p.path).lowercased()
            guard !keepNormal.contains(name), !keepNormalPrefixes.contains(where: name.hasPrefix) else { return nil }
            let key = JobKey(pid: p.pid, started: started)
            return skip.contains(key) ? nil : key
        }
    }

    /// Processes a lowered one started while game mode was on: they took its below-normal class from Windows, and
    /// undoing only the parent would leave them lowered for good. Followed down the tree by `WinWork.parent`, since Windows reuses an ended
    /// process's id.
    /// - order: `GameModeState.order`. Born since is told by Windows' numbers where they are known: with the clock set back meanwhile a child is
    ///   older than the press, and it stayed lowered for its whole life (T223).
    public static func inherited(_ processes: [WinProcess], lowered: [SlowedProcess], since: Date, order: UInt64? = nil) -> [JobKey] {
        var parents = Set(lowered.map(\.key))
        var found: [JobKey] = []
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let new = processes.filter { p in
            guard let born = p.started else { return false }
            if let order, let mine = p.order { return mine > order }
            return born >= since
        }
        var changed = true
        while changed {
            changed = false
            for p in new {
                let key = JobKey(pid: p.pid, started: p.started)
                guard !parents.contains(key), let up = WinWork.parent(of: p, in: byPID),
                      parents.contains(JobKey(pid: up.pid, started: up.started)) else { continue }
                parents.insert(key)
                found.append(key)
                changed = true
            }
        }
        return found
    }

    /// Whether Windows' power mode overlay goes to Best performance: on mains power only (Turbo's rule: on battery it
    /// drains and heats the laptop for a game that should be plugged in), and never under Battery Saver, which owns
    /// the overlay then (G-Helper's rule, `LaptopChoices.plan`). A desktop reads as plugged in.
    public static func setsOverlay(pluggedIn: Bool?, batterySaver: Bool) -> Bool { pluggedIn == true && !batterySaver }
}

/// What game mode changed, kept on disk (`%LOCALAPPDATA%\Steinra\game.json`) from the press to the undo, so a crash
/// still leaves a list Steinra's next start undoes.
public struct GameModeState: Codable, Equatable, Sendable {
    public var since: Date
    /// Windows' number of the newest process at the press (`WinProcess.order`); nil in an older game.json.
    public var order: UInt64?
    /// Windows' power mode overlay before; nil when it was not read or game mode did not set one.
    public var overlayBefore: String?
    /// The internal screen's refresh rate before; nil when game mode did not change it.
    public var screenRateBefore: Int?
    /// GPU Eco before (true = the separate GPU was off); nil when unknown or the laptop has no GPU Eco.
    public var gpuEcoBefore: Bool?
    /// The processes lowered, each with the class it had.
    public var lowered: [SlowedProcess]
    /// My jobs' renders and commands game mode paused.
    public var pausedJobs: [JobKey]
    /// Processes born of a lowered one while it was on, kept as they are seen (`noteHeirs`): its end raises one whose
    /// parent ended first, when the chain `WinGameMode.inherited` follows is gone (W1 scan). nil in an older game.json.
    public var heirs: [JobKey]?

    /// What `inherited` follows down from: the lowered processes and the heirs already seen.
    var parents: [SlowedProcess] {
        lowered + (heirs ?? []).map { SlowedProcess(key: $0, priority: WinGameMode.normalPriority) }
    }

    /// Keeps the heirs alive in this reading and adds the new ones: one that ended needs no raise, and `inherited` finds
    /// a child only under a parent in the reading, so the list stays as long as what runs. True when it changed
    /// (game.json to be written).
    public mutating func noteHeirs(_ processes: [WinProcess]) -> Bool {
        let alive = Set(processes.map { JobKey(pid: $0.pid, started: $0.started) })
        let kept = (heirs ?? []).filter(alive.contains)
        let known = Set(kept)
        let new = WinGameMode.inherited(processes, lowered: parents, since: since, order: order).filter { !known.contains($0) }
        let next = kept + new
        guard next != (heirs ?? []) else { return false }
        heirs = next
        return true
    }

    /// What its end raises back to normal (each only while still below normal): the lowered processes with their class,
    /// every heir seen, and the ones born since the last look.
    public func toRaise(_ processes: [WinProcess]) -> [SlowedProcess] {
        lowered + allHeirs(processes).map { SlowedProcess(key: $0, priority: WinGameMode.normalPriority) }
    }

    /// The windowed heirs: a game a lowered launcher started while game mode was on (a launcher not in `keepNormal`,
    /// such as Rockstar's, already running in the tray when game mode went on) took its below-normal class and would run
    /// lowered for the whole game. A program with a window on the taskbar is the owner's, as at the press; its windowless
    /// helpers stay lowered with the launcher until game mode ends.
    public func windowedHeirs(_ processes: [WinProcess], windowed: Set<Int32>) -> [JobKey] {
        allHeirs(processes).filter { windowed.contains($0.pid) }
    }

    /// The heirs seen before and the ones born since under a lowered process or one of them.
    func allHeirs(_ processes: [WinProcess]) -> [JobKey] {
        let known = heirs ?? []
        let seen = Set(known).union(lowered.map(\.key))
        return known + WinGameMode.inherited(processes, lowered: parents, since: since, order: order).filter { !seen.contains($0) }
    }

    public init(since: Date, overlayBefore: String? = nil, screenRateBefore: Int? = nil, gpuEcoBefore: Bool? = nil,
                lowered: [SlowedProcess] = [], pausedJobs: [JobKey] = [], order: UInt64? = nil) {
        self.since = since; self.order = order; self.overlayBefore = overlayBefore; self.screenRateBefore = screenRateBefore
        self.gpuEcoBefore = gpuEcoBefore; self.lowered = lowered; self.pausedJobs = pausedJobs
    }

    /// What replaces game.json at the end when Windows will not remove the file (T173): nothing to undo, so the next
    /// start does not end game mode a second time over the owner's later picks.
    public static func ended(at date: Date) -> GameModeState { GameModeState(since: date) }

    /// Whether ending it changes anything; false for `ended`.
    public var undoesSomething: Bool {
        overlayBefore != nil || screenRateBefore != nil || gpuEcoBefore != nil || !lowered.isEmpty || !pausedJobs.isEmpty
            || !(heirs ?? []).isEmpty
    }

    /// The owner picked a refresh rate while game mode was on: its end goes back to his pick, not to the rate before
    /// (`LaptopChoices.afterGame` restores `screenRateBefore` for a fixed choice), as a GPU or mode pick is kept.
    public mutating func ownerPicked(rate: Int) {
        screenRateBefore = rate
    }
}

/// Game mode's Windows calls for `WinGameMode.start`: Windows' own in the app (GameMode.swift), fakes in the tests.
public struct GameModeHands {
    /// Windows' power mode overlay in force; nil when Windows does not answer.
    public var overlay: () -> String?
    public var setOverlay: (String) -> Bool
    /// Lowers each process; returns the ones lowered, with the class each had.
    public var lower: ([JobKey]) -> [SlowedProcess]
    /// Writes `game.json`.
    public var save: (GameModeState) -> Void

    public init(overlay: @escaping () -> String?, setOverlay: @escaping (String) -> Bool,
                lower: @escaping ([JobKey]) -> [SlowedProcess], save: @escaping (GameModeState) -> Void) {
        self.overlay = overlay; self.setOverlay = setOverlay; self.lower = lower; self.save = save
    }
}

extension WinGameMode {
    /// The press's system steps (T114): Best performance where `setsOverlay`, then the background processes lowered.
    /// Each change is written down before the next one is made (the rule My jobs' `JobHands.save` keeps): written only
    /// at the end, a Steinra that died between the overlay and the file left Windows on Best performance and the
    /// processes lowered, with nothing for its next start to undo. An overlay written down whose set then failed is
    /// set back to itself - harmless.
    /// - ecoBefore, rateBefore: the laptop's GPU Eco and refresh rate before (nil off an ASUS laptop), which the laptop's
    ///   own write changes next. - order: `GameModeState.order`.
    public static func start(at now: Date, setsOverlay: Bool, ecoBefore: Bool?, rateBefore: Int?, lowering keys: [JobKey],
                             order: UInt64? = nil, hands: GameModeHands) -> GameModeState {
        var state = GameModeState(since: now, screenRateBefore: rateBefore, gpuEcoBefore: ecoBefore, order: order)
        hands.save(state)
        if setsOverlay, let before = hands.overlay() {
            state.overlayBefore = before
            hands.save(state)
            _ = hands.setOverlay(bestPerformance)
        }
        // The keys before the act, what was reached after it: ended in between, nothing knew which programs ran lowered (T205).
        state.lowered = keys.map { SlowedProcess(key: $0, priority: normalPriority) }
        hands.save(state)
        state.lowered = hands.lower(keys)
        hands.save(state)
        return state
    }
}

/// Games Windows runs on the power-saving GPU (Settings > System > Display > Graphics: "Power saving"), named on game
/// mode's card with a one-press fix to "High performance". Measured on the owner's laptop (PLAN.md "T114"): Metro Exodus
/// Enhanced was set to power saving, his other five games to high performance.
public enum GameGPU {
    /// Folders the stores install games into (lowercased, `\` around), and a path Windows' Game Bar matched as a game.
    static let libraryParts = ["\\steamapps\\common\\", "\\gog galaxy\\games\\", "\\xboxgames\\",  // not words: folder names
                               "\\ubisoft game launcher\\games\\", "\\ea games\\", "\\riot games\\", "\\epic games\\"]  // not words: folder names
    /// Under Epic Games: the engine and the launcher are not games.
    static let notGames = ["\\epic games\\ue_", "\\epic games\\launcher\\"]  // not words: folder names

    public static func isGame(_ path: String, known: Set<String>) -> Bool {
        let lower = path.lowercased()
        if known.contains(lower) { return true }
        guard lower.hasSuffix(".exe"), !notGames.contains(where: lower.contains) else { return false }
        return libraryParts.contains(where: lower.contains)
    }

    /// The GpuPreference number in one of Windows' values ("SwapEffectUpgradeEnable=1;GpuPreference=1;"): 0 let
    /// Windows decide, 1 power saving, 2 high performance; nil when the value holds none.
    public static func preference(_ value: String) -> Int? {
        for part in value.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pair.count == 2, pair[0].lowercased() == "gpupreference" { return Int(pair[1]) }
        }
        return nil
    }

    /// The games set to power saving, in the order Windows listed them. `known` = Game Bar's matched paths, lowercased.
    public static func powerSaving(_ values: [(path: String, value: String)], known: Set<String>) -> [String] {
        values.filter { preference($0.value) == 1 && isGame($0.path, known: known) }.map(\.path)
    }

    /// The value with high performance in place of the old preference; every other setting in it kept.
    public static func highPerformance(_ value: String) -> String {
        var parts = value.split(separator: ";").map(String.init)
        if let index = parts.firstIndex(where: { preference($0 + ";") != nil }) {
            parts[index] = "GpuPreference=2"  // not words: Windows' setting
        } else {
            parts.append("GpuPreference=2")  // not words: Windows' setting
        }
        return parts.joined(separator: ";") + ";"
    }
}

extension LaptopChoices {
    /// What game mode writes to an ASUS laptop over `plan`: Turbo with its overlay on mains power when a mains mode is
    /// chosen (so the undo has a mode to go back to; Battery Saver keeps the overlay as `plan` does), the separate GPU
    /// on, and the internal screen's highest rate with overdrive. On battery the battery mode stays: Turbo drains it.
    public func gamePlan(pluggedIn: Bool?, batterySaver: Bool, highRate: Int?) -> LaptopPlan {
        var plan = self.plan(pluggedIn: pluggedIn, batterySaver: batterySaver, highRate: highRate)
        if pluggedIn == true, modeOnPower != nil {
            plan.mode = .turbo
            plan.overlay = batterySaver ? nil : LaptopMode.turbo.overlay
        }
        plan.gpuEco = false
        if let highRate {
            plan.screenRate = highRate
            plan.overdrive = true
        }
        return plan
    }

    /// The write that ends game mode: `plan` for the power source now in force (the chosen mode and overlay), the GPU as
    /// chosen (Optimized for the power source now) or, never chosen, as it was before, and the screen's rate as Auto
    /// wants it now or as it was before, overdrive paired with it as G-Helper pairs them.
    public func afterGame(pluggedIn: Bool?, batterySaver: Bool, highRate: Int?, ecoBefore: Bool?, rateBefore: Int?) -> LaptopPlan {
        var plan = self.plan(pluggedIn: pluggedIn, batterySaver: batterySaver, highRate: highRate)
        plan.gpuEco = gpu.flatMap { $0.wantsEco(pluggedIn: pluggedIn ?? true) } ?? ecoBefore
        if screen != .auto, let rateBefore {
            plan.screenRate = rateBefore
            plan.overdrive = highRate.map { rateBefore == $0 }
        }
        return plan
    }
}
