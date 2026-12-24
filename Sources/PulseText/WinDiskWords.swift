import PulseCore

/// Clean up disk on Windows (T51): each category's name, what it is and what deleting it costs, in the app's language.
/// Where the Mac already says the same thing (pip, npm, Hugging Face, "deleted for good") its sentence is used; the
/// Recycle Bin and the Windows-only folders have their own.
extension WinDiskCategory {
    public var title: String {
        switch self {
        case .ownFolders: t(.diskTitleOwnFolders)
        case .temp: t(.diskTitleTempWindows)
        case .npm: t(.diskTitleNpm)
        case .uv: t(.diskTitleUv)
        case .pip: t(.diskTitlePip)
        case .devCaches: t(.diskTitleDevCaches)
        case .huggingFace: t(.diskTitleHuggingFace)
        case .aiModels: t(.diskTitleAIModels)
        case .androidEmulators: t(.diskTitleAndroidEmulators)
        case .androidImages: t(.diskTitleAndroidImages)
        case .unrealEngines: t(.diskTitleUnrealEngines)
        case .crashDumps: t(.diskTitleCrashDumpsWindows)
        case .crashReports: t(.diskTitleCrashReports)
        case .claudeChats: t(.diskTitleClaudeChats)
        case .steamWebCache: t(.diskTitleSteamWebCache)
        case .nvidiaShaders: t(.diskTitleNvidiaShadersWindows)
        case .unrealDDC: t(.diskTitleUnrealDDC)
        case .largeFiles: t(.diskTitleLargeFiles)
        case .recycleBin: t(.diskTitleRecycleBinWindows)
        }
    }

    /// What it is.
    public var what: String {
        switch self {
        case .ownFolders: t(.diskWhatOwnFolders)
        case .temp: t(.diskWhatTempWindows)
        case .npm: t(.diskWhatNpm)
        case .uv: t(.diskWhatUv)
        case .pip: t(.diskWhatPip)
        // The Mac's sentence names uv and Swift packages, which Windows offers elsewhere or not at all (T176).
        case .devCaches: tf(.diskWhatDevCachesWindows, ["tools": Format.list(WinDiskRules.devCacheTools)])
        case .huggingFace: t(.diskWhatHuggingFace)
        case .aiModels: tf(.diskWhatAIModelsWindows, ["apps": Format.list(AIModelApp.allCases.map(\.name))])
        // The Mac's sentences say the same on Windows (T176).
        case .androidEmulators: t(.diskWhatAndroidEmulators)
        case .androidImages: t(.diskWhatAndroidImages)
        case .unrealEngines: t(.diskWhatUnrealEngines)
        case .crashDumps: t(.diskWhatCrashDumpsWindows)
        case .crashReports: t(.diskWhatCrashReports)
        case .claudeChats: t(.diskWhatClaudeChats)
        case .steamWebCache: t(.diskWhatSteamWebCache)
        case .nvidiaShaders: t(.diskWhatNvidiaShadersWindows)
        case .unrealDDC: t(.diskWhatUnrealDDC)
        case .largeFiles: tf(.diskWhatLargeFiles, ["size": Format.diskBytes(OldFiles.minimumBytes)])
        case .recycleBin: tf(.diskWhatRecycleBinWindows, ["app": ThisApp.name])
        }
    }

    /// What happens if it is deleted.
    public var consequence: String {
        switch self {
        // The Mac's sentence says the Trash (T178).
        case .ownFolders: tf(.diskCostOwnFoldersWindows, ["app": ThisApp.name])
        case .temp: t(.diskCostTempWindows)
        case .npm, .uv, .pip: t(.diskCostPackages)
        case .devCaches: t(.diskCostDevCaches)
        // Hugging Face's sentence says exactly what losing any downloaded model costs (the Mac's choice, 140da8a).
        case .huggingFace, .aiModels: t(.diskCostHuggingFace)
        case .androidEmulators: t(.diskCostAndroidEmulatorsWindows)
        case .androidImages: t(.diskCostAndroidImages)
        case .unrealEngines: tf(.diskCostUnrealEngines, ["app": ThisApp.name])
        case .crashDumps: t(.diskCostCrashDumpsWindows)
        case .crashReports: t(.diskCostCrashReports)
        // The Mac's sentence goes on with macOS clearing the place by itself; Windows never does (T256).
        case .claudeChats: t(.diskCostClaudeChatsWindows)
        case .steamWebCache: t(.diskCostAppCaches)
        case .nvidiaShaders: t(.diskCostNvidiaShadersWindows)
        case .unrealDDC: t(.diskCostUnrealDDC)
        case .largeFiles: tf(.diskCostLargeFilesWindows, ["app": ThisApp.name])
        case .recycleBin: t(.diskCostTrash)
        }
    }
}

