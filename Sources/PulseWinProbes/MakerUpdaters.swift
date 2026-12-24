// Makers' updaters (T94 part 3, DECISIONS "T94"): which makers' parts this PC has, whether each one's updater is
// installed, opening it, and installing a missing one through winget. Finding and opening read only this PC (the
// registry, the Start menu, the user's Store packages); only Install goes online, as winget, on the owner's button.
import Foundation
import PulseCore
import WinSDK

public enum MakerUpdaters {
    /// One updater for a maker this PC has: `target` is what Open starts (a shortcut's path or an Apps folder address),
    /// nil when the updater is not installed.
    public struct Found: Equatable, Sendable {
        public var updater: WinMakerUpdater
        public var target: String?
        public init(updater: WinMakerUpdater, target: String?) { (self.updater, self.target) = (updater, target) }
    }

    /// The updaters for this PC's makers, Intel, NVIDIA, ASUS in that order. A few milliseconds (registry and two Start
    /// menu folders); run when the page first draws, on Check for updates and after an install.
    public static func find() -> [Found] {
        let makers = WinMakers.makers(processorVendor: MachineFacts.text(#"HARDWARE\DESCRIPTION\System\CentralProcessor\0"#, "VendorIdentifier"),  // not words: a registry key
                                      displayProviders: displayProviders(),
                                      systemMaker: MachineFacts.text(#"HARDWARE\DESCRIPTION\System\BIOS"#, "SystemManufacturer"))  // not words: a registry key
        let shortcuts = startMenuShortcuts()
        return WinMakers.updaters.filter { makers.contains($0.maker) }.map { updater in
            switch updater.launch {
            case .shortcut(let words):
                return Found(updater: updater, target: WinMakers.shortcut(words, among: shortcuts))
            case .storeApp(let family, let app):
                return Found(updater: updater, target: hasPackage(family) ? WinMakers.appsFolderAddress(family: family, app: app) : nil)
            }
        }
    }

    /// Opens the updater; false when Windows could not start it.
    public static func open(_ target: String) -> Bool {
        let result = withWide("open") { verb in withWide(target) { ShellExecuteW(nil, verb, $0, nil, nil, SW_SHOWNORMAL) } }
        return Int(bitPattern: result) > 32  // ShellExecute's success is any value above 32
    }

    /// The missing updater's install through winget, as the owner (up to an hour).
    public static func install(_ updater: WinMakerUpdater) -> WingetApps.Install {
        guard WinApps.isPackageID(updater.packageID), WinApps.isPackageID(updater.source), let winget = WingetApps.exe() else { return .couldNotStart }
        let arguments = WinMakers.installArguments(updater).joined(separator: " ")  // every word checked above: no quoting needed
        switch InstalledApps.captured(winget, arguments, tool: "winget", seconds: 3600, leavesChildren: true) {  // not words: a tool's name
        case .success(let run): return .finished(WinMakers.outcome(exitCode: Int32(bitPattern: run.code)))
        case .failure(.timedOut): return .timedOut
        case .failure: return .couldNotStart
        }
    }

    // MARK: - Reading the PC

    /// The display adapters' driver providers ("NVIDIA", "Intel Corporation"), from the display class's numbered keys,
    /// which a standard user may read (its "Properties" key is refused and skipped).
    static func displayProviders() -> [String] {
        let key = #"SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}"#  // not words: the display class key
        return (Registry.subkeys(HKEY_LOCAL_MACHINE, key) ?? []).compactMap { sub in
            Registry.values(HKEY_LOCAL_MACHINE, key + "\\" + sub)?
                .first { $0.name.caseInsensitiveCompare("ProviderName") == .orderedSame }?.text  // not words: a registry value
        }
    }

    /// Every shortcut in the Start menu's two Programs folders (all users, then this user); both are small (laptop
    /// 2026-12-05: see PLAN.md "T94 part 3"), so they are walked whole.
    static func startMenuShortcuts() -> [String] {
        let roots = [environmentValue("ProgramData"), environmentValue("APPDATA")].compactMap { $0 }  // not words: variables
            .map { $0 + #"\Microsoft\Windows\Start Menu\Programs"# }  // not words: a path
        var out: [String] = []
        for root in roots {
            guard let walker = FileManager.default.enumerator(atPath: root) else { continue }
            while let relative = walker.nextObject() as? String {
                if relative.lowercased().hasSuffix(".lnk") { out.append(root + "\\" + relative.replacingOccurrences(of: "/", with: "\\")) }  // not words: a file ending
            }
        }
        return out
    }

    /// Whether a Store package of this family is installed for the user (`GetPackagesByPackageFamily`: a count above
    /// zero asks for a buffer, none answers success with zero).
    static func hasPackage(_ family: String) -> Bool {
        typealias Call = @convention(c) (UnsafePointer<WCHAR>?, UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<UnsafeMutablePointer<WCHAR>?>?,
                                         UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<WCHAR>?) -> Int32
        guard let library = GetModuleHandleW(wideForever("kernel32.dll")),  // not words: a library
              let address = GetProcAddress(library, "GetPackagesByPackageFamily") else { return false }  // not words: a function
        let call = unsafeBitCast(address, to: Call.self)
        var count: UInt32 = 0, length: UInt32 = 0
        let status = withWide(family) { call($0, &count, nil, &length, nil) }
        return (status == ERROR_INSUFFICIENT_BUFFER || status == ERROR_SUCCESS) && count > 0
    }
}
