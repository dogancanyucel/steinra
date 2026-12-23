import Foundation

/// Steinra for Windows installs its own updates (T204, owner 2026-12-22): the plain rules of its Setup and what
/// came of it. What an update may be at all is `NewVersion`, when one may be installed `UpdateMoment`; the files are changed by `WinUpdateSwap`.
public enum WinUpdate {
    /// Written beside the downloaded Setup as an install begins, for the copy that installs it and the Steinra that starts after it.
    public struct Plan: Codable, Sendable, Equatable {
        public var from: String, to: String
        public var bytes: Int
        /// The folder Steinra is installed in.
        public var app: String

        public init(from: String, to: String, bytes: Int, app: String) {
            (self.from, self.to, self.bytes, self.app) = (from, to, bytes, app)
        }

        /// What the plan's Setup must be signed as; nil for a version that is no version or not above the one it replaces.
        public var offer: NewVersion.Offer? {
            guard let to = NewVersion.Number(to), let from = NewVersion.Number(from), to > from, (1...NewVersion.maxFile).contains(bytes) else { return nil }
            return NewVersion.Offer(version: to, system: .windows, bytes: bytes)
        }
    }

    /// How one install ended, as the installing copy writes it for the Steinra that runs after it.
    public enum Outcome: String, Sendable, CaseIterable {
        case installed
        /// The Setup failed or the new Steinra did not stay: the one before is back, and that version is tried once more a week later (`UpdateRecord.again`).
        case putBack
        /// The file is not the maker's.
        case refused
        /// Steinra did not close, or a job or a Setup of his own came in between: nothing changed, tried again at the next quiet moment.
        case busy
    }

    /// The strip steps every two seconds; times are counted in its steps, which stand still while the PC sleeps.
    public static func steps(in time: TimeInterval) -> Int { Int(time / 2) }

    /// The last Steinra ended without a word a moment ago. Windows' own shutdown leaves none either, so only a state this fresh counts:
    /// Windows starts a crashed Steinra again within seconds, while a sign-in taken for a crash would ask GitHub at every start.
    public static func followsCrash(_ last: GateState?, now: Date) -> Bool {
        last.map { $0.closedBy == nil && $0.time.isWithin(120, of: now) } ?? false
    }

    /// What an update may take on the disk beside what stands there now: the copy that installs, the new files beside the old ones renamed
    /// aside, and the old ones put back - each as large as the program - and a little for what else is written meanwhile. On a disk without
    /// it the Setup or the put-back stopped half way, and an update nobody had asked for left the PC without Steinra (T223).
    /// - bytes: the program's folder as a copy of it takes.
    public static func room(for bytes: UInt64) -> UInt64 { 3 * bytes + (64 << 20) }

    /// Setup's own switches: no window, no question, no restart of Windows; its [Run] section opens Steinra again.
    public static func setupArguments(log: String) -> [String] { ["/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/SP-", "/LOG=" + log] }

    /// - setup: its exit code, nil when it did not start or did not end. 7 is `PrepareToInstall` refusing (jobs.iss: a job runs), 8 the same
    ///   with a restart of Windows asked for: nothing was changed by either.
    /// - stayed: the new Steinra was up a minute later.
    public static func outcome(setup: Int32?, stayed: Bool) -> Outcome {
        switch setup {
        case 0: stayed ? .installed : .putBack
        case 7, 8: .busy
        default: .putBack
        }
    }

    /// Only the maker's own Setup writes this line into version.txt (make-installer.ps1). A copy an agent or a developer installed
    /// has none: it says so in Settings and stays as it is, for the next build would be undone by a released one.
    public static let releaseLine = "SteinraRelease=1"  // not words: a file's line
    public static func isReleased(versionFile: String?) -> Bool {
        (versionFile ?? "").split(whereSeparator: \.isNewline).contains { $0.trimmingCharacters(in: .whitespaces) == releaseLine }
    }
}
