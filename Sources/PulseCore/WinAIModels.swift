import Foundation

/// The local AI models on Windows (T103, the Mac's T72 140da8a): Ollama, Docker, LM Studio, GPT4All and Whisper keep
/// the same stores here in Windows' places, so the shared `AIModels` rules decide what a row is - two tags of one
/// model are one row, a blob another model names stays - and this file adds only what Windows changes: the places,
/// the path form, case-blind names and which process means Docker is running. It reads nothing and moves nothing.
public enum WinAIModels {
    /// `home` is `%USERPROFILE%`, `local` `%LOCALAPPDATA%`, without a trailing backslash (`DiskFolders.Places`).
    public static func ollama(home: String) -> String { home + "\\.ollama\\models" }
    /// Docker Desktop's model store; on the laptop 2026-12-05 it held `models.json` with `"models": []`.
    public static func docker(home: String) -> String { home + "\\.docker\\models" }
    /// LM Studio 0.3 and later, then the older place it used.
    public static func lmStudio(home: String) -> [String] { [home + "\\.lmstudio\\models", home + "\\.cache\\lm-studio\\models"] }
    public static func gpt4All(local: String) -> String { local + "\\nomic.ai\\GPT4All" }
    public static func whisper(home: String) -> String { home + "\\.cache\\whisper" }
    /// Ollama for Windows writes its server logs (server.log, server-1.log …) here, not under `.ollama` as on the Mac.
    public static func ollamaLogs(local: String) -> String { local + "\\Ollama" }

    /// Where Ollama and LM Studio keep models on this PC (T109): the defaults first, then each folder the owner moved
    /// a store to (`OLLAMA_MODELS`, Ollama's logged settings, LM Studio's home pointer and My Models folder). Before
    /// T109 a moved store was not listed at all.
    public struct Stores: Sendable, Equatable {
        public var ollama: [String]
        public var lmStudio: [String]
        public init(ollama: [String], lmStudio: [String]) { self.ollama = ollama; self.lmStudio = lmStudio }

        public static func defaults(home: String) -> Stores {
            Stores(ollama: [WinAIModels.ollama(home: home)], lmStudio: WinAIModels.lmStudio(home: home))
        }

        /// Whether `store` is one the owner moved, not a default: its rows name the folder.
        public func isMoved(_ store: String, home: String) -> Bool {
            let d = Stores.defaults(home: home)
            return !(d.ollama + d.lmStudio).contains { $0.lowercased() == store.lowercased() }
        }
    }

    /// The stores from what the probe read; each moved folder in its plain form, and only one the cleanup may treat
    /// as a store: a plain drive path, never a drive's root, `home`, `local` or a folder holding either - its model
    /// rows' files would sit beside the owner's own. The rest is dropped, so a typo never widens what may move.
    public static func stores(local: String, home: String, ollama moved: [String], lmStudio movedLM: [String]) -> Stores {
        var s = Stores.defaults(home: home)
        func accepted(_ raw: String) -> String? {
            var p = raw.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                .replacingOccurrences(of: "/", with: "\\")
            while p.hasSuffix("\\"), p.count > 3 { p.removeLast() }
            guard WinDiskRules.isPlainPath(p) else { return nil }
            for kept in [home, local] where kept.lowercased() == p.lowercased() || WinDiskRules.relative(kept, to: p) != nil {
                return nil
            }
            return p
        }
        func add(_ list: inout [String], _ raws: [String]) {
            for p in raws.compactMap(accepted) where !list.contains(where: { $0.lowercased() == p.lowercased() }) { list.append(p) }
        }
        add(&s.ollama, moved)
        add(&s.lmStudio, movedLM)
        return s
    }

    /// The folders whose children the cleanup may move (`WinDiskRules.roots`), as the Mac's `AIModels.roots`: never
    /// Docker's models.json (rewritten, not moved) and never a store folder itself.
    public static func roots(local: String, home: String, stores: Stores? = nil) -> [String] {
        let s = stores ?? .defaults(home: home), d = docker(home: home)
        return s.ollama.flatMap { [$0 + "\\blobs", $0 + "\\manifests"] } + [d + "\\blobs", d + "\\manifests", d + "\\bundles"]
            + s.lmStudio + [gpt4All(local: local), whisper(home: home)]
    }

