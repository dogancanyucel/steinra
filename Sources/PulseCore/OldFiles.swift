import Foundation

/// T45, the owner's own large files nobody has opened for months (owner 2026-11-21, DECISIONS 2026-11-21 T45): two
/// scans, both for files of at least 500 MB — the quick one in Downloads, Desktop, Documents and Movies for files not
/// opened for 3 months, the deep one in the whole home folder for files not opened for 12 months. Rows are offered
/// unticked and go to the Trash only after the page's confirmation. This file decides WHICH files; it touches nothing.
public enum OldFiles {
    public enum Depth: String, Sendable, Hashable {
        case quick, deep
    }

    /// 500 MB the way the disk page writes sizes (decimal, as Finder): a "500 MB" row never reads "477 MB".
    public static let minimumBytes: UInt64 = 500_000_000

    /// How long the quick scan wants a file untouched. The Mac's deep scan lists every large file, old or not (owner,
    /// 2026-12-13, T130: an age limit has nothing to do with a deep scan); its 12 months only marks a Windows deep-scan
    /// row Not used (`WinLargeFiles.section`).
    public static func months(_ d: Depth) -> Int { d == .quick ? 3 : 12 }

    /// The folders a scan walks. The deep scan walks the home folder and leaves out what `skipped` names.
    /// `entries`: the home folder's own entry names, for the deep scan. It starts at each of them and never at the home
    /// folder itself: handed the whole home, the walker reached ~/Library before it skipped it, and macOS asked the
    /// owner for Contacts, Calendar, Reminders and the media library (2026-11-22, "deep scan gives an error"). Hidden
    /// entries and the skipped folders are left out before anything in them is opened.
    public static func roots(_ d: Depth, home: String, entries: [String] = []) -> [String] {
        switch d {
        case .quick: ["Downloads", "Desktop", "Documents", "Movies"].map { home + "/" + $0 }
        case .deep: entries.filter { !$0.hasPrefix(".") }.map { home + "/" + $0 }.filter { !skipped(home: home).contains($0) }
        }
    }

    /// Folders under the home folder never walked, by either scan: Library holds apps' own data (removing a file there
    /// breaks the app, and iCloud Drive lives there), ~/Desktop/Projects holds the owner's projects (their render folders
    /// have their own rule). Hidden folders are left out by the walk itself, packages too (a Photos library, an app, a
    /// virtual machine: a file inside one is part of it).
    /// ~/Music/Music is the Music app's library (its files belong to the library, and macOS guards it as the media
    /// library).
    public static func skipped(home: String) -> [String] {
        [home + "/Library", home + "/Desktop/Projects", home + "/Music/Music"]
    }

    /// The listed files that lie in none of his own folders (Your folders), whose rows count what is in them.
    public static func outside(_ own: [String], _ items: [DiskItem]) -> [DiskItem] {
        items.filter { file in !own.contains { file.target.hasPrefix($0 + "/") } }
    }

    /// When the file was last touched: the newest of Spotlight's last-opened date, the last read, the last change and
    /// the date it arrived in its folder. The newest, so a file never counts as old while any of them is recent —
    /// Spotlight's date is empty for most files (measured 2026-11-21: none of 20 files over 500 MB on Desktop had one),
    /// and macOS moves the last-read date only on the first read after a write (LESSONS 2026-11-22). nil = none could be read.
    public static func lastTouched(_ dates: [Date?]) -> Date? {
        dates.compactMap { $0 }.max()
    }

    /// Old enough for the scan: last touched before `months(d)` months ago. A file whose dates could not be read is
    /// not old — unknown is not "unused".
    public static func isOld(_ touched: Date?, depth d: Depth, now: Date, calendar: Calendar = .current) -> Bool {
        guard let touched, let cutoff = calendar.date(byAdding: .month, value: -months(d), to: now) else { return false }
        return touched < cutoff
    }

    /// Right before a listed file is moved (T130): nothing touched it since the scan read `scanned`. Both unknown is
    /// still unknown, nothing new; a date that appeared, vanished or moved on means it was used or cannot be told.
    public static func untouchedSince(_ scanned: Date?, now current: Date?) -> Bool {
        switch (scanned, current) {
        case (nil, nil): true
        case let (s?, c?): c <= s
        default: false
        }
    }

    /// The guard a path passes right before it is moved: a plain absolute path inside the home folder, outside Library,
    /// ~/Desktop/Projects and any hidden folder — written and resolved alike, so a link inside Downloads cannot carry
    /// the Trash into Library. That it is still a plain, large, old file is checked by the caller on the disk.
    public static func isRemovable(_ path: String, home: String,
                                   resolve: (String) -> String = { ($0 as NSString).resolvingSymlinksInPath }) -> Bool {
        guard path.hasPrefix("/"), !path.contains("//"), !path.hasSuffix("/"),
              !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else { return false }
        func inside(_ p: String, _ h: String) -> Bool {
            guard p.hasPrefix(h + "/") else { return false }
            let rel = p.dropFirst(h.count + 1)
            if rel.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { return false }
            return !skipped(home: h).contains { p == $0 || p.hasPrefix($0 + "/") }
        }
        return inside(path, home) && inside(resolve(path), resolve(home))
    }
}
