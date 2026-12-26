// Game mode (T114; owner 2026-12-06, DECISIONS "T114": option B, Windows only, the button in the preview and on
// Overview; T115 the same day: it takes the Mac's gamer mode too). Pressed on: Windows' Best performance power mode on
// mains, the ASUS laptop's game plan (Turbo on mains, the separate GPU on, the highest rate: `LaptopChoices.gamePlan`
// through `applyLaptop`), this sign-in's windowless background processes at below-normal priority, and no new gate or
// run-order job starts (`laptopRoom`'s gamerMode). The preview's frame (GamerFrame.swift) lists the jobs to pause and
// the programs to quit; Overview's card says what changed and fixes games Windows runs on the power-saving GPU in one
// press. Pressed off, at Steinra's quit, or at its next start after a crash: every system change undone from
// `game.json`; a job he paused stays paused. The rules are PulseCore's `WinGameMode` / `GameGPU` / `WinGamerPick`.
import Foundation
import PulseCore
import PulseStore
import PulseText
import PulseWinProbes
import WinSDK

/// What game mode changed while it is on; nil = off.
nonisolated(unsafe) var gameMode: GameModeState?
var gameModeOn: Bool { gameMode != nil }
/// Games on the power-saving GPU as read when it went on (or after a fix).
nonisolated(unsafe) var gamePowerSaving: [String] = []
/// The card's answer to its last button.
nonisolated(unsafe) var gameNews: String?

func saveGameMode() {
    if let gameMode { JobsFile.game.save(gameMode); return }
    guard let file = JobsFile.game.file(GameModeState?.none) else { return }
    do { try file.remove() } catch {
        // Left as it was, the next start would end game mode again over the owner's later picks (T173): a state with
        // nothing to undo takes its place, and that start removes it (`recoverGameMode`).
        JobsFile.game.save(GameModeState.ended(at: Date()))
    }
}

