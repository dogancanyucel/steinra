import Foundation

/// T72 (owner 2026-11-22: "I want to see all the local models, add Ollama, Docker and the like"): the AI models other
/// apps downloaded, one row per model. Before this the disk cleanup knew only the Hugging Face hub, so the 28 GB of
/// Ollama models on the owner's Mac were never shown. This file reads the stores' own index files as data; it touches
/// nothing. Hugging Face keeps its own category (`DiskCategory.huggingFace`).
public enum AIModelApp: String, Sendable, CaseIterable {
    case ollama, docker, lmStudio, gpt4All, whisper

    /// The app's own name, never translated.
    public var name: String {
        switch self {
        case .ollama: "Ollama"
        case .docker: "Docker"
        case .lmStudio: "LM Studio" // not words: the app's own name
        case .gpt4All: "GPT4All"
        case .whisper: "Whisper"
        }
    }
}

public enum AIModels {
    /// Where each app keeps its models by default. Ollama and Docker hold an index (manifests, models.json) and a shared
    /// blob store; LM Studio one folder per model (`<publisher>/<model>`); GPT4All and Whisper one file per model.
    public static func ollama(home: String) -> String { home + "/.ollama/models" }
    public static func docker(home: String) -> String { home + "/.docker/models" }
    /// LM Studio 0.3 and later, then the older place it used.
    public static func lmStudio(home: String) -> [String] { [home + "/.lmstudio/models", home + "/.cache/lm-studio/models"] }
    public static func gpt4All(home: String) -> String { home + "/Library/Application Support/nomic.ai/GPT4All" }
    public static func whisper(home: String) -> String { home + "/.cache/whisper" }

    /// The folders whose children the cleanup may move (`DiskRules.roots`): never an index file (Ollama has none;
    /// Docker's models.json is rewritten, not moved) and never a store folder itself. `stores`: the ones read this
    /// time, moved ones included (T124); nil = the defaults.
    public static func roots(home: String, stores: Stores? = nil) -> [String] {
        let s = stores ?? .defaults(home: home), d = docker(home: home)
        return s.ollama.flatMap { [$0 + "/blobs", $0 + "/manifests"] } + [d + "/blobs", d + "/manifests", d + "/bundles"]
            + s.lmStudio + [gpt4All(home: home), whisper(home: home)]
    }

    /// Where Ollama and LM Studio keep models on this Mac (T124, the laptop's T109): the defaults first, then each folder
    /// the owner moved a store to (`OLLAMA_MODELS`, Ollama's logged settings, LM Studio's home pointer and My Models
    /// folder). Before, a moved store was not listed at all.
    public struct Stores: Sendable, Equatable {
        public var ollama: [String]
        public var lmStudio: [String]
        public init(ollama: [String], lmStudio: [String]) { self.ollama = ollama; self.lmStudio = lmStudio }

        public static func defaults(home: String) -> Stores {
            Stores(ollama: [AIModels.ollama(home: home)], lmStudio: AIModels.lmStudio(home: home))
        }

        /// Whether `store` is one the owner moved, not a default: its rows name the folder.
        public func isMoved(_ store: String, home: String) -> Bool {
            let d = Stores.defaults(home: home)
            return !(d.ollama + d.lmStudio).contains(store)
        }
    }

    /// The stores from what the probe read; each moved folder in its plain form, and only one the cleanup may treat as
    /// a store: a plain absolute path, never "/", a volume's root, the home or a folder holding it - its model rows'
    /// files would sit beside the owner's own. The rest is dropped, so a typo never widens what may move.
    public static func stores(home: String, ollama moved: [String], lmStudio movedLM: [String]) -> Stores {
        var s = Stores.defaults(home: home)
        func accepted(_ raw: String) -> String? {
            var p = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            while p.hasSuffix("/"), p.count > 1 { p.removeLast() }
            let parts = p.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
            guard p.hasPrefix("/"), !p.contains("//"), !parts.contains(where: { $0 == "." || $0 == ".." || $0.isEmpty }),
                  !(parts.count == 2 && parts.first == "Volumes"),
                  p != home, !home.hasPrefix(p + "/") else { return nil }
            return p
        }
        func add(_ list: inout [String], _ raws: [String]) {
            for p in raws.compactMap(accepted) where !list.contains(p) { list.append(p) }
        }
        add(&s.ollama, moved)
        add(&s.lmStudio, movedLM)
        return s
    }

    /// A row of a moved store names its folder, so a model left in the old store and pulled again in the new one is two
    /// rows the owner can tell apart.
    public static func named(_ m: Model, store: String, stores: Stores, home: String) -> Model {
        guard stores.isMoved(store, home: home) else { return m }
        var out = m
        out.name += " (" + store + ")"
        return out
    }

