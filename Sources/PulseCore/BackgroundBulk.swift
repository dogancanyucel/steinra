/// T76 (owner 2026-11-22: "add a bulk remove button to background items, and select all too, or tick them one by one
/// and remove them together"): which rows can be ticked, what Tick all ticks, and the one administrator command for the
/// ticked items under /Library. It decides; `LaunchControl.removeAll` acts.
public enum BackgroundBulk {
    /// A row can be ticked when Remove is offered for it (`BackgroundPolicy.actions`): third-party and not protected.
    /// Apple's items and protected ones never get a tick box, so Tick all cannot reach them.
    public static func isTickable(_ item: LaunchItem, disabled: Bool?) -> Bool {
        BackgroundPolicy.actions(for: item, disabled: disabled).contains(.remove)
    }

    /// Tick all: the tickable rows the filter and the search show now — never a row the owner cannot see.
    public static func tickAll(shown: [(item: LaunchItem, disabled: Bool?)]) -> Set<String> {
        Set(shown.filter { isTickable($0.item, disabled: $0.disabled) }.map(\.item.id))
    }

    /// After a refresh the ticks keep only rows still listed and still tickable: a removed item, or one that became
    /// protected or Apple's, never stays ticked out of sight.
    public static func ticks(_ ticked: Set<String>, after entries: [(item: LaunchItem, disabled: Bool?)]) -> Set<String> {
        ticked.intersection(tickAll(shown: entries))
    }

    /// The items that need the administrator password, as one shell command, so ten of them ask once and not ten times.
    /// `destinations` are their Trash paths in the same order (`UninstallRules.trashDestinations`, distinct names).
    /// Items with an unsafe label are left out and returned, so they are reported, never run.
    public static func adminCommand(_ items: [LaunchItem], uid: UInt32, destinations: [String])
        -> (command: String?, refused: [LaunchItem]) {
        var lines: [String] = [], refused: [LaunchItem] = []
        for (item, dest) in zip(items, destinations) {
            if let line = LaunchCommand.removeShell(item, uid: uid, destination: dest) { lines.append(line) } else { refused.append(item) }
        }
        return (lines.isEmpty ? nil : lines.joined(separator: " ; "), refused)
    }
}
