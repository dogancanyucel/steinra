import Foundation
import PulseCore

/// What Settings says about Steinra's own updates (T204), the same on both systems.
public enum UpdateWords {
    /// nil when there is nothing to say yet.
    /// - notInstalled: the last try to install what is ready came to nothing: said, or his press would have done nothing (T206).
    /// - diskFull: it was never begun, for the disk does not hold it: "try again" alone would send him to the button for ever (T223).
    public static func line(doing: UpdateDoing?, record: UpdateRecord, notInstalled: Bool = false, diskFull: Bool = false) -> String? {
        let app = ThisApp.name
        switch doing {
        case .looking: return t(.updateLooking)
        case .fetching(let version): return tf(.updateFetching, ["version": version])
        case .installing(let version): return tf(.updateInstalling, ["version": version, "app": app])
        case nil: break
        }
        if let ready = record.ready {
            let said = tf(notInstalled ? .updateNotInstalled : .updateReady, ["version": ready.version])
            return notInstalled && diskFull ? AboutWords.sentences(said, tf(.reportNotSaved, ["reason": t(.refusalDiskFull)])) : said
        }
        switch record.news {
        case nil: return nil
        case .newest: return t(.updateNewest)
        case .noAnswer: return t(.updateNoAnswer)
        case .out(let version): return tf(.updateOut, ["version": version])
        case .diskFull(let version):
            return AboutWords.sentences(tf(.updateOut, ["version": version]), tf(.reportNotSaved, ["reason": t(.refusalDiskFull)]))
        case .refused(let version): return tf(.updateRefused, ["version": version, "app": app])
        case .cannotReplace(let version): return tf(.updateCannotReplace, ["version": version, "app": app])
        case .wentBack(let version): return tf(.updateWentBack, ["version": version])
        case .updated(let old, let version): return tf(.updateUpdated, ["old": old, "version": version])
        }
    }

    /// The button beside it.
    public enum Button: Sendable, Equatable { case install, page, check }
    public static func button(record: UpdateRecord) -> Button {
        if record.ready != nil { return .install }
        return switch record.news {
        case .out: .install
        case .cannotReplace, .wentBack: .page
        default: .check
        }
    }

    /// "Last checked: …"; nil before the first look.
    public static func checked(_ record: UpdateRecord, now: Date = Date()) -> String? {
        record.lastLook.map { tf(.updateChecked, ["date": Format.moment($0, from: now)]) }
    }
}
