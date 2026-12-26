import Foundation
import PulseCore

/// The disk cleanup's words (M4): each category's name, what it is and what deleting it costs, and the facts DiskProbe
/// returns — row labels, notes, failures — written in the app's language.
extension DiskCategory {
    public var title: String {
        switch self {
        case .ownFolders: t(.diskTitleOwnFolders)
        case .derivedData: t(.diskTitleDerivedData)
        case .archives: t(.diskTitleArchives)
        case .simulators: t(.diskTitleSimulators)
        case .deviceSupport: t(.diskTitleDeviceSupport)
        case .huggingFace: t(.diskTitleHuggingFace)
        case .aiModels: t(.diskTitleAIModels)
        case .pip: t(.diskTitlePip)
        case .npm: t(.diskTitleNpm)
        case .homebrew: t(.diskTitleHomebrew)
        case .appCaches: t(.diskTitleAppCaches)
        case .androidEmulators: t(.diskTitleAndroidEmulators)
        case .androidImages: t(.diskTitleAndroidImages)
        case .unrealEngines: t(.diskTitleUnrealEngines)
        case .devCaches: t(.diskTitleDevCaches)
        case .libraryCaches: t(.diskTitleLibraryCaches)
        case .crashReports: t(.diskTitleCrashReports)
        case .crashSymbols: t(.diskTitleCrashSymbols)
        case .claudeChats: t(.diskTitleClaudeChats)
        case .renders: t(.diskTitleRenders)
        case .snapshots: t(.diskTitleSnapshots)
        case .trash: t(.diskTitleTrash)
        case .oldFiles: t(.diskTitleOldFiles)
        }
    }

    /// What it is.
    public var what: String {
        switch self {
        case .ownFolders: t(.diskWhatOwnFolders)
        case .derivedData: t(.diskWhatDerivedData)
        case .archives: t(.diskWhatArchives)
        case .simulators: t(.diskWhatSimulators)
        case .deviceSupport: t(.diskWhatDeviceSupport)
        case .huggingFace: t(.diskWhatHuggingFace)
        case .aiModels: tf(.diskWhatAIModels, ["apps": Format.list(AIModelApp.allCases.map(\.name))])
        case .pip: t(.diskWhatPip)
        case .npm: t(.diskWhatNpm)
        case .homebrew: t(.diskWhatHomebrew)
        case .appCaches: t(.diskWhatAppCaches)
        case .androidEmulators: t(.diskWhatAndroidEmulators)
        case .androidImages: t(.diskWhatAndroidImages)
        case .unrealEngines: t(.diskWhatUnrealEngines)
        case .devCaches: t(.diskWhatDevCaches)
        case .libraryCaches: t(.diskWhatLibraryCaches)
        case .crashReports: t(.diskWhatCrashReports)
        case .crashSymbols: t(.diskWhatCrashSymbols)
        case .claudeChats: t(.diskWhatClaudeChats)
        case .renders: t(.diskWhatRenders)
        case .snapshots: t(.diskWhatSnapshots)
        case .trash: tf(.diskWhatTrash, ["app": ThisApp.name])
        case .oldFiles: tf(.diskWhatOldFiles, ["size": Format.diskBytes(OldFiles.minimumBytes)])
        }
    }

    /// What happens if it is deleted.
    public var consequence: String {
        switch self {
        case .ownFolders: tf(.diskCostOwnFolders, ["app": ThisApp.name])
        case .derivedData: t(.diskCostDerivedData)
        case .archives: t(.diskCostArchives)
        case .simulators: t(.diskCostSimulators)
        case .deviceSupport: t(.diskCostDeviceSupport)
        // Hugging Face's sentence says exactly what losing any downloaded model costs.
        case .huggingFace, .aiModels: t(.diskCostHuggingFace)
        case .pip, .npm, .homebrew: t(.diskCostPackages)
        case .appCaches: t(.diskCostAppCaches)
        case .androidEmulators: t(.diskCostAndroidEmulators)
        case .androidImages: t(.diskCostAndroidImages)
        case .unrealEngines: tf(.diskCostUnrealEngines, ["app": ThisApp.name])
        case .devCaches: t(.diskCostDevCaches)
        case .libraryCaches: t(.diskCostLibraryCaches)
        case .crashReports: t(.diskCostCrashReports)
        case .crashSymbols: t(.diskCostCrashSymbols)
        case .claudeChats: t(.diskCostClaudeChats)
        case .renders: t(.diskCostRenders)
        case .snapshots: t(.diskCostSnapshots)
        case .trash: t(.diskCostTrash)
        case .oldFiles: tf(.diskCostOldFiles, ["app": ThisApp.name])
        }
    }
}

extension DiskCategory {
    /// The old-files section follows the scan it shows (T130): the deep scan lists every large file, old or not, so it
    /// is named and described as Windows' deep scan is.
    public func title(_ depth: OldFiles.Depth) -> String { self == .oldFiles && depth == .deep ? t(.diskTitleLargeFiles) : title }

