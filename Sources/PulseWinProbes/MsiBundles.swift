import Foundation
import PulseCore
import WinSDK

/// T112: which Windows Installer products an installer bundle (WiX Burn: the Swift toolchain, .NET, VC++ runtimes) put
/// on the PC. Each part keeps a dependency provider key whose default value is its product code and whose `Dependents`
/// subkeys name the bundles that need it - the bundle's own BundleProviderKey. The bundle's Uninstall entry names only
/// its cached installer; its parts' component records name its programs. Reads only.
enum MsiBundles {
    static var roots: [(HKEY?, String)] { [
        (HKEY_CURRENT_USER, #"Software\Classes\Installer\Dependencies"#),  // not words: registry keys
        (HKEY_LOCAL_MACHINE, #"SOFTWARE\Classes\Installer\Dependencies"#),
    ] }

    /// Dependent (a bundle's provider key, upper case) -> the product codes of the parts naming it, the bundle's own key
    /// among them when it names itself. A provider whose default value is no product code is skipped. Laptop 2026-12-05:
    /// 11 providers for this user, 199 for the machine.
    static func parts() -> [String: [String]] {
        var out: [String: Set<String>] = [:]
        for (root, key) in roots {
            for provider in Registry.subkeys(root, key) ?? [] {
                let path = key + "\\" + provider
                guard let code = Registry.text(root, path, "").flatMap(WinApps.productCode) else { continue }
                for dependent in Registry.subkeys(root, path + "\\Dependents") ?? [] {  // not words: a registry key
                    out[dependent.uppercased(), default: []].insert(code)
                }
            }
        }
        return out.mapValues { $0.sorted() }
    }
}
