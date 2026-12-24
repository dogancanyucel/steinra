import SwiftUI
import PulseCore
import PulseText
import PulseProbes

/// The order (T290): each job he put behind another stands still until that one has ended and says whom it waits for; one that joined by itself runs while the Mac has room (T30), and the first of
/// those that wait says why. ↑ ↓ change places, ✕ takes a job out (it runs again).
struct OrderCard: View {
    @Environment(\.pulseTheme) private var theme
    let control: WorkControl
    /// A made-up order for a picture (`LabelSelftest`); nil: his own.
    var shown: RunOrder?

    var body: some View {
        let order = shown ?? control.order
        NeonCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Eyebrow(text: t(.orderTitleShort))
                    Spacer()
                    PillButton(title: t(.orderResumeAll)) { control.resumeAll() }
                        .help(tf(.orderResumeAllHelp, ["app": ThisApp.name]))
                }
                ForEach(Array(order.entries.enumerated()), id: \.element.id) { i, e in
                    let runs = order.isRunning(e.key)
                    HStack(spacing: 10) {
                        Text(numberText(i + 1)).font(.system(size: 13, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(i == 0 ? Neon.cyan : theme.dim).frame(width: 20)
                        Text(e.name).font(.system(size: 13, weight: i == 0 ? .semibold : .regular)).foregroundStyle(theme.text)
                            .lineLimit(1)
                        StateChip(text: t(runs ? .orderRunning : .orderWaiting), color: runs ? Neon.cyan : Neon.amber)
                        if !runs, let why = why(e, order) {
                            Text(why).font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.dim)
                        }
                        Spacer()
                        SymbolButton(symbol: "chevron.up", label: tf(.orderMoveUp, ["job": e.name]), disabled: i == 0) { control.move(e.key, by: -1) }
                        SymbolButton(symbol: "chevron.down", label: tf(.orderMoveDown, ["job": e.name]),
                                     disabled: i == order.entries.count - 1) { control.move(e.key, by: 1) }
                        SymbolButton(symbol: "xmark", label: tf(.orderTakeOut, ["job": e.name])) { control.removeFromOrder(e.key) }
                    }
                }
                Text(sentencesText([t(.orderHelp), tf(.orderJoinNote, ["time": Format.duration(RunOrder.joinDelay), "app": ThisApp.name])]))
                    .font(.system(size: 11)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Whom it waits for; at the gate, what its row says; else why the first waiting one has no room.
    private func why(_ e: RunOrder.Entry, _ order: RunOrder) -> String? {
        if let job = order.waitsFor[e.key] { return tf(.orderAfter, ["job": job]) }
        if let request = e.request { return GateKeeper.shared.shown.waiting.first { $0.id == request }.flatMap { GateWords.reason($0.wait) } }
        return e.key == order.entries.first { $0.request == nil && !order.isRunning($0.key) }?.key ? control.orderWait.flatMap(GateWords.reason) : nil
    }
}

/// A job's place in his order (T290): "Order" while it has none, "#2" in it; its menu gives it another, and names the job it would stand behind.
struct OrderMenu: View {
    @Environment(\.pulseTheme) private var theme
    let places: OrderPlaces
    let control: WorkControl

    var body: some View {
        Menu {
            ForEach(places.choices) { choice in
                Button { if !DemoJobs.shown { control.place(places.job, at: choice.place - 1, before: choice.before) } } label: {
                    let words = choice.after.map { tf(.orderMakeAfter, ["place": numberText(choice.place), "job": $0]) } ?? tf(.orderMake, ["place": numberText(choice.place)])
                    if choice.place == places.place { Label(words, systemImage: "checkmark") } else { Text(words) }
                }
            }
            if places.place != nil {
                Divider()
                Button(tf(.orderTakeOut, ["job": places.job.name])) { if !DemoJobs.shown { control.removeFromOrder(places.job.key) } }
            }
        } label: {
            // As `PillButton` is drawn beside it.
            let tint = places.place == nil ? theme.text : Neon.cyan
            HStack(spacing: 4) {
                Text(places.place.map { "#" + numberText($0) } ?? t(.orderButton)).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).accessibilityHidden(true)
            }
            .foregroundStyle(tint).padding(.horizontal, 11).padding(.vertical, 5)
            .background(tint.opacity(places.place == nil ? 0.08 : 0.14), in: Capsule()).overlay(Capsule().strokeBorder(tint.opacity(0.25), lineWidth: 1)).contentShape(Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help(t(.orderHelp))
        .accessibilityLabel(factLine([t(.orderButton), places.job.name, places.place.map { "#" + numberText($0) }]))
    }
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
    /// What its Order button offers (T290).
    var places: OrderPlaces?
    /// It stands still in the order until its turn. Handed in: asked of `control` here, it had every row's buttons drawn again at each read.
    var waits = false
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
            if waits { StateChip(text: t(.orderWaiting), color: Neon.amber) }
            if let joins = control.order.joinsAt(target.key) {
                // As wide as its first second all the way down, or the row's buttons moved while it counted.
                StateChip(text: tf(.orderJoinsIn, ["time": Format.shortDuration(RunOrder.joinDelay)]), color: .clear).hidden()
                    .overlay(alignment: .trailing) {
                        StateChip(text: tf(.orderJoinsIn, ["time": Format.shortDuration(max(0, joins.timeIntervalSince(now).rounded(.up)))]),
                                  color: Neon.amber).fixedSize()
                    }
                PillButton(title: t(.orderAddNow)) { control.addToOrder(target) }
                PillButton(title: t(.orderLeaveRunning)) { control.leaveRunning(target.key) }
            } else {
                if let places { OrderMenu(places: places, control: control) }
                // One that waits its turn stands still already; stopped by somebody else (Ctrl-Z in its tab) it has its Resume.
                if !isMenu, !waits, paused.pausable || control.isPaused(paused.key) { PauseButton(target: paused, control: control) }
            }
            if control.canForceQuit(target.key, now: now) {
                PillButton(title: t(.forceQuitEllipsis), kind: .destructive) { asking.force = target }
            } else if isMenu {
                Menu {
                    if let app = target.wokenBy {
                        // A menu's line has no tooltip: the reason stands under it.
                        Button(t(.commonPause)) {}.disabled(true)
                        Text(tf(.workCannotPause, ["app": app]))
                    } else {
                        Button(t(.commonPause)) { control.pause(target) }
                    }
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
