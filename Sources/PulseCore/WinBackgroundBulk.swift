/// Background items ticked and acted on together on Windows (T103, the Mac's T76 0ee35d4: tick rows one by one or Tick
/// all, then one button, one confirmation, one permission prompt). Windows' page has no Remove (DECISIONS "T51
/// Background items": `sc delete` cannot be undone from the Recycle Bin), so the ticked rows are disabled together and
/// Enable undoes each. It decides; the page and the elevated copy (`--disable-background`) act.
public enum WinBackgroundBulk {
    /// A row's id: a service and a task may share a name.
    public static func id(_ item: WinBackgroundItem) -> String { item.kind.rawValue + ":" + item.key }

    /// A row gets a tick box when it is third-party and Disable is offered for it (enabled, not protected), as the
    /// Mac ticks only third-party rows that offer Remove. Microsoft's rows keep their own button and its second
    /// confirmation; a protected or already disabled row has nothing to tick, so Tick all cannot reach any of them.
    public static func isTickable(_ item: WinBackgroundItem) -> Bool {
        !item.isMicrosoft && WinBackground.actions(for: item).contains(.disable)
    }

    /// Tick all: the tickable rows the filter shows now - never a row the owner cannot see.
    public static func tickAll(shown: [WinBackgroundItem]) -> Set<String> { Set(shown.filter(isTickable).map(id)) }

    /// After a read the ticks keep only rows still listed and still tickable: a disabled or gone row never stays ticked
    /// out of sight.
    public static func ticks(_ ticked: Set<String>, after items: [WinBackgroundItem]) -> Set<String> {
        ticked.intersection(tickAll(shown: items))
    }

    public static let requestName = "background-disable.txt"  // not words: a file's name
    public static let reportName = "background-disable-report.txt"  // not words: a file's name

    /// `--disable-background <request> --background-report <report> --request-sha256 <hex> --report-id <id>`.
    public static func elevatedArguments(request: String, report: String, sha: String, reportID: String) -> [String] {
        ["--disable-background", request, "--background-report", report] + ElevatedFiles.tie(sha: sha, reportID: reportID)  // not words: flags
    }

    public static func elevatedFiles(_ arguments: [String]) -> ElevatedFiles.Handoff? {
        ElevatedFiles.read(arguments, request: ("--disable-background", requestName), report: ("--background-report", reportName))  // not words: flags
    }

    /// The request: one id a line.
    public static func request(_ items: [WinBackgroundItem]) -> String { items.map(id).joined(separator: "\n") + "\n" }

    /// The ids asked, each once, in order.
    public static func asked(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// What the elevated copy does with one asked id against its own fresh read: the item to disable, or why not. It
    /// never trusts the request beyond the id: a row gone since is `.gone`, one no longer tickable is `.notPermitted`.
    public static func resolve(_ id: String, in items: [WinBackgroundItem]) -> Result<WinBackgroundItem, Refusal> {
        guard let item = items.first(where: { Self.id($0) == id }) else { return .failure(.gone) }
        return isTickable(item) ? .success(item) : .failure(.notPermitted)
    }
}