/// The preview's and Overview's button.
func toggleGameMode() {
    if gameModeOn { endGameMode() } else {
        startGameMode()
        if gameModeOn { gamerStarted() }  // not on a measuring copy: it loaded his saved choice and quit his programs (T223)
    }
    if let preview { InvalidateRect(preview, nil, false) }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// Windows' calls for `WinGameMode.start`, `game.json` written at each step. Used on the one UI thread only, as
/// `windowsHands` (State.swift).
nonisolated(unsafe) let gameHands = GameModeHands(overlay: GameModeProbe.overlay, setOverlay: AsusLaptop.setOverlay,
                                                  lower: GameModeProbe.lower, save: { JobsFile.game.save($0) })

func startGameMode() {
    guard !gameModeOn, !measuringCopy else { return }
    // The last Steinra's list first: this press would write over what is still to be undone (T223).
    if JobsFile.game.isUnread { recoverGameMode(tries: 1) }
    guard !JobsFile.game.isUnread else {
        showToast(title: t(.gamerTitle), body: Refusal.notPermitted.text, page: .overview)
        return
    }
    let power = AsusLaptop.power()
    // My jobs' renders and commands keep running: the owner pauses the ones he picks in the preview's frame (T115, the
    // Mac's rule), and new ones wait at the gate (`laptopRoom`'s gamerMode). Their processes keep their priority, which
    // is My jobs' to set (the conductor's efficiency mode); so do Claude Code sessions', whose new jobs inherit it.
    readJobs()
    let skip = WinGameMode.kept(jobItems ?? [], members: { jobControl.members(of: $0) })
    let list = WorkProbe.read()
    let keys = list.map {
        WinGameMode.lowerable($0, windowed: GameModeProbe.windowedPIDs(), windowsFolder: windowsFolder,
                              ownPID: Int32(bitPattern: GetCurrentProcessId()), skip: skip)
    } ?? []
    gameMode = WinGameMode.start(at: Date(), setsOverlay: WinGameMode.setsOverlay(pluggedIn: power.pluggedIn,
                                                                                 batterySaver: power.batterySaver),
                                 ecoBefore: laptopModel == nil ? nil : gpuEcoNow,
                                 rateBefore: laptopModel == nil ? nil : laptopScreen?.rate, lowering: keys,
                                 order: list?.compactMap(\.order).max(), hands: gameHands)
    if laptopModel != nil { applyLaptop(); repaintLaptop() }
    gamePowerSaving = GameGPU.powerSaving(GameModeProbe.gpuPreferences() ?? [], known: GameModeProbe.knownGames())
    gameNews = nil
}

/// Undoes every change; also Steinra's quit (`quitting`) and the start after a crash (`recoverGameMode`).
func endGameMode(quitting: Bool = false) {
    guard let state = gameMode else { return }
    // Children a lowered process started meanwhile took its class: raised with it, also one whose parent ended first.
    let raised = state.toRaise(WorkProbe.read() ?? [])
    GameModeProbe.raise(raised)
    // One the conductor slows runs idle, so `raise` skips it, and it recorded the inherited class as its own (W1). The heirs go by name: told by their start
    // alone, one born after the clock was set back stayed below normal for its whole life (T223).
    jobControl.gameModeEnded(lowered: Set(raised.map(\.key)), since: state.since)
    // Only a game.json written before T115 names paused jobs (game mode paused them then); one the owner paused in the
    // frame stays paused (his Resume).
    for key in state.pausedJobs where jobControl.isPaused(key) { jobControl.resume(key) }
    if let before = state.overlayBefore { _ = AsusLaptop.setOverlay(before) }
    gameMode = nil
    saveGameMode()
    guard laptopModel != nil else { gameNews = nil; return }
    applyLaptop(after: state)
    repaintLaptop()
    // Turning the separate GPU off goes through a worker whose answer comes to the strip; at quit the strip is closing,
    // so the switch never ends and the next start writes no Eco (only Optimized is planned at start). The state is left
    // holding only the GPU, and the next start's `recoverGameMode` turns it off.
    let power = AsusLaptop.power()
    let wantsEco = laptopChoices.afterGame(pluggedIn: power.pluggedIn, batterySaver: power.batterySaver, highRate: nil,
                                           ecoBefore: state.gpuEcoBefore, rateBefore: nil).gpuEco
    if quitting, laptopModel?.hasGPUEco == true, wantsEco == true, gpuEcoNow == false {
        JobsFile.game.save(GameModeState(since: state.since, gpuEcoBefore: state.gpuEcoBefore))
    }
    gameNews = nil
}

/// When `keepGameHeirsNormal` last looked.
nonisolated(unsafe) var gameHeirsLookedAt: Date?

/// The strip's 2 s timer, at most every 5 s while game mode is on: a game a lowered launcher started since took its
/// below-normal class (`GameModeState.windowedHeirs`) and is raised to normal once it has a window; every heir is kept
/// on game.json (`noteHeirs`), so the end raises one whose parent ended before it. One process walk (~5 ms, PLAN.md
/// "T51 My jobs on Windows"); the taskbar's windows are read only when a lowered process has a child.
func keepGameHeirsNormal(now: Date = Date()) {
    guard var state = gameMode, !state.lowered.isEmpty,
          gameHeirsLookedAt.map({ !$0.isWithin(5, of: now) }) ?? true else { return }
    gameHeirsLookedAt = now
    guard let processes = WorkProbe.read() else { return }
    if state.noteHeirs(processes) {
        gameMode = state
        saveGameMode()
    }
    guard !(state.heirs ?? []).isEmpty else { return }
    let heirs = state.windowedHeirs(processes, windowed: GameModeProbe.windowedPIDs())
    GameModeProbe.raise(heirs.map { SlowedProcess(key: $0, priority: WinGameMode.normalPriority) })
}

/// At a start that finds no words, which ends there: what the last Steinra had lowered for a game, and Windows' power mode, are given back all the same,
/// as its paused jobs are (T223, D7). The laptop's part - the GPU, the screen - stays in game.json for the next whole start.
func giveBackGameMode() {
    guard let state = JobsFile.game.load(fresh: GameModeState?.none), !state.lowered.isEmpty || state.overlayBefore != nil else { return }
    GameModeProbe.raise(state.toRaise(WorkProbe.read() ?? []))
    if let before = state.overlayBefore { _ = AsusLaptop.setOverlay(before) }
    var left = state
    (left.lowered, left.heirs, left.overlayBefore) = ([], nil, nil)
    JobsFile.game.save(left)
}

/// When a game.json the start could not read was last asked again.
nonisolated(unsafe) private var gameModeUnread = AskAgain()

/// The strip's 2 s timer. A backup or a scanner held game.json as Steinra started, and nothing read it again: the programs a dead Steinra had lowered for a game
/// stayed so, with Windows' power mode and the GPU, under pages that said game mode is off (T223).
func readGameModeAgain(now: Date = Date()) {
    guard !gameModeOn, JobsFile.game.isUnread, gameModeUnread.isDue(now) else { return }
    gameModeUnread.tried(now)
    recoverGameMode(tries: 1)
}

/// At start, after the laptop's own write: a game.json left by a Steinra that died with game mode on is undone.
func recoverGameMode(tries: Int = 10) {
    guard let state = JobsFile.game.load(fresh: GameModeState?.none, tries: tries) else { return }
    guard state.undoesSomething else { saveGameMode(); return }
    gameMode = state
    endGameMode()
}

/// Each game on the power-saving GPU set to high performance; Windows reads it at the game's next start.
func fixGameGPUs() {
    guard let values = GameModeProbe.gpuPreferences() else { return }
    var fixed: [String] = []
    var refused: Int?
    for (path, value) in values where gamePowerSaving.contains(path) {
        let answer = GameModeProbe.setGPUPreference(path, GameGPU.highPerformance(value))
        if answer == 0 { fixed.append(gameName(path)) } else { refused = answer }
    }
    gamePowerSaving = GameGPU.powerSaving(GameModeProbe.gpuPreferences() ?? [], known: GameModeProbe.knownGames())
    gameNews = !fixed.isEmpty ? tf(.gameGPUFixed, ["game": fixed.joined(separator: ", ")])
        : refused.map { tf(.refusalSystemCodeWindows, ["code": String($0)]) }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// A game's name for the card: its program's file name without ".exe".
func gameName(_ path: String) -> String {
    let file = path.split(separator: "\\").last.map(String.init) ?? path
    return file.lowercased().hasSuffix(".exe") ? String(file.dropLast(4)) : file
}

/// Overview's card while game mode is on, from `y`; returns its height in points.
func drawGameCard(_ p: Painter, pad: Double, inner: Double, y top: Double, parts: inout [Drawn]) -> Double {
    guard let state = gameMode else { return 0 }
    let helpFont = p.f(12, FW_NORMAL)
    let helpHeight = wrappedHeight(p.context, t(.gameModeHelp), helpFont, width: (inner - 28) * p.k) / p.k
    let titleRoom = inner - 28 - (p.width(t(.gameModeOff), 12, FW_SEMIBOLD) + 28) - 12
    let titleHeight = p.eyebrowHeight(t(.gamerTitle), room: titleRoom)
    // Each line wraps: two games' names were past the card's edge, and its last one ends with whatever Windows answered (T261).
    let lowered = tf(.gameLowered, ["count": numberText(state.lowered.count)]), slow = tf(.gameGPUSlow, ["game": gamePowerSaving.map(gameName).joined(separator: ", ")])
    func height(_ words: String, _ size: Int32, _ weight: Int32) -> Double { max(20, wrappedHeight(p.context, words, p.f(size, weight), width: (inner - 28) * p.k) / p.k) }
    let loweredH = height(lowered, 13, FW_SEMIBOLD), slowH = height(slow, 13, FW_NORMAL), newsH = gameNews.map { height($0, 12, FW_SEMIBOLD) } ?? 0
    var h = 14 + titleHeight + 8 + helpHeight + 10 + loweredH + 2
    if !gamePowerSaving.isEmpty { h += 10 + slowH + 2 + 34 }
    if gameNews != nil { h += 8 + newsH }
    h += 14
    p.card(p.box(pad, top, inner, h))
    var y = top + 14
    let off = p.pill(t(.gameModeOff), x: pad + inner - 14, y: y - 4, fromRight: true, kind: .prominent)
    p.eyebrow(t(.gamerTitle), x: pad + 14, y: y, room: titleRoom)
    parts.append(Drawn(box: off, target: .gameModeOff) { t(.gameModeOff) + ", " + t(.gamerTitle) })
    y += titleHeight + 8
    p.wrapped(t(.gameModeHelp), x: pad + 14, y: y, w: inner - 28, 12, FW_NORMAL, Graphite.dim)
    y += helpHeight + 10
    p.wrapped(lowered, x: pad + 14, y: y, w: inner - 28, 13, FW_SEMIBOLD, Ink.white)
    parts.append(Drawn(box: p.box(pad + 14, y, inner - 28, loweredH), target: .message) { lowered })
    y += loweredH + 2
    if !gamePowerSaving.isEmpty {
        y += 10
        p.wrapped(slow, x: pad + 14, y: y, w: inner - 28, 13, FW_NORMAL, Ink.amber)
        y += slowH + 2
        let fix = p.pill(t(.gameGPUFix), x: pad + 14, y: y, kind: .plain)
        parts.append(Drawn(box: fix, target: .gameGPUFix) { t(.gameGPUFix) + ", " + slow })
        y += 34
    }
    if let news = gameNews {
        y += 8
        p.wrapped(news, x: pad + 14, y: y, w: inner - 28, 12, FW_SEMIBOLD, Graphite.accent)
        parts.append(Drawn(box: p.box(pad + 14, y, inner - 28, newsH), target: .message) { news })
        y += newsH
    }
    return h
}
