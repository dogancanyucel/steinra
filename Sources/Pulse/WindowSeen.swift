import AppKit
import SwiftUI

/// T201: a window nobody can see reads nothing. Minimized, hidden, wholly covered, on another Space or behind a locked screen, the page left
/// open in it went on reading every 2 to 5 s for days. macOS says when that is so (`NSWindow.occlusionState`), and when it is over: then
/// everything reads at once. A page in a wholly covered window shows, for a moment, what it read last.
private struct SeenKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// Whether anything of this view's window can be seen; true where nobody watches it (the menu bar preview closes instead).
    var windowSeen: Bool { get { self[SeenKey.self] } set { self[SeenKey.self] = newValue } }
}

extension View {
    /// The root of a window whose pages wait while it cannot be seen.
    func watchesWhetherSeen() -> some View { modifier(WindowSeen()) }

    /// The page keeps Steinra's readings coming (`Monitor.viewerAppeared`) while it can be seen.
    func showsReadings(groups: Bool = false, live: Bool = true) -> some View { modifier(Viewer(groups: groups, live: live)) }

    /// `work` runs while the page is there and can be seen, and starts again when `id` changes or the window comes back.
    func whileSeen(id: some Equatable & Sendable = 0, _ work: @escaping @MainActor () async -> Void) -> some View { modifier(WhileSeen(id: id, work: work)) }
}

private struct WindowSeen: ViewModifier {
    @State private var window: NSWindow?
    /// True until macOS says otherwise: a window that never says so is read for as before.
    @State private var seen = true

    func body(content: Content) -> some View {
        content
            .environment(\.windowSeen, seen)
            .background(WindowFinder { window = $0 })
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
                guard let changed = note.object as? NSWindow, changed === window else { return }
                seen = changed.occlusionState.contains(.visible)
            }
    }
}

private struct Viewer: ViewModifier {
    @Environment(Monitor.self) private var monitor
    @Environment(\.windowSeen) private var seen
    let groups: Bool, live: Bool
    @State private var counted = false

    func body(content: Content) -> some View {
        content
            .onAppear { count(seen) }
            .onChange(of: seen) { count(seen) }
            .onDisappear { count(false) }
    }

    private func count(_ on: Bool) {
        guard on != counted else { return }
        counted = on
        if on { monitor.viewerAppeared(showsGroups: groups, live: live) } else { monitor.viewerDisappeared(showsGroups: groups, live: live) }
    }
}

private struct WhileSeen<ID: Equatable & Sendable>: ViewModifier {
    @Environment(\.windowSeen) private var seen
    let id: ID
    let work: @MainActor () async -> Void
    private struct Run: Equatable { var id: ID, seen: Bool }

    func body(content: Content) -> some View {
        content.task(id: Run(id: id, seen: seen)) { if seen { await work() } }
    }
}
