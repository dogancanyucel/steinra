import AppKit
import notify
import SwiftUI
import PulseCore
import PulseProbes
import PulseText

/// Pulse sits in the Dock while it runs (owner, 2026-11-14: "Her zaman Dock'ta", DECISIONS). A click on the Dock icon
/// with no window open opens the main window; closing the window leaves Pulse running in the menu bar.
/// Quit from the Dock or ⌘Q only closes the window and the Dock icon (owner, 2026-11-17, T35: "like Ollama"); the
/// menu bar preview's ⏻ is the one real quit, and macOS ending the session still quits.
final class DockDelegate: NSObject, NSApplicationDelegate {
    /// Set by the preview's ⏻ just before it asks AppKit to terminate.
    @MainActor static var quitForReal = false
    /// T90: the preview's ⏻ is the owner's quit, which ends the gate's waits at once; SIGTERM (an install, a script)
    /// and the session's end are back soon, which the waits hold for (`Gate.whileStale`). The ⏻ asks first while a job
    /// waits (owner 2026-12-05, DECISIONS: one behaviour with Windows).
    @MainActor static var closedBy: GateState.ClosedBy = .backSoon
    /// SIGTERM closes it: an install or a script, with another Steinra a moment later.
    @MainActor private static var closedByScript = false
    @MainActor private static var sessionEndSaidAt: Date?
    @MainActor private static var sessionEnding: Bool { SessionEnd.isEnding(saidAt: sessionEndSaidAt, now: Date()) }
    /// Kept alive for the process's life: a released source stops delivering.
    @MainActor private static var termSource: DispatchSourceSignal?
    /// The time zone registration's token, kept for the process's life.
    @MainActor private static var zoneToken: Int32 = 0