    /// The shared rules join paths with "/"; a Windows name can never hold one, so each is a separator.
    static func windowsForm(_ m: AIModels.Model) -> AIModels.Model {
        func w(_ p: String) -> String { p.replacingOccurrences(of: "/", with: "\\") }
        return AIModels.Model(app: m.app, name: m.name, target: w(m.target), files: m.files.map(w), paths: m.paths.map(w))
    }

    /// Ollama's rows from its manifests, keyed by their place under `manifests` with "/" between the parts
    /// (`registry.ollama.ai/library/gemma4/26b`), as the shared rule names them.
    public static func ollamaModels(home: String, manifests: [String: Data]) -> [AIModels.Model] {
        ollamaModels(store: ollama(home: home), manifests: manifests)
    }

    /// The same for any Ollama store, moved ones too (T109).
    public static func ollamaModels(store: String, manifests: [String: Data]) -> [AIModels.Model] {
        AIModels.ollamaModels(root: store, manifests: manifests).map(windowsForm)
    }

    /// A row of a moved store names its folder, so a model left in the old store and pulled again in the new one is
    /// two rows the owner can tell apart.
    public static func named(_ m: AIModels.Model, store: String, stores: Stores, home: String) -> AIModels.Model {
        guard stores.isMoved(store, home: home) else { return m }
        var out = m
        out.name += " (" + store + ")"
        return out
    }

    /// Docker's rows from models.json; `bundleExists` gets the Windows path of an unpacked copy.
    public static func dockerModels(home: String, index: [AIModels.DockerEntry],
                                    bundleExists: (String) -> Bool) -> [AIModels.Model] {
        AIModels.dockerModels(root: docker(home: home), index: index) { bundleExists(windowsForm($0)) }.map(windowsForm)
    }

    private static func windowsForm(_ path: String) -> String { path.replacingOccurrences(of: "/", with: "\\") }

    /// The programs whose running means Docker owns models.json: the Desktop app and its back end, by plain name.
    static let dockerPrograms: Set<String> = ["docker desktop", "com.docker.backend"]  // not words: executable names

    /// The plain name of an executable path, as `WinProgram.plainName`: "C:\…\Docker Desktop.exe" → "docker desktop".
    static func plainName(_ path: String) -> String {
        let name = String(path.split(separator: "\\").last ?? "").lowercased()
        return name.hasSuffix(".exe") ? String(name.dropLast(4)) : name
    }

    /// Whether a process is the app of a store that loads a model into itself, by no argument (LM Studio, GPT4All, whose program is
    /// `gpt4all\bin\chat.exe`), or owns the index that removing rewrites (Docker Desktop and models.json).
    static func isOwnApp(_ app: AIModelApp, _ path: String) -> Bool {
        switch app {
        case .docker: dockerPrograms.contains(plainName(path))
        case .lmStudio: plainName(path) == "lm studio"  // not words: an executable's name
        case .gpt4All: plainName(path) == "gpt4all" || (plainName(path) == "chat" && path.lowercased().contains("\\gpt4all\\"))  // not words: executables' names
        default: false
        }
    }

    /// Who holds a model now, by its app's name; nil when nothing does. A process whose arguments name one of its
    /// files (Ollama starts its runner with `--model <blob>`), compared without case as Windows names are, or its own app
    /// running at all (`isOwnApp`).
    public static func holder(_ m: AIModels.Model, processes: [AIModels.RunningCommand]) -> String? {
        if processes.contains(where: { isOwnApp(m.app, $0.path) }) { return m.app.name }
        let files = Set((m.files + m.paths).map { $0.lowercased() })
        return processes.contains { p in p.args.contains { files.contains($0.lowercased()) } } ? m.app.name : nil
    }

    /// Which app's store a removable path is in, without case; nil outside every store.
    public static func app(of path: String, local: String, home: String, stores: Stores? = nil) -> AIModelApp? {
        func under(_ root: String) -> Bool { WinDiskRules.relative(path, to: root) != nil }
        let s = stores ?? .defaults(home: home)
        if s.ollama.contains(where: under) { return .ollama }
        if under(docker(home: home)) { return .docker }
        if s.lmStudio.contains(where: under) { return .lmStudio }
        if under(gpt4All(local: local)) { return .gpt4All }
        if under(whisper(home: home)) { return .whisper }
        return nil
    }

