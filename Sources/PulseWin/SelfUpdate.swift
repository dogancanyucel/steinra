// Steinra installs its own updates (T204, owner 2026-12-22): once a day, while the switch in Settings is on, a worker reads the
// list of Steinra's releases (`WinUpdateFetch`); a newer one signed by the maker is downloaded to `%LOCALAPPDATA%\Steinra\update` and
// checked, and at an idle moment a copy of this Steinra installs it from outside (`WinUpdateSwap`). What a look leads to, what is kept
// and what Settings says are the Mac's rules too (`UpdateRecord`, `UpdateMoment`, `UpdateWords`). Only a copy the maker's Setup
// installed does any of this; one built here says that it does not.
import Foundation
import PulseCore
import PulseStore
import PulseText
import PulseWinProbes
import WinSDK

private let switchKey = "newVersionCheck"

/// Confirmations on the screen now (`confirm`).
nonisolated(unsafe) var questionsOpen = 0

/// What a worker found, taken at the strip's next step: the record is changed by one thread only.
private enum UpdateAnswer: Sendable {
    /// A metered connection, and nobody pressed: nothing was asked.
    case spared
    case looked(NewVersion.Look, replaceable: Bool)
    case fetched(NewVersion.Offer, UpdateFetched)
    /// Steinra still runs: the copy that installs said why, or never started (nil).
    case stillHere(WinUpdate.Outcome?)
    /// Nothing was begun: the disk does not hold the way there and back (`WinUpdate.room`).
    case noRoom
    /// Steinra may not change its own folder any more.
    case fixed
}
private enum UpdateFetched: Sendable { case whole, unsigned(Data), broken(WinUpdateFetch.Failure) }

private final class UpdateInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [UpdateAnswer] = []
    private var ended = false
    func put(_ answer: UpdateAnswer) { lock.withLock { answers.append(answer) } }
    func take() -> [UpdateAnswer] { lock.withLock { defer { answers = [] }; return answers } }
    /// He turned the switch off: a download under way ends, and what it brought is not kept.
    var stopped: Bool {
        get { lock.withLock { ended } }
        set { lock.withLock { ended = newValue } }
    }
}
private let updateInbox = UpdateInbox()
private let updateSwap = Settings.folder.map { WinUpdateSwap(folder: $0 + "\\update") }  // not words: a folder's name
private let updateFile = Settings.folder.map { StoredJSON<UpdateRecord>(url: URL(fileURLWithPath: $0 + "\\update.json"), fresh: UpdateRecord()) }  // not words: a file's name

/// `--force-update-card`, and `--fit-check`, which measures its words: the card as a released copy shows it with an update ready.
private let forcedCard = arguments.contains("--force-update-card") || arguments.contains("--fit-check")
private let canUpdate = releasedCopy && installedVersion != nil && !NewVersion.makersKey.isEmpty && updateSwap != nil

nonisolated(unsafe) private var updateOn = Settings.read(switchKey) != "off"
nonisolated(unsafe) var updateRecord = forcedCard ? cardRecord() : UpdateRecord() {
    didSet { if updateRecord != oldValue { redrawCard() } }
}
nonisolated(unsafe) var updateDoing: UpdateDoing? {
    didSet {
        if updateDoing != nil { updateNotInstalled = false }
        if updateDoing != oldValue { redrawCard() }
    }
}
/// The last try to install the version that is ready came to nothing (`later`): his press had no answer (T213). Not kept: another start
/// is another try.
nonisolated(unsafe) private var updateNotInstalled = false { didSet { if updateNotInstalled != oldValue { redrawCard() } } }
/// And why, when it was the disk's room (T223).
nonisolated(unsafe) private var updateNoRoom = false { didSet { if updateNoRoom != oldValue { redrawCard() } } }
/// The strip's steps since the start, two seconds each: they stand still while the PC sleeps and do not follow a clock that is set.
nonisolated(unsafe) private var updateSteps = 0
/// Steps in a row in which nothing stood in the way.
nonisolated(unsafe) private var updateIdle = 0
/// After an install that could not begin: not before this step, and ever later.
nonisolated(unsafe) private var updateNotBefore = 0
nonisolated(unsafe) private var updateTries = 0
/// The install under way was his press: his own window does not hold it back at the close either.
nonisolated(unsafe) private var updatePressed = false
/// He pressed Install now on a version that is not here yet: installed as soon as it is.
nonisolated(unsafe) private var updateInstallsNext = false
/// The last Steinra ended without a word, as a crash does: this one looks for a fix at once and installs it as soon as it may.
nonisolated(unsafe) private var updateAfterCrash = false
/// The update this start came from or left behind, until its end is known; `until`: the step at which that is waited for no longer.
nonisolated(unsafe) private var updateLeft: (plan: WinUpdate.Plan, until: Int)?

