import Foundation

/// A folder line too long for its room, cut in its middle so its last folder's name stays whole, as File Explorer and
/// the Mac's `truncationMode(.middle)` show a path. Windows' themed text drawing (DrawThemeTextEx) does not apply
/// DT_PATH_ELLIPSIS: on Clean up disk the vault's row ran under its state chip uncut (seen 2026-12-20, T176), and with
/// DT_END_ELLIPSIS beside it the end - the folder's name - was what went. `fits` measures a candidate in its font.
public enum PathCut {
    public static func middle(_ text: String, fits: (String) -> Bool) -> String {
        guard !fits(text), let slash = text.lastIndex(of: "\\") else { return text }
        let head = Array(text[..<slash]), tail = String(text[slash...])
        // The longest start of the head that fits before the ellipsis and the last folder.
        var low = 0, high = head.count
        while low < high {
            let mid = (low + high + 1) / 2
            if fits(candidate(head, mid, tail)) { low = mid } else { high = mid - 1 }
        }
        // Not even the last folder fits after an ellipsis: the caller's end cut is the better loss.
        guard fits(candidate(head, low, tail)) else { return text }
        return candidate(head, low, tail)
    }

    static func candidate(_ head: [Character], _ count: Int, _ tail: String) -> String {
        String(head.prefix(count)).trimmingCharacters(in: .whitespaces) + "…" + tail
    }
}