    /// One model as a row will show it.
    public struct Model: Sendable, Equatable {
        public var app: AIModelApp
        /// "gemma4:26b", or several tags of the same weights joined ("gemma4:26b, gemma4:latest").
        public var name: String
        /// The row's id: Ollama's first manifest, Docker's manifest, the model's folder or file.
        public var target: String
        /// Every file it is made of, shared ones too: what tells whether it is loaded and when it was last read.
        public var files: [String]
        /// What removing it moves to the Trash: its own index entries and the files no other model uses.
        public var paths: [String]
        public init(app: AIModelApp, name: String, target: String, files: [String], paths: [String]) {
            self.app = app; self.name = name; self.target = target; self.files = files; self.paths = paths
        }
    }

    // MARK: Ollama

    /// A manifest's place under `manifests/` → the name `ollama list` shows: "registry.ollama.ai/library/gemma4/26b" →
    /// "gemma4:26b", a user's model "registry.ollama.ai/me/tool/latest" → "me/tool:latest", another registry keeps its
    /// host. Anything not host/namespace/model/tag → nil.
    public static func ollamaName(_ relative: String) -> String? {
        let p = relative.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 4, !p.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        let base = p[0] != "registry.ollama.ai" ? p[0] + "/" + p[1] + "/" + p[2] : p[1] == "library" ? p[2] : p[1] + "/" + p[2]
        return base + ":" + p[3]
    }

