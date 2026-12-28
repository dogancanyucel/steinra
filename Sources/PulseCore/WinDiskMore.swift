import Foundation

/// T176 (the Mac's T129, T134, T135 and dc90e077): the Clean up disk kinds Windows took from the Mac after its first
/// twelve - Unreal's crash reports, its Zen store, the Epic Games Launcher's vault, the engine versions the Launcher
/// installed, developer tool caches and Android emulator system images. Kept out of WinDisk.swift, which holds the
/// first kinds and the guard. Measured on the laptop 2026-12-20: Zen 707 MB, Gradle 9.3 GB + 147 MB, Cargo 152 MB,
/// the Launcher's crash reports 19 MB, its vault 52 KB, UE 5.8 used by three projects; no Android SDK.
extension WinDiskRules {
    // MARK: Unreal

    /// Unreal's own data folder, one subfolder per engine version (`5.8`) beside `Common`.
    public static func unrealData(local: String) -> String { local + "\\UnrealEngine" }

    /// Unreal's Zen store, the DerivedDataCache's newer home; `Zen\Install`, the server itself, stays.
    public static func unrealZen(local: String) -> String { unrealData(local: local) + "\\Common\\Zen\\Data" }

    /// The Epic Games Launcher's own crash reports: the same `UECC-Windows-…` folders Unreal's crash reporter writes.
    public static func launcherCrashes(local: String) -> String { local + "\\EpicGamesLauncher\\Saved\\Crashes" }

    /// The crash folder of the engine version folder `path` lies under (`<unrealData>\<version>\Saved\Crashes`), or
    /// nil. Read from the path itself (the Mac's `unrealCrashes(of:)`): the version folders are not known without
    /// reading the disk.
    public static func engineCrashes(of path: String, local: String) -> String? {
        guard let rest = relative(path, to: unrealData(local: local)),
              let version = rest.split(separator: "\\").first, !version.isEmpty else { return nil }
        return unrealData(local: local) + "\\" + version + "\\Saved\\Crashes"
    }

    /// The Launcher's list of what it installed (engine versions and their plugins).
    public static func launcherInstalled(programData: String) -> String {
        programData + "\\Epic\\UnrealEngineLauncher\\LauncherInstalled.dat"
    }

    /// The Launcher's vault of the Fab and Marketplace packs it downloaded; never ticked by a scan (`askedFirst`).
    public static func epicVaultCache(programData: String) -> String { programData + "\\Epic\\EpicGamesLauncher\\VaultCache" }

    /// The engine versions in the Launcher's list: its entries named `UE_<version>` at a plain drive path. Its plugin
    /// entries (FabPlugin_5.8) share an engine's folder and are not engines. Empty when the file is not the Launcher's JSON.
    public static func engineInstalls(launcherJSON: Data, home: String) -> [DiskRules.EngineInstall] {
        guard let root = try? JSONSerialization.jsonObject(with: launcherJSON) as? [String: Any],
              let list = root["InstallationList"] as? [[String: Any]] else { return [] }
        return list.compactMap { e in
            guard let name = e["AppName"] as? String, name.hasPrefix("UE_"), name.count > 3,
                  let loc = e["InstallLocation"] as? String, isEngineFolder(loc, home: home) else { return nil }
            return DiskRules.EngineInstall(location: loc, version: String(name.dropFirst(3)))
        }
    }

    /// A folder an engine may be removed from: a plain path at least two folders below a drive's root, so neither a
    /// drive nor `Program Files` itself can be named by a changed list; never the home folder, a folder above it or one
    /// right inside it (T202, G2-2: the Launcher's list is a file any program running as the owner can write, and an
    /// entry naming `C:\Users\me\Documents` was measured, offered as "Unreal Engine 5.4", ticked and recycled). The
    /// probe also asks for the engine's own `engineMarker` inside.
    public static func isEngineFolder(_ path: String, home: String) -> Bool {
        guard isPlainPath(path), path.split(separator: "\\").count >= 3 else { return false }
        let p = path.lowercased(), h = home.lowercased()
        if p == h || h.hasPrefix(p + "\\") { return false }
        if p.hasPrefix(h + "\\"), !p.dropFirst(h.count + 1).contains("\\") { return false }
        return true
    }

