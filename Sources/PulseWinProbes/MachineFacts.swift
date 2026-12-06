// The three facts "Report a bug" fills in on Windows (T47's form; the Mac's are the version, macOS and the chip with its
// memory): Windows' build, the processor's name and the installed memory. Read once, without admin rights, from the
// registry keys every Windows has; the words around them are BugReport's.
import Foundation
import WinSDK

public enum MachineFacts {
    /// Windows' build and its update revision (26200, 7171), from CurrentVersion: `GetVersionEx` reports what the
    /// exe's manifest claims, not the running Windows.
    public static func windowsBuild() -> (build: Int, revision: Int?)? {
        let key = #"SOFTWARE\Microsoft\Windows NT\CurrentVersion"#  // not words: a registry key
        guard let build = text(key, "CurrentBuildNumber").flatMap({ Int($0) }) else { return nil }
        return (build, number(key, "UBR").map(Int.init))
    }

    /// "AMD Ryzen 7 5800H with Radeon Graphics", as Windows' System > About names it.
    public static func processorName() -> String? {
        text(#"HARDWARE\DESCRIPTION\System\CentralProcessor\0"#, "ProcessorNameString")
    }

    /// The laptop's model as its BIOS names it ("ASUS TUF Gaming F15 FX506HE_FX506HE"): the string WMI's
    /// Win32_ComputerSystem.Model gives (same on the owner's laptop, 2026-11-29), read without starting WMI.
    public static func model() -> String? { text(#"HARDWARE\DESCRIPTION\System\BIOS"#, "SystemProductName") }

    /// Whether the processor is AMD's (CentralProcessor's VendorIdentifier "AuthenticAMD"; the owner's is Intel's).
    public static func isAMD() -> Bool {
        text(#"HARDWARE\DESCRIPTION\System\CentralProcessor\0"#, "VendorIdentifier") == "AuthenticAMD"
    }

    /// The memory fitted in the machine, in bytes (16 GB, where GlobalMemoryStatusEx's usable total reads 15.4 GB).
    public static func installedMemory() -> UInt64? {
        var kilobytes: ULONGLONG = 0
        return GetPhysicallyInstalledSystemMemory(&kilobytes) ? UInt64(kilobytes) * 1024 : nil
    }

    static func text(_ key: String, _ name: String) -> String? {
        var buffer = [WCHAR](repeating: 0, count: 512)
        var size = DWORD(buffer.count * MemoryLayout<WCHAR>.size)
        let status = withWide(key) { k in
            withWide(name) { RegGetValueW(HKEY_LOCAL_MACHINE, k, $0, DWORD(RRF_RT_REG_SZ), nil, &buffer, &size) }
        }
        guard status == ERROR_SUCCESS else { return nil }
        let value = String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self).trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    static func number(_ key: String, _ name: String) -> DWORD? {
        var value: DWORD = 0
        var size = DWORD(MemoryLayout<DWORD>.size)
        let status = withWide(key) { k in
            withWide(name) { RegGetValueW(HKEY_LOCAL_MACHINE, k, $0, DWORD(RRF_RT_REG_DWORD), nil, &value, &size) }
        }
        return status == ERROR_SUCCESS ? value : nil
    }
}
