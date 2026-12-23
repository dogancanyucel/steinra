import Foundation
import Testing
@testable import PulseCore

/// T139: Clean up disk's left column - which categories it lists, in what order, how long each bar is, and which pane a
/// scan lands on. Pure: no disk.
@Suite struct DiskPanesTests {
    func group(_ c: DiskCategory, _ bytes: UInt64?, note: DiskNote? = nil) -> DiskGroup {
        let items = bytes.map { [DiskItem(category: c, target: "/\(c.rawValue)", label: .plain(c.rawValue), paths: [], bytes: $0, ticked: false)] } ?? []
        return DiskGroup(category: c, items: items, note: note)
    }

    @Test func beforeAScanTheFixedOrderShowsWithoutYourFolders() {
        let order = DiskSideRules.order([:], scanning: false)
        #expect(order == DiskCategory.allCases.filter { $0 != .ownFolders })
    }

    /// While sizes arrive one by one the rows keep their place: a row moving under the pointer would take the wrong click.
    @Test func whileScanningTheOrderStaysFixed() {
        let groups = [DiskCategory.trash: group(.trash, 900), .derivedData: group(.derivedData, 1)]
        #expect(DiskSideRules.order(groups, scanning: true) == DiskCategory.allCases.filter { $0 != .ownFolders })
    }

    @Test func afterAScanTheLargestComesFirstAndUnreadSizesLast() {
        let groups: [DiskCategory: DiskGroup] = [
            .derivedData: group(.derivedData, 10), .simulators: group(.simulators, 48), .unrealEngines: group(.unrealEngines, 101),
            .trash: group(.trash, nil, note: .trashPrivate), .pip: group(.pip, 10), .npm: group(.npm, 0, note: nil),
        ]
        let order = DiskSideRules.order(groups, scanning: false)
        #expect(Array(order.prefix(4)) == [.unrealEngines, .simulators, .derivedData, .pip], "ties keep the fixed order")
        // npm (0 B, known) stays above every category with no known size: the trash unread and the ones not in this scan.
        let npm = order.firstIndex(of: .npm)!, trash = order.firstIndex(of: .trash)!
        #expect(npm < trash)
        #expect(order.count == DiskCategory.allCases.count - 1, "Your folders is still hidden")
    }

    @Test func yourFoldersShowsOnceItHoldsAFolderOrANote() {
        #expect(DiskSideRules.order([.ownFolders: group(.ownFolders, nil)], scanning: false).contains(.ownFolders) == false)
        #expect(DiskSideRules.order([.ownFolders: group(.ownFolders, 5)], scanning: false).first == .ownFolders)
        #expect(DiskSideRules.order([.ownFolders: group(.ownFolders, nil, note: .folderUnread)], scanning: false).contains(.ownFolders))
    }

    @Test func barsAreMeasuredAgainstTheLargestAndUnreadDrawsNone() {
        let groups: [DiskCategory: DiskGroup] = [.simulators: group(.simulators, 50), .pip: group(.pip, 100),
                                                 .trash: group(.trash, nil, note: .trashPrivate), .npm: group(.npm, 0)]
        #expect(DiskSideRules.fraction(.pip, groups) == 1)
        #expect(DiskSideRules.fraction(.simulators, groups) == 0.5)
        #expect(DiskSideRules.fraction(.trash, groups) == nil)
        #expect(DiskSideRules.fraction(.archives, groups) == nil, "not scanned")
        #expect(DiskSideRules.fraction(.npm, [.npm: group(.npm, 0)]) == 0, "all empty: no division by zero")
    }

    @Test func aScanLandsOnWhatItTickedUnlessTheOwnerPickedAPane() {
        #expect(DiskSideRules.paneAfterScan(.wholeSSD, tickedAny: true, listed: [.pip]) == .selected)
        #expect(DiskSideRules.paneAfterScan(.wholeSSD, tickedAny: false, listed: [.unrealEngines, .pip]) == .category(.unrealEngines))
        #expect(DiskSideRules.paneAfterScan(.wholeSSD, tickedAny: false, listed: []) == .wholeSSD)
        #expect(DiskSideRules.paneAfterScan(.category(.pip), tickedAny: true, listed: [.pip]) == .category(.pip))
        #expect(DiskSideRules.paneAfterScan(.selected, tickedAny: true, listed: []) == .selected)
    }

    func winGroup(_ c: WinDiskCategory, _ bytes: UInt64?, note: WinDiskNote? = nil) -> WinDiskGroup {
        let items = bytes.map { [WinDiskItem(category: c, label: .plain(c.rawValue), paths: [], bytes: $0, ticked: false)] } ?? []
        return WinDiskGroup(category: c, items: items, note: note)
    }

    /// T180: the Windows page's left column follows the same rules on its own categories.
    @Test func windowsCategoriesFollowTheSameOrder() {
        #expect(WinDiskSideRules.order([:], scanning: false) == WinDiskCategory.allCases.filter { $0 != .ownFolders })
        let groups: [WinDiskCategory: WinDiskGroup] = [
            .temp: winGroup(.temp, 5), .unrealEngines: winGroup(.unrealEngines, 32), .recycleBin: winGroup(.recycleBin, nil, note: .folderUnread),
            .npm: winGroup(.npm, 5),
        ]
        #expect(WinDiskSideRules.order(groups, scanning: true) == WinDiskCategory.allCases.filter { $0 != .ownFolders })
        let order = WinDiskSideRules.order(groups, scanning: false)
        #expect(Array(order.prefix(3)) == [.unrealEngines, .temp, .npm], "ties keep the fixed order")
        // The unread Recycle Bin goes below every known size; among the unknown ones the fixed order holds, where it is last.
        #expect(order.firstIndex(of: .recycleBin)! > order.firstIndex(of: .npm)!)
        #expect(order.last == .recycleBin)
        #expect(WinDiskSideRules.order([.ownFolders: winGroup(.ownFolders, 1)], scanning: false).first == .ownFolders)
        #expect(WinDiskSideRules.fraction(.temp, groups) == 5.0 / 32)
        #expect(WinDiskSideRules.paneAfterScan(.wholeSSD, tickedAny: false, listed: order) == .category(.unrealEngines))
        #expect(WinDiskSideRules.pane(.category(.ownFolders), listed: order, tickedAny: false) == .wholeSSD)
    }

    @Test func aPaneWithNothingLeftFallsBackToTheWholeSSD() {
        #expect(DiskSideRules.pane(.category(.ownFolders), listed: [.pip], tickedAny: true) == .wholeSSD)
        #expect(DiskSideRules.pane(.category(.pip), listed: [.pip], tickedAny: false) == .category(.pip))
        #expect(DiskSideRules.pane(.selected, listed: [], tickedAny: true) == .selected)
        #expect(DiskSideRules.pane(.selected, listed: [.pip], tickedAny: false) == .wholeSSD)
        #expect(DiskSideRules.pane(.wholeSSD, listed: [], tickedAny: false) == .wholeSSD)
    }
}