    /// Whether `path` is one of the owner's own folders or holds one, compared without case.
    public static func holdsPersonal(_ path: String, personal: [String]) -> Bool {
        let p = path.lowercased()
        return personal.contains { $0.lowercased() == p || $0.lowercased().hasPrefix(p + "\\") }
    }

    /// A file every engine version holds, the Launcher's own and a source build alike.
    public static let engineMarker = "Engine\\Build\\Build.version"  // not words: a path

    /// The Launcher's list without every entry installed at `location` (the engine and its plugins, compared without
    /// case as Windows compares paths), every other entry and key kept; nil when the file is not the Launcher's JSON.
    public static func launcherInstalled(_ launcherJSON: Data, without location: String) -> Data? {
        guard var root = try? JSONSerialization.jsonObject(with: launcherJSON) as? [String: Any],
              let list = root["InstallationList"] as? [[String: Any]] else { return nil }
        root["InstallationList"] = list.filter { ($0["InstallLocation"] as? String)?.lowercased() != location.lowercased() }
        return try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    /// A process that runs from the engine folder `location` (its executable's path), compared without case.
    public static func runsFrom(_ location: String, programPath: String) -> Bool {
        relative(programPath, to: location) != nil
    }

    /// Where the projects that name an engine version are looked for, and how deep: the editor's default place and
    /// the owner's Desktop, where his projects live on the laptop (Sinew six folders down, 2026-12-20).
    public static func projectFolders(_ his: WinUserFolders) -> [(path: String, depth: Int)] {
        [(his.documents + "\\Unreal Projects", 3), (his.desktop, 7)]  // not words: folder names
    }

    /// Where an engine version's editor keeps its settings, the projects it opened last among them.
    public static func editorSettings(_ versionFolder: String) -> String {
        versionFolder + "\\Saved\\Config\\WindowsEditor\\EditorSettings.ini"  // not words: a path
    }

    /// The projects an editor opened last, wherever they lie (`ProjectName="C:/Projects/sinew/Sinew/Sinew.uproject"`).
    public static func recentProjects(editorSettings: String) -> [String] {
        let windows = { (p: String) in p.replacingOccurrences(of: "/", with: "\\") }
        return DiskRules.recentProjects(editorSettings: editorSettings) { isPlainPath(windows($0)) || isOnNetwork(windows($0)) }.map(windows)
    }

    /// `\\server\share\…`: read by nobody here, since a server that is away holds the reader up for tens of seconds.
    static func isOnNetwork(_ path: String) -> Bool { path.hasPrefix("\\\\") }

    /// Whether a path lies on a drive that is not connected now, or on another computer: what is there is unknown, never gone (T213).
    public static func isOutOfReach(_ path: String, exists: (String) -> Bool) -> Bool { isOnNetwork(path) || !exists(String(path.prefix(3))) }

    /// Folders a project walk never enters: a project's own big folders and build output.
    public static let projectWalkSkips: Set<String> = ["node_modules", "saved", "intermediate", "content", "binaries",
                                                       "deriveddatacache", "plugins", "build", "dist"]  // not words: folder names

    // MARK: developer tool caches

    /// The developer tool caches offered, each whole (its children go, the folder stays). Left out on purpose, as on
    /// the Mac: Go's module cache (`go\pkg\mod`, read-only files), `.nuget\packages` (builds read packages in place
    /// from it, so it is not a cache) and Rust's toolchains (the compilers). uv has its own section on Windows.
    public static func devCacheRoots(local: String, home: String, programData: String?) -> [DiskRules.DevCache] {
        // not words: tool and product names
        [DiskRules.DevCache(path: home + "\\.gradle\\caches", tool: "Gradle"),
         DiskRules.DevCache(path: home + "\\.gradle\\wrapper\\dists", tool: "Gradle"),
         DiskRules.DevCache(path: home + "\\.cargo\\registry", tool: "Cargo"),
         DiskRules.DevCache(path: home + "\\.cargo\\git", tool: "Cargo"),
         DiskRules.DevCache(path: local + "\\go-build", tool: "Go"),
         DiskRules.DevCache(path: local + "\\Yarn\\Cache", tool: "Yarn"),
         DiskRules.DevCache(path: local + "\\pnpm\\store", tool: "pnpm"),
         DiskRules.DevCache(path: local + "\\node-gyp\\Cache", tool: "node-gyp"),
         DiskRules.DevCache(path: local + "\\NuGet\\v3-cache", tool: "NuGet")]
            + (programData.map { [DiskRules.DevCache(path: epicVaultCache(programData: $0), tool: "Epic Games Launcher")] } ?? [])  // not words: a product's name
    }

    /// Where Gradle keeps what it needs for a moment. It writes a file there for each test process it starts and takes none away (T308, the Mac's T300): 5,625 in 13 days on the laptop,
    /// half a million in four months on the Mac. The folder goes as one thing, or each of them would be an entry of the Recycle Bin; Gradle makes it again.
    public static func gradleTemp(home: String) -> String { home + "\\.gradle\\.tmp" }

    /// Where Android's emulator keeps what an emulator opened with `-read-only` changes, up to 2.5 GB in a file (T359, the Mac's T339; the place by Google's own word: Android Studio's blog,
    /// "Emulator 28.0.8 Canary"). It takes its files along as it closes, one that is killed leaves them. An entry of Temp's goes a week after the newest change in it, and that week never
    /// comes while he works with emulators: this one has a row of its own, file by file.
    public static func emulatorTemp(local: String) -> String { local + "\\Temp\\AndroidEmulator" }

    /// Every folder a cache's row stands for: his own folders and the large files leave them to it.
    public static func offered(local: String, home: String, programData: String? = nil, aiStores: WinAIModels.Stores? = nil) -> [String] {
        roots(local: local, home: home, programData: programData, aiStores: aiStores).map(\.path) + [gradleTemp(home: home)]
    }

    /// The tools the section names in what it is, each once, in the list's order.
    public static var devCacheTools: [String] {
        var seen: [String] = []
        for c in devCacheRoots(local: "C:\\L", home: "C:\\H", programData: "C:\\P") where !seen.contains(c.tool) { seen.append(c.tool) }
        return seen
    }

    /// Rows a scan never ticks, whatever their dates say (the Mac's `untickAskedFirst`, owner 2026-12-15): the vault
    /// costs a download of every pack in it.
    public static func askedFirst(_ root: String, programData: String?) -> Bool {
        programData.map { root.lowercased() == epicVaultCache(programData: $0).lowercased() } ?? false
    }

    /// The programs that hold a root, as `WinProgram.plainName`: while one runs, its row is in use and the note names
    /// it, since a cache in use is rebuilt at once or its files are locked. Zen is held by its own server as much as by
    /// the editor, which starts it (dc90e077: the holder by the name people know).
    public static func holders(_ category: WinDiskCategory, root: String) -> [String] {
        switch category {
        case .steamWebCache: ["steam"]
        case .unrealDDC: root.lowercased().hasSuffix("\\zen\\data") ? ["zenserver", "unrealeditor"] : ["unrealeditor"]
        case .devCaches: root.lowercased().hasSuffix("\\epic\\epicgameslauncher\\vaultcache") ? ["epicgameslauncher"] : []
        default: []
        }
    }

    // MARK: Android emulator system images

    /// Android Studio's default SDK place on Windows; an SDK moved elsewhere is not listed (as on the Mac).
    public static func androidSystemImages(local: String) -> String { local + "\\Android\\Sdk\\system-images" }
    /// The emulators' (AVDs') folder: one `<name>.ini` per emulator, whose `path=` names its `.avd` folder.
    public static func androidAVDs(home: String) -> String { home + "\\.android\\avd" }

    /// The variables that move the emulators (T254), from Android's documentation (developer.android.com/tools/variables) and the emulator's own `ConfigDirs.cpp`, both read
    /// 2026-12-23: the emulators' folder itself, then the folders that hold `avd` or `.android\avd`. The last two it passes over where they lead nowhere;
    /// on a drive that is out, or on another computer, nobody can say that (T257).
    public static let androidVariables = ["ANDROID_AVD_HOME", "ANDROID_EMULATOR_HOME", "ANDROID_USER_HOME", "ANDROID_PREFS_ROOT", "ANDROID_SDK_HOME", "USER_HOME", "HOME"]

    /// Where the emulators may be.
    public struct AndroidFolders: Sendable, Equatable {
        /// The folders their `.ini` files lie in, Android Studio's own place first.
        public var avds: [String]
        /// The folders an `.ini`'s `path.rel` starts from, in the order the emulator asks, Android Studio's own last.
        public var bases: [String]
        /// The folders the variables name: what one that cannot be listed holds nobody can say.
        public var named: [String] = []
        /// A variable names no folder on a drive of this PC: another computer's, or half a path.
        public var isElsewhere = false
    }

    /// Every place the variables name, beside Android Studio's own and never instead of it: which of them an emulator was started with nobody can say, for each terminal may
    /// have its own.
    public static func androidFolders(home: String, variables: [AndroidVariable]) -> AndroidFolders {
        var out = AndroidFolders(avds: [androidAVDs(home: home)], bases: [])
        for kind in androidVariables {
            for variable in variables where variable.name.uppercased() == kind {
                var value = variable.value.trimmingCharacters(in: CharacterSet(charactersIn: " \"")).replacingOccurrences(of: "/", with: "\\")
                while value.count > 1, value.hasSuffix("\\") { value.removeLast() }
                guard !value.isEmpty else { continue }
                let isAsked = kind != "HOME" && kind != "USER_HOME"
                guard isPlainPath(value) || WinOwnFolders.isDrive(value) else { out.isElsewhere = out.isElsewhere || isAsked || isOnNetwork(value); continue }
                if isAsked { out.named.append(value) }
                switch kind {
                case "ANDROID_AVD_HOME":
                    out.avds.append(value)
                    if let cut = value.lastIndex(of: "\\") { out.bases.append(String(value[..<cut])) }
                case "ANDROID_EMULATOR_HOME":
                    out.avds.append(value + "\\avd")
                    out.bases.append(value)
                default:
                    let folders = (isAsked ? [value] : []) + [value + "\\.android"]
                    out.avds += folders.map { $0 + "\\avd" }
                    out.bases += folders
                }
            }
        }
        out.bases.append(home + "\\.android")
        return out
    }

    /// A variable that may move the emulators, and its value.
    public struct AndroidVariable: Sendable, Equatable {
        public var name: String, value: String
        public init(name: String, value: String) { self.name = name; self.value = value }
    }

    /// T179 (the Mac's `DiskRules.avdPaths`): an emulator's own folder, `<AVDs>\<id>.avd`, and the `<id>.ini` beside it
    /// that lists it - the only two paths removing one may delete; nil for anything else (a folder elsewhere, a nested
    /// path, a bare `.avd`, a name Windows would read as another).
    public static func avdPaths(_ folder: String, home: String) -> (folder: String, ini: String)? {
        let dir = androidAVDs(home: home)
        guard isPlainPath(folder), let name = relative(folder, to: dir), !name.contains("\\"),
              name.lowercased().hasSuffix(".avd"), name.count > 4, !name.hasPrefix(".") else { return nil }
        return (folder, dir + "\\" + String(name.dropLast(4)) + ".ini")
    }

    /// A process that may be an Android emulator - `emulator.exe` and its `qemu-system-*` child, both under the SDK's
    /// `emulator` folder: only these have their command lines read at a scan.
    public static func mayBeEmulator(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.contains("\\emulator\\") || (lower.split(separator: "\\").last ?? "").hasPrefix("qemu-system")
    }

    /// Whether a process runs the emulator `id` (`-avd <id>` or `@<id>`, the Mac's `DiskRules.runsEmulator`), compared
    /// without case: Windows opens `Pixel_9.avd` for `-avd pixel_9`.
    public static func runsEmulator(_ id: String, args: [String]) -> Bool {
        DiskRules.runsEmulator(id.lowercased(), AIModels.RunningCommand(path: "", args: args.map { $0.lowercased() }))
    }

    /// Whether a process runs an emulator, whichever it is: asked where nobody can say which folder is whose (T254).
    public static func runsAnEmulator(args: [String]) -> Bool { args.contains { $0.lowercased() == "-avd" || $0.hasPrefix("@") } }

    /// A process Windows gives neither path nor command line of, one started as administrator, by its name alone (T254).
    public static func isNamedLikeAnEmulator(_ name: String) -> Bool { name.lowercased() == "emulator.exe" || name.lowercased().hasPrefix("qemu-system") }

    /// The image an AVD's `config.ini` runs, as a path below the SDK with Windows' separator and no trailing one:
    /// `image.sysdir.1=system-images\android-34\google_apis\x86_64\` -> `system-images\android-34\google_apis\x86_64`.
    /// Android Studio writes `\` on Windows; a config copied from a Mac has `/`.
    public static func avdImage(config: String) -> String? {
        guard var v = DiskRules.iniValue("image.sysdir.1", in: config)?.replacingOccurrences(of: "/", with: "\\") else { return nil }
        while v.hasSuffix("\\") { v.removeLast() }
        return v.isEmpty ? nil : v
    }

    /// The `.avd` folders an emulator's `.ini` names, in the order the emulator looks (the Mac's `DiskRules.avdFolders`): `path=` is absolute;
    /// `path.rel=avd\<name>.avd` is relative to `%USERPROFILE%\.android`, or to where a variable has moved it (`bases`). A `path=` of another system (`/Users/me/...` in an
    /// `.ini` copied from a Mac) is no place here, and the emulator goes on to the other: read as one on a drive that is out, it made every image "not known" (T254).
    public static func avdFolders(ini: String, bases: [String]) -> [String] {
        func value(_ key: String) -> String? { DiskRules.iniValue(key, in: ini)?.replacingOccurrences(of: "/", with: "\\") }
        let whole = value("path").flatMap { isOnNetwork($0) || $0.dropFirst().hasPrefix(":\\") ? $0 : nil }
        return (whole.map { [$0] } ?? []) + (value("path.rel").map { rel in bases.map { $0 + "\\" + rel } } ?? [])
    }

    /// The images' users: for each image folder (lowercased, as Windows compares paths) the emulators that run it.
    /// `emulators` holds each read emulator's name and its config's image path below the SDK.
    public static func imageUsers(sdk: String, emulators: [(name: String, image: String)]) -> [String: [String]] {
        var users: [String: [String]] = [:]
        for e in emulators { users[(sdk + "\\" + e.image).lowercased(), default: []].append(e.name) }
        return users.mapValues { $0.sorted() }
    }

    /// An image's fact: the emulators that run it, else no emulator uses it - but only when every emulator was read,
    /// since an unread one may name it.
    public static func imageFact(_ image: String, users: [String: [String]], allRead: Bool) -> DiskUseFact? {
        users[image.lowercased()].map { .emulatorsUseIt($0) } ?? (allRead ? .noEmulatorUsesIt : nil)
    }
}
