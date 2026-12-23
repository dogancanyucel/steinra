import AppKit
import SwiftUI
import PulseCore
import PulseText
import PulseProbes

/// Every screen lives in one window with a sidebar (owner, 2026-11-12: "every button opens a new page, it should not …
/// all of it should be in one screen"). Buttons elsewhere only pick the section and bring this window forward.
enum PulseSection: String, CaseIterable, Identifiable {
    // Crashes sits under Uninstall, last in the list (owner, 2026-11-28; it was under Health).
    // Update apps sits under Health, whose Homebrew row sends the owner there (owner, 2026-12-05).
    case overview, health, updateApps, history, report, jobs, optimize, disk, background, login, uninstall, crashes, settings
    /// The pages listed at the top of the sidebar; Settings has its gear at the bottom (T60).
    static let listed = allCases.filter { $0 != .settings }
    var id: String { rawValue }
    /// The page's name — in the sidebar, on its header, and wherever a sentence sends the owner to it.
    var title: String {
        switch self {
        case .overview: t(.sectionOverview)
        case .health: t(.sectionHealth)
        case .updateApps: t(.sectionUpdateApps)
        case .crashes: t(.sectionCrashes)
        case .history: t(.sectionHistory)
        case .report: t(.sectionReport)
        case .jobs: t(.sectionJobs)
        case .optimize: t(.sectionOptimize)
        case .disk: t(.sectionDisk)
        case .background: t(.sectionBackground)
        case .login: t(.sectionLogin)
        case .uninstall: t(.sectionUninstall)
        case .settings: t(.sidebarSettings)
        }
    }
    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.67percent"
        case .health: "stethoscope"
        case .updateApps: "arrow.down.app"
        case .crashes: "exclamationmark.octagon"
        case .history: "chart.xyaxis.line"
        case .report: "bell.badge"
        case .jobs: "hourglass"
        case .optimize: "bolt.circle"
        case .disk: "internaldrive"
        case .background: "square.stack.3d.down.right"
        case .login: "power.circle"
        case .uninstall: "trash.square"
        case .settings: "gearshape"
        }
    }
}

@MainActor @Observable
final class Navigation {
    static let shared = Navigation()
    var section: PulseSection = .overview
}

/// Opens the one main window at a section, from anywhere (the popover, the compact panel, a launch argument).
@MainActor
enum MainWindowOpener {
    static var openWindow: OpenWindowAction? { didSet { if waiting { waiting = false; show(Navigation.shared.section) } } }
    /// Asked for before the menu bar's label had handed `openWindow` over: a click on an old alert starts Steinra, and no window came (T206).
    private static var waiting = false

    static func show(_ section: PulseSection) {
        Navigation.shared.section = section
        // The Dock icon comes back with the window (T35): a Quit from the Dock may have taken it away.
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if let openWindow { openWindow(id: "main") } else { waiting = true }
        NSApp.activate()
    }

    /// What Quit from the Dock or ⌘Q does (T35, "like Ollama"): every window closes and the Dock icon goes; the menu
    /// bar item and everything Steinra watches keep running. The status item's own windows are left alone.
    static func hideToMenuBar() {
        for window in NSApp.windows where window.isVisible && !(window is NSPanel)
            && window.className != "NSStatusBarWindow" {
            // An open question goes first, unanswered: it stayed on the closed window, its button still there at reopening.
            if let question = window.attachedSheet { window.endSheet(question, returnCode: .cancel) }
            window.close()
        }
        NSApp.setActivationPolicy(.accessory)
    }
}

struct MainWindow: View {
    @Bindable private var nav = Navigation.shared
    @Environment(\.pulseTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var railOpen = false
    @State private var railHeight: CGFloat = 0

    static let railClosed: CGFloat = 64
    /// Open, as wide as its longest title in the language (`RailFit`). Measured once per language, not per drawing.
    private static var openWidths: [Language: CGFloat] = [:]
    static var railOpenWidth: CGFloat {
        let language = Language.current
        if let known = openWidths[language] { return known }
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let titles = PulseSection.allCases.map(\.title) + [t(.sidebarSponsor), t(.sidebarUpdates), t(.sidebarReportBug)]
        let widest = titles.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let width = CGFloat(RailFit.open(widest: Double(widest)))
        openWidths[language] = width
        return width
    }

    var body: some View {
        // The sidebar behaves like Chrome's vertical tab strip (owner, 2026-11-12: "widen when hovered, narrow when the
        // pointer leaves"): icons only, it opens over the page while the pointer is on it and closes when it leaves.
        ZStack(alignment: .topLeading) {
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.leading, Self.railClosed)
            rail
                .frame(width: railOpen ? Self.railOpenWidth : Self.railClosed)
                .frame(maxHeight: .infinity, alignment: .top)
                .onHover { inside in
                    if reduceMotion { railOpen = inside } else { withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { railOpen = inside } }
                }
        }
        .background(theme == .graphite ? Neon.background : Color.clear)
        .modifier(GlassWindow(enabled: theme == .glass))
        .navigationTitle(nav.section.title)
        .frame(minWidth: 820, minHeight: 580)
        .watchesWhetherSeen()
    }