    /// What a manifest names: the config and every layer's digest, and the weights layer's (the one Ollama loads).
    /// A manifest with no layers is a cloud model ("gpt-oss:120b-cloud", measured 2026-11-22: a 307-byte config and no
    /// weights): no row, but its config still counts as used (`ollamaModels`). nil for a file that is not a manifest.
    public static func ollamaManifest(_ data: Data) -> (digests: [String], weights: String?, cloud: Bool)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let layers = root["layers"] as? [[String: Any]] else { return nil }
        let config = (root["config"] as? [String: Any])?["digest"] as? String
        let digests = ([config] + layers.map { $0["digest"] as? String }).compactMap { $0 }.filter { digestHex($0) != nil }
        let weights = layers.first { ($0["mediaType"] as? String)?.hasSuffix(".model") == true }?["digest"] as? String
        return (digests, weights.flatMap { digestHex($0) != nil ? $0 : nil }, layers.isEmpty)
    }

    /// "sha256:<64 hex>" → the hex; anything else nil, so a digest never becomes a path with a "/" or "..".
    public static func digestHex(_ digest: String) -> String? {
        guard digest.hasPrefix("sha256:") else { return nil }
        let hex = digest.dropFirst(7)
        return hex.count == 64 && hex.allSatisfy(\.isHexDigit) ? String(hex) : nil
    }

    /// Ollama's models from its manifests (`relative` path under manifests/ → file contents): one row per set of
    /// weights, so two tags of one model are one row and removing it never leaves the weights to the other tag. A row's
    /// paths are its manifests and the blobs no other row names; a blob two models share (a licence) stays until the
    /// last of them goes, and so does one a cloud model's manifest names. Blobs are `blobs/sha256-<hex>`.
    public static func ollamaModels(root: String, manifests: [String: Data]) -> [Model] {
        var groups: [String: [(rel: String, digests: [String])]] = [:]
        var cloud: [String: Set<String>] = [:]
        func blob(_ d: String) -> String { root + "/blobs/sha256-" + digestHex(d)! }
        for (rel, data) in manifests {
            guard ollamaName(rel) != nil, let m = ollamaManifest(data) else { continue }
            if m.cloud { cloud["cloud:" + rel] = Set(m.digests.map(blob)); continue }
            groups[m.weights ?? rel, default: []].append((rel, m.digests))
        }
        let files = groups.mapValues { g in Set(g.flatMap(\.digests).map(blob)) }
        let own = DiskRules.ownShared(files.merging(cloud) { a, _ in a })
        return groups.map { key, g in
            let rels = g.map(\.rel).sorted()
            return Model(app: .ollama, name: rels.compactMap(ollamaName).joined(separator: ", "),
                         target: root + "/manifests/" + rels[0], files: files[key]!.sorted(),
                         paths: rels.map { root + "/manifests/" + $0 } + (own[key] ?? []))
        }
        .sorted { $0.name < $1.name }
    }

    /// When Ollama last loaded each blob, from its server logs (`~/.ollama/logs/server*.log`): every line carrying a
    /// `time=` and a blob's name (`sha256-<hex>`) — "using llama-server for model … model=…/sha256-…" and the older
    /// "starting llama server … --model …/sha256-…" alike. The file dates cannot say it: macOS moves a file's last-read
    /// date only on the first read after it was written (measured 2026-11-22: gemma4:26b loaded Nov 10 still read
    /// Sep 27), so a model in daily use would look unused. A blob no kept log names is not in the result.
    public static func ollamaLoads(_ log: String) -> [String: Date] {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var out: [String: Date] = [:]
        for line in log.split(separator: "\n") where line.hasPrefix("time=") && line.contains("sha256-") {
            guard let date = iso.date(from: String(line.dropFirst(5).prefix { $0 != " " })) else { continue }
            var rest = line[...]
            while let r = rest.range(of: "sha256-") {
                let hex = rest[r.upperBound...].prefix { $0.isHexDigit }
                if hex.count == 64, date > out[String(hex)] ?? .distantPast { out[String(hex)] = date }
                rest = rest[r.upperBound...]
            }
        }
        return out
    }

    // MARK: Docker Model Runner

    /// One entry of Docker's models.json (docker/model-distribution, internal/store/index.go: `id`, `tags`, `files`).
    public struct DockerEntry: Sendable, Equatable {
        public var id: String, tags: [String], files: [String]
    }

    /// nil when it is not that shape, so nothing is listed rather than a guess.
    public static func dockerIndex(_ data: Data) -> [DockerEntry]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["models"] as? [[String: Any]] else { return nil }
        return list.compactMap { e in
            guard let id = e["id"] as? String, digestHex(id) != nil else { return nil }
            return DockerEntry(id: id, tags: e["tags"] as? [String] ?? [], files: e["files"] as? [String] ?? [])
        }
    }

    /// models.json with one model taken out, every other entry and key as it was; nil when the file is not an index
    /// or does not hold that model. Docker's own delete does the same (store.go `Delete`): without it Docker would list
    /// a model whose files are in the Trash.
    public static func dockerIndex(_ data: Data, without id: String) -> Data? {
        guard var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["models"] as? [[String: Any]] else { return nil }
        let kept = list.filter { $0["id"] as? String != id }
        guard kept.count < list.count else { return nil }
        root["models"] = kept
        return try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    /// Docker's models: files are `blobs/sha256/<hex>`, the manifest `manifests/sha256/<hex of id>`, and an unpacked
    /// copy, when Docker made one, `bundles/sha256/<hex of id>` (`bundleExists`). A blob another entry lists stays, as in
    /// Docker's own delete.
    public static func dockerModels(root: String, index: [DockerEntry], bundleExists: (String) -> Bool) -> [Model] {
        func blob(_ d: String) -> String? { digestHex(d).map { root + "/blobs/sha256/" + $0 } }
        let files = Dictionary(index.map { ($0.id, Set($0.files.compactMap(blob))) }, uniquingKeysWith: { a, b in a.union(b) })
        let own = DiskRules.ownShared(files)
        return index.map { e in
            let hex = digestHex(e.id)!
            let manifest = root + "/manifests/sha256/" + hex, bundle = root + "/bundles/sha256/" + hex
            return Model(app: .docker, name: e.tags.isEmpty ? String(hex.prefix(12)) : e.tags.joined(separator: ", "),
                         target: manifest, files: files[e.id]!.sorted(),
                         paths: [manifest] + (bundleExists(bundle) ? [bundle] : []) + (own[e.id] ?? []))
        }
        .sorted { $0.name < $1.name }
    }

    /// A Docker row's model id back from its manifest path; nil for any other path.
    public static func dockerID(manifest: String, home: String) -> String? {
        let prefix = docker(home: home) + "/manifests/sha256/"
        guard manifest.hasPrefix(prefix) else { return nil }
        let id = "sha256:" + manifest.dropFirst(prefix.count)
        return digestHex(id) != nil ? id : nil
    }

    // MARK: the folder and file stores

    /// The model files GPT4All and Whisper keep at the top of their folders; anything else there (settings, chats) is
    /// not a model.
    public static func isModelFile(_ name: String, app: AIModelApp) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        switch app {
        case .gpt4All: return ext == "gguf" || ext == "bin"
        case .whisper: return ext == "pt"
        default: return false
        }
    }

    // MARK: moved stores (T109)

    /// Every models folder Ollama's server logged at a start, oldest first, each once. The server writes its settings
    /// on every start (`server config env="map[… OLLAMA_MODELS:<folder> OLLAMA_NOHISTORY:false …]"`, measured in
    /// ollama/ollama issue 8892, Windows 0.5.7) with the folder it really used - `OLLAMA_MODELS` from any source, or
    /// the default - so a store moved by a variable Steinra cannot see (set for the server alone) is found too, and an
    /// older one it left behind stays listed while the kept logs name it. The value is Go-quoted (`\\` for `\`); it
    /// ends at the next ` KEY:` or the map's `]"`, so a folder with spaces reads whole.
    public static func ollamaLoggedStores(_ log: String) -> [String] {
        var out: [String] = []
        for line in log.split(separator: "\n") where line.contains("server config") {
            guard let r = line.range(of: " OLLAMA_MODELS:") ?? line.range(of: "[OLLAMA_MODELS:") else { continue }
            let rest = Array(line[r.upperBound...])
            var value = "", i = 0
            scan: while i < rest.count {
                let ch = rest[i]
                if ch == "\\", i + 1 < rest.count { value.append(rest[i + 1]); i += 2; continue }
                if ch == "]", i + 1 == rest.count || rest[i + 1] == "\"" { break }
                if ch == "\"" { break }
                if ch == " " {
                    // The next key: capitals, digits and "_" up to a ":".
                    var j = i + 1
                    while j < rest.count, rest[j].isASCII, rest[j].isUppercase || rest[j].isNumber || rest[j] == "_" { j += 1 }
                    if j > i + 1, j < rest.count, rest[j] == ":" { break scan }
                }
                value.append(ch); i += 1
            }
            if !value.isEmpty, !out.contains(value) { out.append(value) }
        }
        return out
    }

    /// LM Studio's home when `~/.lmstudio-home-pointer` moves it: the file holds the folder's path (dev.to's portable
    /// guide; lmstudio-bug-tracker issue 2015). nil for an empty file.
    public static func lmStudioHome(pointer: String) -> String? {
        let first = pointer.split(whereSeparator: \.isNewline).first.map {
            $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return first.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The models folder chosen in LM Studio's My Models (its home's `settings.json`, key `downloadsFolder`); nil when
    /// not set or not that shape. Only this key is read: the file also holds Hugging Face tokens, never copied anywhere.
    public static func lmStudioDownloads(_ settings: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: settings) as? [String: Any],
              let folder = root["downloadsFolder"] as? String, !folder.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return folder
    }

    /// Whether an LM Studio `<publisher>/<model>` folder is a model: it holds weights, GGUF or MLX's safetensors, right in
    /// it, where LM Studio keeps them. A folder the owner points LM Studio at may hold other things two levels down; those
    /// are never a row, a project with weights somewhere inside it neither (T196: it was offered whole).
    /// - files: every file under `folder`, by its whole path.
    public static func isLMStudioModel(_ files: [String], in folder: String) -> Bool {
        files.contains { f in
            guard f.hasPrefix(folder) else { return false }
            let parts = f.dropFirst(folder.count).split(whereSeparator: { $0 == "/" || $0 == "\\" })
            guard parts.count == 1, let name = parts.first else { return false }
            let ext = (String(name) as NSString).pathExtension.lowercased()  // "" for a name without a dot, as "gguf" alone
            return ext == "gguf" || ext == "safetensors"
        }
    }

    // MARK: in use

    /// A running process as `holder` needs it: its executable and its arguments.
    public struct RunningCommand: Sendable, Equatable {
        public var path: String, args: [String]
        public init(path: String, args: [String]) { self.path = path; self.args = args }
    }

    /// Who holds a model now, by its app's name: a process whose arguments name one of its files (Ollama starts llama.cpp's
    /// `llama-server --model <blob>`, measured 2026-11-22), or its app running at all where that app loads a model into itself, by no
    /// argument (GPT4All, LM Studio), or owns the index that removing rewrites (Docker Desktop and models.json).
    /// nil = nothing holds it.
    public static func holder(_ m: Model, processes: [RunningCommand]) -> String? {
        let own: [AIModelApp: String] = [.docker: "/docker.app/contents/", .gpt4All: "/gpt4all.app/contents/", .lmStudio: "/lm studio.app/contents/"]  // not words: bundle names
        if let bundle = own[m.app], processes.contains(where: { $0.path.lowercased().contains(bundle) }) { return m.app.name }
        let files = Set(m.files + m.paths)
        return processes.contains { p in p.args.contains { files.contains($0) } } ? m.app.name : nil
    }

    /// Which app's store a removable path is in, so a row can be checked again right before it goes.
    /// `stores`: read again right before the move (T124); nil = the defaults.
    public static func app(of path: String, home: String, stores: Stores? = nil) -> AIModelApp? {
        func under(_ r: String) -> Bool { path.hasPrefix(r + "/") }
        let s = stores ?? .defaults(home: home)
        if s.ollama.contains(where: under) { return .ollama }
        if under(docker(home: home)) { return .docker }
        if s.lmStudio.contains(where: under) { return .lmStudio }
        if under(gpt4All(home: home)) { return .gpt4All }
        if under(whisper(home: home)) { return .whisper }
        return nil
    }
}