private func redrawCard() { if let mainWindow { InvalidateRect(mainWindow, nil, false) } }

private func cardRecord() -> UpdateRecord {
    var record = UpdateRecord()
    if let version = NewVersion.Number("0.1.10") {
        record.fetched(NewVersion.Offer(version: version, system: .windows, bytes: 1), now: Date())
    }
    record.lastLook = Date()
    return record
}

@discardableResult private func saveUpdateRecord() -> Bool {
    guard let updateFile else { return false }
    return (try? updateFile.save(updateRecord)) != nil
}

/// For the dot on the rail's Updates link: a version this copy will not get by itself, which the page there offers.
var newerVersion: String? {
    guard !forcedCard, canUpdate else { return nil }
    if let ready = updateRecord.ready { return ready.since.isWithin(UpdateMoment.patience, of: Date()) ? nil : ready.version }
    return switch updateRecord.news {
    case .refused(let version), .cannotReplace(let version), .wentBack(let version): version
    case .out(let version): updateOn ? nil : version
    default: nil
    }
}

func newVersionTitle(_ version: String) -> String { ThisApp.name + " " + version }

// MARK: - Steinra's own steps

/// At the start of his Steinra, before the gate's first state replaces the last one's.
func startSelfUpdate() {
    guard canUpdate, !measuringCopy, let updateSwap, let updateFile else { return }
    updateRecord = updateFile.current(tries: 3, wait: 0.1)
    updateAfterCrash = WinUpdate.followsCrash(gateFiles.state(), now: Date())
    if let plan = updateSwap.plan() {
        // The new one waits for the copy that watches it (a minute, and the Setup's own end); the old one only for a file being written.
        updateLeft = (plan, WinUpdate.steps(in: plan.to == installedVersion?.short ? 180 : 10))
    } else { began(wentBack: nil) }
}

/// What became of the update the last Steinra closed for, once it is known.
private func began(wentBack: String?) {
    guard let updateSwap, let have = installedVersion?.short else { return }
    let news = updateRecord.started(have, wentBack: wentBack)
    if updateAfterCrash { updateRecord.lastLook = nil }
    saveUpdateRecord()
    // Also what the last update could not delete: an agent's old `steinra mcp` still ran from it.
    if updateRecord.ready == nil { clean(updateSwap) }
    if case .updated = news { showToast(title: newVersionTitle(have), body: UpdateWords.line(doing: nil, record: updateRecord) ?? "", page: .settings, isSilent: true) }
}

