import AppKit
import Foundation
import os
import PulseCore
import PulseProbes
import PulseText

/// Steinra updates itself (T204; owner, 2026-12-22: for everyone, by itself, at an idle moment - DECISIONS). Once a day it asks GitHub
/// for a newer release, downloads it and checks the maker's signature; at an idle moment it takes the new copy out beside itself,
/// closes, and `steinra update-swap` puts the new one in its place. It has no timer of its own: the sampler's look steps it.
@MainActor @Observable
final class SelfUpdater {
    static let shared = SelfUpdater()
    private init() {}

    private(set) var doing: UpdateDoing?
    private(set) var record = UpdateRecord()
    /// The last try to install the version that is ready came to nothing (`later`); not kept: another start is another try.
    private(set) var notInstalled = false
    /// The disk had no room for it: "try again" alone would have sent him to the button for ever (T223 on Windows).
    private(set) var diskFull = false
    /// nil until it is read, a moment after the start, and for good in a copy that never updates itself (a selftest, a printing copy).
    private(set) var place: UpdateInstall.Place?

    static let key = "updatesItself"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// Monitor's notification path: a title and a body.
    @ObservationIgnored var tell: ((String, String) -> Void)?

    @ObservationIgnored private let file = StoredJSON<UpdateRecord>(url: StoredJSON<UpdateRecord>.supportURL("update.json"), fresh: UpdateRecord())
    @ObservationIgnored private let app = Bundle.main.bundleURL
    @ObservationIgnored private let version = AppVersion(info: Bundle.main.infoDictionary)?.short ?? ""
    /// Awake time: neither the Mac's sleep nor a clock that is set makes a start or an idle minute look longer.
    @ObservationIgnored private var started: SuspendingClock.Instant?
    @ObservationIgnored private var idleSince: SuspendingClock.Instant?
    /// After an install that could not begin: not before this, and not for ever.
    @ObservationIgnored private var notBefore: SuspendingClock.Instant?
    @ObservationIgnored private var tries = 0
    @ObservationIgnored private var cleared = false
    /// The last Steinra ended without a word, as a crash does: this one looks for a fix at once and installs it as soon as it may.
    @ObservationIgnored private var afterCrash = false
    @ObservationIgnored private var work: Task<Void, Never>?
    private static let log = Logger(subsystem: ThisApp.bundleID, category: "updates")
    private nonisolated static var folder: URL { StoredJSON<UpdateRecord>.supportURL("update") }

    // MARK: Steinra's own steps

    /// At launch, in the one running Steinra: says what became of the update the last one closed for.
    func start(arguments: [String]) {
        guard WorkControl.shared.ownsFiles, !arguments.contains(where: { $0.hasSuffix("-selftest") }), !NewVersion.makersKey.isEmpty else { return }
        started = .now
        record = file.current()
        let last = GateFiles().state()
        let before = record, news = record.started(version, wentBack: UpdateInstall.wentBack(in: arguments))
        if record != before { save() }
        if case .updated(_, let to) = record.news { isNew = to == version }
        if let last, last.closedBy == nil { Task { await noteCrash(after: last.time) } }
        if record.ready == nil { Self.discard() }
        if let news { Self.log.notice("update: \(String(describing: news), privacy: .public)") }
        Task {
            _ = await readPlace()
            // Said once the new copy has run longer than the helper's trial: told earlier, it could still go back.
            guard case .updated = news, !arguments.contains("--open") else { return }
            try? await Task.sleep(for: .seconds(UpdateTrial.enough + UpdateTrial.gone))
            tell?(tf(.updUpdated, ["program": ThisApp.name, "version": version]), "")
        }
    }

    /// The report comes a moment after the crash, and Steinra may be opened again before it is there.
    private func noteCrash(after lastLook: Date) async {
        for wait in [0, CrashRestart.reportWait] {
            try? await Task.sleep(for: .seconds(wait))
            let crashes = await Task.detached(priority: .utility) { (CrashProbe.found(in: CrashProbe.folders()) ?? []).filter { $0.part == .app }.map(\.date) }.value
            guard UpdateRecord.followsCrash(closedBy: nil, lastLook: lastLook, crashes: crashes) else { continue }
            afterCrash = true
            record.lastLook = nil
            save()
            return
        }
    }

