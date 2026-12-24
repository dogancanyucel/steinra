import AppKit
import SwiftUI
import PulseCore
import PulseText
import PulseProbes

/// T42: "Why is it slow?" at the top of Overview — one sentence from the latest reading and its one action. It follows
/// Overview's 5 s pace; the cause can change between two reads, which is what the Mac did.
struct WhySlowCard: View {
    @Environment(Monitor.self) private var monitor
    @Environment(\.pulseTheme) private var theme
    /// What a Quit pressed here is doing now (asking / quit / still open), as Background items says it.
    @State private var quitNews: String?
    /// A stuck crash reporter waiting for the owner's yes (hard rule: nothing is quit without his confirmation).
    @State private var confirmStuck: StuckFinding?
    /// The app the button named when it was pressed, waiting for his yes: the cause changes with each reading, and without a
    /// question the press quit whichever app the button named by then (T196).
    @State private var confirmApp: AppToQuit?

    struct AppToQuit: Equatable { var name: String, path: String }

    var body: some View {
        let cause = monitor.whySlow
        let action = WhySlow.action(for: cause).flatMap { Self.mayAsk($0) ? $0 : nil }
        let color = Neon.color(WhySlow.level(of: cause))
        NeonCard(padding: 14) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: WhySlow.level(of: cause) == .normal ? "checkmark.circle" : "questionmark.circle")
                    .font(.system(size: 20)).foregroundStyle(color).frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Eyebrow(text: t(.whySlowTitle))
                    Text(cause.text).font(.system(size: 13)).foregroundStyle(theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let quitNews {
                        Text(quitNews).font(.system(size: 11)).foregroundStyle(theme.dim)
                    }
                }
                Spacer(minLength: 8)
                if let action { PillButton(title: action.title) { run(action) } }
            }
        }
        .accessibilityElement(children: .combine)
        .confirmationDialog(tf(.jobsQuitTitle, ["app": confirmStuck?.name ?? ""]),
                            isPresented: Binding(get: { confirmStuck != nil }, set: { if !$0 { confirmStuck = nil } }),
                            titleVisibility: .visible) {
            Button(t(.commonQuit)) { if let s = confirmStuck { quitStuck(s) } }
            Button(t(.commonCancel), role: .cancel) {}
        } message: { Text(confirmStuck.map { StuckWords.body(percent: $0.percent, since: $0.since) } ?? "") }
        .confirmationDialog(tf(.jobsQuitTitle, ["app": confirmApp.map { appName($0.name) } ?? ""]),
                            isPresented: Binding(get: { confirmApp != nil }, set: { if !$0 { confirmApp = nil } }),
                            titleVisibility: .visible) {
            Button(t(.commonQuit)) { if let a = confirmApp { quit(a) } }
            Button(t(.commonCancel), role: .cancel) {}
        } message: { Text(t(.jobsQuitBody)) }
    }

    /// A helper can go on without its app (an updater, a file provider): there is nobody to ask then, and "quit" was said of it (T206).
    private static func mayAsk(_ action: SlowAction) -> Bool {
        guard case .quit(_, let path) = action else { return true }
        return NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == path }
    }

    private func quit(_ a: AppToQuit) {
        // The app found by its bundle, as it runs now; gone already → nothing to ask.
        guard NSWorkspace.shared.runningApplications.contains(where: { $0.bundleURL?.path == a.path }) else {
            quitNews = QuitOffers.News.quit(appName(a.name)).text
            return
        }
        quitNews = QuitOffers.News.asking(appName(a.name)).text
        Task {
            // One that holds work gets no Quit here; a job may have begun in it while the question stood.
            guard !(await WorkControl.shared.appsWithJobs().contains(a.path)) else {
                quitNews = QuitOffers.News.mayRunAJob(appName(a.name)).text
                return
            }
            let outcome = await ProcessControl.quitAndWait(appPath: a.path)
            quitNews = QuitOffers.News(outcome, appName(a.name)).text
        }
    }

    /// SIGTERM to this pid only while it still has the start time Steinra saw (`ProcessControl.send` skips a pid taken
    /// by a newer process), as a normal quit: the reporter's own handler ends it.
    private func quitStuck(_ s: StuckFinding) {
        let reached = ProcessControl.send(.stop, to: [s.process])
        quitNews = reached.isEmpty ? QuitOffers.News.quit(s.name).text : QuitOffers.News.asking(s.name).text
        guard !reached.isEmpty else { return }
        Task {
            let gone = await ProcessControl.waitUntilGone(reached, seconds: 10)
            quitNews = (gone ? QuitOffers.News.quit(s.name) : QuitOffers.News.stillOpen(s.name)).text
        }
    }

    private func run(_ action: SlowAction) {
        switch action {
        case .freeMemory: MainWindowOpener.show(.optimize)
        case .cleanDisk: MainWindowOpener.show(.disk)
        case .myJobs: MainWindowOpener.show(.jobs)
        case .quitStuck(let s): confirmStuck = s
        case .quit(let name, let appPath): confirmApp = AppToQuit(name: name, path: appPath)
        }
    }
}
