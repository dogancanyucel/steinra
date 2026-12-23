import AppKit
import Foundation
import PulseCore

/// Apps that open when the owner logs in (owner, 2026-11-12: "close the apps that start by themselves when macOS
/// starts, and keep them from starting"). The classic list is read and edited through System Events (macOS asks once for
/// permission to control it); apps that registered with the newer SMAppService list can only be switched off in System
/// Settings › General › Login Items — macOS gives no API for another app's entry, so Pulse opens that page.
public enum LoginItems {
    public struct Item: Sendable, Identifiable, Hashable {
        public var name: String
        public var path: String
        /// Its app is no longer on this Mac, or lies in the Trash: System Events finds no path for it, or nothing stands there.
        public var isGone = false
        public var id: String { name + "\t" + path }
    }

    public static func read() throws(Refusal) -> [Item] {
        let script = """
        tell application "System Events"
            set out to ""
            repeat with i in every login item
                set out to out & (name of i) & tab & (path of i) & linefeed
            end repeat
        end tell
        return out
        """
        return marked(parse(try osascript(script)))
    }

    /// Each with whether its app is still there.
    static func marked(_ items: [Item]) -> [Item] {
        items.map { item in
            var item = item
            item.isGone = item.path.isEmpty || BackgroundProbe.isGone(item.path)
            return item
        }
    }

