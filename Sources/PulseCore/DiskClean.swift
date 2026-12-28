import Foundation

/// M4 disk cleanup (owner's first message, feature 5): only these categories, never project files, never a render folder
/// without a `FINISHED` file; everything to the Trash where macOS allows it. This file decides WHAT may go; it touches
/// nothing.
public enum DiskCategory: String, Sendable, CaseIterable, Identifiable {
    /// T137: the folders the owner added himself (`OwnFolders`), one row each; first, since he asked for them by name.
    case ownFolders
    case derivedData, archives, simulators, deviceSupport, huggingFace
    /// The models Ollama, Docker, LM Studio, GPT4All and Whisper downloaded (T72, `AIModels`), beside Hugging Face's.
    case aiModels
    /// T140: the Android emulators (AVDs) Android Studio made, one row per emulator (44 GB in six here, 2026-12-15),
    /// each with its installed apps and sign-ins; deleted for good, as a simulator is, and never ticked by a scan.
    case androidEmulators
    /// T135: the Android versions Android Studio downloaded for its emulators, one row per image (16 GB on this Mac in
    /// three, 2026-12-15), in use while an emulator (AVD) names it.
    case androidImages
    /// T135: the Unreal Engine versions the Epic Games Launcher installed (45-49 GB each here), one row per version, in
    /// use while a project names it; removed with the Launcher's own record of it.
    case unrealEngines
    case pip, npm, homebrew, appCaches
    /// T135: the download and build caches of developer tools (Gradle, Cargo, Go, uv, SwiftPM...) and the Launcher's
    /// vault of Fab packs, one row per tool.
    case devCaches
    /// T135: every other app's own folder in ~/Library/Caches, one row per app (10 GB in 176 folders here).
    case libraryCaches
    /// Unreal's crash reports (T129): one folder per crash under each engine version's `Saved/Crashes` — a memory dump
    /// and the log, kept by Unreal until someone deletes them (82 MB in 64 folders on this Mac, 2026-12-13).
    case crashReports
    /// T306: macOS's own store of function names for crash reports (`SymbolStore`), one row; emptied with Apple's tool, for good.
    case crashSymbols
    /// T256: what closed Claude Code chats left in Claude's temporary folder (`ClaudeTemp`), one row per project.
    case claudeChats
    case renders, snapshots, trash
    /// The owner's own large files nothing has opened for months (T45): last, apart from the caches and builds.
    case oldFiles
    public var id: String { rawValue }

    // The category's name, what it is and what deleting it costs are words: PulseText writes them (`DiskWords`).

    // What is ticked after a scan follows each row's use, not the category alone: `DiskUseRules.ticked` (T73).

    /// The caches the tool or app rebuilds by itself — the ones the weekly report's cleanup idea names (`ideaCachesWhat`).
    public var isRebuiltCache: Bool { [.derivedData, .pip, .npm, .homebrew, .appCaches].contains(self) }

    /// Removal that cannot go to the Trash — asks a second time.
    public var permanent: Bool { [.simulators, .androidEmulators, .crashSymbols, .snapshots, .trash].contains(self) }
}

public struct DiskItem: Sendable, Equatable, Identifiable, Hashable {
    public var category: DiskCategory
    /// A path; for a simulator its UDID; for a snapshot its date name.
    public var target: String
    public var label: DiskLabel
    /// What removing it touches: the item's own path, or every child of a cache root (the root itself stays).
    /// Empty for a simulator, a snapshot and macOS's crash symbols, which `simctl`, `tmutil` and `symbolscache` remove.
    public var paths: [String]
    /// nil = not measured (a snapshot's size is not public).
    public var bytes: UInt64?
    public var ticked: Bool
    public var warning: DiskWarning?
    /// Whether it is still in use, and the fact that says so (T73).
    public var use: DiskUse
    /// The Trash's row only: the file number of each of `paths`. A name in the Trash can be another file by the time it is
    /// emptied, one moved there since, and that one is not what the row listed (T206).
    public var numbers: [UInt64]? = nil
    public var id: String { category.rawValue + ":" + target }
    public init(category: DiskCategory, target: String, label: DiskLabel, paths: [String], bytes: UInt64?, ticked: Bool,
                warning: DiskWarning? = nil, use: DiskUse = .unknown) {
        self.category = category; self.target = target; self.label = label; self.paths = paths; self.bytes = bytes
        self.ticked = ticked; self.warning = warning; self.use = use
    }
}

/// What a row is called, as facts; PulseText writes the words (shared-brain §8: a data layer returns facts). A name
/// from the disk — a folder, a model, a cache path — is `.plain`, and so is a string literal (tests write rows so).
public enum DiskLabel: Sendable, Hashable, ExpressibleByStringLiteral {
    case plain(String)
    /// An `Archives/<date>` folder holding no archive.
    case emptyArchiveDay(String)
    case simulator(name: String, runtime: String, runtimeMissing: Bool)
    /// T134: an older simulator runtime Xcode downloaded ("iOS 26.5"), removed with `simctl runtime delete`.
    case simRuntime(String)
    /// T197: a copy of a runtime macOS cannot open ("Unusable"), removed the same way.
    case brokenSimRuntime(String)
    /// A local Time Machine snapshot, by its date name.
    case snapshot(String)
    /// The Trash as one row: how many entries it holds.
    case trashEntries(Int)
    /// The hub's shared files no downloaded model links to any more, as one row: how many there are.
    case huggingFaceUnused(Int)
    /// One of the owner's old large files (T45): its path as the page shows it (~/…). When it was last touched is the
    /// row's use line (`DiskUseFact.opened`, T73), not the label.
    case oldFile(path: String)
    /// T306: macOS's crash-symbol store: how many of its entries are taken.
    case symbolStore(used: Int, max: Int)
    public init(stringLiteral value: String) { self = .plain(value) }
}