    /// A Docker row's model id from its manifest path (a row's first path); nil for any other path.
    public static func dockerID(manifest: String, home: String) -> String? {
        guard let hex = WinDiskRules.relative(manifest, to: docker(home: home) + "\\manifests\\sha256") else { return nil }
        let id = "sha256:" + hex.lowercased()
        return AIModels.digestHex(id) != nil ? id : nil
    }

    /// One model as the page's row: "Ollama · gemma4:26b", what removing it moves, its size (nil = not measured) and
    /// whether it is in use - held now, else, for Ollama only, the last load its server log names (`loads`, by blob
    /// hex). The other apps keep no record of a load and a file's dates do not say it (the Mac's T72 measurement;
    /// NTFS updates last-access lazily or not at all), so their use stays unknown, never "not used". Never ticked: a
    /// model is a long download to get back (`WinDiskCategory.tickedByDefault`).
    public static func item(_ m: AIModels.Model, bytes: UInt64?, loads: [String: Date],
                            processes: [AIModels.RunningCommand], now: Date) -> WinDiskItem {
        let logged = m.app == .ollama ? m.files.compactMap { f -> Date? in
            let name = String(f.split(separator: "\\").last ?? "")
            return name.hasPrefix("sha256-") ? loads[String(name.dropFirst("sha256-".count))] : nil
        }.max() : nil
        let fact = holder(m, processes: processes).map(DiskUseFact.running) ?? logged.map(DiskUseFact.loaded)
        let use = DiskUse(fact, now: now)
        return WinDiskItem(category: .aiModels, label: .plain(m.app.name + " · " + m.name), paths: m.paths, bytes: bytes,
                           ticked: WinDiskRules.ticked(.aiModels, use: use), use: use)
    }

    /// Whether a row still says whose its files are, asked of the stores as they are now: `ollama cp gemma4:26b mine` after the scan
    /// makes a second model of the same weights, and removing the first took them away from it (T211, the Mac's T206). A store
    /// that cannot be read may name them too (`unread`). More weights are its own by now when the other model that used them has
    /// just gone with it: of two ticked ones the second was refused (T213). One more manifest in its row is a copy, which uses them all.
    public static func isStillWhole(paths: [String], now models: [AIModels.Model], unread: Bool) -> Bool {
        let mine = Set(paths)
        func manifests(_ paths: some Sequence<String>) -> Set<String> { Set(paths.filter { $0.lowercased().contains("\\manifests\\") }) }
        if let row = models.first(where: { $0.paths.first == paths.first }) { return mine.isSubset(of: row.paths) && manifests(mine) == manifests(row.paths) }
        return !unread && !models.contains { !mine.isDisjoint(with: $0.files + $0.paths) }
    }

    /// What must happen before a model's files go, checked right before the move (the Mac's `releaseModel`): refused
    /// while its app holds it; a Docker model first taken out of models.json (`index`, its contents now), as Docker's
    /// own delete does, so Docker never lists a model whose files are in the Recycle Bin. `newIndex` is what to write;
    /// nil when there is nothing to rewrite (not Docker, or the index no longer holds it). `processes` nil = Windows gave
    /// no process list (T108): who holds the model is unknown, so it stays (T113).
    public static func release(paths: [String], local: String, home: String, stores: Stores? = nil,
                               processes: [AIModels.RunningCommand]?, index: Data?) -> (problem: DiskProblem?, newIndex: Data?) {
        guard let first = paths.first, let app = app(of: first, local: local, home: home, stores: stores) else {
            return (.outsideTheSafeFolders(paths.first ?? ""), nil)
        }
        guard let processes else { return (.refused(.held(WinPieceHold(restartDeletes: 0, openIn: [], openUnread: true))), nil) }
        let model = AIModels.Model(app: app, name: "", target: first, files: [], paths: paths)
        if let who = holder(model, processes: processes) { return (.refused(.appRunning(who)), nil) }
        guard let id = dockerID(manifest: first, home: home), let index else { return (nil, nil) }
        return (nil, AIModels.dockerIndex(index, without: id))
    }
}