    @ViewBuilder private var page: some View {
        switch nav.section {
        case .overview: PageScroll { DashboardView().frame(maxWidth: .infinity, alignment: .leading) }
        case .health: HealthView()
        case .updateApps: UpdateAppsView()
        case .crashes: CrashesView()
        case .history: HistoryView()
        case .report: ReportView()
        case .jobs: JobsView()
        case .optimize: OptimizeView()
        case .disk: DiskView()
        case .background: BackgroundView()
        case .login: LoginItemsView()
        case .uninstall: UninstallView()
        case .settings: SettingsView()
        }
    }

    /// Settings and the three links under the listed pages.
    private static let railRows = PulseSection.allCases.count + 3
    private var rowHeight: CGFloat { RailFit.row(height: railHeight, rows: Self.railRows) }

    private var rail: some View {
        VStack(alignment: .leading, spacing: RailFit.rowGap) {
            ForEach(PulseSection.listed) { s in railPage(s) }
            Spacer(minLength: 0)
            // T60 (owner, 2026-11-21: "why is there no language choice?"): Settings (language, appearance, menu bar) was reachable
            // only from the app menu's Settings… (⌘,), which nothing on screen pointed to.
            railPage(.settings)
            // T54 (owner, 2026-11-20): Sponsor and Updates at the bottom, then the installed version. Both open a page in
            // the browser; Steinra's own look for a newer version is in Settings (T204).
            railLink("heart", t(.sidebarSponsor), URL(string: ThisApp.sponsors))
            railLink("arrow.down.circle", t(.sidebarUpdates), URL(string: ThisApp.releases))
            // T47: GitHub's issue form with the version, macOS and the chip typed in; the person sends it, not Steinra.
            railLink("ladybug", t(.sidebarReportBug), Self.bugReportURL)
            versionLine
        }
        .padding(.horizontal, 8).padding(.top, RailFit.top).padding(.bottom, RailFit.bottom)
        // `minHeight: 0`: with a maximum alone the frame is as tall as its rows, and the height read here was theirs (T196).
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.down) } action: { railHeight = $0 }
        .background(railBackground)
        .clipped()
    }

    private func railPage(_ s: PulseSection) -> some View {
        let selected = nav.section == s
        // T81: a crash the owner has not seen puts a dot on Crashes' icon until the page is opened.
        let unseen = s == .crashes ? CrashWatch.shared.unseen : 0
        return Button { nav.section = s } label: { railRow(s.symbol, s.title, selected: selected, dot: unseen > 0) }
            .buttonStyle(.plain)
            .help(s.title)
            .accessibilityLabel(s.title)
            .accessibilityValue(unseen > 0 ? CrashWords.unseen(unseen) : "")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// One row of the rail: the icon in a fixed column (the closed rail's width), the title only while it is open.
    private func railRow(_ symbol: String, _ title: String, selected: Bool = false, dot: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                .foregroundStyle(selected ? Neon.cyan : theme.dim)
                .frame(width: 24)
                .overlay(alignment: .topTrailing) {
                    if dot { Circle().fill(Neon.red).frame(width: 8, height: 8).offset(x: 1, y: -2) }
                }
            if railOpen {
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(theme.text).lineLimit(1).fixedSize()
                    .transition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).frame(height: rowHeight)
        .background(selected ? Neon.cyan.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
    }

    private func railLink(_ symbol: String, _ title: String, _ url: URL?) -> some View {
        Button {
            if let url { NSWorkspace.shared.open(url) }
        } label: { railRow(symbol, title) }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isLink)
    }

    /// The installed version, read once from the bundle. Closed, the rail is 48 points inside its padding, so it shows
    /// only "0.1.0" under the icon column; open, "Version 0.1.0 (398)". Outside a bundle (`swift run`) there is none.
    private static let version = AppVersion(info: Bundle.main.infoDictionary)

    /// Built once: none of the three facts changes while the app runs.
    private static let bugReportURL = bugReportURL(crash: nil)

    /// The issue form's address; the Crashes page adds its crash line (T81).
    static func bugReportURL(crash: String?) -> URL? {
        BugReport.url(
            version: version?.full,
            macOS: BugReport.macOSLine(ProcessInfo.processInfo.operatingSystemVersionString),
            mac: BugReport.macLine(chip: SystemProbe.chipName(), memoryBytes: ProcessInfo.processInfo.physicalMemory),
            crash: crash)
    }

    @ViewBuilder private var versionLine: some View {
        if let v = Self.version {
            let sentence = tf(.sidebarVersion, ["version": v.full])
            Text(railOpen ? sentence : v.short)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(theme.dim)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: railOpen ? .leading : .center)
                .padding(.horizontal, railOpen ? 12 : 0)
                .padding(.top, 6)
                .textSelection(.enabled)
                .help(sentence)
                .accessibilityLabel(sentence)
        }
    }

    @ViewBuilder private var railBackground: some View {
        let edge = Rectangle().fill(Color.white.opacity(0.06)).frame(width: 1)
        switch theme {
        case .graphite:
            Color(red: 0.067, green: 0.078, blue: 0.10)
                .overlay(alignment: .trailing) { edge }
                .shadow(color: .black.opacity(railOpen ? 0.45 : 0), radius: 12, x: 4)
        case .glass:
            Rectangle().fill(.regularMaterial).overlay(alignment: .trailing) { edge }
                .shadow(color: .black.opacity(railOpen ? 0.25 : 0), radius: 12, x: 4)
        }
    }
}

/// Glass: the window itself becomes Apple's translucent material, so the glass cards have something to refract.
struct GlassWindow: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.containerBackground(.ultraThinMaterial, for: .window) } else { content }
    }
}