    /// One login item per line: name, tab, path. System Events writes "missing value" for an entry whose app it cannot
    /// find (GeminiAppLauncher, 2026-12-19): no path, or the page showed AppleScript's own words under the name.
    public static func parse(_ text: String) -> [Item] {
        text.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard let name = f.first, !name.isEmpty else { return nil }
            return Item(name: String(name), path: f.count > 1 && f[1] != "missing value" ? String(f[1]) : "")  // not words: AppleScript's own value
        }
    }

    /// How many of them open an app: one whose app is gone stood in the count, over a row that says it starts nothing (T206).
    public static func startingCount(_ items: [Item]) -> Int { items.count { !$0.isGone } }

    /// Takes the app off the login list, so it does not open at the next login. Does not quit it now.
    /// `list` is the login list the page showed, to tell whether another entry has the same name.
    public static func remove(_ item: Item, among list: [Item]) throws(Refusal) {
        _ = try osascript(removeScript(item, among: list))
    }

    /// Why osascript refuses when the entry is no longer there: without it the page said "removed" for nothing.
    static let gone = "no such login item"  // not words: osascript's stderr, in the log and the refusal

    /// By name, as it always was; by path when another entry has the same name (an app's copy in ~/Applications and
    /// in /Applications): System Events deletes the first entry with that name, which may not be the row the owner
    /// pressed (T39 section 9). The path is the one System Events gave in the read, so it matches its own property.
    static func removeScript(_ item: Item, among list: [Item]) -> String {
        // System Events compares names without case.
        let shared = list.filter { $0.name.caseInsensitiveCompare(item.name) == .orderedSame }.count > 1
        if shared && !item.path.isEmpty {
            return "tell application \"System Events\" to delete (every login item whose path is "
                + AppleScript.quote(item.path) + ")"
        }
        if shared {
            // The entry with no path, beside one with the same name: by its place, since System Events cannot filter on a
            // missing path ("Can't make missing value into type text", 2026-12-19).
            return """
            considering case
                tell application "System Events"
                    repeat with i from (count of login items) to 1 by -1
                        if name of login item i is \(AppleScript.quote(item.name)) and {missing value, ""} contains path of login item i then
                            delete login item i
                            return
                        end if
                    end repeat
                end tell
            end considering
            error \(AppleScript.quote(Self.gone))
            """
        }
        return "tell application \"System Events\" to delete login item " + AppleScript.quote(item.name)
    }

    /// What the Open at login page holds between reads and actions — a value, so the page's rules are tested without a
    /// window (T14).
    public struct Page: Sendable {
        /// nil until the list was read: a refused read (Automation not allowed) is "unknown", never "no apps at login".
        public private(set) var items: [Item]?
        /// Why the last read failed. A good read clears it: the refusal used to stay on screen after the owner allowed
        /// Automation and pressed Refresh.
        public private(set) var readError: Refusal?
        /// The answer to the owner's last action, as facts (PulseText writes it).
        public var news: News?

        public enum News: Sendable, Equatable {
            case quit(QuitOffers.News)
            /// "Slack won't open at login."
            case removed(String)
            /// "com.x.helper won't start at login."
            case disabled(String)
            case failed(Refusal)
        }
        public var quits = QuitOffers()
        /// Third-party helpers set to start at login, kept-off ones included (their rows say "won't start").
        public private(set) var helpers: [BackgroundProbe.Entry] = []
        /// How many helpers will start, and how many are kept off; nil while launchd's disabled list is unreadable (an
        /// unknown is not a count). The tiles and the heading read these: the heading used to count the kept-off rows as
        /// "start at login" and disagree with the tile above it (T39 section 9).
        public var helpersStarting: Int? { BackgroundProbe.startingCount(helpers) }
        public var helpersKeptOff: Int? {
            helpers.contains { $0.disabled == nil } ? nil : helpers.filter { $0.disabled == true }.count
        }
        /// True while the newest read is out.
        public private(set) var loading = false
        /// Counts reads, so only the newest lands: Refresh pressed while an action's own read ran could finish last with
        /// the older list, and its end cleared the spinner of the read still out (T39 section 9).
        private var reads = 0

        public init() {}

        /// A read starts; returns its ticket for `finishRead`.
        public mutating func startRead() -> Int {
            reads += 1
            loading = true
            return reads
        }

        /// Lands a read's result only if no newer read started since; returns whether it landed.
        @discardableResult
        public mutating func finishRead(_ ticket: Int, items result: Result<[Item], Refusal>,
                                        helpers all: [BackgroundProbe.Entry], running: [RunningApp]) -> Bool {
            guard ticket == reads else { return false }
            read(result)
            // Third-party first; Apple's own start-at-login services are in Background items.
            helpers = BackgroundProbe.startingAtLogin(all)
            quits.keepOnly(running: running)
            loading = false
            return true
        }

        public mutating func read(_ result: Result<[Item], Refusal>) {
            switch result {
            case .success(let i): items = i; readError = nil
            case .failure(let f): items = nil; readError = f
            }
        }

        /// After "Don't open at login". A running app is offered a Quit: its row leaves the list at the next read, and
        /// that row's Quit now was the only way to close it from here.
        public mutating func removed(_ item: Item, error: Refusal?, running: [RunningApp]) {
            guard let error else {
                news = .removed(item.name)
                quits.offer(LoginItems.apps(for: item, among: running))
                return
            }
            news = .failed(error)
        }

        /// After "Don't start at login" on a helper; its app, if open, is offered a Quit.
        public mutating func disabled(_ item: LaunchItem, error: Refusal?, running: [RunningApp]) {
            guard let error else {
                news = .disabled(item.label)
                quits.offer(RelatedApps.find(for: item, among: running))
                return
            }
            news = .failed(error)
        }
    }

    /// The running copies of a login item's app — matched by its path, as the login list names it.
    public static func apps(for item: Item, among running: [RunningApp]) -> [RunningApp] {
        item.path.isEmpty ? [] : running.filter { $0.path == item.path }
    }

    @MainActor public static func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 180 s: AppleScript gives up on System Events by itself after 120 s; the first run also waits for the owner to
    /// answer macOS's "Pulse wants to control System Events" prompt, and a read must not spin for ever.
    static let systemEventsTimeout: TimeInterval = 180

    static func osascript(_ script: String) throws(Refusal) -> String {
        let r = Subprocess.run("/usr/bin/osascript", ["-e", script], timeout: systemEventsTimeout)
        if r.succeeded { return r.stdout }
        throw refusal(r)
    }

    static func refusal(_ r: Subprocess.Result) -> Refusal {
        // -1743 is "not authorised to send Apple events": Automation is off for the app.
        if r.stderr.contains("-1743") || r.stderr.contains("not allowed") { return .automationNotAllowed }
        if case .timedOut = r.outcome { return .systemEventsWaiting(r.failure("System Events")) }  // not words: a program's name
        return r.failure("osascript")
    }
}
