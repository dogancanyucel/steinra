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

    /// T176: Windows' developer caches name the tools Windows offers there - not uv (its own section) or Swift packages.
    @Test func developerCachesNameWindowsToolsAndNoCrashReportsSaysSo() {
        let what = WinDiskCategory.devCaches.what
        #expect(what == "Packages and build files that Gradle, Cargo, Go, Yarn, pnpm, node-gyp, NuGet, and Epic Games Launcher keep to work faster.")
        #expect(!what.contains("uv") && !what.contains("Swift"))
        #expect(WinDiskNote.noCrashReports.text == "No crash reports.")
        // dc90e077: a holder by the name people know.
        #expect(WinDiskWords.programName("epicgameslauncher") == "Epic Games Launcher")
        #expect(WinDiskWords.programName("zenserver") == "zenserver")
    }

    /// The line under the Recycle Bin's row named the Mac's Trash (seen live 2026-12-20: "Already moved to the Trash").
    @Test func theRecycleBinRowsUseLineSaysRecycleBin() {
        let fact = WinDiskRules.useFact(.recycleBin, newest: nil, running: [])
        let bin = WinDiskItem(category: .recycleBin, label: .trashEntries(84), paths: [], bytes: 10, ticked: false,
                              use: DiskUse(fact, now: Date()))
        #expect(WinDiskWords.useLine(bin) == "Already moved to the Recycle Bin")
    }

    /// T177: the second question names each ticked row in use with why, the running program by its own name, and
    /// leaves the rest out.
    @Test func theInUseListNamesWhyEachRowIsInUse() {
        let now = Date()
        func row(_ name: String, _ fact: DiskUseFact?) -> WinDiskItem {
            WinDiskItem(category: .steamWebCache, label: .plain(name), paths: [name], bytes: 1, ticked: true, use: DiskUse(fact, now: now))
        }
        let recent = DiskUseFact.used(now.addingTimeInterval(-86_400))
        let list = WinDiskWords.inUseList([row("%LOCALAPPDATA%\\Steam\\htmlcache", .running("steam")),
                                           row("Old", .used(now.addingTimeInterval(-90 * 86_400))), row("Odd", nil),
                                           row("Gradle", recent)])
        #expect(list == "• %LOCALAPPDATA%\\Steam\\htmlcache: Steam is running now\n• Gradle: " + DiskUse(recent, now: now).text)
    }

    /// T178: Your folders and its refusals in Windows' words - never macOS, Library or the Trash, which the Mac's
    /// sentences name; the rest are the Mac's own.
    @Test func yourFoldersSayWindowsWords() {
        for why in OwnFolderRefusal.allCases {
            let words = WinDiskWords.refusal(why)
            #expect(!words.isEmpty && !words.contains("macOS") && !words.contains("Library") && !words.contains("Trash"), "\(why): \(words)")
        }
        #expect(WinDiskWords.refusal(.library) == "Windows and apps keep their own files there.")
        #expect(WinDiskWords.refusal(.privateSettings) == "It holds keys, settings or the Recycle Bin.")
        #expect(WinDiskWords.refusal(.personal) == OwnFolderRefusal.personal.text)
        #expect(WinDiskWords.notAdded("%USERPROFILE%\\Documents", .personal)
                == "Not added: %USERPROFILE%\\Documents. It holds your documents, photos or media as a whole; add a folder inside it instead.")
        #expect(WinDiskCategory.ownFolders.title == "Your folders")
        #expect(WinDiskCategory.ownFolders.consequence.hasPrefix("What is inside goes to the Recycle Bin."))
        #expect(t(.diskConfirmOwnFilesWindows).contains("Recycle Bin") && !t(.diskConfirmOwnFilesWindows).contains("Trash"))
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

    /// T213: what went in part had stood under "Not removed", an emulator's gigabytes under "moved to the Recycle Bin".
    @Test func aCleanUpsResultSaysWhatWentInPart() {
        func row(_ c: WinDiskCategory, _ name: String, _ bytes: UInt64?) -> WinDiskItem { WinDiskItem(category: c, label: .plain(name), paths: ["C:\\" + name], bytes: bytes, ticked: true) }
        let temp = row(.temp, "Temp", 3_000_000_000), npm = row(.npm, "npm", 1_000_000_000), phone = row(.androidEmulators, "Pixel", 8_000_000_000)
        let bin = WinDiskItem(category: .recycleBin, label: .trashEntries(2), paths: [], bytes: 500_000_000, ticked: true)
        func part(_ i: WinDiskItem, _ freed: UInt64?, _ partly: Bool) -> DiskFailure { DiskFailure(label: i.label, problems: [.refused(.notPermitted)], key: i.tickKey, freed: freed, partly: partly) }
        let why = Refusal.notPermitted.text
        #expect(WinDiskWords.result([temp, npm], [], emptied: false, bin: nil) == tf(.diskResultMovedWindows, ["size": Format.diskBytes(4_000_000_000)]))
        #expect(WinDiskWords.result([temp, npm, phone], [part(npm, nil, false), part(phone, 6_000_000_000, true)], emptied: false, bin: nil)
                == [tf(.diskResultMovedWindows, ["size": Format.diskBytes(3_000_000_000)]), tf(.diskResultFreed, ["size": Format.diskBytes(6_000_000_000)]),
                    "Only partly removed: Pixel: " + why, "Not removed: npm: " + why].joined(separator: " "))
        // T223, B6: gone by itself since the scan: nothing to say of it, and none of its size went.
        let cleared = DiskFailure(label: npm.label, problems: [], key: npm.tickKey, freed: 0)
        #expect(WinDiskWords.result([temp, npm], [cleared], emptied: false, bin: nil) == tf(.diskResultMovedWindows, ["size": Format.diskBytes(3_000_000_000)]))
        #expect(WinDiskWords.result([bin], [], emptied: false, bin: .notPermitted) == "Not removed: Recycle Bin: " + why)
        #expect(WinDiskWords.result([bin], [], emptied: true, bin: nil) == tf(.diskResultFreed, ["size": Format.diskBytes(500_000_000)]))
    }
}
