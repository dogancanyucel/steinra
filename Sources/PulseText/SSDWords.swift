import Foundation
import PulseCore

/// T138: the whole-SSD view's words - each section's and row's name and what frees it.
extension SSDGroup {
    public var title: String {
        switch self {
        case .macOS: t(.ssdGroupMacOS)
        case .applications: t(.ssdGroupApplications)
        case .home: t(.ssdGroupHome)
        case .library: t(.ssdGroupLibrary)
        case .shared: t(.ssdGroupShared)
        case .systemData: t(.ssdGroupSystemData)
        }
    }

    /// What the section holds and what frees it.
    public var note: String {
        switch self {
        case .macOS: t(.ssdNoteMacOS)
        case .applications: t(.ssdNoteApplications)
        case .home: tf(.ssdNoteHome, ["app": ThisApp.name])
        case .library: t(.ssdNoteLibrary)
        case .shared: t(.ssdNoteShared)
        case .systemData: tf(.ssdNoteSystemData, ["app": ThisApp.name])
        }
    }
}

extension SSDRow {
    /// A folder's own name for home and Library rows; the section's name for a section of one row.
    public var title: String {
        switch self {
        case .macOS: t(.ssdGroupMacOS)
        case .applications: t(.ssdGroupApplications)
        case .home(let name), .library(let name): name
        case .shared: t(.ssdGroupShared)
        case .otherHome, .otherLibrary: tf(.ssdOthersUnder, ["size": Format.diskBytes(SSDRules.minimumRow)])
        case .system(let part): part.title
        }
    }

    /// What frees it, for System Data's rows; nil where the section's note says it.
    public var note: String? {
        if case .system(let part) = self { return part.note }
        return nil
    }
}

extension SSDPart {
    public var title: String {
        switch self {
        case .sleepImage: t(.ssdSleepImage)
        case .swap: t(.panelSwap)
        case .tempFiles: t(.ssdTempFiles)
        case .simulatorRuntimes: t(.ssdSimRuntimes)
        case .appleDownloads: t(.ssdAppleDownloads)
        case .sharedLibrary: t(.ssdSharedLibrary)
        case .systemRecords: t(.ssdSystemRecords)
        case .devTools: t(.ssdDevTools)
        case .otherSystem: t(.ssdOtherSystem)
        case .unattributed: t(.ssdUnattributed)
        }
    }

    public var note: String {
        switch self {
        case .sleepImage: t(.ssdSleepImageNote)
        case .swap: t(.ssdSwapNote)
        case .tempFiles: t(.ssdTempFilesNote)
        case .simulatorRuntimes: t(.ssdSimRuntimesNote)
        case .appleDownloads: t(.ssdAppleDownloadsNote)
        case .sharedLibrary: t(.ssdSharedLibraryNote)
        case .systemRecords: t(.ssdSystemRecordsNote)
        case .devTools: t(.ssdDevToolsNote)
        case .otherSystem: t(.ssdOtherSystemNote)
        case .unattributed: tf(.ssdUnattributedNote, ["app": ThisApp.name])
        }
    }
}

public enum SSDWords {
    /// "803 GB used of 971 GB · 128 GB free".
    public static func usage(_ v: SSDVolume) -> String {
        tf(.ssdUsedOf, ["used": Format.diskBytes(v.used), "total": Format.diskBytes(v.capacity)])
            + " · " + tf(.ssdFree, ["size": Format.diskBytes(v.free)])
    }

    /// What stays closed while Full Disk Access is off, and how to turn it on. The folders by the names Finder shows for them.
    /// - granted: `SSDRules.closedFolders`.
    public static func accessOff(granted: Set<String>, home: String) -> String {
        let folders = SSDRules.closedFolders(granted: granted).map { DiskWords.folderName(home + "/" + $0) }
        return tf(.ssdAccessOffBody, ["app": ThisApp.name, "folders": Format.list(folders)])
    }

    /// A line's size, or why it has none.
    public static func size(_ l: SSDLine) -> String {
        l.bytes.map { Format.diskBytes($0) } ?? t(.ssdNeedsAccess)
    }

    /// The text `--print-ssd` prints: the volume, then each section and row, for a terminal or the agent.
    public static func printout(volume v: SSDVolume, sections: [SSDSection], measure m: SSDMeasure, access: Bool?) -> String {
        var out = [t(.ssdTitle) + ": " + usage(v)]
        if let p = v.purgeable { out.append(tf(.ssdPurgeable, ["size": Format.diskBytes(p)])) }
        out.append(access == true ? t(.ssdAccessOn) : t(.ssdAccessOffTitle))
        out.append(labelledText(t(.ssdFiles), numberText(m.files)) + " · " + tf(.ssdMeasuredIn, ["time": Format.duration(m.seconds)]))
        for s in sections {
            out.append("")
            out.append("\(s.group.title): \(s.bytes.map { Format.diskBytes($0) } ?? t(.ssdNeedsAccess))")
            for l in s.lines {
                let mark = l.state == .partly ? " *" : ""
                out.append("  \(l.row.title): \(size(l))\(mark)")
            }
        }
        var shown = sections.flatMap(\.lines).compactMap(\.bytes).reduce(UInt64(0), +)
        if !m.needsAccess.isEmpty {
            // The closed folders and what no folder shows, as one unknown part (`SSDRules.remainder`).
            let unknown = SSDRules.remainder(volume: v, measure: m)
            out.append("")
            out.append("\(t(.ssdNeedsAccess)): \(Format.diskBytes(unknown))")
            shown += unknown
        }
        out.append("")
        // The sum check: every row and the free space make the SSD's size.
        out.append("\(Format.diskBytes(shown)) + \(Format.diskBytes(v.free)) = \(Format.diskBytes(shown + v.free)) / \(Format.diskBytes(v.capacity))")
        return out.joined(separator: "\n")
    }
}
