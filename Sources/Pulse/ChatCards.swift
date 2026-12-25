import SwiftUI
import PulseCore
import PulseText
import PulseProbes

/// My jobs' tiles and cards, one card for each chat that has work (T226; owner, 2026-12-23: he picked it and said yes to its drawing). Built again at each
/// read; a tile, a card's head and a row are drawn again only when their own texts are others (T145b).
struct JobsBoard: View {
    @Environment(\.pulseTheme) private var theme
    let store: JobsStore
    let asking: JobAsking

    var body: some View {
        let control = store.control, demo = DemoJobs.shown
        // Nothing is known before the first read; a page of zeros would say that nothing runs.
        let isRead = demo || store.snapshot != nil
        let (cards, times) = demo ? DemoJobs.page(now: Date()) : Self.read(store)
        VStack(alignment: .leading, spacing: 18) {
            JobTiles(cards: isRead ? cards : nil, free: isRead ? times.allDone(cards) : nil, asleep: demo ? 0 : store.snapshot?.paused.count ?? 0)
            if !demo {
                FillingNow()
                FirstBand(control: control)
                JobNews(control: control)
                if control.order.isOn { OrderCard(control: control) }
            }
            ChatCards(cards: cards, times: times, control: control, asking: asking)
            if !demo, store.lastRead == nil, store.unread {
                Text(t(.refusalProcessesUnread)).font(.system(size: 12)).foregroundStyle(theme.dim)
            } else if isRead, !cards.hasWork {
                Text(t(.jobsNothingRunning)).font(.system(size: 12)).foregroundStyle(theme.dim)
            }
        }
    }

    private static func read(_ store: JobsStore) -> (JobCards, JobTimes) {
        let control = store.control, gate = GateKeeper.shared, s = store.snapshot, now = store.clock, facts = control.renderFacts
        let reservations = s?.reservations ?? [], granted = gate.shown.running
        let cards = JobCards(work: control.work, states: control.sessions, waiting: gate.shown.waiting.filter { !gate.cancelled.contains($0.id) }, granted: granted,
                             renders: s?.renders ?? [], runs: control.renderRuns, uses: control.renderUse, reservations: reservations, lock: s?.lock,
                             owners: control.owners, agents: control.agents, projects: control.projects, first: gate.first, now: now,
                             isPaused: { control.isPaused($0) }, isQueued: { control.isQueued($0) }, isStopping: { control.stopping[$0] != nil },
                             waitsFor: { control.waitsFor($0) }, stoodLong: { control.hasStoodLong($0) }, places: control.linePlaces(gate.shown.waiting), inOrder: control.order.entries.count)
        let times = JobTimes(past: gate.past, heavyRuns: s?.heavyRuns ?? [:], renderHolds: control.renderRuns.heavy,
                             granted: granted, gateWorked: { gate.worked($0) }, pausedFor: { control.pausedSeconds($0) },
                             renderPausedFor: { facts[$0]?.pausedFor ?? 0 }, now: now)
        return (cards, times)
    }
}

/// What runs, what waits, what stands, and when the Mac is free of it all.
struct JobTiles: View {
    @Environment(\.pulseTheme) private var theme
    /// nil before the first read.
    let cards: JobCards?
    let free: TimeInterval?
    /// Chats heavy-run's guard has paused while a heavy job runs.
    var asleep = 0

    var body: some View {
        let paused = cards.map { $0.paused + asleep }
        TileRow {
            tile(cards.map { numberText($0.running) }, .jobsTileRunning, cards?.running == 0 ? theme.dim : Neon.cyan)
            tile(cards.map { numberText($0.waiting) }, .orderWaiting, cards?.waiting == 0 ? theme.dim : Neon.amber)
            tile(paused.map { numberText($0) }, .workPaused, paused == 0 ? theme.dim : Neon.red)
            tile(free.map { $0 > 0 ? Format.shortDuration($0) : Format.minutes(0) }, .jobsMacFreeIn, Neon.green)
        }
    }

    private func tile(_ value: String?, _ label: StringKey, _ color: Color) -> StatTile {
        StatTile(value: value ?? "—", label: t(label), color: value == nil ? theme.dim : color)
    }
}

/// The cards, and the names of the chats that wait for him.
struct ChatCards: View {
    @Environment(\.pulseTheme) private var theme
    let cards: JobCards
    let times: JobTimes
    let control: WorkControl
    let asking: JobAsking
    /// A made-up order for a picture (`LabelSelftest`); nil: his own.
    var shown: RunOrder?

