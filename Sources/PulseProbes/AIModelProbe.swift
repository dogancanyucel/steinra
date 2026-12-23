import Foundation
import PulseCore

/// T72: reads the local AI model stores for the disk cleanup; `AIModels` decides what a row is. Only reads.
enum AIModelProbe {
    /// - processes: nil when macOS gave no process list; a model is never ticked anyway (`DiskUseRules.ticked`), and
    ///   its removal reads the list again (`DiskProbe.releaseModel`).
    /// - ollamaModels: what `OLLAMA_MODELS` holds (`ollamaVariable`), read by the caller, so a scan of a made-up home
    ///   never lists the real Mac's store (the laptop's 2b89a96c).
    static func scan(home: String, now: Date, processes: [AIModels.RunningCommand]?, ollamaModels: [String] = []) -> DiskGroup {
        let log = ollamaLogs(home: home)
        let (models, unread) = models(home: home, stores: stores(home: home, ollamaModels: ollamaModels, ollamaLog: log))
        let loads = AIModels.ollamaLoads(log)
        let items = models.map { m -> DiskItem in
            // Only Ollama writes down when it loaded a model; the others' use stays unknown (file dates cannot tell,
            // `AIModels.ollamaLoads`), and unknown is never "not used".
            let logged = m.app == .ollama ? m.files.compactMap { f in
                loads[String((f as NSString).lastPathComponent.dropFirst("sha256-".count))] }.max() : nil
            let fact = AIModels.holder(m, processes: processes ?? []).map(DiskUseFact.running) ?? logged.map(DiskUseFact.loaded)
            let use = DiskUse(fact, now: now)
            return DiskItem(category: .aiModels, target: m.target, label: .plain(m.app.name + " · " + m.name), paths: m.paths,
                            bytes: m.paths.reduce(0) { $0 + Uninstaller.size(of: $1) },
                            ticked: DiskUseRules.ticked(.aiModels, use), use: use)
        }
        return DiskGroup(category: .aiModels, items: items, note: unread.isEmpty ? nil : .folderUnread)
    }

    /// The models in the stores as their own indexes say now, and whether something of them could not be read. Asked again
    /// right before a model goes: another one may use its files by then (`ollama cp`).
    static func models(home: String, stores: AIModels.Stores) -> (models: [AIModels.Model], unread: Set<String>) {
        var models: [AIModels.Model] = []
        var unread = Set<String>()   // the stores' folders: an Ollama store on another disk says nothing of the first one's
        for store in stores.ollama {
            // Whose file a blob is, only all the manifests together say: with one unread, no model of the store is listed.
            if let manifests = ollamaManifests(store + "/manifests"), manifests.values.allSatisfy({ AIModels.ollamaManifest($0) != nil }) {
                models += AIModels.ollamaModels(root: store, manifests: manifests)
                    .map { AIModels.named($0, store: store, stores: stores, home: home) }
            } else { unread.insert(store) }
        }
        let d = AIModels.docker(home: home)
        if let data = FileManager.default.contents(atPath: d + "/models.json") {
            if let index = AIModels.dockerIndex(data) {
                models += AIModels.dockerModels(root: d, index: index, bundleExists: { FileManager.default.fileExists(atPath: $0) })
            } else { unread.insert(d) }
        }
        // LM Studio: <root>/<publisher>/<model>/, every file in it the model's; a folder with no weights right in it is no
        // model (a folder the owner points LM Studio at may hold other things two levels down).
        for root in stores.lmStudio {
            guard let publishers = DiskProbe.children(root) else { unread.insert(root); continue }
            for publisher in publishers where isFolder(publisher) {
                guard let folders = DiskProbe.children(publisher) else { unread.insert(root); continue }
                for m in folders where isFolder(m) {
                    let inside = filesIn(m)
                    guard AIModels.isLMStudioModel(inside, in: m) else { continue }
                    let model = AIModels.Model(app: .lmStudio, name: name(publisher) + "/" + name(m), target: m,
                                               files: inside, paths: [m])
                    models.append(AIModels.named(model, store: root, stores: stores, home: home))
                }
            }
        }
        for (app, root) in [(AIModelApp.gpt4All, AIModels.gpt4All(home: home)), (.whisper, AIModels.whisper(home: home))] {
            guard let kids = DiskProbe.children(root) else { unread.insert(root); continue }
            for f in kids where AIModels.isModelFile(name(f), app: app) && !isFolder(f) {
                models.append(AIModels.Model(app: app, name: name(f), target: f, files: [f], paths: [f]))
            }
        }
        return (models, unread)
    }

    /// Where Ollama and LM Studio keep models now (T124). Ollama: `OLLAMA_MODELS` and every folder its kept server logs
    /// name (`server config env="map[… OLLAMA_MODELS:<folder> …]"`, the folder it really used, on this Mac too). LM
    /// Studio: the home `~/.lmstudio-home-pointer` names, that home's models folder, and the My Models folder its
    /// `settings.json` names (`downloadsFolder`), read in the pointed home and the default one.
    static func stores(home: String, ollamaModels: [String], ollamaLog: String) -> AIModels.Stores {
        let ollama = ollamaModels + AIModels.ollamaLoggedStores(ollamaLog)
        let pointer = (try? String(contentsOfFile: home + "/.lmstudio-home-pointer", encoding: .utf8)).flatMap(AIModels.lmStudioHome)
        var lmStudio = pointer.map { [$0 + "/models"] } ?? []
        for lmHome in [pointer, home + "/.lmstudio"].compactMap({ $0 }) {
            if let data = FileManager.default.contents(atPath: lmHome + "/settings.json"),
               let folder = AIModels.lmStudioDownloads(data) { lmStudio.append(folder) }
        }
        return AIModels.stores(home: home, ollama: ollama, lmStudio: lmStudio)
    }