/// The strip's step, every 2 s, after the gate's look (his Steinra only: `refresh` returns before it in a measuring copy).
func stepSelfUpdate(now: Date = Date()) {
    guard canUpdate, let updateSwap else { return }
    updateSteps += 1
    if let left = updateLeft {
        guard let outcome = updateSwap.outcome() ?? (updateSteps >= left.until ? .busy : nil) else { return }
        updateLeft = nil
        began(wentBack: outcome == .putBack ? left.plan.to : nil)
        if outcome == .refused { changedHere() }
        return
    }
    for answer in updateInbox.take() { take(answer, updateSwap, now: now) }
    updateIdle = momentNow().allows(pressed: false) ? updateIdle + 1 : 0
    guard updateOn, updateDoing == nil, updateSteps > WinUpdate.steps(in: updateAfterCrash ? UpdateMoment.afterCrash : UpdateMoment.afterStart) else { return }
    // First the look: a version that has waited here for days may have been taken back.
    if updateRecord.isDue(now: now) { look(pressed: false) } else if let ready = updateRecord.ready {
        if updateIdle >= WinUpdate.steps(in: updateAfterCrash ? UpdateMoment.afterCrash : UpdateMoment.quiet), updateSteps >= updateNotBefore {
            install(ready, pressed: false)
        } else if !ready.told, !ready.since.isWithin(UpdateMoment.patience, of: now) {
            updateRecord.ready?.told = true
            saveUpdateRecord()
            showToast(title: UpdateWords.line(doing: nil, record: updateRecord) ?? "", body: tf(.updateWaitingBody, ["app": ThisApp.name]), page: .settings, isSilent: true)
        }
    }
}

private func take(_ answer: UpdateAnswer, _ swap: WinUpdateSwap, now: Date) {
    updateDoing = nil
    switch answer {
    case .spared:
        updateRecord.lastLook = now
        updateRecord.missed(nil)
    case .looked(let look, let replaceable):
        let offer = updateRecord.looked(look, now: now, wanted: updateInstallsNext || (updateOn && !updateInbox.stopped), replaceable: replaceable)
        if let offer {
            updateDoing = .fetching(offer.version.description)
            let record = updateRecord
            Thread { updateInbox.put(.fetched(offer, fetch(offer, swap, record: record))) }.start()
        } else if updateRecord.ready == nil { clean(swap) }
    case .fetched(let offer, let outcome):
        switch outcome {
        // What he stopped stays "out", as `looked` left it.
        case _ where updateInbox.stopped: clean(swap)
        case .whole: updateRecord.fetched(offer, now: now)
        case .unsigned(let signature): updateRecord.refuse(offer, signature: signature)
        case .broken(.diskFull): updateRecord.missed(.diskFull(offer.version.description))
        case .broken(.notSaved): updateRecord.missed(nil)
        case .broken: updateRecord.missed()
        }
    case .stillHere(let outcome):
        updateRecord.installing = nil
        if outcome == .refused { changedHere() }
        later()
    case .noRoom:
        updateRecord.installing = nil
        later(noRoom: true)
    case .fixed:
        // It goes, and he is told: his press tried it there again and again as long as GitHub gave no answer (the Mac's T235).
        updateRecord.installing = nil
        if updateRecord.toInstall(replaceable: false) == nil { clean(swap) }
    }
    saveUpdateRecord()
    guard updateInstallsNext, updateDoing == nil else { return }
    updateInstallsNext = false
    if let ready = updateRecord.ready, momentNow().allows(pressed: true) { install(ready, pressed: true) }
}

/// The file was whole when it came and is no longer the maker's: fetched again with the next look, and said and offered until then, since
/// with his switch off nothing fetches it by itself.
private func changedHere() {
    if let ready = updateRecord.ready { updateRecord.news = .out(ready.version) }
    updateRecord.ready = nil
    updateRecord.lastLook = nil
    saveUpdateRecord()
    if let updateSwap { clean(updateSwap) }
}

/// Not again for an hour, then two, four…
private func later(noRoom: Bool = false) {
    updateNoRoom = noRoom
    updateNotInstalled = true
    updateTries += 1
    updateNotBefore = updateSteps + (WinUpdate.steps(in: 3600) << min(updateTries - 1, 5))
}

private func clean(_ swap: WinUpdateSwap) { Thread { swap.clean() }.start() }

