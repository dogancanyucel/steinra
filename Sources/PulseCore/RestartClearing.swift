import Foundation

/// T311: after a restart macOS clears the old temporary files in the background, and the free space rises for minutes: 57.8 GB at 10:42 on 2026-12-25, the restart at 10:44, 106.0 from 10:50 on.
/// It moves them into a folder of root's first and deletes them there. What is in it only root reads; how many things are in it `stat` tells everybody: its link count is 2 and one more
/// for each. Its last change on that day was 10:50:01, the second the free space stood still.
public enum RestartClearing {
    public static let folder = "/private/var/dirs_cleaner"  // not words: macOS's folder
    /// Something that cannot be deleted may stay in it: past this nothing is said of it any more.
    public static let longest: TimeInterval = 3_600

    /// - links: the folder's link count; nil when it is not there or was not read. - started: when the Mac started; nil when nobody knows.
    public static func isOn(links: Int?, started: Date?, now: Date) -> Bool {
        guard let links, links > 2, let started else { return false }
        return started.isWithin(longest, of: now)
    }
}