extension WinDiskNote {
    public var text: String {
        switch self {
        case .nothingCached: t(.diskNoteNothingCached)
        case .nothingOldEnough: t(.diskNoteNothingOldEnoughWindows)
        case .noCrashReports: t(.diskNoteNoCrashReports)
        case .noEmulators: t(.diskNoteNoEmulatorsWindows)
        case .programOpen(let program): tf(.diskNoteProgramOpenWindows, ["program": WinDiskWords.programName(program)])
        // Health check's sentence, already in every language; the Mac's disk page uses it for the same fact.
        case .folderUnread: t(.healthNotRead)
        case .recycleBinEmpty: t(.diskNoteRecycleBinEmptyWindows)
        case .recycleBinUnread: t(.diskNoteRecycleBinUnreadWindows)
        // The Mac's quick-scan sentence with Windows' folder names, as File Explorer's address bar writes them.
        case .largeFiles(.quick):
            tf(.diskNoteOldFilesQuick, ["folders": Format.list(WinLargeFiles.quickFolders), "months": Format.months(OldFiles.months(.quick))])
        case .largeFiles(.deep): tf(.diskNoteLargeFilesDeepWindows, ["size": Format.diskBytes(OldFiles.minimumBytes)])
        }
    }
}

public enum WinDiskWords {
    /// A cache's program as its maker names it (dc90e077: the holder by the name people know); `WinDiskRules.holders`
    /// holds the executable's plain name. Zen's server keeps its own name, as on the Mac.
    public static func programName(_ plainName: String) -> String {
        switch plainName {
        case "steam": "Steam"
        case "unrealeditor": "Unreal Editor"  // not words: Epic's product name, the same in every language
        case "epicgameslauncher": "Epic Games Launcher"  // not words: a product's name
        default: plainName
        }
    }

    /// The line under a cache row's name (T103, the Mac's T73): the fact behind its state, a running program by the
    /// name the owner knows it by.
    public static func useLine(_ item: WinDiskItem) -> String {
        if case .running(let plain)? = item.use.fact { return tf(.diskFactRunning, ["app": programName(plain)]) }
        // The Recycle Bin by Windows' own name; the Mac's sentence says Trash.
        if case .inTheTrash? = item.use.fact { return t(.diskFactInRecycleBinWindows) }
        return item.use.text
    }

    /// What a clean-up came to: the sizes that went, then what went in part and what did not, each with why.
    /// - emptied: the Recycle Bin was asked for and went; - bin: why it did not.
    public static func result(_ selection: [WinDiskItem], _ failures: [DiskFailure], emptied: Bool, bin: Refusal?) -> String {
        let failed = Dictionary(failures.compactMap { f in f.key.map { ($0, f) } }, uniquingKeysWith: { a, _ in a })
        // A row of which a part stayed counts with what went of it.
        func went(_ rows: [WinDiskItem]) -> [UInt64?] {
            rows.compactMap { row in failed[row.tickKey].map { f in f.freed.map(Optional.some) } ?? .some(row.bytes) }
        }
        let moved = went(selection.filter { !$0.category.permanent })
        // Deleted for good: the emulators that went (T179) and the Recycle Bin when it was emptied.
        let freed = went(selection.filter { $0.category == .androidEmulators || ($0.category == .recycleBin && emptied) })
        var parts: [String] = []
        if !moved.isEmpty { parts.append(tf(.diskResultMovedWindows, ["size": DiskWords.total(moved)])) }
        if !freed.isEmpty { parts.append(tf(.diskResultFreed, ["size": DiskWords.total(freed)])) }
        // Gone by itself since the scan is nothing to say (T113).
        let failures = failures.filter { !$0.problems.isEmpty }
        let stayed = failures.filter { !$0.partly }.map(\.text) + (bin.map { [labelledText(t(.diskTitleRecycleBinWindows), $0.text)] } ?? [])
        for (heading, problems) in [(StringKey.diskResultPartly, failures.filter(\.partly).map(\.text)), (.diskResultNotRemoved, stayed)] where !problems.isEmpty {
            parts.append(t(heading) + " " + problems.joined(separator: "; "))
        }
        return parts.joined(separator: " ")
    }