    /// The stores of the real Mac, read again right before a model goes (`DiskProbe.Actions.aiStores`).
    static func stores(home: String) -> AIModels.Stores {
        stores(home: home, ollamaModels: ollamaVariable(), ollamaLog: ollamaLogs(home: home))
    }

    /// `OLLAMA_MODELS` where Ollama.app reads it: Steinra's own environment, and launchd's, which Ollama's FAQ sets with
    /// `launchctl setenv` for the app. Empty values and a launchctl that does not answer add nothing.
    static func ollamaVariable() -> [String] {
        let own = ProcessInfo.processInfo.environment["OLLAMA_MODELS"]
        let r = Subprocess.run("/bin/launchctl", ["getenv", "OLLAMA_MODELS"], timeout: 5)
        let launchd = r.succeeded ? r.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        return [own, launchd].compactMap { $0 }.filter { !$0.isEmpty }
    }

    /// Every process with its arguments; one whose arguments cannot be read (another user's) keeps its path only.
    static func running() -> [AIModels.RunningCommand]? {
        ProcessProbe().read()?.map { AIModels.RunningCommand(path: $0.path, args: ProcessProbe.arguments($0.pid) ?? []) }
    }

    /// Ollama's manifests, `<host>/<namespace>/<model>/<tag>` under `dir` → contents; [:] when Ollama never ran here,
    /// nil when the folder is there but cannot be listed, or a manifest in it cannot be read.
    static func ollamaManifests(_ dir: String) -> [String: Data]? {
        guard FileManager.default.fileExists(atPath: dir) else { return [:] }
        guard let e = FileManager.default.enumerator(atPath: dir) else { return nil }
        var out: [String: Data] = [:]
        while let rel = e.nextObject() as? String {
            // A manifest is a few hundred bytes; the walk stops at a tag, never deeper. Only a folder is skipped:
            // `skipDescendants` on a tag file skipped the tags beside it too (measured 2026-11-22: gemma4:26b, 18.6 GB,
            // never read beside gemma4:e4b), and it changes `level` and the attributes, so both are read first.
            let regular = e.fileAttributes?[.type] as? FileAttributeType == .typeRegular, level = e.level
            if level >= 4, !regular { e.skipDescendants() }
            guard level == 4, regular, !(rel as NSString).lastPathComponent.hasPrefix(".") else { continue }
            guard let data = FileManager.default.contents(atPath: dir + "/" + rel), data.count < 1_000_000 else { return nil }
            out[rel] = data
        }
        return out
    }

    /// What Ollama's server logs say of its stores and its blobs: the current log and the ones it rotated (server-1.log …
    /// server-5.log, ~0.3 MB on this Mac).
    static func ollamaLogs(home: String) -> String {
        let dir = home + "/.ollama/logs"
        return (DiskProbe.children(dir) ?? []).filter {
            let n = ($0 as NSString).lastPathComponent
            return n.hasPrefix("server") && n.hasSuffix(".log")
        }.map { lines(of: $0, naming: ["sha256-", "OLLAMA_MODELS:"]) }.joined(separator: "\n")
    }

    /// How much of a log is held at once.
    static let logPiece = 1 << 20

    /// The lines of a file that hold one of `marks`, read a piece at a time: a server left in debug writes gigabytes, and
    /// each log was held whole (T196). Neither end of it can stand for the rest: the store is named on the first lines, a
    /// blob's last load is anywhere. "" for a file that cannot be read.
    static func lines(of path: String, naming marks: [String]) -> String {
        guard let file = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? file.close() }
        let marks = marks.map { Data($0.utf8) }, newline = UInt8(ascii: "\n")
        var kept: [String] = [], rest = Data()
        func take(_ text: Data) {
            guard marks.contains(where: { text.range(of: $0) != nil }) else { return }
            for line in text.split(separator: newline) where marks.contains(where: { line.range(of: $0) != nil }) {
                kept.append(String(decoding: line, as: UTF8.self))
            }
        }
        /// One more piece; false at the end.
        func more() -> Bool {
            guard let piece = try? file.read(upToCount: logPiece), !piece.isEmpty else { return false }
            rest.append(piece)
            guard let end = rest.lastIndex(of: newline) else {
                // No line of a log is this long: a file that is something else is not gathered whole after all.
                guard rest.count > 4 * logPiece else { return true }
                rest = Data()
                return false
            }
            take(rest[...end])
            rest = Data(rest[rest.index(after: end)...])
            return true
        }
        // The pieces FileHandle gives are let go with the pool: without one of its own a 302 MB log stood in memory whole (307 MB
        // against 6, measured 2026-12-22).
        while autoreleasepool(invoking: more) {}
        take(rest)
        return kept.joined(separator: "\n")
    }

    static func filesIn(_ folder: String) -> [String] {
        var out: [String] = []
        let e = FileManager.default.enumerator(atPath: folder)
        while let rel = e?.nextObject() as? String {
            if e?.fileAttributes?[.type] as? FileAttributeType == .typeRegular { out.append(folder + "/" + rel) }
        }
        return out
    }

    private static func name(_ p: String) -> String { (p as NSString).lastPathComponent }
    private static func isFolder(_ p: String) -> Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: p, isDirectory: &d) && d.boolValue
    }
}
