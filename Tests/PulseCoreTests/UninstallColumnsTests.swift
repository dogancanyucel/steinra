import Foundation
import Testing
@testable import PulseCore

/// T333 (owner, 2026-12-27): Windows' Uninstall apps has the Mac's two columns. Their places are worked out here; that the page draws by them is `UninstallPageTests`' (PulseWinProbes).
@Suite struct UninstallColumnsTests {
    /// The page of a window `wide` points wide and `tall` high: the closed rail and the title band off, 24 pt margins, the page's words ending at 110.
    static func page(_ wide: Double, _ tall: Double) -> (inner: Double, view: Double, columns: UninstallColumns) {
        let inner = wide - RailMotion.closedWidth - 48, view = tall - 40
        return (inner, view, UninstallColumns(pad: 24, inner: inner, top: 110, view: view))
    }

    @Test func theColumnsStandSideBySideAndFillThePage() {
        for wide in stride(from: 820.0, through: 2600, by: 20) {
            for tall in [580.0, 780, 1400] {
                let (inner, view, c) = Self.page(wide, tall)
                #expect(c.listX == 24 && c.detailX == c.listX + c.listWidth + UninstallColumns.gap, "\(wide): apart by the gap")
                #expect(abs(c.detailX + c.detailWidth - (24 + inner)) < 0.001, "\(wide): the right one ends at the page's margin")
                #expect(c.listWidth >= 220 && c.listWidth <= 280 && c.detailWidth > 1.7 * c.listWidth, "\(wide): the right one keeps most of the page")
                #expect(c.top == 110 && c.bottom == view - 24, "\(tall): both end above the window's bottom")
            }
        }
    }

    /// As wide as the Mac's list wherever there is room for it: its number, read from its page.
    @Test func theListIsAsWideAsTheMacs() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let mac = try String(contentsOf: root.appendingPathComponent("Sources/Pulse/UninstallView.swift"), encoding: .utf8)
        let found = try #require(mac.firstMatch(of: /appList\.frame\(width: (\d+)\)/), "the Mac's list has another shape")
        #expect(Double(found.output.1) == UninstallColumns.widest)
        #expect(Self.page(1040, 780).columns.listWidth == UninstallColumns.widest && Self.page(1920, 1080).columns.listWidth == UninstallColumns.widest)
        #expect(Self.page(820, 580).columns.listWidth < UninstallColumns.widest, "in the narrowest window it gives way")
    }

    /// A page whose words take most of a low window keeps columns of some height and scrolls as a whole.
    @Test func aLowWindowKeepsColumns() {
        let c = UninstallColumns(pad: 24, inner: 700, top: 420, view: 540)
        #expect(c.bottom - c.top == UninstallColumns.lowest)
    }

    @Test func tabGoesFromThePickedRowToWhatIsSaidOfIt() {
        let list = ["leftovers", "search", "a", "b", "c"], detail = ["card", "Uninstall"]
        #expect(UninstallColumns.order(list, detail: detail, picked: 3) == ["leftovers", "search", "a", "b", "card", "Uninstall", "c"])
        #expect(UninstallColumns.order(list, detail: detail, picked: 0) == ["leftovers", "card", "Uninstall", "search", "a", "b", "c"])
        #expect(UninstallColumns.order(list, detail: detail, picked: 4) == list + detail)
        #expect(UninstallColumns.order(list, detail: detail, picked: nil) == list + detail, "nothing picked, or the search leaves it out")
        #expect(UninstallColumns.order(list, detail: detail, picked: 9) == list + detail && UninstallColumns.order([], detail: detail, picked: 0) == detail)
    }
}
