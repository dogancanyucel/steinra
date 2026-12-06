import Foundation
import PulseCore

/// The Crashes page's sentences (T81). An unreadable folder says so — never worded as "no crash".
public enum CrashWords {
    public static func part(_ p: Crashes.Part) -> String {
        switch p {
        case .app: t(.crashesPartApp)
        case .widget: t(.crashesPartWidget)
        case .helper: t(.crashesPartHelper)
        }
    }

    public static func unseen(_ count: Int) -> String { tf(.crashesUnseen, ["count": numberText(count)]) }

    public static func none(since: Date) -> String { tf(.crashesNone, ["date": Format.day(since)]) }

    /// "Version 0.1.0 (585) · EXC_BREAKPOINT (SIGTRAP)" — the parts the report gave.
    public static func facts(_ r: Crashes.Record) -> String {
        [r.version.map { tf(.sidebarVersion, ["version": $0]) }, r.kind].compactMap { $0 }.joined(separator: " · ")
    }
}