    /// Asked anew wherever a no throws a download away: an answer that was wrong for a moment at the start had done so (T239, T240).
    private func readPlace() async -> UpdateInstall.Place {
        let app = app, now = await Task.detached(priority: .utility) { UpdateInstall.place(of: app) }.value
        place = now
        return now
    }

    /// This copy may still be on its trial (`UpdateTrial`): nothing touches the old one beside it before that is over.
    /// Said once, at the start: a later look writes its own news over it, and a press in the first minutes threw the old copy away (T206).
    @ObservationIgnored private var isNew = false
    private var onTrial: Bool { isNew && !cleared }

    /// At every look of the sampler.
    func step(now: Date) {
        guard let started, let place, place != .developmentBuild else { return }
        let moment = moment
        if moment.allows(pressed: false) { idleSince = idleSince ?? .now } else { idleSince = nil }
        guard doing == nil, started.duration(to: .now) > .seconds(afterCrash ? UpdateMoment.afterCrash : UpdateMoment.afterStart) else { return }
        if !cleared, started.duration(to: .now) > .seconds(UpdateTrial.over) {
            // The old copy of an update whose helper was ended with the Mac.
            cleared = true
            if place == .replaceable { UpdateInstall.clear(beside: app) }
        }
        guard Self.isOn else { return }
        // First the look: a version that has waited here for days may have been taken back.
        if record.isDue(now: now) {
            run(.looking) { _ = await self.look(pressed: false) }
        } else if let ready = record.ready, place == .replaceable, !onTrial, let idleSince, idleSince.duration(to: .now) >= .seconds(afterCrash ? UpdateMoment.afterCrash : UpdateMoment.quiet), notBefore.map({ $0 <= .now }) ?? true {
            run(.installing(ready.version)) { await self.install(ready, pressed: false) }
        } else if let ready = record.ready, !ready.told, !ready.since.isWithin(UpdateMoment.patience, of: now) {
            record.ready?.told = true
            save()
            tell?(UpdateWords.line(doing: nil, record: record) ?? "", tf(.updateWaitingBody, ["app": ThisApp.name]))
        }
    }

    // MARK: His presses, in Settings

    func check() { run(.looking) { _ = await self.look(pressed: true) } }

    /// Whether Install now may be pressed: never while a clean-up or another app's update runs.
    var mayInstall: Bool { doing == nil && !moment.busy && !onTrial }

    func installNow() {
        guard mayInstall else { return }
        run(record.ready.map { .installing($0.version) } ?? .looking) {
            if self.record.ready == nil, await !self.look(pressed: true, fetching: true) { return }
            if let ready = await self.toInstall() { await self.install(ready, pressed: true) }
        }
    }

    /// The version to install now; none, and he is told why, where Steinra may not replace itself.
    private func toInstall() async -> UpdateRecord.Ready? {
        let now = await readPlace()
        guard now == .notReplaceable else { return now == .replaceable ? record.ready : nil }
        _ = record.toInstall(replaceable: false)
        save()
        Self.discard()
        return nil
    }

    /// His switch: off, what is being downloaded stops and what was downloaded goes; on, a version already seen is fetched now.
    func switched(on: Bool) {
        guard !on else {
            if case .out = record.news { record.lastLook = nil }
            return
        }
        work?.cancel()
        if case .installing = doing { return }
        guard let ready = record.ready else { return }
        record.ready = nil
        record.news = .out(ready.version)
        save()
        Self.discard()
    }

    // MARK: The work

    private func run(_ first: UpdateDoing, _ step: @escaping @MainActor () async -> Void) {
        guard doing == nil else { return }
        doing = first
        notInstalled = false
        work = Task {
            await step()
            doing = nil
        }
    }

