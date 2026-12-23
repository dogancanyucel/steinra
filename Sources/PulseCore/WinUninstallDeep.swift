import Foundation

/// Uninstall apps on Windows as deep as IObit (T83, owner 2026-11-29): after a program's own uninstaller, Steinra also
/// offers - unticked - its keys below HKEY_LOCAL_MACHINE, the startup entries, scheduled tasks and services whose program
/// it removed, and its machine Uninstall key when the uninstaller itself is gone. Everything that needs an administrator,
/// a Program Files or ProgramData folder no installed program owns included, goes to T96's one elevated copy of Steinra
/// under one permission prompt. That copy is told only what to remove; it checks every piece again with the rules here
/// against what it reads itself (DECISIONS "T83").
extension WinUninstallRules {
    /// A machine key Steinra may offer as a program's: one or two names below `SOFTWARE` or `SOFTWARE\WOW6432Node`
    /// (`SOFTWARE\Notepad++`, `SOFTWARE\WOW6432Node\Valve\Steam`) whose first name T96 would offer (never Microsoft's,
    /// Windows', Classes, Policies or a driver maker's), or a machine Uninstall key (`isMachineUninstallKey`).
    public static func isOfferedMachineKey(_ key: String) -> Bool {
        let parts = key.split(separator: "\\", omittingEmptySubsequences: false).map(String.init)
        guard parts.first?.lowercased() == "software", !key.contains("/"),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return false }
        if isMachineUninstallKey(key) { return true }
        var names = Array(parts.dropFirst())
        if names.first?.lowercased() == "wow6432node" { names.removeFirst() }
        guard (1...2).contains(names.count), !names.contains(where: { $0.lowercased() == "wow6432node" }) else { return false }
        return WinGoneRules.isOfferedMachineKey("SOFTWARE\\" + names[0])
    }

    static let machineUninstallKeys = [#"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"#,  // not words: a registry key
                                       #"SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall"#]  // not words: a registry key

    /// One entry of the machine's 64- or 32-bit Uninstall key: `SOFTWARE\...\Uninstall\<entry>`.
    public static func isMachineUninstallKey(_ key: String) -> Bool {
        machineUninstallKeys.contains { base in
            guard key.lowercased().hasPrefix(base.lowercased() + "\\") else { return false }
            let entry = key.dropFirst(base.count + 1)
            return !entry.isEmpty && !entry.contains("\\") && entry != "." && entry != ".."
        }
    }

    /// The machine Uninstall key of a desktop entry Windows keeps there; nil for a user's or a Store entry.
    public static func machineUninstallKey(_ entry: WinInstalled) -> String? {
        let base: String
        switch entry.source {
        case .machine: base = machineUninstallKeys[0]
        case .machine32: base = machineUninstallKeys[1]
        case .user, .store, .portable: return nil
        }
        let key = base + "\\" + entry.key
        return isMachineUninstallKey(key) ? key : nil
    }

    /// Why a machine Uninstall key is not a leftover: its uninstaller is a file that is still there, or a command
    /// Steinra cannot look for (`MsiExec.exe /X{...}`: Windows Installer keeps the product in its own records). An entry
    /// with no uninstaller, or whose uninstaller file is gone, is a leftover (nil) - Settings would list it for ever.
    /// Gone in every reading of the line, with every ending Windows tries (`WinStartup.located(fromCommand:)`): by the text's one reading the uninstaller of
    /// `C:\Program Files\Booking.com App\un.exe /S` and of `"C:\Foo\uninstall" /S` was gone, and the keys of an installed program were offered (T223). A line
    /// nothing can be read from says nothing about its uninstaller: unknown is never "gone" (T202, G1-8).
    /// - exists: false only for a path that surely holds no file; a folder in the way holds none.
    public static func uninstallKeyRefusal(uninstallCommand: String?, name: String, exists: (String) -> Bool) -> Refusal? {
        guard let command = uninstallCommand, !command.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        guard let at = WinStartup.located(fromCommand: command, look: { exists($0) }, isFolder: { _ in false }, search: { _ in nil }),
              at.found == false, WinDiskRules.isPlainPath(at.program) else { return .stillInstalled(name) }
        return nil
    }

    /// Whether `piece` is a user entry's own Uninstall key (T51's exact piece). It is held to the machine key's rule
    /// (`uninstallKeyRefusal`, judged on the key's UninstallString as it reads now): while its uninstaller is there the
    /// uninstall was cancelled or failed, the program is installed, and removing the key would only hide it from Settings.
    public static func isOwnUninstallKey(_ piece: WinPiece, entry: WinInstalled) -> Bool {
        entry.source == .user && piece.kind == .registry
            && piece.path.lowercased() == (uninstallKey + "\\" + entry.key).lowercased()
    }

    /// Why a program key may not be removed: not one `isOfferedMachineKey` allows, or an installed program goes by its
    /// last name (`WinGoneRules.owner`: its name, a name it starts, its maker's or one of its words).
    public static func programKeyRefusal(_ key: String, owners: WinGoneOwners) -> Refusal? {
        guard isOfferedMachineKey(key), !isMachineUninstallKey(key) else { return .unsafeLabel }
        if let owner = WinGoneRules.owner(key, owners: owners) { return .stillInstalled(owner.app.isEmpty ? key : owner.app) }
        return nil
    }

    /// Why a folder may not go to the elevated copy: it is reached through a junction, an installed program owns it
    /// (named first: it is the reason the owner can act on), `isOffered` refuses it (`others`: every installed program's
    /// folder), it lies outside the six program places or below a top folder T96 never offers (Windows' own, Steinra's),
    /// or a live startup entry, task, service or shortcut starts a program in it (`live`: T96's evidence of use,
    /// DECISIONS "T96").
    public static func elevatedFolderRefusal(_ path: String, resolved: String, places p: WinPlaces, others: [String],
                                             owners: WinGoneOwners, live: [(name: String, program: String)]) -> Refusal? {
        guard resolved.lowercased() == path.lowercased() else { return .unsafeLabel }
        if let owner = WinGoneRules.owner(path, owners: owners) { return .stillInstalled(owner.app.isEmpty ? path : owner.app) }
        guard isOffered(path, resolved: resolved, places: p, others: others),
              let top = WinGoneRules.roots(p).sorted(by: { $0.count > $1.count }).lazy.compactMap({ topFolder(path, below: $0) }).first,
              WinGoneRules.mayOffer(top, places: p) else { return .unsafeLabel }
        if let user = live.first(where: { isInside($0.program, path) }) { return .stillInstalled(user.name) }
        return nil
    }

    /// The folder right below `root` that holds `path` (or is it).
    static func topFolder(_ path: String, below root: String) -> String? {
        guard let rest = WinDiskRules.relative(path, to: root), let first = rest.split(separator: "\\").first else { return nil }
        return root + "\\" + first
    }

    /// Whether a startup entry, task or service whose program is gone was this program's: its program lay in the install
    /// folder (`.exact`), or a folder or the file on its path goes by one of the program's names (`.name`).
    public static func registrationMatch(program: String, entry: WinInstalled) -> Leftover.Match? {
        if let folder = installFolder(entry), within(program, folder) { return .exact }
        let known = Set(names(entry).map(WinGoneRules.normalized).filter { $0.count >= 3 })
        return WinGoneRules.programNames(program).isDisjoint(with: known) ? nil : .name
    }

    /// The T96 piece `found` is removed as - a T83 kind always, a folder when the elevated copy takes it - or nil for one
    /// T51 removes itself. T96's own pass then removes what needs no administrator and hands the rest to the copy.
    public static func gonePiece(_ found: WinFoundPiece) -> WinGonePiece? {
        if let registration = found.piece.registration { return registration }
        return found.elevated && isFolderKind(found.piece.kind) ? WinGonePiece(kind: .folder, path: found.piece.path, byHand: !found.tickedByDefault) : nil
    }

    /// The folder kinds a T51 piece may be: the ones the elevated copy can take as a T96 `.folder`.
    public static func isFolderKind(_ kind: WinPiece.Kind) -> Bool {
        [.installFolder, .roaming, .local, .programData].contains(kind)
    }
}