    public func what(_ depth: OldFiles.Depth) -> String {
        self == .oldFiles && depth == .deep ? tf(.diskWhatLargeFiles, ["size": Format.diskBytes(OldFiles.minimumBytes)]) : what
    }
}

extension DiskLabel {
    public var text: String {
        switch self {
        case .plain(let name): name
        case .emptyArchiveDay(let day): tf(.diskLabelEmptyArchiveDay, ["date": day])
        case .simulator(let name, let runtime, let missing):
            missing ? tf(.diskLabelSimulatorNoRuntime, ["name": name, "runtime": runtime]) : name + " · " + runtime
        case .snapshot(let date): tf(.diskLabelSnapshot, ["date": date])
        case .trashEntries(let count): tf(.diskLabelTrashEntries, ["count": numberText(count)])
        case .huggingFaceUnused(let count): tf(.diskLabelHuggingFaceUnused, ["count": numberText(count)])
        case .oldFile(let path): path
        case .symbolStore(let used, let max): SymbolStore.service + " · " + numberText(used) + " / " + numberText(max)
            + " · " + Format.percent(Double(SymbolStore.percentFull(used: used, max: max)))
        case .simRuntime(let runtime): tf(.diskLabelSimRuntime, ["runtime": runtime])
        case .brokenSimRuntime(let runtime): tf(.diskLabelBrokenSimRuntime, ["runtime": runtime])
        }
    }
}

/// T73: a row's use as the page writes it — the state on its chip, the fact on the line under its name.
extension DiskUseState {
    public var text: String {
        switch self {
        case .inUse: t(.diskUseInUse)
        case .leftover: t(.diskUseLeftover)
        case .unknown: t(.diskUseUnknown)
        // The owner's bands (14, 30, 90, 120 days), never the exact count: the line under the name carries the date.
        case .notUsed(let days): tf(.diskUseNotUsedFor, ["days": Format.days(DiskUseRules.band(days) ?? days)])
        }
    }
}

extension DiskUseSide {
    public var text: String {
        switch self {
        case .notInUse: t(.diskUseNotInUse)
        case .inUse: t(.diskUseInUse)
        case .unknown: t(.diskUseUnknown)
        }
    }
}

extension DiskUse {
    /// The line under a row's name: the fact behind its state.
    public var text: String {
        guard let fact else { return tf(.diskFactUnread, ["app": ThisApp.name]) }
        switch fact {
        case .projectGone: return t(.diskFactProjectGone)
        case .runtimeGone: return t(.diskFactRuntimeGone)
        case .noDeviceRunsIt: return t(.diskFactNoDeviceRunsIt)
        case .noModelUsesThem: return t(.diskFactNoModelUsesThem)
        case .inTheTrash: return t(.diskFactInTheTrash)
        case .emptyFolder: return t(.diskFactEmptyFolder)
        case .noEmulatorUsesIt: return t(.diskFactNoEmulatorUsesIt)
        case .chatsClosed(let d): return tf(.diskFactUsed, ["date": Format.day(d)])
        case .chatsOpen(let names, let d): return tf(.diskFactChatsOpen, ["names": Format.list(names), "date": Format.day(d)])
        case .emulatorsUseIt(let names): return tf(.diskFactEmulatorsUseIt, ["emulators": Format.list(names)])
        case .projectsUseIt(let names): return tf(.diskFactProjectsUseIt, ["projects": Format.list(names)])
        case .running(let app): return tf(.diskFactRunning, ["app": app])
        case .simulatorRunning: return t(.diskFactSimulatorRunning)
        case .deviceRunsIt(let device): return tf(.diskFactDeviceRunsIt, ["device": device])
        case .newestArchive(let d): return tf(.diskFactNewestArchive, ["date": Format.day(d)])
        case .built(let d): return tf(.diskFactBuilt, ["date": Format.day(d)])
        case .started(let d): return tf(.diskFactStarted, ["date": Format.day(d)])
        case .neverStarted(let d): return tf(.diskFactNeverStarted, ["date": Format.day(d)])
        case .loaded(let d): return tf(.diskFactLoaded, ["date": Format.day(d)])
        case .used(let d): return tf(.diskFactUsed, ["date": Format.day(d)])
        case .opened(let d): return tf(.diskFactOpened, ["date": Format.day(d)])
        case .archived(let d): return tf(.diskFactArchived, ["date": Format.day(d)])
        case .finished(let d): return tf(.diskFactFinished, ["date": Format.day(d)])
        }
    }
}

extension DiskWarning {
    public var text: String {
        switch self {
        case .pictureTo3D: t(.diskWarningPictureTo3D)
        }
    }
}

