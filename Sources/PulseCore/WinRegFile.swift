import Foundation

/// A registry key cannot go to the Recycle Bin, so Uninstall apps on Windows (T51) first writes it as a `.reg` file —
/// the format Registry Editor exports and imports on a double-click — and puts that file in the Recycle Bin; only then
/// is the key removed (owner, 2026-11-12: to the bin where Windows allows it). This file writes the text; the probe
/// reads the values and writes the file.
public enum WinRegFile {
    /// A value or key name a `.reg` file can hold: none below U+0020. A line break in a name, which any program running
    /// as the owner can write, ended the copy's line and put lines of its own into it - `[HKEY_LOCAL_MACHINE\...]` that
    /// regedit imports as administrator when the owner restores the copy - and the value could not be restored anyway;
    /// such a key is not removed, as a key is never removed without its whole copy (T202, G1-4).
    public static func canHold(_ name: String) -> Bool { !name.unicodeScalars.contains { $0.value < 0x20 } }

    public struct Value: Sendable, Equatable {
        /// Empty for the key's default value.
        public var name: String
        /// The registry type (REG_SZ 1, REG_EXPAND_SZ 2, REG_BINARY 3, REG_DWORD 4, REG_MULTI_SZ 7, REG_QWORD 11, …).
        public var type: UInt32
        public var bytes: [UInt8]
        public init(name: String, type: UInt32, bytes: [UInt8]) { self.name = name; self.type = type; self.bytes = bytes }
    }

    public struct Key: Sendable, Equatable {
        /// The full path from the hive, `HKEY_CURRENT_USER\Software\Vendor\App`.
        public var path: String
        public var values: [Value]
        public init(path: String, values: [Value]) { self.path = path; self.values = values }
    }

    /// The whole file, parents before children as Registry Editor writes them; nil when a key or a value has a name it cannot hold (`canHold`).
    /// Asked here, no caller can leave it out: a startup entry's copy was made without it (T223).
    public static func text(_ keys: [Key]) -> String? {
        guard keys.allSatisfy({ canHold($0.path) && $0.values.allSatisfy { canHold($0.name) } }) else { return nil }
        var out = "Windows Registry Editor Version 5.00\r\n"  // not words: the format's own header
        for key in keys {
            out += "\r\n[" + key.path + "]\r\n"
            for value in key.values { out += line(value) + "\r\n" }
        }
        return out
    }

    /// One value: a plain string quoted, a DWORD as eight hex digits, anything else as `hex(<type>):` bytes, which
    /// imports back exactly. A string whose bytes are not whole UTF-16 without a NUL inside is written as bytes too.
    public static func line(_ v: Value) -> String {
        let name = v.name.isEmpty ? "@" : "\"" + escaped(v.name) + "\""
        if v.type == 1, let s = plainString(v.bytes) { return name + "=\"" + escaped(s) + "\"" }
        if v.type == 4, v.bytes.count == 4 {
            let n = UInt32(v.bytes[0]) | UInt32(v.bytes[1]) << 8 | UInt32(v.bytes[2]) << 16 | UInt32(v.bytes[3]) << 24
            return name + "=dword:" + String(format: "%08x", n)
        }
        let kind = v.type == 3 ? "hex" : "hex(" + String(v.type, radix: 16) + ")"
        return name + "=" + kind + ":" + v.bytes.map { String(format: "%02x", $0) }.joined(separator: ",")
    }

    static func escaped(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// The string a REG_SZ holds: UTF-16 up to its one closing NUL, nothing after it, no line break inside.
    static func plainString(_ bytes: [UInt8]) -> String? {
        guard bytes.count % 2 == 0 else { return nil }
        var units = stride(from: 0, to: bytes.count, by: 2).map { UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8 }
        if units.last == 0 { units.removeLast() }
        guard !units.contains(0), !units.contains(10), !units.contains(13) else { return nil }
        return String(decoding: units, as: UTF16.self)
    }

    /// The file's bytes: UTF-16 little-endian with its mark, as Registry Editor writes and expects them.
    public static func fileBytes(_ text: String) -> [UInt8] {
        [0xFF, 0xFE] + text.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
    }
}