    /// Called first at launch, before the paused jobs' files are read: a SIGTERM after that and before this ended Steinra
    /// with kept.json already emptied, and the next one woke the owner's pauses (2026-12-20).
    @MainActor static func listenForTerm() {
        // `kill -TERM` (killall, a script, launchd) ended Steinra without the quit path: every job it had paused stayed
        // frozen until Steinra opened again, though My jobs promises they wake when it quits (measured 2026-11-20:
        // held.json untouched after a SIGTERM). It now quits for real, as the preview's ⏻ does. SIGKILL cannot be
        // caught; the launch-time recovery (`WorkControl.recoverAfterCrash`) covers that and a crash.
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler {
            MainActor.assumeIsolated {
                DockDelegate.quitForReal = true
                DockDelegate.closedByScript = true
                DockDelegate.terminate()
            }
        }
        term.resume()
        DockDelegate.termSource = term
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if WorkControl.shared.ownsFiles { KeepUpWatcher.start() }
        // Opened by an update that found no Dock icon (T35, T204).
        if CommandLine.arguments.contains(UpdateInstall.noDock) { NSApp.setActivationPolicy(.accessory) }
        // Foundation caches the system time zone until told (probe 2026-12-13: TZ changed in-process, TimeZone.current
        // kept Europe/Warsaw until the reset), so after a zone change the minute files, History's days and every shown
        // time stayed in the old zone until a restart (T124, the laptop's 916a4b5). macOS posts this name, as root, on
        // every zone change.
        notify_register_dispatch("com.apple.system.timezone", &DockDelegate.zoneToken, .main) { _ in
            NSTimeZone.resetSystemTimeZone()
        }
        // Posted for a logout, restart or shutdown, before macOS sends its quit event.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil,
                                                          queue: .main) { _ in
            MainActor.assumeIsolated {
                DockDelegate.sessionEndSaidAt = Date()
                DockDelegate.letConfirmationsClose()
            }
        }
        // Any quit, a script's Apple event (Homebrew's) included: the sheet is there one turn after it is announced.
        NotificationCenter.default.addObserver(forName: NSWindow.willBeginSheetNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in DockDelegate.letConfirmationsClose() }
        }
    }

    /// For an update (T204), as a script's close: his own pauses stay and the gate's waits hold, for the new copy a moment later.
    @MainActor static func closeForUpdate() {
        quitForReal = true
        closedByScript = true
        closedBy = .backSoon
        terminate()
    }

    /// The close came to nothing: left as they were, his next ⌘Q quit Steinra for good, marked as a script's (T224).
    @MainActor static func staysOpen() { (quitForReal, closedByScript) = (false, false) }

    /// Quits even with a confirmation open.
    @MainActor static func terminate() {
        letConfirmationsClose()
        NSApp.terminate(nil)
    }

    /// AppKit refuses to quit while a window shows a sheet ("User canceled"), so an open "Stop x?" kept Steinra running
    /// through `kill -TERM`, the preview's ⏻ and a logout (seen 2026-12-19: an install replaced the app under a running
    /// Steinra). Nothing is answered: the question goes with the window.
    @MainActor private static func letConfirmationsClose() {
        for window in NSApp.windows { window.preventsApplicationTerminationWhenModal = false }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { MainWindowOpener.show(Navigation.shared.section) }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        switch QuitPolicy.outcome(fromPreviewButton: Self.quitForReal, sessionEnding: Self.sessionEnding,
                                  quitReason: Self.quitReason()) {
        case .quit:
            return .terminateNow
        case .keepInMenuBar:
            MainWindowOpener.hideToMenuBar()
            return .terminateCancel
        }
    }

    /// The reason on the quit Apple event being handled, if any: macOS sets it as an attribute when the session ends;
    /// a script may pass it as a parameter. ⌘Q has no Apple event, the Dock's Quit has no reason.
    private static func quitReason() -> OSType? {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEQuitApplication) else { return nil }
        let keyword = AEKeyword(kAEQuitReason)
        return (event.attributeDescriptor(forKeyword: keyword) ?? event.paramDescriptor(forKeyword: keyword))?.enumCodeValue
    }

    /// A job Pulse paused would stay frozen with nobody left to resume it. The owner's own pauses outlast a script's
    /// close; at the session's end they wake too, or a stopped program could not close itself before macOS kills it.
    /// The gate's last state says who closed Steinra, so a waiting job knows whether to open it again (T90).
    func applicationWillTerminate(_ notification: Notification) {
        let control = WorkControl.shared
        // A selftest's own paused jobs (`arrivalFilter`) are never the owner's.
        control.wakeEverythingBeforeQuit(keepingOwnerPauses: Self.closedByScript && !Self.sessionEnding && control.arrivalFilter == nil)
        if control.ownsFiles { GateFiles().markClosed(Self.closedBy) }
    }
}

@main
struct PulseApp: App {
    @NSApplicationDelegateAdaptor(DockDelegate.self) private var dock
    @State private var monitor: Monitor