/// What to know before ticking a row.
public enum DiskWarning: Sendable, Hashable {
    /// TRELLIS weights: the owner's picture-to-3D pipeline runs on them, and getting them back is a long download.
    case pictureTo3D
}

/// Why a category is empty, or what to know before ticking in it (`DiskGroup.note`).
public enum DiskNote: Sendable, Hashable {
    case xcodeOpen, nothingCached, noSimulators, simulatorsUnread, snapshotsUnread, noSnapshots, snapshotSizesUnknown
    case trashPrivate, trashEmpty, noFinishedRenders, noCrashReports, noEmulators
    /// A folder of the category exists but could not be listed (permissions): what it holds is unknown.
    case folderUnread
    /// Which old-files scan the section holds (T45): what it walked and how old a file must be.
    case oldFiles(OldFiles.Depth)

    /// The category could not be read, wholly or in part: its size is unknown, not zero.
    public var unread: Bool { [.simulatorsUnread, .snapshotsUnread, .trashPrivate, .folderUnread].contains(self) }
}

/// Why one row was not removed (`DiskProbe.remove`), as facts.
public enum DiskProblem: Sendable, Equatable {
    case notASimulator, notASnapshot
    case notInTheTrash(String), outsideTheSafeFolders(String)
    /// An old file opened, read or changed (or no longer a plain large file) between the scan and the click.
    case touchedSinceTheScan(String)
    /// macOS or a tool said no.
    case refused(Refusal)
}

public struct DiskFailure: Sendable, Equatable {
    public var label: DiskLabel
    /// Empty on Windows for a row that was gone by itself: no failure, but none of its size was moved (T223, B6).
    public var problems: [DiskProblem]
    /// The row it belongs to (`WinDiskItem.tickKey`): two rows may read the same (T202, G2-11). nil on the Mac.
    public var key: String?
    /// What went although the rest did not (T211); nil when nothing did. The Mac counts it in its `Outcome`.
    public var freed: UInt64?
    /// A part of it went, whatever its size: "Not removed" would be false (T213).
    public var partly: Bool
    public init(label: DiskLabel, problems: [DiskProblem], key: String? = nil, freed: UInt64? = nil, partly: Bool = false) {
        self.label = label; self.problems = problems; self.key = key; self.freed = freed; self.partly = partly
    }
}

public enum DiskRules {
    /// Folders whose children may be moved to the Trash by the disk cleanup — never the folder itself, never anything
    /// outside. Project folders appear only through `renders`, and only for a folder holding `FINISHED`.
    /// `aiStores`: the AI model stores read this time, moved ones included (T124); nil = the defaults.
    public static func roots(home: String, aiStores: AIModels.Stores? = nil) -> [String] {
        let dev = home + "/Library/Developer"
        return [dev + "/Xcode/DerivedData", dev + "/Xcode/Archives", dev + "/Xcode/iOS DeviceSupport",
                dev + "/Xcode/watchOS DeviceSupport", dev + "/Xcode/macOS DeviceSupport", dev + "/Xcode/tvOS DeviceSupport",
                home + "/.cache/huggingface/hub", home + "/Library/Caches/pip", home + "/.npm/_cacache",
                home + "/Library/Caches/Homebrew", home + "/Library/Caches/org.blenderfoundation.blender",
                home + "/Library/Application Support/Epic/UnrealEngine/Common/DerivedDataCache",
                unrealZen(home: home), epicVaultCache,
                home + "/Library/Caches/com.epicgames.UnrealEngine", androidSystemImages(home: home), libraryCaches(home: home)]
            + devCacheRoots(home: home).map(\.path) + AIModels.roots(home: home, stores: aiStores)
    }

    // MARK: T135 - Android system images

    /// Android Studio's default SDK place; a GUI app sees no ANDROID_HOME, and an SDK moved elsewhere is not listed.
    public static func androidSystemImages(home: String) -> String { home + "/Library/Android/sdk/system-images" }
    /// The emulators' (AVDs') folder: one `<name>.ini` per emulator, whose `path=` names its `.avd` folder.
    public static func androidAVDs(home: String) -> String { home + "/.android/avd" }