    /// Asks, and fetches what is newer when his switch is on or he pressed Install now (`fetching`). true when a version is ready.
    private func look(pressed: Bool, fetching: Bool = false) async -> Bool {
        let rules = UpdateFetch.Rules(pressed: pressed)
        let answer = await UpdateFetch.data(ThisApp.releaseList, most: NewVersion.maxList, rules: rules)
        guard !Task.isCancelled else { return false }
        if case .failure(.spared) = answer {
            (record.lastLook, idleSince) = (Date(), nil)
            record.missed(nil)
            save()
            return false
        }
        let found = (try? answer.get()).map { NewVersion.look(releases: $0, system: .mac, installed: version) } ?? .unknown
        let now = await readPlace()
        // His switch may have gone off meanwhile.
        guard !Task.isCancelled else { return false }
        let offer = record.looked(found, now: Date(), wanted: fetching || Self.isOn, replaceable: now == .replaceable)
        save()
        if record.ready == nil, offer == nil { Self.discard() }
        Self.log.notice("update look: \(String(describing: found).prefix(200), privacy: .public)")
        if let offer {
            doing = .fetching(offer.version.description)
            let outcome = await Self.fetch(offer, rules, record: record)
            guard !Task.isCancelled else { Self.discard(); return false }
            switch outcome {
            case .success: record.fetched(offer, now: Date())
            case .failure(.unsigned(let signature)): record.refuse(offer, signature: signature)
            case .failure(.broken(.spared)): record.missed(nil)
            case .failure(.broken(.notSaved(let why))): record.missed(why == .diskFull ? .diskFull(offer.version.description) : nil)
            case .failure(.broken): record.missed()
            }
            if case .failure(let why) = outcome { Self.discard(); Self.log.error("update not taken: \(why.name, privacy: .public)") }
            save()
        }
        return record.ready != nil
    }

    private enum NotFetched: Error {
        case broken(UpdateFetch.Failure), unsigned(Data)
        /// For the log.
        var name: String { switch self { case .broken(let why): String(describing: why); case .unsigned: "unsigned" } }
    }

