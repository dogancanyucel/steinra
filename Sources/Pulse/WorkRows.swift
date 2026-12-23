import SwiftUI
import PulseCore
import PulseText
import PulseProbes

/// The order: #1 runs, the others run while the Mac has room and wait paused when it has none (T30); the first waiting
/// one says why. ↑ ↓ change places, ✕ takes a job out (it runs again).
struct OrderCard: View {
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

/// The job whose Stop or Force quit was pressed, until he answers. Kept by the page, not by the row: a chat that went quiet, or a job that moved to
/// another card, took the open question with it.
@MainActor @Observable final class JobAsking {
    var stop: WorkControl.Target?
    var force: WorkControl.Target?
}

/// Stop asks once; Force quit asks again (owner's rule: force quit only after a second confirmation).
struct AsksBeforeEnding: ViewModifier {
    let asking: JobAsking
    let control: WorkControl

    func body(content: Content) -> some View {
        content
            .confirmationDialog(tf(.stopTitle, ["job": asking.stop?.name ?? ""]), isPresented: Binding(get: { asking.stop != nil }, set: { if !$0 { asking.stop = nil } }),
                                titleVisibility: .visible) {
                Button(t(.stopButton), role: .destructive) { if let job = asking.stop { control.stop(job) } }
            } message: {
                Text(t(asking.stop?.isApp == true ? .stopClaudeBody : .stopJobBody))
            }
            .confirmationDialog(tf(.forceQuitTitle, ["job": asking.force?.name ?? ""]), isPresented: Binding(get: { asking.force != nil }, set: { if !$0 { asking.force = nil } }),
                                titleVisibility: .visible) {
                Button(t(.forceQuitButton), role: .destructive) { if let job = asking.force { control.forceQuit(job) } }
            } message: {
                Text(t(.forceQuitBody))
            }
    }
}

/// The buttons of one job, or of a chat. Force quit shows only when a stop has not ended the job in 10 s.
struct JobControls: View {
    let target: WorkControl.Target
    /// What Pause stops, when it is not what Stop ends (`JobLine.step`).
    var step: WorkControl.Target?
    /// Pause and Stop in a menu, on a chat's card: they are for the chat itself, not for a job of it.
    var isFolded = false
    let control: WorkControl
    let asking: JobAsking

    var body: some View {
        // Redrawn each second only while a countdown runs (joining the order, or the wait before Force quit); a
        // page of idle rows does not tick.
        if control.order.joinsAt(target.key) != nil || control.stopping[target.key] != nil {
            TimelineView(.periodic(from: .now, by: 1)) { buttons(now: $0.date) }
        } else {
            buttons(now: Date())
        }
    }

    private var paused: WorkControl.Target { step ?? target }

    @ViewBuilder private func buttons(now: Date) -> some View {
        HStack(spacing: 6) {
            // T30: the conductor eased this job off while memory pressure is red; it goes back to full speed on calm.
            if control.isSlowed(paused.key) { StateChip(text: t(.workSlowed), color: Neon.amber) }
            // In the order, and stopped by somebody else (Ctrl-Z in its tab): only a press wakes it.
            if control.order.position(of: target.key) != nil, control.isStoppedElsewhere(target.key) { PauseButton(target: target, control: control) }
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
                if target.joinsOrder {
                    let words = t(control.order.isOn ? .orderAdd : .orderStart)
                    SymbolButton(symbol: "list.number", label: words, note: t(control.order.isOn ? .orderAddHelp : .orderStartHelp)) { control.addToOrder(target) }
                }
                if !isMenu, paused.pausable || control.isPaused(paused.key) { PauseButton(target: paused, control: control) }
            }
            if control.canForceQuit(target.key, now: now) {
                PillButton(title: t(.forceQuitEllipsis), kind: .destructive) { asking.force = target }
            } else if isMenu {
                Menu {
                    Button(t(.commonPause)) { control.pause(target) }
                    Button(t(.stopEllipsis), role: .destructive) { asking.stop = target }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .accessibilityLabel(factLine([target.name, t(.commonPause), t(.stopEllipsis)])).help(factLine([t(.commonPause), t(.stopEllipsis)]))
            } else {
                PillButton(title: t(.stopEllipsis), kind: .destructive) { asking.stop = target }
            }
        }
        // Buttons keep their width; the row's chips and numbers give way first ("Start an order" wrapped in two
        // lines beside an "idle for 2h 24m" tag, 2026-11-16).
        .fixedSize(horizontal: true, vertical: false)
    }

    /// A paused chat shows its Resume, and one asked to stop its Force quit.
    private var isMenu: Bool { isFolded && !control.isPaused(target.key) }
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

/// A small icon button with a spoken label (the order's ↑ ↓ ✕, a job's place in it).
private struct SymbolButton: View {
    @Environment(\.pulseTheme) private var theme
    let symbol: String
    let label: String
    /// What it does, after its name in the tooltip.
    var note: String?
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
        .help(note.map { sentencesText([label + ".", $0]) } ?? label)
    }
}
