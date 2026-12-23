import AppKit
import SwiftUI
import PulseCore
import PulseText
import PulseProbes

/// T101 gamer mode in the menu bar preview (owner, 2026-12-06: one press when a game slows, placed in the preview; his
/// words in DECISIONS): while it is on, nothing new starts (`GateKeeper.gamerMode`) and this section lists the heavy
/// jobs with Pause and Stop, and the apps and background items he can tick and quit with one confirmation. Turning it
/// off resumes nothing he paused here (his choice): Resume stays his press, here or in My jobs.
struct GamerSection: View {
    @Environment(\.pulseTheme) private var theme
    let jobs: JobsStore
    /// The lists' full height, where they start in the window and the button row's height: the lists take at most what
    /// the screen leaves (`PanelFit.listRoom`) and scroll past it, while the note above and the buttons below stay put
    /// (owner, 2026-12-06: the frame pushed the preview off the screen). None of the three moves with the lists' height.
    @State private var contentHeight: CGFloat = 0
    @State private var listTop: CGFloat = 0
    @State private var rowHeight: CGFloat = 0
    /// Under the buttons: the frame's padding, the spacing, Optimize and Gamer mode's row and the preview's padding.
    private static let underRow: CGFloat = 72
    /// The owner's saved choice (`GamerPick.Saved`), kept beside Steinra's other records.
    static let saved = StoredJSON<GamerPick.Saved>(url: StoredJSON<GamerPick.Saved>.supportURL("gamer.json"), fresh: .none)
    @State private var ticked: Set<String> = []
    @State private var pauseJobs = false
    /// The apps named when Quit ticked was pressed, waiting for his yes: the lists are read again every 5 s, under the open
    /// question too, and it quit what was ticked by then (T196).
    @State private var asking: [Candidate]?
    @State private var result: String?