/// What Steinra does at this moment. A job is no mere disturbance here as on the Mac: the Setup refuses while one runs (jobs.iss).
private func momentNow() -> UpdateMoment {
    let seen = { (window: HWND?) in window.map { IsWindowVisible($0) && !IsIconic($0) } ?? false }
    let jobs = gateState.map { !$0.waiting.isEmpty || !$0.running.isEmpty } ?? true
    let scans = diskScanning != nil || diskCleaning || driveMeasuring || goneScanning || goneMoving || uninstallReading || uninstallRunning != nil
    let updates = updatesBusy || bgReading || bgActing || loginReading || crashReading || reportLoading || autoSaving
    let laptop = gpuSwitching || gpuWaitingSince != nil || visualWriting
    let asks = asked != nil || !jobsAsked.isEmpty || questionsOpen > 0 || previewAsking
    return UpdateMoment(busy: jobs || jobControl.isActing || gameModeOn || scans || updates || laptop || asks,
                        inUse: seen(mainWindow) || seen(preview) || fullScreenOpen)
}

/// - pressed: a metered connection is his choice then.
private func look(pressed: Bool) {
    guard let app = programFolder, let have = installedVersion?.short else { return }
    updateDoing = .looking
    updateInbox.stopped = false
    Thread {
        if !pressed, MeteredConnection.isInUse() { return updateInbox.put(.spared) }
        updateInbox.put(.looked(lookAtReleases(installed: have), replaceable: WinUpdateSwap.mayReplace(app)))
    }.start()
}

/// GitHub's list read now and judged for this copy's version; blocks, so on a worker.
func lookAtReleases(installed: String) -> NewVersion.Look {
    guard case .success(let list) = WinUpdateFetch.data(ThisApp.releaseList, most: NewVersion.maxList) else { return .unknown }
    return NewVersion.look(releases: list, system: .windows, installed: installed)
}

/// The signature first: without one there is nothing to download, and under one that did not hold before the same file is not
/// downloaded again. Blocks, so on a worker; leaves nothing behind but a whole, checked Setup.
private func fetch(_ offer: NewVersion.Offer, _ swap: WinUpdateSwap, record: UpdateRecord) -> UpdateFetched {
    swap.clean()
    let version = offer.version.description
    var rules = WinUpdateFetch.Rules()
    rules.wanted = { !updateInbox.stopped }
    let signature: Data
    switch WinUpdateFetch.data(offer.signature, most: NewVersion.maxSignature, rules: rules) {
    case .success(let read): signature = read
    case .failure(let why): return .broken(why)
    }
    if record.hasRefused(offer, signature: signature) { return .unsigned(signature) }
    guard (try? FileManager.default.createDirectory(atPath: swap.folder, withIntermediateDirectories: true)) != nil,
          (try? signature.write(to: URL(fileURLWithPath: swap.signature(version)))) != nil else { swap.clean(); return .broken(.notSaved) }
    if let failure = WinUpdateFetch.save(offer.file, as: swap.setup(version), most: offer.bytes, rules: rules) { swap.clean(); return .broken(failure) }
    guard swap.isReady(offer) else { swap.clean(); return .unsigned(signature) }
    return .whole
}

/// Hands the update over to a copy of this Steinra, which checks the file again and then asks this one to close.
private func install(_ ready: UpdateRecord.Ready, pressed: Bool) {
    guard let updateSwap, let app = programFolder, let have = installedVersion?.short else { return }
    updateIdle = 0
    updatePressed = pressed
    updateRecord.closes(for: ready.version, from: have)
    // Unwritten, the new copy would not know that it is one, nor the old one that it had failed.
    guard saveUpdateRecord() else {
        updateRecord.installing = nil
        return later()
    }
    updateDoing = .installing(ready.version)
    let plan = WinUpdate.Plan(from: have, to: ready.version, bytes: ready.bytes, app: app)
    Thread {
        guard WinUpdateSwap.mayReplace(app) else { return updateInbox.put(.fixed) }
        let kept = updateSwap.write(plan) ? updateSwap.keep(plan) : .failed
        guard kept == .whole, updateSwap.start() else { return updateInbox.put(kept == .noRoom ? .noRoom : .stillHere(nil)) }
        // This Steinra ends here. When it does not, the copy has written why.
        for _ in 0..<60 where updateSwap.outcome() == nil { Sleep(1000) }
        updateInbox.put(.stillHere(updateSwap.outcome()))
    }.start()
}

