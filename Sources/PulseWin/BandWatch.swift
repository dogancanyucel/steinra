import PulseCore
import PulseWinProbes
import WinSDK

// T201: no title bar under the strip (`StripBand` says why). A window is checked the moment it is dropped after a drag,
// shown or brought back from the taskbar; the strip's 2 s timer sweeps the rest (a window restored from maximized to a
// place in the band, a program moving its own window), as event hooks for every move would fire on each mouse step.

nonisolated(unsafe) var bandMoves = StripBand.Moves()
nonisolated(unsafe) var bandHooks: [HWINEVENTHOOK] = []

/// The band the strip holds and the work area it leaves, while the shell keeps it reserved; nil otherwise (no taskbar
/// yet, or a full-screen program has the screen: the strip is under it then and holds nothing).
func reservedBand() -> (band: StripBand.Box, work: StripBand.Box)? {
    guard registeredAppBar, !fullScreenOpen, let strip else { return nil }
    var band = RECT(), work = RECT()
    guard GetWindowRect(strip, &band), SystemParametersInfoW(UINT(SPI_GETWORKAREA), 0, &work, 0) else { return nil }
    return (StripBand.Box(left: band.left, top: band.top, right: band.right, bottom: band.bottom),
            StripBand.Box(left: work.left, top: work.top, right: work.right, bottom: work.bottom))
}

func bandNow() -> Double { Double(GetTickCount64()) / 1000 }

/// The strip's timer: every shown window but Steinra's own.
func sweepBand() {
    guard let (band, work) = reservedBand() else { return }
    _ = BandKeeper.sweep(band: band, work: work, moves: &bandMoves, now: bandNow(), own: GetCurrentProcessId())
}

/// A drop, a show or a restore from the taskbar, of another program's top-level window (WINEVENT_SKIPOWNPROCESS).
let bandEvent: WINEVENTPROC = { _, _, window, object, child, _, _ in
    // OBJID_WINDOW (0) and CHILDID_SELF (0): the window itself, not a caret, a cursor or a part inside it.
    guard object == 0, child == 0, let window, let (band, work) = reservedBand() else { return }
    BandKeeper.keepClear(window, band: band, work: work, moves: &bandMoves, now: bandNow())
}

/// Hooks the three events once; their callbacks come through this thread's message loop (WINEVENT_OUTOFCONTEXT).
func watchBand() {
    guard bandHooks.isEmpty else { return }
    let flags = DWORD(WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS)
    for event in [EVENT_SYSTEM_MOVESIZEEND, EVENT_SYSTEM_MINIMIZEEND, EVENT_OBJECT_SHOW] {
        if let hook = SetWinEventHook(DWORD(event), DWORD(event), nil, bandEvent, 0, 0, flags) { bandHooks.append(hook) }
    }
}
