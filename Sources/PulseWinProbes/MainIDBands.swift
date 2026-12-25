/// The main window's control-id bands for its listed rows (T202, G5-4). Each band was `start + stride * index` with no
/// end, so 600 Clean up disk rows reached Uninstall app's band (4600) and the 600th row's press opened the first app's
/// uninstall; 125 My jobs rows reached the run order's band, 1,000 programs Uninstall's row buttons. Each band now has a
/// capacity below the next one, and a row past it gets an id above WM_COMMAND's 16 bits: no button, never another row's.
public enum MainIDBand: CaseIterable, Sendable {
    case card, group, row, suggestedQuit, diskRow, diskUninstallApp, diskRemoveFromList, loginRow, healthRow, jobRow,
         orderEntry, gateRow, unProgram, unRowUninstall, unPiece, bgRow, reportIdea, text, languageChoice, updRow,
         updAppRow, updMakerRow, goneRow, crashRow, diskPane, firstChoice, diskShowFiles, jobPlace, pagedRow

    /// First id, ids per row, rows that get one.
    public var layout: (start: Int32, stride: Int32, capacity: Int32) {
        switch self {
        case .card: (220, 1, 20)
        case .group: (240, 1, 60)
        case .firstChoice: (600, 1, 200)
        case .diskShowFiles: (800, 1, 200)
        case .row: (1000, 2, 1000)
        case .suggestedQuit: (3000, 1, 1000)
        case .diskRow: (4000, 1, 600)
        case .diskUninstallApp: (4600, 1, 200)
        case .diskRemoveFromList: (4800, 1, 200)
        case .loginRow: (5000, 3, 333)
        case .healthRow: (6000, 2, 500)
        case .jobRow: (7000, 8, 125)
        case .orderEntry: (8000, 4, 250)
        case .gateRow: (9000, 3, 1000)
        case .unProgram: (12000, 1, 1000)
        case .unRowUninstall: (13000, 1, 1000)
        case .unPiece: (14000, 1, 2000)
        case .bgRow: (16000, 4, 2500)
        case .reportIdea: (26000, 1, 2000)
        case .text: (28000, 1, 2000)
        case .languageChoice: (30000, 1, 4000)
        case .updRow: (34000, 2, 1000)
        case .updAppRow: (36000, 2, 1000)
        case .updMakerRow: (38000, 2, 1000)
        case .goneRow: (40000, 2, 1000)
        case .crashRow: (42000, 3, 1333)
        case .diskPane: (46000, 1, 19_000)
        case .jobPlace: (65_000, 1, 500)
        case .pagedRow: (540, 2, 30)
        }
    }

    /// No button: above WM_COMMAND's 16 bits, which the window's placing skips.
    public static let none: Int32 = 0x1_0000

    /// The id of row `index`'s button number `offset` (0 = the row itself); `none` past the band.
    public func id(_ index: Int, _ offset: Int32 = 0) -> Int32 {
        let l = layout
        guard index >= 0, index < Int(l.capacity), offset >= 0, offset < l.stride else { return Self.none }
        return l.start + l.stride * Int32(index) + offset
    }
}
