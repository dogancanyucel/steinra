/// T75 (owner 2026-11-22: "why is Deep scan at the very end of Clean up disk — move it to Scan again", then "beside it, at
/// the top", then "Clean up disk still shows no deep scan"): the page header's buttons, left to right. Deep scan is there
/// from the first look at the page, before any scan too — shown only after a scan, the owner never saw it.
public enum DiskHeaderButton: Sendable, Hashable {
    /// T137: adds a folder of the owner's to Your folders; there before any scan, like Deep scan.
    case addFolder
    case scan, deepScan, scanAgain
}

public enum DiskHeader {
    /// `scanned`: the page holds a scan's results.
    public static func buttons(scanned: Bool) -> [DiskHeaderButton] {
        [.addFolder, .deepScan, scanned ? .scanAgain : .scan]
    }
}
