import SwiftUI
import PulseCore
import PulseText
import PulseProbes

/// My jobs' running work with its buttons and the run order (owner, 2026-11-14: "you cannot act on the jobs
/// already running"). Every row — render, command, Claude Code session, the Claude app — has Stop, Pause/Resume and a place
/// in the order; Force quit appears only after a stop has not worked.
struct WorkSection: View {
    @Environment(\.pulseTheme) private var theme
    let control: WorkControl

    var body: some View {
        // T102's demo shows made-up rows only: no message, order or session state of the real Mac.
        let demo = DemoJobs.shown, now = Date()
        let states = demo ? DemoJobs.sessions(now: now) : control.sessions
        let listed = demo ? SessionActivity.listed(DemoJobs.work(now: now), states: states) : control.listed
        if !demo, let message = control.message {
            Text(message).font(.system(size: 12)).foregroundStyle(theme.dim)
        }
        if !demo, control.order.isOn { OrderCard(control: control) }
        ForEach(WorkItem.Kind.allCases, id: \.self) { kind in
            let rows = listed.filter { $0.kind == kind }
            if !rows.isEmpty {
                Eyebrow(text: Self.title(kind, count: rows.count))
                ForEach(rows) { w in
                    WorkRow(item: w, session: states[w.pid], control: control, times: WorkClock(started: w.started, session: states[w.pid], now: now))
                }
            }
        }
    }

    static func title(_ kind: WorkItem.Kind, count: Int) -> String {
        switch kind {
        case .render: t(.workRendering)
        case .command: t(.workCommands)
        case .claudeSession: tf(.workSessions, ["count": numberText(count)])
        case .claudeApp: t(.workClaudeApp)
        }
    }
}

/// The order: #1 runs, the others run while the Mac has room and wait paused when it has none (T30); the first waiting
/// one says why. ↑ ↓ change places, ✕ takes a job out (it runs again).
private struct OrderCard: View {
    @Environment(\.pulseTheme) private var theme
    let control: WorkControl

    var body: some View {
        NeonCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Eyebrow(text: t(.orderTitle))
                    Spacer()
                    PillButton(title: t(.orderResumeAll)) { control.resumeAll() }
                        .help(tf(.orderResumeAllHelp, ["app": ThisApp.name]))
                }
                ForEach(Array(control.order.entries.enumerated()), id: \.element.id) { i, e in
                    let runs = control.order.isRunning(e.key)
                    HStack(spacing: 10) {
                        Text(numberText(i + 1)).font(.system(size: 13, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(i == 0 ? Neon.cyan : theme.dim).frame(width: 20)
                        Text(e.name).font(.system(size: 13, weight: i == 0 ? .semibold : .regular)).foregroundStyle(theme.text)
                            .lineLimit(1)
                        StateChip(text: t(runs ? .orderRunning : .orderWaiting), color: runs ? Neon.cyan : Neon.amber)
                        if !runs, e.key == firstWaiting, let why = control.orderWait.flatMap(GateWords.reason) {
                            Text(why).font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.dim)
                        }
                        Spacer()
                        SymbolButton(symbol: "chevron.up", label: tf(.orderMoveUp, ["job": e.name]), disabled: i == 0) { control.move(e.key, by: -1) }
                        SymbolButton(symbol: "chevron.down", label: tf(.orderMoveDown, ["job": e.name]),
                                     disabled: i == control.order.entries.count - 1) { control.move(e.key, by: 1) }
                        SymbolButton(symbol: "xmark", label: tf(.orderTakeOut, ["job": e.name])) { control.removeFromOrder(e.key) }
                    }
                }
                Text(tf(.orderJoinNote, ["time": Format.duration(RunOrder.joinDelay), "app": ThisApp.name]))
                    .font(.system(size: 11)).foregroundStyle(theme.dim)
            }
        }
    }

    private var firstWaiting: JobKey? { control.order.entries.first { !control.order.isRunning($0.key) }?.key }
}

private struct WorkRow: View {
    @Environment(\.pulseTheme) private var theme
    let item: WorkItem
    /// A Claude Code session's state; nil for other rows and before its transcript is read.
    let session: SessionActivity.State?
    let control: WorkControl
    /// Made by the section at each read (`WorkClock`): read here, an idle row's age stuck.
    let times: WorkClock

    var body: some View {
        let cpu = item.isPaused ? t(.workPaused)
            : item.cpuPercent.map { tf(.workCPU, ["percent": Format.percent($0)]) } ?? t(.workCPUWaiting)
        let age = times.age
        RowCard {
            RowWithControls(minimum: item.kind == .claudeSession && session != nil ? SessionRowRoom.minimum() : RowControls.macMinimum) {
                HStack(spacing: 10) {
                    Image(systemName: symbol).foregroundStyle(item.kind == .render ? Neon.cyan : theme.dim).frame(width: 28)
                        .accessibilityHidden(true)
                    Text(item.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                    let detail = item.tag
                    // Gives way first: the name and "CPU 101% · 4.4 GB · 43s" are read whole, the project may end in "…".
                    if !detail.isEmpty { StateChip(text: detail, color: theme.dim).layoutPriority(-1) }
                    if item.kind == .claudeSession, let state = session {
                        switch state {
                        case .working: StateChip(text: t(.sessionWorking), color: Neon.cyan).layoutPriority(1)
                        case .idle:
                            StateChip(text: tf(.sessionIdle, ["time": times.idle ?? ""]), color: theme.dim).layoutPriority(1)
                        }
                    }
                    Spacer()
                    Text(factLine([cpu, Format.bytes(item.bytes), age])).font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.dim)
                        .lineLimit(1).layoutPriority(2)  // whole; a long name wraps
                }
                JobControls(target: control.target(item), control: control)
            }
        }
    }