    var body: some View {
        let ranked = cards.ranked.compactMap { control.entry($0) }, order = shown ?? control.order
        ForEach(cards.cards) { card in
            ChatCard(card: card, words: JobCardWords(card, isPaused: card.chat.map { control.isPaused($0.key) } ?? false),
                     rows: card.rows.map { row in JobLine(row, times: times, control: control, order: order, others: ranked) }, control: control, asking: asking)
        }
        if !cards.idle.isEmpty || !cards.rest.isEmpty {
            HStack(spacing: 10) {
                if !cards.idle.isEmpty {
                    Text(tf(.jobsIdleChats, ["names": Format.list(cards.idle)])).font(.system(size: 12)).foregroundStyle(theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if !cards.rest.isEmpty { PutFirstMenu(projects: cards.rest, titles: control.agents.titles(cards.rest)) }
            }
        }
    }
}

/// "Put first" for the projects no card offers (`JobCards.rest`).
private struct PutFirstMenu: View {
    @Environment(\.pulseTheme) private var theme
    let projects: [String]
    let titles: [String]

    var body: some View {
        Menu {
            ForEach(Array(zip(projects, titles)), id: \.0) { folder, title in
                Button(title) { if !DemoJobs.shown { GateKeeper.shared.putFirst(folder) } }
            }
        } label: {
            Text(t(.firstPut)).font(.system(size: 12, weight: .medium)).foregroundStyle(theme.text)
                .padding(.horizontal, 12).padding(.vertical, 6).background(theme.track, in: Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help(FirstBand.note)
    }
}

/// The project he put first, while one is (T209): its button is on each chat's card.
private struct FirstBand: View {
    @Environment(\.pulseTheme) private var theme
    let control: WorkControl

    var body: some View {
        if let first = GateKeeper.shared.first {
            let name = zip(control.projects, control.agents.titles(control.projects)).first { $0.0 == first.folder }?.1 ?? control.agents.name(of: first.folder) ?? first.name
            HStack(spacing: 10) {
                Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(Neon.cyan).accessibilityHidden(true)
                Text(tf(.firstOn, ["project": name, "time": Format.clock(first.until)])).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                PillButton(title: t(.gameModeOff)) { GateKeeper.shared.putFirst(nil) }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Neon.cyan.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Neon.cyan.opacity(0.35), lineWidth: 1))
            .help(FirstBand.note)
        }
    }

    static var note: String { tf(.firstNote, ["time": Format.duration(FirstProject.lasts)]) }
}

/// The disk fills up now (T299); in a view of its own, for its words change at each look.
private struct FillingNow: View {
    @Environment(Monitor.self) private var monitor
    var body: some View { if let words = monitor.filling { FillingBand(words: words) } }
}

/// How soon the disk is full, and who writes.
struct FillingBand: View {
    @Environment(\.pulseTheme) private var theme
    let words: FillingWords

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "externaldrive.badge.exclamationmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Neon.red).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(words.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                Text(words.body).font(.system(size: 12)).foregroundStyle(theme.dim)
            }
            .monospacedDigit().fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Neon.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Neon.red.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// What the last press did; nothing once it has left (`PageNews`), also on a page opened again hours later.
private struct JobNews: View {
    @Environment(\.pulseTheme) private var theme
    let control: WorkControl

    var body: some View {
        if let news = control.news, !news.isOver(isStopping: { control.stopping[$0] != nil }, isWaiting: { control.isQueued($0) }) {
            Text(news.text).font(.system(size: 12)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One row, as texts and handles.
struct JobLine: Equatable, Identifiable {
    let id: String
    let name: String
    let symbol: String
    /// A render or a job that waits.
    let tint: Tint
    let words: JobRowWords
    /// What Stop ends; nil for a row that can only wait, the whole script for a step of it that does.
    var target: WorkControl.Target?
    /// What Pause stops, when that is another process: the gate job inside a render's script.
    var step: WorkControl.Target?
    /// The gate's request, for Cancel.
    var request: String?
    /// What its Order button offers (T290); nil for a row that gets no place.
    let places: OrderPlaces?
    /// It stands still in the order until its turn; not one at the gate, whose row says why it waits.
    let waits: Bool
    enum Tint { case plain, render, waiting }

    /// - others: the page's jobs as they are ranked, for the places this one can have.
    @MainActor init(_ row: JobCards.Row, times: JobTimes, control: WorkControl, order: RunOrder, others: [RunOrder.Entry]) {
        id = row.id
        let offered = control.entry(row).map { OrderPlaces($0, order: order, others: others) }
        places = offered
        waits = row.after != nil || offered?.place != nil && row.standing == .waiting
        words = JobRowWords(row, times: times)
        switch row.job {
        case .work(let w):
            (name, target) = (w.name, control.target(w))
            symbol = switch w.kind {
            case .render: "film"
            case .claudeApp: "macwindow"
            default: w.viaGate ? "play" : "terminal"
            }
            tint = w.kind == .render ? .render : .plain
        case .render(let r, let step):
            (name, symbol, tint, target, self.step) = (r.state.name, "film", .render, control.target(render: r), step.map { control.target($0) })
        case .waiting(let w, _): (name, symbol, tint, request, target) = (w.name, "hourglass", .waiting, w.id, row.script.flatMap { control.target(render: $0) })
        case .starting(let j): (name, symbol, tint) = (j.name, "play", .plain)
        case .reserved(let r): (name, symbol, tint) = (r.name, "cpu", .plain)
        case .heavy(let l): (name, symbol, tint) = (l.name, l.running ? "play" : "hourglass", l.running ? .plain : .waiting)
        }
    }
}

private struct ChatCard: View {
    @Environment(\.pulseTheme) private var theme
    let card: JobCards.Card
    let words: JobCardWords
    let rows: [JobLine]
    let control: WorkControl
    let asking: JobAsking

    var body: some View {
        NeonCard(padding: 14) {
            VStack(alignment: .leading, spacing: 0) {
                CardHead(name: card.id == .other ? t(.unKindOther) : card.name, facts: words.facts, symbol: symbol, isFirst: card.isFirst,
                         project: card.isFirst ? nil : card.project, chat: card.chat.map { control.target($0) }, control: control, asking: asking)
                ForEach(rows) { line in
                    Rectangle().fill(theme.track).frame(height: 1).padding(.vertical, 9)
                    ChatJobRow(line: line, control: control, asking: asking)
                }
            }
        }
        .overlay { if card.isFirst { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Neon.cyan.opacity(0.7), lineWidth: 1.5) } }
        .accessibilityElement(children: .contain)
    }

    private var symbol: String {
        switch card.id {
        case .chat: "bubble.left"
        case .project: "folder"
        case .other: "ellipsis.circle"
        }
    }
}

/// Whose card it is, whether that chat works now, and what it uses in all; to put its project first, and to pause or stop the chat itself.
private struct CardHead: View {
    @Environment(\.pulseTheme) private var theme
    let name: String
    let facts: String
    let symbol: String
    let isFirst: Bool
    let project: String?
    let chat: WorkControl.Target?
    let control: WorkControl
    let asking: JobAsking

    var body: some View {
        RowWithControls(minimum: JobRowRoom.head) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(isFirst ? Neon.cyan : theme.dim).frame(width: 22).accessibilityHidden(true)
                Text(name).font(.system(size: 15, weight: .semibold)).foregroundStyle(theme.text).lineLimit(1).truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
                Text(facts).font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.dim).lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                if let project {
                    PillButton(title: t(.firstPut)) { GateKeeper.shared.putFirst(project) }.help(FirstBand.note)
                        .accessibilityLabel(factLine([t(.firstPut), name]))
                }
                if let chat { JobControls(target: chat, isFolded: true, control: control, asking: asking) }
            }
            .fixedSize()
        }
    }
}

private struct ChatJobRow: View {
    @Environment(\.pulseTheme) private var theme
    let line: JobLine
    let control: WorkControl
    let asking: JobAsking

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            RowWithControls(minimum: JobRowRoom.row()) {
                HStack(spacing: 10) {
                    Image(systemName: line.symbol).foregroundStyle(tint).frame(width: 22).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text).lineLimit(2)
                        if !line.words.facts.isEmpty {
                            Text(line.words.facts).font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 8)
                    if let end = line.words.end {
                        Text(end).font(.system(size: 12)).monospacedDigit().foregroundStyle(line.words.isKnown ? Neon.cyan : theme.dim)
                            .multilineTextAlignment(.trailing).layoutPriority(1)
                    }
                }
                buttons
            }
            if let done = line.words.done {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(theme.track)
                        Capsule().fill(Neon.cyan).frame(width: geo.size.width * done)
                    }
                }
                .frame(height: 4).padding(.leading, 32).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: 6) {
            if let request = line.request {
                if let places = line.places { OrderMenu(places: places, control: control) }
                // No confirmation: a waiting job has run nothing and holds no memory, so nothing is lost; the agent is told and can ask again
                // (DECISIONS 2026-11-17).
                PillButton(title: t(.commonCancel), kind: .destructive) { if !DemoJobs.shown { GateKeeper.shared.cancel(id: request, name: line.name) } }
            }
            if let target = line.target { JobControls(target: target, step: line.step, places: line.request == nil ? line.places : nil, waits: line.waits, control: control, asking: asking) }
        }
    }

    private var tint: Color {
        switch line.tint {
        case .plain: theme.dim
        case .render: Neon.cyan
        case .waiting: Neon.amber
        }
    }
}