    init() {
        if let i = CommandLine.arguments.firstIndex(of: "--label-selftest"), i + 1 < CommandLine.arguments.count {
            exit(MainActor.assumeIsolated { LabelSelftest.run(into: CommandLine.arguments[i + 1]) })
        }
        // Before the sampler starts: its first write would create the new data folder and stop the move.
        LegacyData.migrate(defaultsKeys: [PulseTheme.storageKey])
        // The language before anything is drawn: every sentence reads `Language.current`.
        _ = MainActor.assumeIsolated { LanguageChoice.shared }
        // A copy that prints and quits never becomes the app: no menu bar item to click, no sensors, gate, files or question.
        if LaunchRole(arguments: CommandLine.arguments) == .printer {
            Task { exit(await Printer.run(CommandLine.arguments)) }
            RunLoop.main.run()
        }
        // T61: the first-run window, decided once per launch; `LaunchOpener` opens it.
        let firstRun = FirstRun.launch(alreadyShown: UserDefaults.standard.bool(forKey: FirstRun.shownKey),
                                       arguments: CommandLine.arguments)
        // Before the sampler steps the gate or anything can quit.
        MainActor.assumeIsolated {
            DockDelegate.listenForTerm()
            Self.leaveToTheOtherCopy()
            WorkControl.shared.recoverAfterCrash()
            WorkControl.shared.listen()
        }
        let m = Monitor()
        _monitor = State(initialValue: m)
        MainActor.assumeIsolated {
            IntentHub.monitor = m
            WelcomeOpener.launch = firstRun
        }
        m.start(askForNotifications: FirstRun.asksForNotificationsAtLaunch(firstRun))
        // T81: a crash since the last launch shows as the Crashes dot; read off the main thread, no timer.
        MainActor.assumeIsolated { CrashWatch.shared.refresh() }
        MainActor.assumeIsolated { SelfUpdater.shared.start(arguments: CommandLine.arguments) }
        if CommandLine.arguments.contains("--order-selftest") { Task { exit(await OrderSelftest.run()) } }
    }

    /// One Steinra at a time: two stepped two gates, and the second one's pauses were on no list (2026-12-20). `open` keeps to
    /// one copy; this is for one started by its path. The one that started first stays, and one on its way out (an install
    /// starts the new one at once) is given 3 s to write its last lists.
    @MainActor private static func leaveToTheOtherCopy() {
        let me = getpid(), mine = ProcessProbe.started(me) ?? Date()
        func earlier() -> NSRunningApplication? {
            NSRunningApplication.runningApplications(withBundleIdentifier: ThisApp.bundleID).first { app in
                let pid = app.processIdentifier
                // The Simulator's iOS copy has the same identifier, and a copy that only prints is no app.
                guard pid != me, kill(pid, 0) == 0, app.executableURL?.path.contains(".app/Contents/MacOS/") == true,
                      LaunchRole(arguments: ProcessProbe.arguments(pid) ?? []) == .app, let started = ProcessProbe.started(pid) else { return false }
                return started < mine || (started == mine && pid < me)
            }
        }
        var other = earlier()
        for _ in 0..<60 where other != nil {
            usleep(50_000)
            other = earlier()
        }
        guard let other else { return }
        if CommandLine.arguments.contains(where: { $0.hasSuffix("-selftest") }) {
            print("busy  another Steinra is running: quit it first")
            exit(3)
        }
        other.activate()
        exit(0)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuPanel().environment(monitor).spoken()
        } label: {
            MenuBarLabel(label: monitor.menuLabel).modifier(LaunchOpener())
        }
        .menuBarExtraStyle(.window)

        Window(ThisApp.name, id: "main") {
            MainWindow().environment(monitor).themed().spoken()
        }
        .defaultSize(width: 1040, height: 700)
        // Never opens by itself (owner, 2026-11-12: clicking the menu bar showed the popover AND this window with the
        // same numbers — "remove the second one"). It opens only from a button; macOS does not restore it at launch either.
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        // T21: the app menu's About shows the privacy promise and the studio's links, not the bare default panel.
        .commands {
            CommandGroup(replacing: .appInfo) { Button(tf(.aboutMenuItem, ["app": ThisApp.name])) { AboutPanel.show() } }
            // T60: ⌘, opens the Settings page inside the main window; there is no Settings window (owner, 2026-11-21).
            CommandGroup(replacing: .appSettings) {
                Button(t(.sidebarSettings) + "…") { MainWindowOpener.show(.settings) }.keyboardShortcut(",", modifiers: .command)
            }
        }