    /// The signature first: without one there is nothing to download, and under one that did not hold before the same file is not
    /// downloaded again. Off the main thread, and ended with the task that waits for it.
    private nonisolated static func fetch(_ offer: NewVersion.Offer, _ rules: UpdateFetch.Rules, record: UpdateRecord) async -> Result<Void, NotFetched> {
        discard()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let signature = try await UpdateFetch.data(offer.signature, most: NewVersion.maxSignature, rules: rules).get(), image = image(offer)
            if record.hasRefused(offer, signature: signature) { return .failure(.unsigned(signature)) }
            if let failure = await UpdateFetch.save(offer.file, as: image, most: offer.bytes, rules: rules) { return .failure(.broken(failure)) }
            try signature.write(to: image.appendingPathExtension("sig"), options: .atomic)
            return holds(offer) ? .success(()) : .failure(.unsigned(signature))
        } catch let failure as UpdateFetch.Failure { return .failure(.broken(failure)) } catch { return .failure(.broken(.notSaved(Refusal(error)))) }
    }
    private nonisolated static func image(_ offer: NewVersion.Offer) -> URL { folder.appendingPathComponent(offer.system.file(offer.version)) }
    private nonisolated static func holds(_ offer: NewVersion.Offer) -> Bool {
        let image = image(offer)
        guard let signature = try? Data(contentsOf: image.appendingPathExtension("sig")) else { return false }
        return UpdateSignature.holds(offer, file: image, signature: signature, key: NewVersion.makersKey)
    }
    /// The downloaded file and its signature; what an earlier update left beside the app goes with them.
    private nonisolated static func discard() { try? FileManager.default.removeItem(at: folder) }

    private func install(_ ready: UpdateRecord.Ready, pressed: Bool) async {
        doing = .installing(ready.version)
        guard let number = NewVersion.Number(ready.version), let mine = NewVersion.Number(version) else { return }
        let app = app, offer = NewVersion.Offer(version: number, system: .mac, bytes: ready.bytes)
        // Checked again: the file may have lain here for days.
        guard await Task.detached(priority: .userInitiated, operation: { Self.holds(offer) }).value else {
            Self.log.error("update: the file of \(ready.version, privacy: .public) changed on this Mac")
            record.ready = nil
            record.news = .out(ready.version)   // Said and offered again: with his switch off nothing fetches it by itself.
            record.lastLook = nil   // Fetched again with the next look.
            save()
            return Self.discard()
        }
        let trouble = await Task.detached(priority: .userInitiated) {
            UpdateInstall.prepare(Self.image(offer), version: number, beside: app, running: mine, work: Self.folder)
        }.value
        if let trouble {
            Self.log.error("update: \(ready.version, privacy: .public) not taken out of its file (\(String(describing: trouble), privacy: .public))")
            // A full disk passes: tried again ever more rarely, never given up. The wrong app stays the wrong app.
            guard trouble == .wrongApp else { return later(diskFull: trouble == .diskFull) }
            record.gaveUp(ready.version)
            save()
            return Self.discard()
        }
        // The next copy opens as this one stands: with the page he pressed on, or without the Dock icon he sent away.
        let words = ["update-swap", "--pid", String(getpid())] + (pressed ? ["--show"] : NSApp.activationPolicy() == .accessory ? ["--no-dock"] : [])
        guard let helper = await Task.detached(priority: .userInitiated, operation: { HelperProcess.startReady(words) }).value else {
            later()
            return UpdateInstall.clear(beside: app)
        }
        // He may have come back meanwhile, or an agent's job.
        guard moment.allows(pressed: pressed) else {
            HelperProcess.end(helper)
            return UpdateInstall.clear(beside: app)
        }
        record.closes(for: ready.version, from: version)
        // Unwritten, the new copy would not know that it is one, nor the old one that it had failed.
        guard save() else {
            HelperProcess.end(helper)
            record.installing = nil
            save()
            later()
            return UpdateInstall.clear(beside: app)
        }
        Self.log.notice("update: closing for \(ready.version, privacy: .public)")
        DockDelegate.closeForUpdate()
        // Still here: something kept Steinra open. Its helper goes too: it would open Steinra at the next close, beside the next try's (T233).
        try? await Task.sleep(for: .seconds(70))
        HelperProcess.end(helper)
        // The Mac slept meanwhile: these seconds count that and the helper's own do not, so it had not cleared yet (T235).
        UpdateInstall.clear(beside: app)
        DockDelegate.staysOpen()
        record.installing = nil
        save()
        later()
    }

    /// Not again for an hour, then two, four…
    private func later(diskFull: Bool = false) {
        notInstalled = true
        self.diskFull = diskFull
        tries += 1
        notBefore = .now + .seconds(min(86_400, 3600 * (1 << min(tries - 1, 5))))
    }

    private var moment: UpdateMoment {
        let work = WorkControl.shared, gate = GateKeeper.shared, disk = DiskStore.shared, leftovers = LeftoversStore.shared
        let uninstall = UninstallStore.shared, apps = UpdateAppsStore.shared
        let removals = disk.removing || leftovers.removing || uninstall.removing || BackgroundStore.shared.removing || apps.busy != nil
        // None of these outlasts Steinra: closing it would let every job they hold back run at once.
        let held = work.order.isOn || gate.gamerMode || work.conductor.isActing
        let reads = disk.scanning != nil || leftovers.scanning || uninstall.scanning || SSDStore.shared.measuring || apps.checking
        // Before the gate's first look nothing is known of its jobs.
        let jobs = gate.state.map { $0.waitsForRoom || !$0.running.isEmpty } ?? true
        let paused = !work.held.isEmpty || !work.stopping.isEmpty
        let window = NSApp.modalWindow != nil || NSApp.windows.contains { ($0.isVisible || $0.isMiniaturized) && $0.className != "NSStatusBarWindow" }
        return UpdateMoment(busy: removals || held, inUse: reads || jobs || paused || window)
    }

    /// At once, not in the background: Steinra may close right after.
    @discardableResult private func save() -> Bool {
        do { try file.save(record); return true } catch {
            Self.log.error("update.json not saved: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
