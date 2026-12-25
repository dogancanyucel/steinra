import AppKit
import SwiftUI
import PulseCore
import PulseText
import PulseProbes

/// What the menu bar shows when clicked (owner, 2026-11-12: "make the top dock a small preview, glass … drop the
/// other preview"): the small ring-gauge preview, always in Apple's Glass. The floating always-on-top panel it replaces was
/// removed the same day at the owner's word; the popover closes when the owner clicks away, so it costs nothing unseen.
struct MenuPanel: View {
    static let width: CGFloat = 280
    /// The preview's own coordinate space, from its top edge: where the gamer lists start is read in it (T101).
    /// `nonisolated`: a constant string, read from `onGeometryChange`'s Sendable closure off the main actor.
    nonisolated static let space = "menuPanel"
    @Environment(Monitor.self) private var monitor
    /// Always Glass (owner, 2026-11-12: "her zaman cam"), whatever the main window's theme.
    private let theme = PulseTheme.glass
    /// Optimize opens a list right here instead of the window (owner, 2026-11-12: "no window should open, the system
    /// should be optimized right there"). Every suggestion starts ticked; one tap quits the ticked ones — the owner sees the list first.
    @State private var optimizing = false
    @State private var jobs = JobsStore()
    @State private var unticked: Set<String> = []
    @State private var result: String?
    /// Whether the read Optimize's press asked for got a list; nil while it runs. The list shows only what that read
    /// brought — the store keeps the last opening's candidates, and a list minutes old could name an app already closed
    /// or one now in front.
    @State private var listRead: Bool?
    /// What that read suggests, ticked. Gamer mode's section reads the same store every 5 s: drawn from there, an app that grew past the
    /// line came ticked under the pointer, and the one press quit it too (T206).
    @State private var suggested: [Candidate] = []
    /// The ⏻'s question is open, with the number of agents' jobs the quit would end (T90).
    @State private var quitEnds: Int?
    /// T101's saved choice, offered once when gamer mode is turned on: the saved lines running now, and the pause tick.
    @State private var offer: [RunningEntry] = []
    @State private var offerPause = false
    @State private var offering = false
    /// His ticks in gamer mode's frame, from the press that turns it on: this view's state stays while the preview is closed.
    @State private var gamerChoice = GamerPick.Choice()
    /// Optimize's yes is being held against the jobs of now.
    @State private var quitting = false

