/// Where Windows' Uninstall apps puts its two columns, in page points (T333; owner, 2026-12-27: the Mac's page): the programs at the left, what is picked there at the right, both from
/// under the page's words to the window's bottom, each scrolling by itself.
public struct UninstallColumns: Equatable, Sendable {
    /// The Mac's list is 280 pt wide. In a narrow window it gives way, down to 220, so that the right column keeps most of the page for its sentences.
    public static let widest = 280.0, narrowest = 220.0, share = 0.34
    /// Between the two, and how low they are at the least: under that the page itself scrolls.
    public static let gap = 16.0, lowest = 220.0

    public let listX: Double, listWidth: Double, detailX: Double, detailWidth: Double, top: Double, bottom: Double

    /// - pad: the page's margin. - inner: its width between the margins. - top: where its words end. - view: its height in the window.
    public init(pad: Double, inner: Double, top: Double, view: Double) {
        listWidth = min(Self.widest, max(Self.narrowest, inner * Self.share))
        listX = pad
        detailX = pad + listWidth + Self.gap
        detailWidth = inner - listWidth - Self.gap
        self.top = top
        bottom = max(top + Self.lowest, view - pad)
    }

    /// The parts in the order Tab and a screen reader go: what is said of the picked row stands right after it, not past every program under it (130 on the laptop); with nothing
    /// picked, or a picked one the search leaves out, after the whole list.
    /// - picked: the picked row's place in `list`.
    public static func order<Part>(_ list: [Part], detail: [Part], picked: Int?) -> [Part] {
        guard let picked, list.indices.contains(picked) else { return list + detail }
        return Array(list[...picked]) + detail + Array(list[(picked + 1)...])
    }
}