    /// The page's split of what was found: not in use, in use, unknown, each with its size (the Mac's `DiskWords.split`).
    public static func split(_ items: [WinDiskItem]) -> String {
        let sides = WinDiskRules.split(items)
        return factLine(DiskUseSide.allCases.map { side in sides[side].map { labelledText(side.text, DiskWords.total($0)) } })
    }

    /// A row's words: the Recycle Bin's count in Windows' word for it, every other row its folder.
    public static func label(_ item: WinDiskItem) -> String {
        if case .trashEntries(let count) = item.label, item.category == .recycleBin {
            return tf(.diskLabelRecycleBinWindows, ["count": numberText(count)])
        }
        return item.label.text
    }

    /// A large file's line under its path (T97): who has it open (or that Windows did not say, T113), who it belongs
    /// to, then when it was last opened.
    public static func largeReason(_ f: WinLargeFile) -> String {
        var parts: [String] = []
        if !f.openIn.isEmpty { parts.append(tf(.unOpenInTagWindows, ["programs": Format.list(f.openIn)])) }
        if f.openUnread { parts.append(t(.diskLargeOpenUnreadWindows)) }
        if let owner = f.owner {
            parts.append(owner.sure ? tf(.diskLargeOwnedWindows, ["app": owner.app]) : tf(.lfVendor, ["app": owner.app]))
        } else if f.ownerUnread { parts.append(t(.healthNotRead)) }
        parts.append(f.touched.map { tf(.diskLargeOpenedWindows, ["date": Format.day($0)]) } ?? t(.diskLargeDateUnknownWindows))
        return factLine(parts)
    }

    /// The confirmation's line when a ticked file belongs to an installed program; nil when none does.
    public static func confirmProgramFiles(_ items: [WinDiskItem]) -> String? {
        let apps = Array(Set(items.compactMap { $0.large?.owner?.app }.filter { !$0.isEmpty })).sorted()
        return apps.isEmpty ? nil : tf(.diskConfirmProgramFilesWindows, ["apps": Format.list(apps)])
    }

    /// The second question's list (T177, the Mac's `DiskWords.inUseList`): each ticked row still in use with why
    /// ("Steam is running now"), so a running program's cache never goes under a bare folder name.
    public static func inUseList(_ items: [WinDiskItem]) -> String {
        DiskWords.permanentList(WinDiskRules.inUse(items).map { labelledText(label($0), useLine($0)) })
    }

    /// T178: why a picked folder was not added to Your folders, in Windows' words where the Mac's name macOS, Library
    /// or the Trash. AppData is Windows' and the programs' own place, as Library is the Mac's.
    public static func refusal(_ why: OwnFolderRefusal) -> String {
        switch why {
        case .systemPlace, .library: t(.diskRefusedSystemPlaceWindows)
        case .privateSettings: t(.diskRefusedPrivateSettingsWindows)
        case .notAFolder, .tooWide, .project, .personal, .alreadyOffered, .alreadyAdded: why.text
        }
    }

    /// "Not added: %USERPROFILE%\Documents. It holds your documents…"; `shown` is the folder as the page names it.
    public static func notAdded(_ shown: String, _ why: OwnFolderRefusal) -> String {
        tf(.diskFolderNotAdded, ["path": shown, "reason": refusal(why)])
    }

    /// The In use part of the large files, folded: how many and how much (T97).
    public static func largeInUse(count: Int, bytes: UInt64) -> String {
        tf(.diskLargeInUseWindows, ["count": numberText(count), "size": Format.diskBytes(bytes)])
    }
}
