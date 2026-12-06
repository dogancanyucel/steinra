import Foundation

/// The Recycle Bin items a test put there, taken out again (T113 part 14, 2026-12-06): the tests that move a throwaway
/// folder, a registry key's .reg copy or a task's .xml copy to the bin through Steinra's own code left every item behind,
/// and the owner's bin held 1,236 test items beside 61 of his own. Reads this user's `C:\$Recycle.Bin\<SID>` (another
/// user's folder cannot be listed and is skipped): each `$I` file holds the original path of its `$R` twin.
enum TestRecycleBin {
    struct Item {
        let info: String, data: String, original: String
    }

    /// Every item of the bin on `drive` this user can read.
    static func items(drive: String = "C:") -> [Item] {
        let fm = FileManager.default, root = drive + "\\$Recycle.Bin"
        var out: [Item] = []
        for sid in (try? fm.contentsOfDirectory(atPath: root)) ?? [] {
            let folder = root + "\\" + sid
            for name in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where name.hasPrefix("$I") {
                guard let bytes = fm.contents(atPath: folder + "\\" + name), let original = originalPath(bytes) else { continue }
                out.append(Item(info: folder + "\\" + name, data: folder + "\\$R" + name.dropFirst(2), original: original))
            }
        }
        return out
    }

    /// A `$I` file's original path. Version 2 (Windows 10 and later): the path's length in UTF-16 units at byte 24, the
    /// path from byte 28; version 1: the path from byte 24 in a 520-byte field. nil for anything else.
    static func originalPath(_ data: Data) -> String? {
        let bytes = [UInt8](data)
        guard bytes.count >= 28 else { return nil }
        func units(from start: Int, count: Int) -> String? {
            guard count > 0, start + count * 2 <= bytes.count else { return nil }
            let text = (0..<count).map { UInt16(bytes[start + 2 * $0]) | UInt16(bytes[start + 2 * $0 + 1]) << 8 }
            let path = String(decoding: text.prefix { $0 != 0 }, as: UTF16.self)
            return path.isEmpty ? nil : path
        }
        switch bytes[0] {
        case 2: return units(from: 28, count: Int(UInt32(bytes[24]) | UInt32(bytes[25]) << 8 | UInt32(bytes[26]) << 16 | UInt32(bytes[27]) << 24))
        case 1: return units(from: 24, count: 260)
        default: return nil
        }
    }

    /// Removes for good every item whose original path holds `id` (case ignored); the count removed. Only a fixture's
    /// fresh id (a name and a UUID part) is long enough: a short word could match one of the owner's own items.
    @discardableResult
    static func purge(containing id: String) -> Int {
        guard id.count >= 16 else { return 0 }
        let needle = id.lowercased()
        var removed = 0
        for item in items() where item.original.lowercased().contains(needle) {
            try? FileManager.default.removeItem(atPath: item.data)
            if (try? FileManager.default.removeItem(atPath: item.info)) != nil { removed += 1 }
        }
        return removed
    }
}
