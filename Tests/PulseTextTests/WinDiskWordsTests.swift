import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T51: Clean up disk on Windows says Windows' words - the Recycle Bin, never the Mac's Trash, Finder or macOS.
@Suite(.serialized) struct WinDiskWordsTests {
    init() { English.use() }

    @Test func everyCategoryHasItsOwnNameAndNeverTheMacsWords() {
        let all = WinDiskCategory.allCases
        #expect(Set(all.map(\.title)).count == all.count, "\(all.map(\.title))")
        for c in all {
            for words in [c.title, c.what, c.consequence] {
                #expect(!words.isEmpty, "\(c)")
                #expect(!words.contains("Trash") && !words.contains("Finder") && !words.contains("macOS") && !words.contains("Mac "),
                        "\(c): \(words)")
            }
        }
        #expect(WinDiskCategory.recycleBin.title == "Recycle Bin")
        #expect(WinDiskCategory.recycleBin.what.contains(ThisApp.name))
    }

    @Test func theRecycleBinRowCountsInWindowsWords() {
        let bin = WinDiskItem(category: .recycleBin, label: .trashEntries(4), paths: [], bytes: 10, ticked: false)
        #expect(WinDiskWords.label(bin) == "Items in the Recycle Bin: 4")
        let pip = WinDiskItem(category: .pip, label: .plain("%LOCALAPPDATA%\\pip\\Cache"), paths: ["x"], bytes: 1, ticked: true)
        #expect(WinDiskWords.label(pip) == "%LOCALAPPDATA%\\pip\\Cache")
    }

    @Test func aRunningCacheOwnerIsNamedAsItsMakerNamesIt() {
        #expect(WinDiskNote.programOpen("steam").text == "Steam is open — quit it first, or it builds its cache again at once.")
        #expect(WinDiskNote.programOpen("unrealeditor").text.hasPrefix("Unreal Editor is open"))
    }

    @Test func everyNoteHasItsOwnWords() {
        let notes: [WinDiskNote] = [.nothingCached, .nothingOldEnough, .programOpen("steam"), .folderUnread, .recycleBinEmpty,
                                    .recycleBinUnread, .largeFiles(.quick), .largeFiles(.deep)]
        #expect(Set(notes.map(\.text)).count == notes.count)
        #expect(WinDiskNote.largeFiles(.quick).text == "Quick scan: Downloads, Desktop, Documents, and Videos — files not opened for 3 months.")
        #expect(WinDiskNote.largeFiles(.deep).text.contains("AppData") && WinDiskNote.largeFiles(.deep).text.contains("500 MB"))
    }

    /// T97: a large file's line says who has it open, whose it is and when it was last opened, in that order; the
    /// confirmation names the installed programs whose files are ticked, each once.
    @Test func aLargeFileSaysWhatUsesIt() {
        let when = Date(timeIntervalSince1970: 1_796_000_000)
        let owned = WinLargeFile(path: "C:\\a", bytes: 1, touched: when, owner: .init(app: "Docker Desktop", sure: true), openIn: ["vmmem"])
        let line = WinDiskWords.largeReason(owned)
        #expect(line.hasPrefix("Open in: vmmem · Belongs to Docker Desktop — Docker Desktop may stop working without it · Last opened "), "\(line)")
        let maybe = WinLargeFile(path: "C:\\a", bytes: 1, touched: nil, owner: .init(app: "Google Chrome", sure: false))
        #expect(WinDiskWords.largeReason(maybe) == "Google Chrome is installed — this may still be its · When it was last opened cannot be read")
        let mine = WinLargeFile(path: "C:\\a", bytes: 1, touched: when)
        #expect(WinDiskWords.largeReason(mine).hasPrefix("Last opened "))
        // T113: with no process list the line says so, in a file's words - not a folder's, and not silence, which read
        // as "nothing has it open" while the row sat unticked under Check first.
        let unread = WinLargeFile(path: "C:\\a", bytes: 1, touched: when, openUnread: true)
        #expect(WinDiskWords.largeReason(unread).hasPrefix("Windows did not say which programs have this file open. · Last opened "),
                "\(WinDiskWords.largeReason(unread))")
        func row(_ f: WinLargeFile) -> WinDiskItem {
            WinDiskItem(category: .largeFiles, label: .plain(f.path), paths: [f.path], bytes: f.bytes, ticked: false, large: f)
        }
        #expect(WinDiskWords.confirmProgramFiles([row(mine)]) == nil)
        let text = WinDiskWords.confirmProgramFiles([row(owned), row(maybe), row(owned), row(mine)])
        #expect(text?.hasPrefix("Some belong to installed programs (Docker Desktop and Google Chrome)") == true, "\(text ?? "")")
        #expect(WinDiskWords.largeInUse(count: 2, bytes: 9_290_000_000).hasPrefix("In use: " + Format.diskBytes(9_290_000_000) + ", files: 2 — "))
        // One file reads as a value, never "1 files".
        #expect(WinDiskWords.largeInUse(count: 1, bytes: 900_000_000).hasPrefix("In use: " + Format.diskBytes(900_000_000) + ", files: 1 — "))
    }
}