/// Asked by the installing copy's close (Strip.swift), seconds after the moment was judged: an order, game mode, a question or a job begun
/// since would be lost with this Steinra.
func mayCloseForUpdate() -> Bool {
    if case .installing = updateDoing { return momentNow().allows(pressed: updatePressed) }
    return false
}

// MARK: - The card in Settings

/// His switch: off, what is being downloaded stops and what was downloaded goes; on, a version already seen is fetched now.
func toggleSelfUpdate() {
    guard canUpdate, !measuringCopy, let updateSwap else { return }
    updateOn.toggle()
    Settings.write(switchKey, updateOn ? "on" : "off")
    redrawCard()
    if updateOn {
        if case .out = updateRecord.news { updateRecord.lastLook = nil }
        return
    }
    updateInbox.stopped = true
    updateInstallsNext = false
    if case .installing = updateDoing { return }
    guard let ready = updateRecord.ready else { return }
    updateRecord.ready = nil
    updateRecord.news = .out(ready.version)
    saveUpdateRecord()
    clean(updateSwap)
}

func lookForUpdateNow() {
    guard canUpdate, !measuringCopy, updateLeft == nil, updateDoing == nil else { return }
    look(pressed: true)
}

/// His press, in the window that stands in the way of an idle moment: only that is set aside. With a job running nothing starts, and
/// the line beside the button says what is waited for.
func installUpdateNow() {
    guard canUpdate, !measuringCopy, updateLeft == nil, updateDoing == nil, momentNow().allows(pressed: true) else { return }
    if let ready = updateRecord.ready { return install(ready, pressed: true) }
    updateInstallsNext = true
    look(pressed: true)
}

/// The switch and what is asked of whom; under it what the last look found, with its button. A copy built here has one sentence
/// instead: it does not update itself.
func drawSelfUpdate(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    guard canUpdate || forcedCard else {
        return releasedCopy ? y : drawUpdateLine(p, t(.updateOwnBuild), button: nil, x: x, y: y, w: w, parts: &parts)
    }
    let below = drawSwitchCard(p, x: x, y: y, w: w, on: updateOn, title: tf(.updateItself, ["app": ThisApp.name]),
                               note: tf(.updateItselfNote, ["app": ThisApp.name]), target: .newVersionSwitch, parts: &parts)
    let line = [UpdateWords.line(doing: updateDoing, record: updateRecord, notInstalled: updateNotInstalled, diskFull: updateNoRoom), UpdateWords.checked(updateRecord)].compactMap { $0 }.joined(separator: "\n")
    return drawUpdateLine(p, line, button: updateButton(), x: x, y: below + 14, w: w, parts: &parts)
}

private func updateButton() -> MainTarget? {
    guard updateDoing == nil else { return nil }
    return switch UpdateWords.button(record: updateRecord) {
    case .install: .updateInstall
    case .page: .updatePage
    case .check: .updateLook
    }
}

private func drawUpdateLine(_ p: Painter, _ line: String, button: MainTarget?, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let title = switch button {
    case .updateInstall: t(.updateInstallNow)
    case .updatePage: t(.updatePage)
    default: t(.updCheckWindows)
    }
    let buttonW = button == nil ? 0 : p.width(title, 12, FW_SEMIBOLD) + 28 + 16
    let textW = w - 32 - buttonW
    let textH = wrappedHeight(p.context, line, p.f(12, FW_NORMAL), width: textW * p.k) / p.k
    let h = max(52, textH + 28), card = p.box(x, y, w, h), shows = p.isVisible(card)
    if shows {
        p.card(card)
        p.wrapped(line, x: x + 16, y: y + (h - textH) / 2, w: textW, 12, FW_NORMAL, Ink.white)
    }
    if !line.isEmpty { parts.append(Drawn(box: p.box(x, y, w - buttonW, h), target: .message) { line }) }
    if let button {
        let pill = p.pill(title, x: x + w - 16, y: y + (h - 28) / 2, fromRight: true, kind: .prominent, draw: shows)
        parts.append(Drawn(box: pill, target: button) { title })
    }
    return y + h
}
