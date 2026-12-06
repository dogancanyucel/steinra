import PulseCore

/// Clean up disk on Windows (T51): each category's name, what it is and what deleting it costs, in the app's language.
/// Where the Mac already says the same thing (pip, npm, Hugging Face, "deleted for good") its sentence is used; the
/// Recycle Bin and the Windows-only folders have their own.
extension WinDiskCategory {
    public var title: String {
        switch self {
        case .temp: t(.diskTitleTempWindows)
        case .npm: t(.diskTitleNpm)
        case .uv: t(.diskTitleUv)
        case .pip: t(.diskTitlePip)
        case .huggingFace: t(.diskTitleHuggingFace)
        case .aiModels: t(.diskTitleAIModels)
        case .crashDumps: t(.diskTitleCrashDumpsWindows)
        case .steamWebCache: t(.diskTitleSteamWebCache)
        case .nvidiaShaders: t(.diskTitleNvidiaShadersWindows)
        case .unrealDDC: t(.diskTitleUnrealDDC)
        case .largeFiles: t(.diskTitleLargeFilesWindows)
        case .recycleBin: t(.diskTitleRecycleBinWindows)
        }
    }

    /// What it is.
    public var what: String {
        switch self {
        case .temp: t(.diskWhatTempWindows)
        case .npm: t(.diskWhatNpm)
        case .uv: t(.diskWhatUv)
        case .pip: t(.diskWhatPip)
        case .huggingFace: t(.diskWhatHuggingFace)
        case .aiModels: tf(.diskWhatAIModelsWindows, ["apps": Format.list(AIModelApp.allCases.map(\.name))])
        case .crashDumps: t(.diskWhatCrashDumpsWindows)
        case .steamWebCache: t(.diskWhatSteamWebCache)
        case .nvidiaShaders: t(.diskWhatNvidiaShadersWindows)
        case .unrealDDC: t(.diskWhatUnrealDDC)
        case .largeFiles: tf(.diskWhatLargeFilesWindows, ["size": Format.diskBytes(OldFiles.minimumBytes)])
        case .recycleBin: tf(.diskWhatRecycleBinWindows, ["app": ThisApp.name])
        }
    }

    /// What happens if it is deleted.
    public var consequence: String {
        switch self {
        case .temp: t(.diskCostTempWindows)
        case .npm, .uv, .pip: t(.diskCostPackages)
        // Hugging Face's sentence says exactly what losing any downloaded model costs (the Mac's choice, 140da8a).
        case .huggingFace, .aiModels: t(.diskCostHuggingFace)
        case .crashDumps: t(.diskCostCrashDumpsWindows)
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
    /// A cache's program as its maker names it; `WinDiskCategory.program` holds the executable's plain name.
    public static func programName(_ plainName: String) -> String {
        switch plainName {
        case "steam": "Steam"
        case "unrealeditor": "Unreal Editor"  // not words: Epic's product name, the same in every language
        default: plainName
        }
    }

    /// The line under a cache row's name (T103, the Mac's T73): the fact behind its state, a running program by the
    /// name the owner knows it by.
    public static func useLine(_ item: WinDiskItem) -> String {
        if case .running(let plain)? = item.use.fact { return tf(.diskFactRunning, ["app": programName(plain)]) }
        return item.use.text
    }

    /// The page's split of what was found: not in use, in use, unknown, each with its size (the Mac's `DiskWords.split`).
    public static func split(_ items: [WinDiskItem]) -> String {
        let sides = WinDiskRules.split(items)
        return DiskUseSide.allCases.compactMap { side in sides[side].map { labelledText(side.text, DiskWords.total($0)) } }
            .joined(separator: " · ")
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
        }
        parts.append(f.touched.map { tf(.diskLargeOpenedWindows, ["date": Format.day($0)]) } ?? t(.diskLargeDateUnknownWindows))
        return parts.joined(separator: " · ")
    }

    /// The confirmation's line when a ticked file belongs to an installed program; nil when none does.
    public static func confirmProgramFiles(_ items: [WinDiskItem]) -> String? {
        let apps = Array(Set(items.compactMap { $0.large?.owner?.app }.filter { !$0.isEmpty })).sorted()
        return apps.isEmpty ? nil : tf(.diskConfirmProgramFilesWindows, ["apps": Format.list(apps)])
    }

    /// The In use part of the large files, folded: how many and how much (T97).
    public static func largeInUse(count: Int, bytes: UInt64) -> String {
        tf(.diskLargeInUseWindows, ["count": numberText(count), "size": Format.diskBytes(bytes)])
    }
}
