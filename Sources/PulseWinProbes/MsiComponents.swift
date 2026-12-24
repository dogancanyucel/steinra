import Foundation
import PulseCore
import WinSDK

/// T110: which programs a Windows Installer product put on the PC, from Windows Installer's own records - one registry
/// key per component under `Components`, whose values are named by the packed codes of the products that use it and
/// hold the component's key file. Node.js, Azure CLI and MySQL Workbench name no folder in their Uninstall entry; these
/// records do. Per-machine installs sit under S-1-5-18, a user's own under that user's SID (T112: the Swift toolchain's
/// nine parts, 2,985 components). Reads only.
enum MsiComponents {
    static let userData = #"SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData"#  // not words: a registry key

    /// Product code (`{…}`, upper case) -> the .exe files Windows Installer registered for it; nil when the records are
    /// there and cannot be read. One walk for every code: the laptop holds 70,549 machine components and 2,985 of its
    /// user's (2026-12-05), and a walk per product, or Windows Installer's database queries, cost seconds each (MySQL
    /// Workbench's 53 s, measured). Another user's records that cannot be read are skipped: their products are not in
    /// this user's list.
    static func exes(of codes: Set<String>) -> [String: [String]]? {
        var byPacked: [String: String] = [:]
        for c in codes { if let p = WinApps.packedCode(c) { byPacked[p] = c.uppercased() } }
        guard !byPacked.isEmpty else { return [:] }
        guard let sids = Registry.subkeys(HKEY_LOCAL_MACHINE, userData) else { return nil }
        var out: [String: [String]] = [:]
        for sid in sids {
            guard let found = walk(userData + "\\" + sid + "\\Components", byPacked) else {  // not words: a registry key
                if sid == "S-1-5-18" { return nil }  // not words: the machine's SID
                continue
            }
            out.merge(found) { $0 + $1 }
        }
        return out
    }

    /// One SID's component records; nil when they are there and cannot be read.
    private static func walk(_ root: String, _ byPacked: [String: String]) -> [String: [String]]? {
        let (handle, status) = Registry.open(HKEY_LOCAL_MACHINE, root)
        if status == ERROR_FILE_NOT_FOUND { return [:] }
        guard status == ERROR_SUCCESS, let handle else { return nil }
        defer { RegCloseKey(handle) }
        var out: [String: [String]] = [:]
        // A component's name and a product's packed code are 32 characters; a key file's path fits 2 KB. A longer one
        // (ERROR_MORE_DATA) is no product code or no path this needs.
        var name = [WCHAR](repeating: 0, count: 64), valueName = [WCHAR](repeating: 0, count: 64)
        var data = [UInt8](repeating: 0, count: 2048)
        let end = Registry.each { index in
            var length = DWORD(name.count)
            let code = RegEnumKeyExW(handle, index, &name, &length, nil, nil, nil, nil)
            guard code == ERROR_SUCCESS else { return code }
            var component: HKEY?
            guard RegOpenKeyExW(handle, name, 0, REGSAM(0x0001), &component) == ERROR_SUCCESS, let component else { return code }  // KEY_QUERY_VALUE
            // One that goes meanwhile, as its product is removed, ends its own list alone (T283).
            _ = Registry.each { v in
                // Name and data in one call: reading names first and data only for a match measured no faster (2.4-2.6
                // s against 2.0-2.3 s, debug build); the cost is the 70,549 key opens.
                var nameLength = DWORD(valueName.count), type: DWORD = 0, size = DWORD(data.count)
                let r = RegEnumValueW(component, v, &valueName, &nameLength, nil, &type, &data, &size)
                guard r == ERROR_SUCCESS, type == DWORD(REG_SZ),
                      let product = byPacked[String(decoding: valueName.prefix(Int(nameLength)), as: UTF16.self)] else { return r }
                let units = data.prefix(Int(size)).withUnsafeBytes { Array($0.bindMemory(to: WCHAR.self)) }.prefix { $0 != 0 }
                let file = String(decoding: units, as: UTF16.self)
                if file.lowercased().hasSuffix(".exe"), file.dropFirst().hasPrefix(":\\") { out[product, default: []].append(file) }
                return r
            }
            RegCloseKey(component)
            return code
        }
        return end == ERROR_NO_MORE_ITEMS ? out : nil
    }
}
