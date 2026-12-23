import Foundation
import PulseCore
import WinSDK

/// T181: the walk behind Clean up disk's Disk pane, on the owner's press only. It opens folders, never a file: each
/// folder is listed through its handle with `FileIdBothDirectoryInfo`, which gives every entry's size and file id, so a
/// file with several names (hard links) is counted once - WinSxS and System32 share 10 GB, Program Files (x86) 8.3 GB
/// on the laptop; a plain walk counted 294 GB where 273 GB are (2026-12-21). One thread: 1.22 million files in 40.7 s
/// there, faster than eight threads of FindFirstFile (69 s). Links and junctions are never followed; a cloud folder
/// whose listing would fetch from the network (Recall on open) is never opened, and a file kept only in the cloud
/// counts nothing. Read-only.
public enum WholeDriveWalk {
    /// The drive's size and free bytes (all free bytes, not only this account's quota, so rows and free add up).
    public static func volume(_ drive: String) -> (capacity: UInt64, free: UInt64)? {
        var available = ULARGE_INTEGER(), total = ULARGE_INTEGER(), free = ULARGE_INTEGER()
        guard withWide(drive + "\\", { GetDiskFreeSpaceExW($0, &available, &total, &free) }) else { return nil }
        return (total.QuadPart, free.QuadPart)
    }

    /// The system drive (`C:`) and the owner's user folder.
    public static func places() -> (drive: String, profile: String)? {
        guard let profile = environmentValue("USERPROFILE"), let drive = environmentValue("SystemDrive") else { return nil }
        return (drive, profile)
    }

    static let cloudOnly = DWORD(FILE_ATTRIBUTE_OFFLINE) | 0x40_0000  // FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS
    static let recallOnOpen: DWORD = 0x4_0000  // FILE_ATTRIBUTE_RECALL_ON_OPEN