    /// A `key=value` line of an AVD's `.ini` or `config.ini`, trimmed; nil when absent or empty.
    public static func iniValue(_ key: String, in text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == key else { continue }
            let v = parts[1].trimmingCharacters(in: .whitespaces)
            return v.isEmpty ? nil : v
        }
        return nil
    }

    /// The variables that move Android's emulators out of ~/.android/avd (T274; the laptop's `androidVariables`, without the home's own, which every shell sets).
    public static let emulatorVariables = ["ANDROID_AVD_HOME", "ANDROID_EMULATOR_HOME", "ANDROID_USER_HOME", "ANDROID_PREFS_ROOT", "ANDROID_SDK_HOME"]
    /// Whether a shell's profile sets one of them. The emulators there are not looked for, for each terminal may have its own place; but the old folder, left empty, said
    /// that no emulator uses an image, and it was ticked.
    public static func movesEmulators(profile: String) -> Bool {
        profile.split(whereSeparator: \.isNewline).contains { line in
            !line.drop(while: \.isWhitespace).hasPrefix("#") && line.split { !$0.isLetter && !$0.isNumber && $0 != "_" }.contains { emulatorVariables.contains(String($0)) }
        }
    }

    /// The image an AVD's `config.ini` runs, as a path under the SDK without the trailing slash:
    /// `image.sysdir.1=system-images/android-34/android-wear/arm64-v8a/` -> `system-images/android-34/android-wear/arm64-v8a`.
    public static func avdImage(config: String) -> String? {
        iniValue("image.sysdir.1", in: config).map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
    }

    /// T140: an emulator's own folder, `<AVDs>/<id>.avd`, and the `<id>.ini` beside it that lists it - the only two
    /// paths removing one may erase; nil for anything else (a folder elsewhere, a nested path, a bare `.avd`).
    public static func avdPaths(_ folder: String, home: String) -> (folder: String, ini: String)? {
        let dir = androidAVDs(home: home), name = (folder as NSString).lastPathComponent
        guard folder == dir + "/" + name, name.hasSuffix(".avd"), name.count > 4, !name.hasPrefix("."), !name.contains("..") else { return nil }
        return (folder, dir + "/" + String(name.dropLast(4)) + ".ini")
    }

    /// The `.avd` folders an emulator's `.ini` names, in the order the emulator looks: `path=` is absolute, `path.rel=avd/<name>.avd` is relative to ~/.android.
    public static func avdFolders(ini: String, home: String) -> [String] {
        [iniValue("path", in: ini), iniValue("path.rel", in: ini).map { (androidAVDs(home: home) as NSString).deletingLastPathComponent + "/" + $0 }].compactMap { $0 }
    }

    /// Whether a process runs the emulator `id`: Android Studio and the `emulator` command pass `-avd <id>` (or `@<id>`)
    /// and the emulator hands the same to its qemu child (measured: emu-launch-params.txt, 2026-12-15).
    public static func runsEmulator(_ id: String, _ p: AIModels.RunningCommand) -> Bool {
        if p.args.contains("@" + id) { return true }
        return zip(p.args, p.args.dropFirst()).contains { $0 == "-avd" && $1 == id }
    }

    /// A process that may be an Android emulator: only these have their arguments read at a scan.
    public static func mayBeEmulator(_ path: String) -> Bool {
        path.contains("/emulator/") || (path as NSString).lastPathComponent.hasPrefix("qemu-system")
    }

    /// An emulator whose arguments macOS does not give: which one it runs nobody can say, so none is called unused or goes (T252).
    public static func isUntoldEmulator(_ p: AIModels.RunningCommand) -> Bool { mayBeEmulator(p.path) && p.args.isEmpty }

    /// An emulator's name as Android Studio shows it when its config names none: its file name, "_" read as a space
    /// ("Pixel_10_Pro_Fold" -> "Pixel 10 Pro Fold").
    public static func avdName(_ id: String) -> String { id.replacingOccurrences(of: "_", with: " ") }

    /// A running process by the name a person knows it by: its app bundle's name ("Google Chrome" for
    /// `/Applications/Google Chrome.app/Contents/Frameworks/...Helper`), else its executable's ("zenserver").
    public static func processName(_ path: String) -> String {
        let parts = path.split(separator: "/")
        if let app = parts.first(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
        return parts.last.map(String.init) ?? path
    }

    // MARK: T135 - Unreal Engine versions

    /// The Epic Games Launcher's list of what it installed (engine versions and their plugins).
    public static func launcherInstalled(home: String) -> String {
        home + "/Library/Application Support/Epic/UnrealEngineLauncher/LauncherInstalled.dat"
    }

    public struct EngineInstall: Sendable, Equatable {
        /// The engine's folder ("/Users/Shared/Epic Games/UE_5.9").
        public var location: String
        /// The version a project's `EngineAssociation` names ("5.9").
        public var version: String
    }

    /// The engine versions in the Launcher's list: its entries named `UE_<version>`; its plugin entries (FabPlugin_5.8)
    /// share an engine's folder and are not engines. Empty when the file is not the Launcher's JSON.
    public static func engineInstalls(launcherJSON: Data) -> [EngineInstall] {
        guard let root = try? JSONSerialization.jsonObject(with: launcherJSON) as? [String: Any],
              let list = root["InstallationList"] as? [[String: Any]] else { return [] }
        return list.compactMap { e in
            guard let name = e["AppName"] as? String, name.hasPrefix("UE_"), let loc = e["InstallLocation"] as? String,
                  loc.hasPrefix("/"), !loc.hasSuffix("/") else { return nil }
            return EngineInstall(location: loc, version: String(name.dropFirst(3)))
        }
    }

    /// A file every engine version holds, the Launcher's own and a source build alike.
    public static let engineMarker = "Engine/Build/Build.version"  // not words: a path

    /// Whether a folder the Launcher's list names is an engine's own: it holds the engine's version file, it is reached by its
    /// own path, and it is no folder of the owner's as a whole. The list is a file any program can write: an entry naming
    /// ~/Documents was shown as an engine version and moved to the Trash whole (T196; the laptop's b2bcc1b9).
    /// - moved: where the owner's Documents and the like really are when a link in the home folder points elsewhere
    ///   (`OwnFolders.refusal`). - resolve: the path with its links followed. - holds: whether a file is there.
    public static func isEngineFolder(_ path: String, home: String, moved: [String], resolve: (String) -> String, holds: (String) -> Bool) -> Bool {
        guard OwnFolders.isPlain(path), path.split(separator: "/").count >= 3, path != home, !home.hasPrefix(path + "/"),
              !path.hasPrefix(home + "/") || OwnFolders.placeRefusal(path, home: home) == nil,
              !moved.contains(where: { path == $0 || $0.hasPrefix(path + "/") }) else { return false }
        return resolve(path) == path && holds(path + "/" + engineMarker)
    }

    /// The Launcher's list without every entry installed at `location` (the engine and its plugins), keeping every
    /// other entry and key as they were; nil when the file is not the Launcher's JSON. Without this the Launcher shows a
    /// removed engine as installed, and its Launch button fails.
    public static func launcherInstalled(_ launcherJSON: Data, without location: String) -> Data? {
        guard var root = try? JSONSerialization.jsonObject(with: launcherJSON) as? [String: Any],
              let list = root["InstallationList"] as? [[String: Any]] else { return nil }
        root["InstallationList"] = list.filter { ($0["InstallLocation"] as? String) != location }
        return try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    /// The engine version a `.uproject` names ("5.9"); nil for a source-built engine's id or an unreadable file.
    public static func engineAssociation(uproject: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: uproject) as? [String: Any],
              let v = root["EngineAssociation"] as? String, !v.isEmpty else { return nil }
        return v
    }

    /// Unreal writes a settings file as UTF-8, or as UTF-16 with its mark once it holds a letter outside ASCII: read as UTF-8 alone, a project under "Été" held no
    /// engine on the Mac (T242).
    public static func unrealText(_ data: Data) -> String {
        data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) ? String(data: data, encoding: .utf16) ?? "" : String(decoding: data, as: UTF8.self)
    }

    /// The projects an engine version's editor opened last, from its settings: `RecentlyOpenedProjectFiles=(ProjectName="<path>",…)`.
    /// - isPath: a whole path as this system writes one.
    public static func recentProjects(editorSettings: String, isPath: (String) -> Bool = { $0.hasPrefix("/") }) -> [String] {
        editorSettings.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.hasPrefix("RecentlyOpenedProjectFiles="), let from = line.range(of: "ProjectName=\""),  // not words: a settings file's keys
                  let to = line[from.upperBound...].firstIndex(of: "\"") else { return nil }
            let path = String(line[from.upperBound..<to])
            return isPath(path) && path.hasSuffix(".uproject") ? path : nil
        }
    }

    /// Unreal's own data folder for one engine version (`<unrealData>/5.9`): written each time that version runs, so
    /// its newest change dates the version's last use.
    public static func unrealVersionData(_ version: String, home: String) -> String { unrealData(home: home) + "/" + version }

    // MARK: T135 - developer tool caches

    /// One developer tool's cache: offered whole (its children go, the folder stays for the tool to refill).
    public struct DevCache: Sendable, Equatable {
        public var path: String
        /// The tool's name, a product's name and never a word to translate.
        public var tool: String
    }

    /// The tools that clone or hard-link their cache into every project: what deleting it gives back is less than its files hold.
    public static let sharingTools: Set<String> = ["uv", "pnpm"]

    /// The developer tool caches offered, measured on this Mac 2026-12-15 (Gradle 3.7 GB + 0.4 GB, uv 2.4 GB, SwiftPM
    /// 0.8 GB, Cargo 0.4 GB, Go 0.1 GB). Left out on purpose: Go's module cache (`~/go/pkg/mod`), whose files Go makes
    /// read-only so the emptied Trash would refuse them (`go clean -modcache` is the tool's way); Docker's
    /// `Data/vms`, which is the virtual machine's disk holding every image and container, not a cache; Rust's
    /// `~/.rustup/toolchains`, the compilers themselves.
    public static func devCacheRoots(home: String) -> [DevCache] {
        // not words: tool and product names
        [DevCache(path: home + "/.gradle/caches", tool: "Gradle"),
         DevCache(path: home + "/.gradle/wrapper/dists", tool: "Gradle"),
         DevCache(path: home + "/.cargo/registry", tool: "Cargo"),
         DevCache(path: home + "/.cargo/git", tool: "Cargo"),
         DevCache(path: home + "/Library/Caches/go-build", tool: "Go"),
         DevCache(path: home + "/.cache/uv", tool: "uv"),
         DevCache(path: home + "/Library/Caches/org.swift.swiftpm", tool: "SwiftPM"),
         DevCache(path: home + "/Library/Caches/node-gyp", tool: "node-gyp"),
         DevCache(path: home + "/Library/Caches/Yarn", tool: "Yarn"),
         DevCache(path: home + "/Library/pnpm/store", tool: "pnpm"),
         DevCache(path: home + "/Library/Caches/CocoaPods", tool: "CocoaPods")]
    }

    /// Where Gradle keeps what it needs for a moment. It writes a file of 70 KB there for each test process it starts and takes none away: 501,089 of them in four months,
    /// 36.9 GB (2026-12-25, T300). The folder goes as one thing, or half a million things would lie in the Trash; Gradle makes it again.
    public static func gradleTemp(home: String) -> String { home + "/.gradle/.tmp" }
    /// The name it goes to the Trash by: the Finder shows none that begins with a dot, and takes a Trash with nothing else in it for empty.
    public static func gradleTempInTrash(home: String) -> String { home + "/.gradle/gradle-temporary-files" }

    /// Where Android's emulator keeps what an emulator opened with `-read-only` changes, up to 2.5 GB in a file. It takes its files along as it closes; one that is killed leaves
    /// them: 66 files, 22 GB in two days, none held open (2026-12-27, T339). The place is named by the account, as the home folder is.
    public static func emulatorTemp(home: String) -> String { "/private/tmp/android-" + (home as NSString).lastPathComponent }

    // MARK: T310 - what simulators pile up

    public static func simulatorDevices(home: String) -> String { home + "/Library/Developer/CoreSimulator/Devices" }
    /// Where a simulator keeps pictures of its wallpapers and lock screens: 32.1 GB in 3 of 22 simulators (2026-12-25). Taken away while the simulator is shut down it is made anew
    /// within 90 s of its next start, one set of 167 MB on an iPhone and twice that on an iPhone Duo (tried on a clone, T309).
    public static let posterStore = "/data/Library/Application Support/PRBPosterExtensionDataStore"
    /// The folder of an app's own folders; a test runner's `tmp` in one of them had grown to 17.0 GB.
    public static let simulatorApps = "/data/Containers/Data/Application/"
    public static func isTestRunner(_ bundleID: String) -> Bool { bundleID.hasSuffix(".xctrunner") }  // not words: Xcode's name for one
    /// Smaller, the store is little more than what the next start makes again; and a runner's folder what one test run leaves.
    public static let posterStoreMinimumBytes: UInt64 = 500_000_000, testRunnerMinimumBytes: UInt64 = 100_000_000

    /// The simulator a leftover of these two kinds lies in, by its path alone: exactly its wallpaper store, or `tmp` of an app in it, or a thing right in that; nil for anything else.
    public static func simulator(ofLeftover path: String, home: String) -> String? {
        let base = simulatorDevices(home: home) + "/"
        guard path.hasPrefix(base), let udid = path.dropFirst(base.count).split(separator: "/").first.map(String.init), UUID(uuidString: udid) != nil else { return nil }
        let rest = String(path.dropFirst(base.count + udid.count))
        if rest == posterStore { return udid }
        guard rest.hasPrefix(simulatorApps) else { return nil }
        let parts = rest.dropFirst(simulatorApps.count).split(separator: "/", omittingEmptySubsequences: false)
        return (2...3).contains(parts.count) && UUID(uuidString: String(parts[0])) != nil && parts[1] == "tmp" && parts.last != "" ? udid : nil
    }

    // MARK: T135 - other apps' caches

    public static func libraryCaches(home: String) -> String { home + "/Library/Caches" }

    /// A folder in ~/Library/Caches smaller than this gets no row: 176 folders here, most of a few KB.
    public static let libraryCacheMinimumBytes: UInt64 = 10_000_000

    /// Apple's own cache folders without a `com.apple.` name, as found on this Mac (2026-12-15): the system's daemons
    /// fill them, and Steinra never touches the system's.
    static let appleCacheNames: Set<String> = ["Animoji", "CloudKit", "FamilyCircle", "familycircled", "GameKit",
                                               "GameStoreKit", "GeoServices", "PassKit", "askpermissiond", "PHTPhenotype",
                                               "GIPPseudonymousID", "TemporaryItems"]

    /// Whether a folder of ~/Library/Caches is Apple's (system) - never offered and never removable, whichever row names it.
    public static func isAppleCache(_ name: String) -> Bool { name.hasPrefix("com.apple.") || appleCacheNames.contains(name) }

    /// Whether the folder `name` of ~/Library/Caches gets a row of its own in `libraryCaches`: not Apple's, not Steinra's
    /// own, and not one another section already offers (pip, Homebrew, Blender, Unreal, the developer tools).
    public static func isOtherAppCache(_ name: String, home: String) -> Bool {
        let caches = libraryCaches(home: home) + "/"
        let elsewhere = (roots(home: home) + devCacheRoots(home: home).map(\.path)).filter { $0.hasPrefix(caches) }
            .map { String($0.dropFirst(caches.count).split(separator: "/").first ?? "") }
        return !name.isEmpty && !name.hasPrefix(".") && !isAppleCache(name) && !elsewhere.contains(name)
            && !name.hasPrefix(ThisApp.bundleID)
    }

    /// The JetBrains programs and Android Studio keep Local History, the old versions of the owner's own files, among their caches
    /// (`JetBrains/PyCharm2026.2/LocalHistory`): nothing makes it again, and the page says that nothing he made is lost (T206).
    public static let localHistory = "LocalHistory"  // not words: a folder's name

    /// Whether a process runs from something named after a cache folder: "Google" is held by /Applications/Google Chrome.app,
    /// "media" not by /usr/libexec/mediaanalysisd.
    public static func names(_ folder: String, in path: String) -> Bool {
        path.split(separator: "/").contains { $0 == folder || $0.hasPrefix(folder + " ") || $0.hasPrefix(folder + ".") }
    }

    /// Whether the app a process belongs to is one of a maker's product folders: `PyCharm2026.2` is /Applications/PyCharm.app's,
    /// `AndroidStudio2026.1.3` Android Studio's.
    public static func isProduct(_ folders: [String], of path: String) -> Bool {
        guard let app = path.split(separator: "/").first(where: { $0.hasSuffix(".app") })?.dropLast(4) else { return false }
        func plain(_ s: some StringProtocol) -> String { s.lowercased().filter { $0 != " " } }
        let name = plain(app)
        return folders.contains { f in
            let product = plain(f).reversed().drop { $0.isNumber || $0 == "." }
            return product.count >= 3 && String(product.reversed()) == name
        }
    }

    /// T134: Unreal's Zen store, the DerivedDataCache's newer home (18 GB on this Mac, 2026-12-15); `Zen/Install`, the
    /// server itself, stays.
    public static func unrealZen(home: String) -> String { home + "/Library/Application Support/Epic/UnrealEngine/Common/Zen/Data" }
    /// T134: the Epic Games Launcher's copies of the Fab and Marketplace packs it downloaded (16 GB here); a project
    /// keeps what was added to it, and the Launcher downloads a pack again when it is added once more.
    public static let epicVaultCache = "/Users/Shared/UnrealEngine/Launcher/VaultCache"

    /// T134 (owner 2026-12-15): rows a scan never ticks, whatever their dates say - Zen costs hours of shader rebuild,
    /// the vault a download.
    public static func untickAskedFirst(_ group: DiskGroup, home: String) -> DiskGroup {
        let asked = [unrealZen(home: home), epicVaultCache]
        var group = group
        for i in group.items.indices where asked.contains(group.items[i].target) { group.items[i].ticked = false }
        return group
    }

    /// T134: a row's target for a simulator runtime: the prefix keeps it apart from a simulator's UDID.
    public static let runtimePrefix = "runtime:"

    /// The folder holding Unreal's own data, one subfolder per engine version (`5.8`) beside `Common`.
    public static func unrealData(home: String) -> String { home + "/Library/Application Support/Epic/UnrealEngine" }

    /// The crash report folder of the engine version folder `path` lies under (`<unrealData>/<version>/Saved/Crashes`,
    /// T129), or nil. Read from the path itself: the version folders are not known without reading the disk.
    public static func unrealCrashes(of path: String, home: String) -> String? {
        let base = unrealData(home: home) + "/"
        guard path.hasPrefix(base), let version = path.dropFirst(base.count).split(separator: "/").first else { return nil }
        return base + version + "/Saved/Crashes"
    }

    /// The guard every path passes right before it is moved. A render folder is allowed only under ~/Desktop/Projects,
    /// only with its `FINISHED` file, and never the project folder itself (it must sit at least two levels below it).
    /// - holdsHistory: whether a folder is an IDE's or a maker's that has `localHistory` in it.
    public static func isRemovable(_ path: String, home: String, hasFinishedFile: (String) -> Bool,
                                   aiStores: AIModels.Stores? = nil, holdsHistory: (String) -> Bool = { _ in false },
                                   resolve: (String) -> String = { ($0 as NSString).resolvingSymlinksInPath }) -> Bool {
        // Only plain absolute paths: "root//" or "root/" would name the root itself once something normalises them.
        guard path.hasPrefix("/"), !path.contains("//"), !path.hasSuffix("/"),
              !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else { return false }
        let real = resolve(path)
        // As one thing, and never where a link leads.
        if [gradleTemp(home: home), gradleTempInTrash(home: home)].contains(path) { return real == resolve(home) + path.dropFirst(home.count) }
        // T339: a file right in the emulator's place, never the place itself, and never where a link leads. The path is followed without its "/private" here.
        let emulators = emulatorTemp(home: home) + "/"
        if path.hasPrefix(emulators) { return !path.dropFirst(emulators.count).contains("/") && [path, String(path.dropFirst("/private".count))].contains(real) }
        // T310: a simulator's leftover, never `tmp` itself, which its app expects to find; and never where a link leads.
        if simulator(ofLeftover: path, home: home) != nil { return !path.hasSuffix("/tmp") && real == resolve(home) + path.dropFirst(home.count) }
        // T135: ~/Library/Caches is a root for other apps' caches; Apple's folders in it, written as named or reached
        // through a link, never pass.
        let caches = libraryCaches(home: home) + "/"
        for p in [path, real] where p.hasPrefix(caches) {
            let parts = p.dropFirst(caches.count).split(separator: "/")
            if isAppleCache(String(parts.first ?? "")) || parts.contains(where: { $0 == localHistory }) || holdsHistory(p) { return false }
        }
        for root in roots(home: home, aiStores: aiStores) + [unrealCrashes(of: path, home: home)].compactMap({ $0 }) {
            // /Users/Shared is every account's: the vault there made a link would carry the Trash into the folder it names.
            if root.hasPrefix("/Users/Shared/"), resolve(root) != root { continue }
            let r = root + "/"
            if path.hasPrefix(r), path.count > r.count, real.hasPrefix(r) || real.hasPrefix(resolve(root) + "/") { return true }
        }
        let projects = home + "/Desktop/Projects/"
        if path.hasPrefix(projects), real.hasPrefix(projects) {
            // Both the written and the real path must sit two levels down: a link at Film/out pointing to the Game
            // project folder is two levels deep only as written.
            func depth(_ p: String) -> Int { p.dropFirst(projects.count).split(separator: "/").count }
            return depth(path) >= 2 && depth(real) >= 2 && hasFinishedFile(path)
        }
        return false
    }

    /// After an archive went to the Trash: its `Archives/<date>` folder, when nothing but `.DS_Store` is left in it
    /// (`left` lists what remains, `.DS_Store` already dropped). Xcode never removes these, so without this every
    /// cleanup left a row of empty date folders (owner 2026-11-14, T17). Any other parent, or one still holding
    /// something, → nil.
    public static func emptiedArchiveDay(of archive: String, home: String, left: [String]) -> String? {
        let day = (archive as NSString).deletingLastPathComponent
        let archives = home + "/Library/Developer/Xcode/Archives"
        guard (day as NSString).deletingLastPathComponent == archives, day.count > archives.count + 1,
              left.allSatisfy({ ($0 as NSString).lastPathComponent == ".DS_Store" }) else { return nil }
        return day
    }

    /// Emptying the Trash erases only its direct children — never ~/.Trash itself, never something reached through it.
    public static func isTrashChild(_ path: String, home: String) -> Bool {
        let trash = home + "/.Trash/"
        guard path.hasPrefix(trash), !path.contains("//"), !path.hasSuffix("/") else { return false }
        let name = path.dropFirst(trash.count)
        return !name.isEmpty && !name.contains("/") && name != "." && name != ".."
    }

    /// `tmutil deletelocalsnapshots` takes the date only in this shape; anything else never reaches a command line.
    public static func isSnapshotDate(_ s: String) -> Bool {
        let parts = s.split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.map(\.count) == [4, 2, 2, 6] && parts.allSatisfy { $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }
    }

    /// "models--Qwen--Qwen2.5-0.5B-Instruct" → "Qwen/Qwen2.5-0.5B-Instruct"; other cache entries → nil.
    public static func huggingFaceName(_ dir: String) -> String? {
        for prefix in ["models--", "datasets--", "spaces--"] where dir.hasPrefix(prefix) {
            return dir.dropFirst(prefix.count).replacingOccurrences(of: "--", with: "/")
        }
        return nil
    }

    /// The hub's shared store, `hub/blobs/<2 hex>/<sha256>` (marked by `.huggingface-shared-blobs`): newer
    /// huggingface_hub keeps each large file once there and links a model's `blobs/<sha>` and `snapshots/…` to it. Measured
    /// 2026-11-21: Qwen's folder held 11 MB and linked to its 988 MB weights there, so its row read 11 MB and moving
    /// it to the Trash left the 988 MB behind. Given each model folder's shared files (what its links resolve to),
    /// this returns the ones only that model links to — they go with it; one another model also links to stays,
    /// since taking it would break that model. Ollama's and Docker's blobs follow the same rule (T72).
    public static func ownShared(_ links: [String: Set<String>]) -> [String: [String]] {
        var users: [String: Int] = [:]
        for set in links.values { for f in set { users[f, default: 0] += 1 } }
        return links.mapValues { $0.filter { users[$0] == 1 }.sorted() }
    }

    /// The shared store's files no model links to any more, one group per file they belong to (the file, its `.refs`,
    /// its `.lock`), each sorted. They are left when a model folder went without its shared files — removed by hand, or by
    /// Steinra before T45 — and nothing lists them, so they sit there unseen (measured 2026-11-21: nine `.refs`/`.lock`
    /// pairs of TRELLIS models no longer downloaded). A group with a `.incomplete` file or any file changed in the last
    /// day is a download in progress and stays. `files` are the store's files (not its hidden marker); `changed` gives
    /// each one's last change.
    public static func huggingFaceUnused(_ files: [String], linked: Set<String>, changed: (String) -> Date?,
                                         now: Date) -> [[String]] {
        func base(_ f: String) -> String {
            for s in [".refs", ".lock", ".incomplete"] where f.hasSuffix(s) { return String(f.dropLast(s.count)) }
            return f
        }
        let groups = Dictionary(grouping: files.filter { !($0 as NSString).lastPathComponent.hasPrefix(".") }, by: base)
        return groups.filter { b, fs in
            !linked.contains(b) && !fs.contains { $0.hasSuffix(".incomplete") }
                && fs.allSatisfy { f in changed(f).map { now.timeIntervalSince($0) > 86_400 } ?? false }
        }
        .values.map { $0.sorted() }.sorted { $0[0] < $1[0] }
    }

    /// TRELLIS weights are what the owner's picture-to-3D pipeline runs on; downloading them again takes long.
    public static func huggingFaceWarning(_ name: String) -> DiskWarning? {
        name.localizedCaseInsensitiveContains("trellis") ? .pictureTo3D : nil
    }

    /// "Turquoise-aftmaatipfbbzrbjbdiahsafdszy" → "Turquoise": Xcode adds a dash and 28 lowercase letters to each
    /// project's folder. Shared folders (ModuleCache.noindex …) have no hash and keep their name.
    public static func derivedDataName(_ dir: String) -> String {
        guard let dash = dir.lastIndex(of: "-") else { return dir }
        let hash = dir[dir.index(after: dash)...]
        guard hash.count == 28, hash.allSatisfy({ $0 >= "a" && $0 <= "z" }), dash > dir.startIndex else { return dir }
        return String(dir[..<dash])
    }

    /// `tmutil listlocalsnapshots /` lines: "com.apple.TimeMachine.2026-11-12-010203.local" → its date "2026-11-12-010203".
    public static func snapshotDates(_ text: String) -> [String] {
        text.split(separator: "\n").compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("com.apple.TimeMachine."), t.hasSuffix(".local") else { return nil }
            let date = t.dropFirst("com.apple.TimeMachine.".count).dropLast(".local".count)
            return isSnapshotDate(String(date)) ? String(date) : nil
        }
    }

    public struct Simulator: Sendable, Equatable {
        public var udid: String
        /// "com.apple.CoreSimulator.SimRuntime.iOS-27-2", as the runtime list names it too.
        public var runtimeID = ""
        public var name: String
        public var runtime: String
        public var available: Bool
        public var dataPath: String
        public var lastBooted: String?
        public var booted: Bool = false
    }

    /// The runtimes `xcrun simctl runtime list -j` knows, whatever their state; nil when it is not that list.
    public static func runtimeIDs(json: Data) -> Set<String>? {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: [String: Any]] else { return nil }
        return Set(root.values.compactMap { $0["runtimeIdentifier"] as? String })
    }

    /// simctl's word for what a simulator does: one that starts or shuts down writes to its folder like one that runs, and counted as shut down (T310).
    static func isAtWork(_ state: String) -> Bool { ["Booted", "Booting", "Shutting Down"].contains(state) }  // not words: simctl's own

    /// `xcrun simctl list devices -j`; nil when it is not that list, which is not the same as no simulator.
    public static func simulators(json: Data) -> [Simulator]? {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let devices = root["devices"] as? [String: [[String: Any]]] else { return nil }
        return devices.flatMap { runtime, list in
            list.compactMap { d in
                guard let udid = d["udid"] as? String, UUID(uuidString: udid) != nil else { return nil }
                let rt = runtimeName(runtime)
                return Simulator(udid: udid, runtimeID: runtime, name: d["name"] as? String ?? "?", runtime: rt,
                                 available: d["isAvailable"] as? Bool ?? false, dataPath: d["dataPath"] as? String ?? "",
                                 lastBooted: d["lastBootedAt"] as? String, booted: (d["state"] as? String).map(isAtWork) ?? false)
            }
        }
        .sorted { ($0.runtime, $0.name) < ($1.runtime, $1.name) }
    }

    public struct SimRuntime: Sendable, Equatable {
        public var id: String
        /// "iOS 26.5", as `runtimeName` writes it.
        public var name: String
        public var bytes: UInt64?
        public var lastUsed: Date?
        /// `state` "Unusable": macOS cannot open it, so no simulator starts on it.
        public var isBroken = false
    }

    /// T134: the runtimes `xcrun simctl runtime list -j` calls deletable and ready, older than the newest version of
    /// their own platform — the newest is what Xcode builds and runs on, so it is never offered. T197: a broken copy too,
    /// whatever its version, while a working copy of the same build stands beside it (a second watchOS 27.0 24R362,
    /// "Cryptex Mount Preferred", held 3.8 GB unlisted, 2026-12-22). Only "Unusable" is broken: a runtime being downloaded
    /// or verified is not "Ready" either. The newest version is counted from the working copies.
    public static func oldRuntimes(json: Data) -> [SimRuntime] {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: [String: Any]] else { return [] }
        struct Seen { var runtime: SimRuntime; var platform: String; var version: [Int]; var build: String? }
        let dates = ISO8601DateFormatter()
        let seen: [Seen] = root.values.compactMap { r in
            let state = r["state"] as? String
            guard r["deletable"] as? Bool == true, state == "Ready" || state == "Unusable",
                  let id = r["identifier"] as? String, UUID(uuidString: id) != nil,
                  let rid = r["runtimeIdentifier"] as? String, let platform = r["platformIdentifier"] as? String,
                  let version = r["version"] as? String else { return nil }
            let numbers = version.split(separator: ".").compactMap { Int($0) }
            let size = (r["sizeBytes"] as? NSNumber)?.uint64Value
            return Seen(runtime: SimRuntime(id: id, name: runtimeName(rid), bytes: size,
                                            lastUsed: (r["lastUsedAt"] as? String).flatMap(dates.date(from:)),
                                            isBroken: state == "Unusable"),
                        platform: platform, version: numbers, build: r["build"] as? String)
        }
        let working = seen.filter { !$0.runtime.isBroken }
        let newest = Dictionary(working.map { ($0.platform, $0.version) }, uniquingKeysWith: { $0.lexicographicallyPrecedes($1) ? $1 : $0 })
        return seen.filter { s in
            if s.runtime.isBroken, let build = s.build, working.contains(where: { $0.platform == s.platform && $0.build == build }) { return true }
            return s.version.lexicographicallyPrecedes(newest[s.platform] ?? [])
        }
        .map(\.runtime).sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-18-2" → "iOS 18.2"; one device's own ("iOS-27-2-iPhone19-4") names it as
    /// Apple writes a model, "iOS 27.2 (iPhone19,4)" (it read "iOS 27.2.iPhone19.4", T197).
    static func runtimeName(_ id: String) -> String {
        let parts = (id.split(separator: ".").last.map(String.init) ?? id).split(separator: "-")
        guard let os = parts.first else { return id }
        let version = parts.dropFirst().prefix { $0.allSatisfy(\.isNumber) }
        let device = parts.dropFirst(1 + version.count)
        return String(os) + (version.isEmpty ? "" : " " + version.joined(separator: "."))
            + (device.isEmpty ? "" : " (" + device.joined(separator: ",") + ")")
    }

    /// The ticks after a category is scanned again (Scan again, or the rescan after a removal). A row seen before keeps the
    /// owner's own tick or untick; only a new one takes the scan's. Re-ticking by default put a DerivedData folder the owner had
    /// unticked back into the next "Clean up selected". A tick the scan itself had set goes when the scan would not set it any
    /// more (the row is in use now, or its use unknown), and the Trash keeps its tick only while it holds the very same things:
    /// after a clean-up it holds what was just moved, and the next press erased that for good (T206).
    /// - before: the category as it was last read; one that could not be read since says nothing about his ticks.
    public static func ticks(_ ticked: Set<String>, rescanned g: DiskGroup, before: DiskGroup?) -> Set<String> {
        guard !g.saysNothing else { return ticked }
        let old = Dictionary((before?.items ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out = ticked.subtracting(old.keys)
        for i in g.items {
            guard let was = old[i.id] else { if i.ticked { out.insert(i.id) }; continue }
            let changed = i.category == .trash && (was.paths != i.paths || was.numbers != i.numbers)
            if ticked.contains(i.id), !changed, i.ticked || !was.ticked { out.insert(i.id) }
        }
        return out
    }
}

/// One category's scan result. `note` says why it is empty or what to know before ticking (Xcode open, Trash hidden).
public struct DiskGroup: Sendable, Equatable {
    public var category: DiskCategory
    public var items: [DiskItem]
    public var note: DiskNote?
    public init(category: DiskCategory, items: [DiskItem], note: DiskNote? = nil) {
        self.category = category; self.items = items; self.note = note
    }
    /// The category could not be read at all: its rows are unknown, not gone.
    public var saysNothing: Bool { items.isEmpty && note?.unread == true }
    /// nil when any item's size is unknown (snapshots), or the category could not be read (a private Trash, simctl or
    /// tmutil silent), so a total never pretends to be complete. An unread category once summed to 0: its section said
    /// "Zero KB" and the weekly scan record held 0, so the next readable scan showed the Trash "grown" by all it held.
    public var bytes: UInt64? {
        if note?.unread == true { return nil }
        return items.reduce(Optional<UInt64>(0)) { acc, i in acc.flatMap { a in i.bytes.map { a + $0 } } }
    }
}
