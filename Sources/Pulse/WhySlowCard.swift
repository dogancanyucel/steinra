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

    var body: some View {
        let cause = monitor.whySlow
        let action = WhySlow.action(for: cause)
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
    }

    private func run(_ action: SlowAction) {
        switch action {
        case .freeMemory: MainWindowOpener.show(.optimize)
        case .cleanDisk: MainWindowOpener.show(.disk)
        case .myJobs: MainWindowOpener.show(.jobs)
        case .quit(let name, let appPath):
            // The app found by its bundle, as it runs now; gone already → nothing to ask.
            guard let id = NSWorkspace.shared.runningApplications
                .first(where: { $0.bundleURL?.path == appPath })?.bundleIdentifier else {
                quitNews = QuitOffers.News.quit(appName(name)).text
                return
            }
            quitNews = QuitOffers.News.asking(appName(name)).text
            Task {
                let outcome = await ProcessControl.quitAndWait(bundleID: id)
                quitNews = QuitOffers.News(outcome, appName(name)).text
            }
        }
    }
}