extension DiskNote {
    public var text: String {
        switch self {
        case .xcodeOpen: t(.diskNoteXcodeOpen)
        case .nothingCached: t(.diskNoteNothingCached)
        case .noCrashReports: t(.diskNoteNoCrashReports)
        case .noEmulators: t(.diskNoteNoEmulators)
        case .noSimulators: t(.diskNoteNoSimulators)
        case .simulatorsUnread: tf(.diskNoteSimulatorsUnread, ["app": ThisApp.name])
        case .snapshotsUnread: tf(.diskNoteSnapshotsUnread, ["app": ThisApp.name])
        case .noSnapshots: t(.diskNoteNoSnapshots)
        case .snapshotSizesUnknown: t(.diskNoteSnapshotSizesUnknown)
        case .trashPrivate: tf(.diskNoteTrashPrivate, ["app": ThisApp.name])
        case .trashEmpty: t(.diskNoteTrashEmpty)
        case .noFinishedRenders: t(.diskNoteNoFinishedRenders)
        // Health check's sentence, already in every language; it says exactly this.
        case .folderUnread: t(.healthNotRead)
        case .oldFiles(.quick):
            tf(.diskNoteOldFilesQuick, ["folders": Format.list(OldFiles.roots(.quick, home: NSHomeDirectory()).map(DiskWords.folderName)),
                                        "months": Format.months(OldFiles.months(.quick))])
        case .oldFiles(.deep):
            tf(.diskNoteOldFilesDeep, ["library": DiskWords.folderName(NSHomeDirectory() + "/Library"),
                                       "projects": DiskWords.folderName(NSHomeDirectory() + "/Desktop") + "/Projects",
                                       "size": Format.diskBytes(OldFiles.minimumBytes)])
        }
    }
}

public enum DiskWords {
    /// A folder as Finder names it on this Mac ("Téléchargements" on a French Mac): macOS's own word, never a translation
    /// typed here (scripts/macos_terms.py says why).
    public static func folderName(_ path: String) -> String { FileManager.default.displayName(atPath: path) }

    /// The "delete for good" dialog's list. Past `limit` rows it shows how many there are in all and an ellipsis:
    /// the dialog once cut the list at 8 with no sign, so "Tick all" on 36 simulators asked to erase 8 it named and
    /// erased 28 it never showed (T39 section 7).
    public static func permanentList(_ labels: [String], limit: Int = 8) -> String {
        let bullets = labels.prefix(limit).map { "• " + $0 }
        guard labels.count > limit else { return bullets.joined(separator: "\n") }
        return ([labelledText(t(.diskItems), numberText(labels.count))] + bullets + ["• …"]).joined(separator: "\n")
    }

    /// The second question's list (T136): each ticked row still in use with why ("Google: Google Chrome is running
    /// now"), so a running app's cache is never removed under a bare name.
    public static func inUseList(_ items: [DiskItem]) -> String {
        permanentList(DiskUseRules.inUse(items).map { labelledText($0.label.text, $0.use.text) })
    }

    /// The split under the found total (T73): "Not in use: 92 GB · In use: 41 GB · Use unknown: 3 GB" — a side with no
    /// row is left out.
    public static func split(_ items: [DiskItem]) -> String {
        let sides = DiskUseRules.split(items)
        return DiskUseSide.allCases.compactMap { side in sides[side].map { labelledText(side.text, total($0)) } }
            .joined(separator: " · ")
    }

    /// A total of rows. A row of unknown size (a snapshot) adds "size unknown" instead of 0: a ticked snapshot once
    /// made the Selected card and the confirmation read "Zero KB" (T39 section 7).
    public static func total(_ sizes: [UInt64?]) -> String {
        let known = sizes.compactMap { $0 }
        guard known.count < sizes.count else { return Format.diskBytes(known.reduce(0, +)) }
        return known.isEmpty ? t(.diskSizeUnknown) : Format.diskBytes(known.reduce(0, +)) + " + " + t(.diskSizeUnknown)
    }
}

/// T137: why a picked folder was not added to Your folders.
extension OwnFolderRefusal {
    public var text: String {
        switch self {
        case .notAFolder: t(.diskRefusedNotAFolder)
        case .systemPlace: t(.diskRefusedSystemPlace)
        case .tooWide: t(.diskRefusedTooWide)
        case .library: t(.diskRefusedLibrary)
        case .privateSettings: t(.diskRefusedPrivateSettings)
        case .project: t(.diskRefusedProject)
        case .personal: t(.diskRefusedPersonal)
        case .alreadyOffered: t(.diskRefusedAlreadyOffered)
        case .alreadyAdded: t(.diskRefusedAlreadyAdded)
        }
    }
}

extension OwnFolders.RefusedFolder {
    /// "Not added: ~/Documents. It holds your documents..."
    public var text: String {
        tf(.diskFolderNotAdded, ["path": HomePath.tilde(path), "reason": why.text])
    }
}

extension DiskFailure {
    /// "iPhone 16 · iOS 18.2: not a simulator id; …"
    public var text: String { labelledText(label.text, problems.map(\.text).joined(separator: "; ")) }
}

extension DiskProblem {
    public var text: String {
        switch self {
        case .notASimulator: t(.diskProblemNotASimulator)
        case .notASnapshot: t(.diskProblemNotASnapshot)
        case .notInTheTrash(let path): tf(.diskProblemNotInTheTrash, ["path": path])
        case .outsideTheSafeFolders(let path): tf(.diskProblemOutsideSafeFolders, ["path": path])
        case .touchedSinceTheScan(let path): tf(.diskProblemTouchedSinceScan, ["path": path])
        case .refused(let why): why.text
        }
    }
}