    var body: some View {
        let s = monitor.sample
        let m = s?.memory
        let ramFraction = m.map { Double($0.used) / Double(max($0.total, 1)) }
        let socC = s?.temperatures.socMax
        VStack(spacing: 10) {
            header(m)
            if let words = monitor.filling { FillingRow(title: words.title) { MainWindowOpener.show(.jobs) } }
            if !monitor.menuLabel.warnings.isEmpty { WarningRow(reasons: monitor.menuLabel.warnings, act: act) }
            if let s, !s.longJobs.isEmpty { JobRow(jobs: s.longJobs, now: s.time) { MainWindowOpener.show(.jobs) } }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                gauge(t(.gaugeRAM), fraction: ramFraction, value: m.map { Format.bytes($0.used) } ?? "—",
                      color: Neon.color(Levels.memory(freePercent: m?.freePercent)),
                      metric: .memory, scaleMax: m.map { Double($0.total) / 1_073_741_824 })
                gauge(t(.gaugeCPU), fraction: s?.cpu.map { $0 / 100 }, value: Format.percent(s?.cpu),
                      color: Neon.color(Levels.load(s?.cpu)), metric: .cpu, scaleMax: 100)
                gauge(t(.gaugeGPU), fraction: s?.gpu.map { $0 / 100 }, value: Format.percent(s?.gpu),
                      color: Neon.color(Levels.load(s?.gpu)), metric: .gpu, scaleMax: 100)
                // The dial runs 30–105 °C: below 30 °C an M-series die is idle; Apple throttles in the high 90s.
                gauge(t(.gaugeSoC), fraction: socC.map { ($0 - 30) / 75 }, value: Format.celsius(socC),
                      color: Neon.color(Levels.soc(socC)), metric: .soc, scaleMax: 105)
            }
            stats(s)
            VStack(alignment: .leading, spacing: 5) {
                SmallCaption(text: t(.panelInMenuBar))
                    .foregroundStyle(theme.dim).accessibilityHidden(true)
                LabelChoiceRow()
            }
            if optimizing { optimizeList }
            // Opens right above its button (owner, 2026-12-06: it opened in the top frame, far from where he pressed).
            if GateKeeper.shared.gamerMode {
                GamerSection(jobs: jobs, choice: $gamerChoice, quit: quitForGame)
            }
            // The bottom frame split in two (owner, 2026-12-06: the gamer button in the header was not seen): Optimize
            // on the left, T101's gamer mode on the right, filled while on. While Optimize's list is open, gamer mode
            // takes the whole row.
            HStack(spacing: 8) {
                if !optimizing {
                    bottomButton(t(.panelOptimize), symbol: "bolt.fill", color: Neon.cyan, filled: false) { startOptimize() }
                        .help(t(.panelOptimizeHelp))
                }
                let gamer = GateKeeper.shared.gamerMode
                bottomButton(t(.gamerTitle), symbol: gamer ? "gamecontroller.fill" : "gamecontroller", color: Neon.amber,
                             filled: gamer) { toggleGamer() }
                    .help(t(.gamerTitle)).accessibilityAddTraits(gamer ? .isSelected : [])
            }
            // One height for both when a long language's Optimize takes two lines.
            .fixedSize(horizontal: false, vertical: true)
            .confirmationDialog(t(.gamerOfferTitle), isPresented: $offering, titleVisibility: .visible) {
                Button(t(.commonOK), role: .destructive) { actOnOffer() }
                Button(t(.commonCancel), role: .cancel) {}
            } message: {
                Text(offerText)
            }
        }
        .padding(12)
        .frame(width: Self.width)
        .coordinateSpace(.named(Self.space))
        .fitsWindowHeight()
        .environment(\.pulseTheme, theme)
        .onAppear { monitor.viewerAppeared() }
        .onDisappear {
            monitor.viewerDisappeared()
            // Opened hours later, it would offer what ran then, every row ticked (T196).
            closeOptimize()
        }
        .confirmationDialog(tf(.jobsQuitTitle, ["app": ThisApp.name]),
                            isPresented: Binding(get: { quitEnds != nil }, set: { if !$0 { quitEnds = nil } }),
                            titleVisibility: .visible) {
            Button(t(.commonQuit), role: .destructive) { Self.quitForReal() }
            Button(t(.commonCancel), role: .cancel) {}
        } message: {
            Text(tf(.quitJobsWaiting, ["app": ThisApp.name, "count": numberText(quitEnds ?? 0)]))
        }
    }

    /// The owner's quit. While an agent's job waits at the gate it asks first (owner, 2026-11-29, T90; on the Mac too,
    /// 2026-12-05), since quitting ends those waits without starting them; Cancel keeps Steinra running.
    private func ownerQuits() {
        let gate = GateKeeper.shared
        let ends = gate.state?.endedByOwnerQuit(cancelled: gate.cancelled) ?? 0
        if ends > 0 { quitEnds = ends } else { Self.quitForReal() }
    }

    private static func quitForReal() {
        DockDelegate.quitForReal = true
        DockDelegate.closedBy = .owner
        DockDelegate.terminate()
    }

    private func startOptimize() {
        closeOptimize()
        optimizing = true
        unticked = []
        Task {
            let read = await jobs.refresh()
            suggested = read ? FreeUpPlanner.plan(jobs.candidates).suggestions : []
            listRead = read
            // One press quits every ticked row here, without a question: a simulator an agent may come back to is his to tick.
            unticked = Set(suggested.filter { $0.simulator != nil }.map(\.id))
        }
    }

    private func closeOptimize() {
        optimizing = false
        result = nil
        listRead = nil
    }

    /// One button for the most urgent reason: memory opens Optimize right here, as the panel's own button does; the
    /// others open the page where the owner can act.
    private func act(_ r: WarningReason) {
        switch r {
        case .pressure: startOptimize()
        case .disk: MainWindowOpener.show(.disk)
        case .job, .heat: MainWindowOpener.show(.jobs)
        }
    }

    private func header(_ m: MemorySnapshot?) -> some View {
        let level = m?.pressure ?? .unknown
        let color: Color = switch level {
        case .normal: Neon.cyan
        case .warning: Neon.amber
        case .critical: Neon.red
        case .unknown: theme.dim
        }
        // 256 pt hold the name, the pressure pill and three 22 pt buttons; the name never gives way (it read "STEIN…"
        // next to "PRESSUR…", measured 2026-11-22), the pill's words shrink first in a long language.
        return HStack(spacing: 6) {
            Text(capitals(ThisApp.name)).font(.system(size: 12, weight: .heavy, design: .rounded)).tracking(2)
                .foregroundStyle(theme.text).fixedSize()
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(capitals(tf(.panelPressure, ["value": m?.freePercent.map { percentText(100 - $0) } ?? level.label])))
                    .font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(color)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
            .accessibilityElement(children: .combine)
            // The buttons' 22 pt frames already hold air around their 11 pt symbols, so they sit with no gap.
            HStack(spacing: 0) { headerButtons }
        }
    }

    /// Gamer mode on or off. Turned on with a saved choice, it reads what runs now and offers that choice once — the
    /// owner's press alone never quits anything (HARD RULES; his pick, 2026-12-06). Cancel keeps gamer mode on.
    private func toggleGamer() {
        let gate = GateKeeper.shared
        gate.gamerMode.toggle()
        guard gate.gamerMode else { return }
        let saved = GamerSection.saved.current()
        gamerChoice = GamerPick.Choice(saved)
        jobs.message = nil
        guard !saved.isEmpty else { return }
        Task {
            // Whether an app that stands open in a saved simulator does anything there is told by two reads.
            if saved.ids.contains(where: OpenSimulator.isID), await jobs.refresh() { try? await Task.sleep(for: .seconds(1)) }
            // Without a list there is nothing to offer: the store still holds the last opening's.
            offer = await jobs.refresh() ? GamerPick.offer(saved, entries: jobs.running, hosts: jobs.hosts) : []
            offerPause = saved.pauseJobs
            offering = gate.gamerMode && (!offer.isEmpty || offerPause)
        }
    }

    private var offerText: String {
        var lines: [String] = []
        if !offer.isEmpty {
            lines.append(tf(.gamerQuitTicked, ["count": numberText(offer.count)]) + " — " + offer.map(\.title).joined(separator: ", "))
            lines.append(Candidate.quitBody(offer.compactMap(\.quit)))
        }
        if offerPause { lines.append(t(.gamerPauseAll)) }
        return lines.joined(separator: "\n")
    }

    private func actOnOffer() {
        let asked = offer, pause = offerPause
        offer = []
        Task {
            if !asked.isEmpty { await quitForGame(asked) }
            if pause { _ = await WorkControl.shared.pauseAll() }
        }
    }

    /// What he said yes to in gamer mode, the saved choice's question or Quit ticked's. What went is of his choice still, without its tick.
    private func quitForGame(_ asked: [RunningEntry]) async {
        let went = await jobs.quit(asked.compactMap(\.quit), news: $jobs.message)
        gamerChoice.quit(asked.filter { e in went.contains { $0 == e.quit } }.map(\.id))
    }

    private func bottomButton(_ title: String, symbol: String, color: Color, filled: Bool,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // One line down to 9 pt, as English's "Optimize memory" stands; two at 12 pt where that is not enough (17 of
            // 106 languages, 2026-12-19).
            ViewThatFits(in: .horizontal) {
                ForEach([12, 11, 10, 9], id: \.self) { size in
                    Label(title, systemImage: symbol).font(.system(size: size, weight: .semibold, design: .rounded)).lineLimit(1)
                }
                Label(title, systemImage: symbol).font(.system(size: 12, weight: .semibold, design: .rounded))
                    .lineLimit(2).minimumScaleFactor(0.7)
            }
                .foregroundStyle(filled ? .white : color).frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, 8).padding(.horizontal, 6)
                .background(color.opacity(filled ? 0.85 : 0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(color.opacity(0.3), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var headerButtons: some View {
        Button { MainWindowOpener.show(.overview) } label: {
            Image(systemName: "macwindow").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.dim)
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(tf(.panelOpenApp, ["app": ThisApp.name])).accessibilityLabel(tf(.panelOpenApp, ["app": ThisApp.name]))
        // T60: Settings, a page of the main window; it was reachable only from the app menu (⌘,), which the preview lacks.
        Button { MainWindowOpener.show(.settings) } label: {
            Image(systemName: "gearshape").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.dim)
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(t(.sidebarSettings)).accessibilityLabel(t(.sidebarSettings))
        // The one real quit (T35): the Dock's Quit and ⌘Q only put Steinra back in the menu bar.
        Button { ownerQuits() } label: {
            Image(systemName: "power").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.dim)
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(tf(.panelQuitApp, ["app": ThisApp.name])).accessibilityLabel(tf(.panelQuitApp, ["app": ThisApp.name]))
    }

    private func gauge(_ title: String, fraction: Double?, value: String, color: Color, metric: Metric,
                       scaleMax: Double?) -> some View {
        VStack(spacing: 6) {
            ZStack {
                RingGauge(fraction: fraction, color: color)
                VStack(spacing: 0) {
                    Text(value).font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(theme.text).multilineTextAlignment(.center)
                        // Two lines for a language that spells the unit out (Georgian's "15,6 გიგაბაიტი").
                        .minimumScaleFactor(0.6).lineLimit(2)
                    SmallCaption(text: title)
                        .foregroundStyle(theme.dim)
                }
                .padding(.horizontal, 10)
            }
            .frame(width: 84, height: 84)
            Sparkline(runs: monitor.history[metric]?.runs(since: Date().timeIntervalSince1970 - 600, maxPoints: 60) ?? [],
                      maxValue: scaleMax, color: color)
                .frame(height: 18)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(theme == .graphite ? Neon.card : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + " " + value)
    }

    private func stats(_ s: Sample?) -> some View {
        let swap = s?.memory?.swapUsed
        let b = s?.battery
        let diskPct = s?.disk.map { Double($0.free) / Double(max($0.total, 1)) * 100 }
        // Plain text while fine or unread; amber and red by the same rule as Overview's cards (`Levels`).
        func ink(_ l: Level?) -> Color { l == nil || l == .normal ? theme.text : Neon.color(l) }
        return VStack(spacing: 5) {
            statRow(t(.panelSwap), swap.map { Format.bytes($0) } ?? "—", ink(Levels.swap(bytes: swap)))
            statRow(t(.panelSSD), Format.celsius(s?.temperatures.ssd), theme.text)
            statRow(b?.isCharging == true ? t(.panelBattery) + " ⚡︎" : t(.panelBattery),
                    b.map { factLine([$0.percent.map { percentText($0) } ?? "—",
                                      $0.healthPercent.map { tf(.panelBatteryHealth, ["percent": Format.percent($0)]) }]) }
                        ?? (s?.hasNoBattery == true ? t(.batteryNone) : "—"),
                    ink(Levels.battery(percent: b?.percent)))
            statRow(t(.panelDiskFree), s?.disk.map { factLine([Format.diskBytes($0.free), Format.percent(diskPct)]) } ?? "—",
                    ink(s?.disk.flatMap { Levels.disk(free: $0.free, total: $0.total) }))
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(theme == .graphite ? Neon.card : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func statRow(_ title: String, _ value: String, _ color: Color) -> some View {
        HStack {
            SmallCaption(text: title).foregroundStyle(theme.dim)
            Spacer()
            Text(value).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(color)
                .multilineTextAlignment(.trailing)
        }
        // Wraps where both do not fit: the preview's height is its content's, and without this both ended in "…".
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

extension MenuPanel {
    @ViewBuilder var optimizeList: some View {
        let chosen = suggested.filter { !unticked.contains($0.id) }
        let bytes = chosen.reduce(UInt64(0)) { $0 + $1.bytes }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SmallCaption(text: t(.panelOptimizeTitle)).foregroundStyle(theme.dim)
                Spacer()
                Button { closeOptimize() } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(theme.dim) }
                    .buttonStyle(.plain).accessibilityLabel(t(.panelCloseOptimize))
            }
            if let r = result {
                Text(r).font(.system(size: 11)).foregroundStyle(theme.text).fixedSize(horizontal: false, vertical: true)
            } else if listRead == nil {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            } else if listRead == false {
                Text(t(.refusalProcessesUnread)).font(.system(size: 11)).foregroundStyle(theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            } else if suggested.isEmpty {
                Text(tf(.panelNothingToClose, ["app": Format.bytes(300 << 20), "service": Format.bytes(100 << 20)])).font(.system(size: 11)).foregroundStyle(theme.dim)
            } else {
                ForEach(suggested) { c in
                    let on = !unticked.contains(c.id)
                    Button { if on { unticked.insert(c.id) } else { unticked.remove(c.id) } } label: {
                        HStack(spacing: 6) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 12))
                                .foregroundStyle(on ? Neon.cyan : theme.dim)
                            Text(c.title).font(.system(size: 11)).foregroundStyle(theme.text).lineLimit(1)
                            Spacer()
                            Text(Format.bytes(c.bytes)).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(theme.text)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    quitting = true
                    Task { await jobs.quit(chosen, news: $result); quitting = false }
                } label: {
                    Text(tf(.panelFree, ["size": Format.bytes(bytes)])).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                        .background(Neon.red.opacity(chosen.isEmpty || quitting ? 0.3 : 0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(chosen.isEmpty || quitting)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// The disk fills up now (T299): how soon it is full, and the way to who writes.
struct FillingRow: View {
    let title: String
    let open: () -> Void
    @Environment(\.pulseTheme) private var theme

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "externaldrive.badge.exclamationmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Neon.red).accessibilityHidden(true)
            Text(title).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(theme.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(PulseSection.jobs.title, action: open)
                .buttonStyle(.plain).font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(Neon.red)
                .padding(.horizontal, 8).padding(.vertical, 4).background(Neon.red.opacity(0.16), in: Capsule())
        }
        .padding(8)
        .background(Neon.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Neon.red.opacity(0.35), lineWidth: 1))
    }
}

/// The menu bar label's warning, spelled out in the preview (T24; owner, 2026-11-14: the preview shows the same as the
/// label). Its own view so `--label-selftest` can draw it without a menu bar click.
struct WarningRow: View {
    let reasons: [WarningReason]
    let act: (WarningReason) -> Void
    @Environment(\.pulseTheme) private var theme

    static func title(_ r: WarningReason) -> String {
        switch r {
        case .pressure: t(.warnButtonOptimize)
        case .disk: t(.warnButtonCleanUp)
        case .job, .heat: PulseSection.jobs.title
        }
    }

    var body: some View {
        let first = reasons[0]
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Neon.red).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(reasons, id: \.self) { r in
                    Text(r.text).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            Button(Self.title(first)) { act(first) }
                .buttonStyle(.plain).font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(Neon.red)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Neon.red.opacity(0.16), in: Capsule())
        }
        .padding(8)
        .background(Neon.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Neon.red.opacity(0.35), lineWidth: 1))
    }
}

/// The long jobs behind the menu bar's hourglass (T25; owner, 2026-11-14: a row in the preview too): one line each with
/// its frames and time left, and one button to My jobs, where they can be paused or stopped. Its own view so
/// `--label-selftest` can draw it.
struct JobRow: View {
    let jobs: [LongJob]
    let now: Date
    let open: () -> Void
    @Environment(\.pulseTheme) private var theme

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "hourglass").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Neon.amber).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(jobs) { j in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(j.name).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(theme.text)
                            .lineLimit(1).truncationMode(.middle)
                        Text(j.status(at: now)).font(.system(size: 10)).monospacedDigit().foregroundStyle(theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Spacer(minLength: 4)
            Button(PulseSection.jobs.title, action: open)
                .buttonStyle(.plain).font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(Neon.amber)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Neon.amber.opacity(0.16), in: Capsule())
        }
        .padding(8)
        .background(Neon.amber.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Neon.amber.opacity(0.3), lineWidth: 1))
    }
}