    private var symbol: String {
        switch item.kind {
        case .render: "film"
        case .command: "terminal"
        case .claudeSession: "sparkles"
        case .claudeApp: "macwindow"
        }
    }
}

/// The buttons of one job. Stop asks once; Force quit shows only when a stop has not ended the job in 10 s, and asks
/// again (owner's rule: force quit only after a second confirmation).
struct JobControls: View {
    let target: WorkControl.Target
    let control: WorkControl
    @State private var confirmStop = false
    @State private var confirmForce = false

    var body: some View {
        Group {
            // Redrawn each second only while a countdown runs (joining the order, or the wait before Force quit); a
            // page of idle rows does not tick.
            if control.order.joinsAt(target.key) != nil || control.stopping[target.key] != nil {
                TimelineView(.periodic(from: .now, by: 1)) { buttons(now: $0.date) }
            } else {
                buttons(now: Date())
            }
        }
        .confirmationDialog(tf(.stopTitle, ["job": target.name]), isPresented: $confirmStop, titleVisibility: .visible) {
            Button(t(.stopButton), role: .destructive) { control.stop(target) }
        } message: {
            Text(t(target.isApp ? .stopClaudeBody : .stopJobBody))
        }
        .confirmationDialog(tf(.forceQuitTitle, ["job": target.name]), isPresented: $confirmForce, titleVisibility: .visible) {
            Button(t(.forceQuitButton), role: .destructive) { control.forceQuit(target) }
        } message: {
            Text(t(.forceQuitBody))
        }
    }

    private func buttons(now: Date) -> some View {
        HStack(spacing: 6) {
            // T30: the conductor eased this job off while memory pressure is red; it goes back to full speed on calm.
            if control.isSlowed(target.key) { StateChip(text: t(.workSlowed), color: Neon.amber) }
            if let place = control.order.position(of: target.key) {
                if place > 0, control.order.isRunning(target.key) {
                    StateChip(text: t(.orderRunning), color: Neon.cyan)
                } else {
                    StateChip(text: place == 0 ? t(.orderFirst) : tf(.orderPlace, ["place": numberText(place + 1)]),
                              color: place == 0 ? Neon.cyan : Neon.amber)
                }
            } else if let joins = control.order.joinsAt(target.key) {
                // As wide as its first second all the way down, or the row's buttons moved while it counted.
                StateChip(text: tf(.orderJoinsIn, ["time": Format.shortDuration(RunOrder.joinDelay)]), color: .clear).hidden()
                    .overlay(alignment: .trailing) {
                        StateChip(text: tf(.orderJoinsIn, ["time": Format.shortDuration(max(0, joins.timeIntervalSince(now).rounded(.up)))]),
                                  color: Neon.amber).fixedSize()
                    }
                PillButton(title: t(.orderAddNow)) { control.addToOrder(target) }
                PillButton(title: t(.orderLeaveRunning)) { control.leaveRunning(target.key) }
            } else {
                PauseButton(target: target, control: control)
                if target.joinsOrder {
                    PillButton(title: t(control.order.isOn ? .orderAdd : .orderStart)) { control.addToOrder(target) }
                        .help(t(control.order.isOn ? .orderAddHelp : .orderStartHelp))
                }
            }
            if control.canForceQuit(target.key, now: now) {
                PillButton(title: t(.forceQuitEllipsis), kind: .destructive) { confirmForce = true }
            } else {
                PillButton(title: t(.stopEllipsis), kind: .destructive) { confirmStop = true }
            }
        }
        // Buttons keep their width; the row's chips and numbers give way first ("Start an order" wrapped in two
        // lines beside an "idle for 2h 24m" tag, 2026-11-16).
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Pause or Resume; dimmed, with the reason, for a job its terminal program wakes at once (`WorkItem.wokenBy`).
struct PauseButton: View {
    let target: WorkControl.Target
    let control: WorkControl

    var body: some View {
        if control.isPaused(target.key) {
            PillButton(title: t(.commonResume), kind: .prominent) { control.resume(target) }
        } else if let app = target.wokenBy {
            let why = tf(.workCannotPause, ["app": app])
            PillButton(title: t(.commonPause)) {}.disabled(true).help(why).accessibilityHint(why)
        } else {
            PillButton(title: t(.commonPause)) { control.pause(target) }
        }
    }
}

/// A small icon button with a spoken label (the order's ↑ ↓ ✕).
private struct SymbolButton: View {
    @Environment(\.pulseTheme) private var theme
    let symbol: String
    let label: String
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(disabled ? theme.dim.opacity(0.4) : theme.text)
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(label)
        .help(label)
    }
}