    /// Walks `drive` (`C:`, or any folder standing for it in a test) and sorts every byte into `WinDriveRules`' rows.
    public static func measure(drive: String, profile: String) -> WinDriveMeasure {
        let started = Date()
        let decisions = WinDriveRules.decisionFolders(drive: drive, profile: profile)
        var bytes: [WinDriveRow: UInt64] = [:], partly: Set<WinDriveRow> = [], files = 0
        // Room for the laptop's 1.13 million file ids at once: grown step by step, the set rehashed every one.
        var seen = Set<UInt64>(minimumCapacity: 1 << 20)
        var stack: [(path: String, row: WinDriveRow, decides: Bool)] = [(drive, .otherRoot, true)]
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: 64 * 1024, alignment: 8)
        defer { buffer.deallocate() }
        let nameOffset = MemoryLayout<FILE_ID_BOTH_DIR_INFO>.offset(of: \FILE_ID_BOTH_DIR_INFO.FileName)!
        while let folder = stack.popLast() {
            let handle = withWide(folder.path + (folder.decides && folder.path == drive ? "\\" : "")) {
                CreateFileW($0, DWORD(FILE_LIST_DIRECTORY), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil,
                            DWORD(OPEN_EXISTING), DWORD(FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT), nil)
            }
            guard let handle, handle != INVALID_HANDLE_VALUE else { partly.insert(folder.row); continue }
            defer { CloseHandle(handle) }
            var restart = true, here: UInt64 = 0, hasFiles = false
            while GetFileInformationByHandleEx(handle, restart ? FileIdBothDirectoryRestartInfo : FileIdBothDirectoryInfo,
                                               buffer, 64 * 1024) {
                restart = false
                var entry = buffer
                while true {
                    // Read in place: a copy of the whole record for each of a million entries was part of the cost.
                    let info = Fields(entry)
                    let units = UnsafeBufferPointer(start: (entry + nameOffset).assumingMemoryBound(to: UInt16.self),
                                                    count: Int(info.nameLength) / 2)
                    let dots = units.allSatisfy { $0 == 0x2E } && units.count <= 2
                    if !dots, !info.isLink {
                        let isFolder = info.attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0
                        // A name, a path and a row are made only where they are needed: for a folder, and for an entry
                        // of a decision folder. Making them for every file cost 150 s against 41 s (2026-12-21).
                        if isFolder || folder.decides {
                            let path = folder.path + "\\" + String(decoding: units, as: UTF16.self)
                            let row = folder.decides
                                ? WinDriveRules.row(of: path, isFolder: isFolder, parent: folder.row, drive: drive, profile: profile)
                                : folder.row
                            if isFolder {
                                if info.attributes & recallOnOpen == 0 {
                                    stack.append((path, row, decisions.contains(path.lowercased())))
                                }
                            } else {
                                files += 1
                                bytes[row, default: 0] += counted(info, &seen)
                            }
                        } else {
                            files += 1
                            here += counted(info, &seen)
                            hasFiles = true
                        }
                    }
                    if info.next == 0 { break }
                    entry += Int(info.next)
                }
            }
            // Ended by anything but the folder's end: entries were left unseen, so the row is a floor (T202, G2-8).
            if GetLastError() != DWORD(ERROR_NO_MORE_FILES) { partly.insert(folder.row) }
            // A plain folder's files all count toward its row: added once per folder, not once per file.
            if hasFiles { bytes[folder.row, default: 0] += here }
        }
        return WinDriveMeasure(bytes: bytes, partly: partly, files: files, seconds: Date().timeIntervalSince(started))
    }

    /// A file's bytes the first time its id is seen; 0 for its other names and for a file kept only in the cloud.
    static func counted(_ info: Fields, _ seen: inout Set<UInt64>) -> UInt64 {
        guard info.attributes & cloudOnly == 0, seen.insert(info.id).inserted else { return 0 }
        return info.size
    }

    /// The fields of one `FILE_ID_BOTH_DIR_INFO` record the walk reads, loaded at their offsets.
    struct Fields {
        static let nextAt = MemoryLayout<FILE_ID_BOTH_DIR_INFO>.offset(of: \FILE_ID_BOTH_DIR_INFO.NextEntryOffset)!
        static let sizeAt = MemoryLayout<FILE_ID_BOTH_DIR_INFO>.offset(of: \FILE_ID_BOTH_DIR_INFO.EndOfFile)!
        static let attributesAt = MemoryLayout<FILE_ID_BOTH_DIR_INFO>.offset(of: \FILE_ID_BOTH_DIR_INFO.FileAttributes)!
        /// The reparse tag, where the entry is a reparse point (Windows keeps it in the extended attributes' size).
        static let tagAt = MemoryLayout<FILE_ID_BOTH_DIR_INFO>.offset(of: \FILE_ID_BOTH_DIR_INFO.EaSize)!
        static let nameLengthAt = MemoryLayout<FILE_ID_BOTH_DIR_INFO>.offset(of: \FILE_ID_BOTH_DIR_INFO.FileNameLength)!
        static let idAt = MemoryLayout<FILE_ID_BOTH_DIR_INFO>.offset(of: \FILE_ID_BOTH_DIR_INFO.FileId)!
        let next: UInt32, size: UInt64, attributes: DWORD, nameLength: UInt32, id: UInt64, tag: UInt32
        /// Another name for something elsewhere (a symbolic link, a junction, a mounted volume: the tag's name-surrogate
        /// bit). Every other reparse point - a cloud, compressed or deduplicated file or folder - holds its own bytes and
        /// is counted (T202, G2-7).
        var isLink: Bool { attributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0 && tag & 0x2000_0000 != 0 }
        init(_ entry: UnsafeMutableRawPointer) {
            next = entry.load(fromByteOffset: Self.nextAt, as: UInt32.self)
            size = entry.loadUnaligned(fromByteOffset: Self.sizeAt, as: UInt64.self)
            attributes = entry.load(fromByteOffset: Self.attributesAt, as: DWORD.self)
            tag = entry.load(fromByteOffset: Self.tagAt, as: UInt32.self)
            nameLength = entry.load(fromByteOffset: Self.nameLengthAt, as: UInt32.self)
            id = entry.loadUnaligned(fromByteOffset: Self.idAt, as: UInt64.self)
        }
    }
}