    var body: some View {
        let control = jobs.control
        let work = control.listed.filter { $0.kind.joinsOrder }
        // render-run's own renders have no row in the work list.
        let renders = control.renders.compactMap { control.target(render: $0) }.filter(\.pausable)
        let lists = GamerPick.lists(jobs.running, hosts: jobs.hosts)
        let chosen = GamerPick.chosen(lists, ticked: ticked)
        VStack(alignment: .leading, spacing: 6) {
            Text(t(.gamerOnNote)).font(.system(size: 11)).foregroundStyle(theme.text).fixedSize(horizontal: false, vertical: true)
            let room = PanelFit.listRoom(screen: Self.screenHeight, top: listTop,
                                         below: rowHeight + Self.underRow)
            let shown = min(contentHeight, room)
            PageScroll {
                VStack(alignment: .leading, spacing: 6) {
                    heading(PulseSection.jobs.title)
                    if work.isEmpty, renders.isEmpty {
                        Text(t(.gamerNoJobs)).font(.system(size: 11)).foregroundStyle(theme.dim)
                    }
                    ForEach(work) { GamerJobRow(target: control.target($0), control: control) }
                    ForEach(renders, id: \.key) { GamerJobRow(target: $0, control: control) }
                    if jobs.lastRead == nil, jobs.unread {
                        Text(t(.refusalProcessesUnread)).font(.system(size: 11)).foregroundStyle(theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if jobs.lastRead == nil {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                    } else {
                        if !lists.apps.isEmpty { heading(t(.gamerApps)); ForEach(lists.apps) { tick($0) } }
                        if !lists.background.isEmpty { heading(t(.gamerBackground)); ForEach(lists.background) { tick($0) } }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { contentHeight = $0 }
            }
            .frame(height: shown)
            // From the preview's own top (`MenuPanel.space`), never the window's: the window's frame moves as it is fitted to
            // the content, and a top read from it chased the list's height at 100 % CPU (seen 2026-12-06).
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(MenuPanel.space)).minY.rounded() } action: { listTop = $0 }
            // Fixed under the lists: what a press did, the pause tick and Save, Tick all and Quit ticked.
            VStack(alignment: .leading, spacing: 6) {
                if let result {
                    Text(result).font(.system(size: 11)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
                }
                // Saved choice (owner, 2026-12-06): the ticks and "pause all heavy jobs" are offered on the next press,
                // behind one confirmation (MenuPanel).
                HStack(spacing: 6) {
                    Toggle(isOn: $pauseJobs) {
                        Text(t(.gamerPauseAll)).font(.system(size: 11)).foregroundStyle(theme.text).lineLimit(2)
                    }
                    .toggleStyle(.checkbox).controlSize(.small)
                    Spacer(minLength: 4)
                    PillButton(title: t(.gamerSave)) {
                        do {
                            try Self.saved.save(GamerPick.Saved(ids: ticked.sorted(), pauseJobs: pauseJobs))
                            result = t(.gamerSaved)
                        } catch { result = Refusal(error).text }
                    }
                }
                // Tick all (owner, 2026-12-06): every line of both lists at once — the game too, so the confirmation stays.
                let all = Set((lists.apps + lists.background).map(\.id))
                HStack(spacing: 6) {
                    let allTicked = !all.isEmpty && all.isSubset(of: ticked)
                    PillButton(title: t(allTicked ? .diskUntickAll : .diskTickAll)) { ticked = allTicked ? [] : all }
                        .disabled(all.isEmpty)
                    Button { asking = chosen } label: {
                        Text(tf(.gamerQuitTicked, ["count": numberText(chosen.count)]))
                            .font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                            .lineLimit(2).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity).padding(.vertical, 7)
                            .background(Neon.red.opacity(chosen.isEmpty ? 0.3 : 0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(chosen.isEmpty)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { rowHeight = $0 }
        }
        .padding(10)
        .background(Neon.amber.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Neon.amber.opacity(0.3), lineWidth: 1))
        // Read every 5 s only while the section shows (the preview open with gamer mode on).
        .task { await jobs.loop() }
        .onAppear {
            let s = Self.saved.current()
            ticked = Set(s.ids)
            pauseJobs = s.pauseJobs
        }
        .confirmationDialog(tf(.gamerQuitTicked, ["count": numberText(asking?.count ?? 0)]),
                            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible) {
            Button(t(.commonQuit), role: .destructive) {
                let asked = asking ?? []
                for c in asked { JobsProbe.quit(c) }
                result = tf(.panelAskedToQuit, ["count": numberText(asked.count),
                                                "size": Format.bytes(asked.reduce(0) { $0 + $1.bytes })])
                ticked = []
            }
            Button(t(.commonCancel), role: .cancel) {}
        } message: {
            // Named: the ticks scroll out of sight, and a saved choice ticks lines he did not just press.
            Text((asking ?? []).map(\.title).joined(separator: "\n") + "\n\n" + t(.jobsQuitBody))
        }
    }

    /// The usable height of the screen the preview opened on (the laptop has 897 pt, the external screen 1,080): read
    /// from the preview's own window, the one `MenuPanel.width` wide. The mouse's screen was wrong when the menu bar
    /// was clicked by a script (the frame ran 61 pt past the laptop's bottom edge, 2026-12-06).
    private static var screenHeight: CGFloat {
        let window = NSApp.windows.first { $0.isVisible && abs($0.frame.width - MenuPanel.width) < 1 }
        return (window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
    }

    private func heading(_ text: String) -> some View {
        SmallCaption(text: text)
            .foregroundStyle(theme.dim).padding(.top, 2).accessibilityAddTraits(.isHeader)
    }

    private func tick(_ e: RunningEntry) -> some View {
        let on = ticked.contains(e.id)
        return Button { if on { ticked.remove(e.id) } else { ticked.insert(e.id) } } label: {
            HStack(spacing: 6) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 12))
                    .foregroundStyle(on ? Neon.cyan : theme.dim)
                // The end goes first: a middle cut hid the name ("Media analysi…starts by itself", seen 2026-12-06).
                Text(e.title).font(.system(size: 11)).foregroundStyle(theme.text).lineLimit(1)
                Spacer()
                Text(Format.bytes(e.bytes)).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(theme.text)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// One heavy job in the gamer section: Pause or Resume, and Stop behind My jobs' own confirmation.
private struct GamerJobRow: View {
    @Environment(\.pulseTheme) private var theme
    let target: WorkControl.Target
    let control: WorkControl
    @State private var confirmStop = false

    var body: some View {
        HStack(spacing: 6) {
            Text(target.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.text)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            PauseButton(target: target, control: control)
            PillButton(title: t(.stopEllipsis), kind: .destructive) { confirmStop = true }
        }
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog(tf(.stopTitle, ["job": target.name]), isPresented: $confirmStop, titleVisibility: .visible) {
            Button(t(.stopButton), role: .destructive) { control.stop(target) }
        } message: {
            Text(t(.stopJobBody))
        }
    }
}