        // T61: shown once, at the first launch; it opens the main window when its last step ends.
        Window(ThisApp.name, id: WelcomeOpener.windowID) {
            WelcomeView().environment(monitor).themed().spoken()
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

/// Menu bar: a red dot with the used RAM, a slash, a green dot with the free RAM. Drawn into a non-template image,
/// because the menu bar renders its text and template images in one colour, and the colours are the point here.
struct MenuBarLabel: View {
    let label: MenuLabel
    var body: some View {
        Image(nsImage: Self.render(label))
            .accessibilityLabel(label.spoken)
    }

    static let used = NSColor(srgbRed: 1.0, green: 0.27, blue: 0.27, alpha: 1)
    static let free = NSColor(srgbRed: 0.20, green: 0.84, blue: 0.40, alpha: 1)
    /// The pill behind a warning (T24): red with white text, so it reads by shape and contrast, not by colour alone.
    static let pill = NSColor(srgbRed: 0.90, green: 0.16, blue: 0.20, alpha: 1)
    static let pillPadding: CGFloat = 3

    /// One drawable piece of a row: the RAM pair, a value, or the hourglass with the time left.
    private struct Piece {
        let width: CGFloat
        let draw: (_ x: CGFloat, _ y: CGFloat, _ lineH: CGFloat) -> Void
    }

    /// "● 10.6 GB / ● 21.4 GB" (owner, 2026-11-12: "split by this / sign, red dot 10gb / green dot 22gb").
    /// The dots carry the colour; the numbers use the menu bar's own text colour, resolved when the image is drawn,
    /// so they stay readable on a light or dark menu bar.
    /// Two 9 pt rows (owner, 2026-11-14, DECISIONS): "● used / ● free" over "CPU n%  t°C". Measured on the owner's
    /// notched MacBook: 93 pt free between the notch and the item; the two rows (~111 pt with the item's padding) are
    /// narrower than the one 11 pt row they replace (126 pt), so nothing new slides behind the camera.
    /// While a warning holds (T24) the same rows sit on a red pill — 2 × 3 pt wider, the only cost in width.
    /// While a long job runs (T25) the bottom row ends in an hourglass and the time left.
    /// T26: the owner picks the values; `MenuLabel.split` breaks them into the two rows with the narrowest wider row.
    /// One value with no job is one 11 pt row, the size the owner approved for a single row (2026-11-12).
    /// Widths (`--label-selftest`, 2026-11-14): today's choice 85 pt; all five values 133 pt; all five with a warning
    /// and "10h 05m" 188 pt, the widest possible. Steinra is the left-most item, 112 pt right of the notch (window
    /// list), so even 188 pt (+103) stays clear of the camera — with 9 pt to spare, so a new value needs a re-measure.
    static func render(_ l: MenuLabel) -> NSImage {
        let warn = !l.warnings.isEmpty
        let pad = warn ? pillPadding : 0
        let ink: NSColor = warn ? .white : .labelColor
        let h: CGFloat = 22

        func pieces(_ size: CGFloat) -> (values: [Piece], job: Piece?, gap: CGFloat, lineH: CGFloat) {
            let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
            func text(_ s: String) -> NSAttributedString {
                NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: ink])
            }
            let dot: CGFloat = size >= 11 ? 6 : 5, dotGap: CGFloat = 2
            let values = l.parts.map { part -> Piece in
                switch part {
                case .text(let s):
                    let t = text(s)
                    return Piece(width: t.size().width) { x, y, _ in t.draw(at: NSPoint(x: x, y: y)) }
                case .ram(let usedText, let freeText):
                    let u = text(usedText), slash = text("/"), f = text(freeText)
                    let w = dot + dotGap + u.size().width + slash.size().width + dot + dotGap + f.size().width
                    return Piece(width: w) { x0, y, lineH in
                        var x = x0
                        // On the pill the red "used" dot would vanish: used becomes a white dot, free a white ring.
                        func drawDot(_ c: NSColor, ring: Bool) {
                            let r = NSRect(x: x, y: y + (lineH - dot) / 2, width: dot, height: dot)
                            if ring {
                                NSColor.white.setStroke()
                                let p = NSBezierPath(ovalIn: r.insetBy(dx: 0.6, dy: 0.6)); p.lineWidth = 1.2; p.stroke()
                            } else {
                                c.setFill(); NSBezierPath(ovalIn: r).fill()
                            }
                            x += dot + dotGap
                        }
                        drawDot(warn ? .white : used, ring: false)
                        u.draw(at: NSPoint(x: x, y: y)); x += u.size().width
                        slash.draw(at: NSPoint(x: x, y: y)); x += slash.size().width
                        drawDot(free, ring: warn)
                        f.draw(at: NSPoint(x: x, y: y))
                    }
                }
            }
            // SF Symbol in the ink colour; the image stays non-template for the dots.
            let job = l.jobLeft.flatMap { left -> Piece? in
                guard let glass = NSImage(systemSymbolName: "hourglass", accessibilityDescription: nil)?
                    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size - 1, weight: .semibold)
                        .applying(NSImage.SymbolConfiguration(paletteColors: [ink]))) else { return nil }
                let t = text(left)
                return Piece(width: glass.size.width + 1 + t.size().width) { x, y, lineH in
                    glass.draw(in: NSRect(x: x, y: y + (lineH - glass.size.height) / 2,
                                          width: glass.size.width, height: glass.size.height))
                    t.draw(at: NSPoint(x: x + glass.size.width + 1, y: y))
                }
            }
            return (values, job, text("  ").size().width, text("0").size().height)
        }

        var p = pieces(9)
        let k = MenuLabel.split(p.values.map { Double($0.width) }, gap: Double(p.gap),
                                bottomExtra: Double(p.job?.width ?? 0))
        var rows = [Array(p.values[..<k]), Array(p.values[k...]) + (p.job.map { [$0] } ?? [])].filter { !$0.isEmpty }
        if rows.count == 1 { p = pieces(11); rows = [p.values + (p.job.map { [$0] } ?? [])] }
        func rowWidth(_ r: [Piece]) -> CGFloat { r.reduce(0) { $0 + $1.width } + p.gap * CGFloat(max(r.count - 1, 0)) }
        let w = ceil((rows.map(rowWidth).max() ?? 0) + pad * 2)
        let lineH = p.lineH
        let img = NSImage(size: NSSize(width: w, height: h), flipped: false) { _ in
            if warn {
                pill.setFill()
                NSBezierPath(roundedRect: NSRect(x: 0, y: 1, width: w, height: h - 2), xRadius: 5, yRadius: 5).fill()
            }
            // Rows top to bottom, the block centred; each row centred on its own.
            var y = (h - lineH * CGFloat(rows.count)) / 2 + lineH * CGFloat(rows.count - 1)
            for r in rows {
                var x = (w - rowWidth(r)) / 2
                for piece in r { piece.draw(x, y, lineH); x += piece.width + p.gap }
                y -= lineH
            }
            return true
        }
        img.isTemplate = false
        return img
    }
}

/// `open dist/Steinra.app --args --open background` (a section name from PulseSection — `settings` too — or `about`) opens those at launch. It exists so a screenshot can be
/// taken without clicking the menu bar (the agent verifies the UI this way; the owner can use it for a login item too).
struct LaunchOpener: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    @State private var done = false

    func body(content: Content) -> some View {
        content.task {
            MainWindowOpener.openWindow = openWindow
            guard !done else { return }
            done = true
            WelcomeOpener.openWindow = openWindow
            if WelcomeOpener.launch == .show { WelcomeOpener.showFirstTime() }
            let args = CommandLine.arguments
            guard let i = args.firstIndex(of: "--open"), i + 1 < args.count else { return }
            for what in args[i + 1].split(separator: ",") {
                if what == "about" { AboutPanel.show() }
                if what == Substring(FirstRun.openArgument) { WelcomeOpener.show() }
                if let s = PulseSection(rawValue: String(what)) { MainWindowOpener.show(s) }
            }
        }
    }
}
