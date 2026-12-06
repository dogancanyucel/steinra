import AppKit
import SwiftUI
import PulseCore
import PulseText

/// Opens the first-run window (T61). `launch` is decided once in `PulseApp.init`; `LaunchOpener` hands over the
/// scene's `openWindow` before anything is opened.
@MainActor enum WelcomeOpener {
    static let windowID = "welcome"
    static var launch = FirstRun.Launch.skip
    static var openWindow: OpenWindowAction?

    /// Recorded the moment it opens, never at the end: a crash or an early close must not bring it back (owner,
    /// 2026-11-21: shown once).
    static func showFirstTime() {
        UserDefaults.standard.set(true, forKey: FirstRun.shownKey)
        show()
    }

    static func show() {
        // A window of a menu bar app opens behind the app in front unless Steinra is a regular app first (T60, measured).
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        openWindow?(id: windowID)
        NSApp.activate()
    }
}

/// Three steps, one Continue each: the language, the alerts and their macOS prompt, the donation ask last; then the
/// main window opens this one time (DECISIONS 2026-11-21 T61). Changing the language draws the window again in it
/// (`spoken()` rebuilds the tree), which brings it back to the first step — where the picker is.
struct WelcomeView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(\.pulseTheme) private var theme
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var step = FirstRun.Step.language

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                header
                content
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .padding(32)
        .frame(width: 480, height: 400)
        .background(theme == .graphite ? Neon.background : Color.clear)
        .modifier(GlassWindow(enabled: theme == .glass))
    }

    // MARK: parts

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            if step == .language {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: step == .alerts ? "bell.badge" : "heart")
                    .font(.system(size: 34)).foregroundStyle(step == .alerts ? Neon.cyan : Neon.red)
                    .frame(width: 64, height: 64, alignment: .leading)
                    .accessibilityHidden(true)
            }
            if step == .language { Eyebrow(text: t(.welcomeTitle)) }
            Text(title).font(.system(size: 26, weight: .bold, design: .rounded)).foregroundStyle(theme.text)
                .accessibilityAddTraits(.isHeader)
            Text(bodyText).font(.system(size: 13)).foregroundStyle(theme.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var title: String {
        switch step {
        // The name, not a sentence around it: "Welcome to Steinra" glues a case ending to the name in a third of the
        // languages (strings.py GLUED_NAME_ENDING), so "Welcome" stands above it as its own line.
        case .language: ThisApp.name
        case .alerts: t(.welcomeAlertsTitle)
        case .support: t(.welcomeSupportTitle)
        }
    }

    private var bodyText: String {
        switch step {
        case .language: t(.welcomeBody)
        case .alerts: t(.welcomeAlertsBody)
        case .support: t(.welcomeSupportBody)
        }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .language: LanguagePicker()
        case .alerts: alertsState
        case .support: EmptyView()
        }
    }

    /// What macOS answered, once it was asked: the prompt shows at the top right and the answer may come later.
    @ViewBuilder private var alertsState: some View {
        let notifier = monitor.notifier
        switch notifier.permission {
        case .allowed: line(t(.welcomeAlertsOn), symbol: "checkmark.circle.fill", color: Neon.green)
        case .denied: line(tf(.notifyOffTitle, ["app": ThisApp.name]), symbol: "bell.slash", color: Neon.amber)
        case .notAsked where notifier.asked:
            line(tf(.notifyWaitingTitle, ["app": ThisApp.name]), symbol: "hourglass", color: theme.dim)
        case .notAsked, .unknown: EmptyView()
        }
    }

    private func line(_ text: String, symbol: String, color: Color) -> some View {
        Label { Text(text).foregroundStyle(theme.text) } icon: { Image(systemName: symbol).foregroundStyle(color) }
            .font(.system(size: 13, weight: .semibold))
    }

    private var footer: some View {
        HStack(spacing: 12) {
            StepDots(current: step)
            Spacer()
            buttons
        }
        .controlSize(.large)
    }

    @ViewBuilder private var buttons: some View {
        switch step {
        case .language:
            Button(t(.commonContinue)) { advance() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        case .alerts:
            if monitor.notifier.permission == .notAsked && !monitor.notifier.asked {
                Button(t(.commonNotNow)) { advance() }.keyboardShortcut(.cancelAction)
                Button(t(.welcomeAlertsAllow)) { Task { await monitor.notifier.ask() } }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            } else {
                // "Don't Allow" is final for macOS's prompt; only System Settings turns it round.
                if monitor.notifier.permission == .denied, let url = Notifier.settingsURL {
                    Button(t(.commonOpenSettings)) { NSWorkspace.shared.open(url) }
                }
                Button(t(.commonContinue)) { advance() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        case .support:
            // The same size, and neither is the default: Return must not give money away or turn it down (DECISIONS).
            // Esc is "Not now", as Esc closes a sheet (apple-style), never "Sponsor".
            Button { finish() } label: { Text(t(.commonNotNow)).frame(minWidth: Self.supportButtonWidth) }
                .keyboardShortcut(.cancelAction)
            Button {
                if let url = URL(string: ThisApp.sponsors) { NSWorkspace.shared.open(url) }
                finish()
            } label: {
                Label(t(.sidebarSponsor), systemImage: "heart.fill").frame(minWidth: Self.supportButtonWidth)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    /// The two support buttons start at one width so neither looks like the answer; where a language's words are longer
    /// (Hawaiian's 20-letter "Not now") that button grows past it.
    private static let supportButtonWidth: CGFloat = 120

    private func advance() {
        if let next = step.next { step = next } else { finish() }
    }

    /// The one time the main window opens by itself (owner, 2026-11-21); afterwards only a button opens it.
    private func finish() {
        dismissWindow(id: WelcomeOpener.windowID)
        MainWindowOpener.show(Navigation.shared.section)
    }
}

/// Where the step is: three dots, the current one filled. Read out as "2 of 3" rather than as three shapes.
private struct StepDots: View {
    @Environment(\.pulseTheme) private var theme
    let current: FirstRun.Step
    var body: some View {
        HStack(spacing: 6) {
            ForEach(FirstRun.Step.allCases, id: \.self) { s in
                Circle().fill(s == current ? Neon.cyan : theme.dim.opacity(0.4)).frame(width: 7, height: 7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(current.rawValue + 1) / \(FirstRun.Step.allCases.count)"))
    }
}
