import Foundation
import PulseCore

/// Clean up disk on Windows, local AI models (T103, the Mac's `AIModelProbe`): reads the model stores `WinAIModels`
/// names - Ollama's manifests and server logs, Docker's models.json, LM Studio's, GPT4All's and Whisper's folders - and,
/// right before a model goes, who holds it and Docker's index. `WinAIModels` decides what a row is; this only reads,
/// except the one rewrite of Docker's models.json that Docker's own delete makes.
public enum AIModelFolders {
    public static func scan(_ places: DiskFolders.Places, now: Date = Date()) -> WinDiskGroup {
        let log = ollamaLogs(local: places.local)
        let (models, unread, _) = models(places, stores: stores(places, ollamaLog: log))
        let processes = models.isEmpty ? [] : running() ?? []
        let loads = models.contains { $0.app == .ollama } ? AIModels.ollamaLoads(log) : [:]
        let items = models.map { m -> WinDiskItem in
            let walks = m.paths.map { p in DiskFolders.measure(p, isFolder: isFolder(p)) }
            let bytes: UInt64? = walks.contains(where: \.unread) ? nil : walks.reduce(0) { $0 + $1.bytes }
            return WinAIModels.item(m, bytes: bytes, loads: loads, processes: processes, now: now)
        }
        return WinDiskGroup(category: .aiModels, items: WinDiskRules.ordered(items),
                            note: unread ? .folderUnread : items.isEmpty ? .nothingCached : nil)
    }

    /// The models in the stores as their own indexes say now, and whether something of them could not be read. Asked again right
    /// before a model goes: another one may use its files by then (`WinAIModels.isStillWhole`).
    /// - closed: LM Studio's folders that could not be listed. The other apps' lie in the cache roots, read or not.
    static func models(_ places: DiskFolders.Places, stores: WinAIModels.Stores) -> (models: [AIModels.Model], unread: Bool, closed: [String]) {
        let home = places.home, local = places.local
        var models: [AIModels.Model] = []
        var unread = false, closed: [String] = []
        for store in stores.ollama {
            // Whose file a blob is, only all the manifests together say: with one unread, no model of the store is listed.
            if let manifests = ollamaManifests(store + "\\manifests"), manifests.values.allSatisfy({ AIModels.ollamaManifest($0) != nil }) {
                models += WinAIModels.ollamaModels(store: store, manifests: manifests)
                    .map { WinAIModels.named($0, store: store, stores: stores, home: home) }
            } else { unread = true }
        }
        let index = WinAIModels.docker(home: home) + "\\models.json"
        if let data = FileManager.default.contents(atPath: index) {
            if let entries = AIModels.dockerIndex(data) {
                models += WinAIModels.dockerModels(home: home, index: entries, bundleExists: DiskFolders.exists)
            } else { unread = true }
        } else if DiskFolders.exists(index) { unread = true }
        // LM Studio: <root>\<publisher>\<model>\, every file in it the model's; a folder with no weights right in it is
        // no model.
        for root in stores.lmStudio {
            guard let publishers = listed(root, unread: &unread) else { closed.append(root); continue }
            for publisher in publishers where publisher.isFolder {
                guard let folders = listed(publisher.path, unread: &unread) else { closed.append(publisher.path); continue }
                for m in folders where m.isFolder {
                    let (inside, _, isWhole) = below(m.path)
                    if !isWhole { unread = true; closed.append(m.path) }
                    guard AIModels.isLMStudioModel(inside, in: m.path) else { continue }
                    let model = AIModels.Model(app: .lmStudio, name: publisher.name + "/" + m.name, target: m.path,
                                               files: inside, paths: [m.path])
                    models.append(WinAIModels.named(model, store: root, stores: stores, home: home))
                }
            }
        }
        for (app, root) in [(AIModelApp.gpt4All, WinAIModels.gpt4All(local: local)), (.whisper, WinAIModels.whisper(home: home))] {
            for f in listed(root, unread: &unread) ?? [] where !f.isFolder && AIModels.isModelFile(f.name, app: app) {
                models.append(AIModels.Model(app: app, name: f.name, target: f.path, files: [f.path], paths: [f.path]))
            }
        }
        return (models, unread, closed)
    }

    /// Where Ollama and LM Studio keep models now (T109). Ollama: `OLLAMA_MODELS` (`places.ollamaModels`) and every
    /// folder its kept server logs name. LM Studio: the home `~\.lmstudio-home-pointer` names, that home's models
    /// folder, and the My Models folder its `settings.json` names (`downloadsFolder`), read in the pointed home and the
    /// default one.
    static func stores(_ places: DiskFolders.Places, ollamaLog: String) -> WinAIModels.Stores {
        let ollama = places.ollamaModels + AIModels.ollamaLoggedStores(ollamaLog)
        let pointer = (try? String(contentsOfFile: places.home + #"\.lmstudio-home-pointer"#, encoding: .utf8))
            .flatMap(AIModels.lmStudioHome)
        var lmStudio = pointer.map { [$0 + #"\models"#] } ?? []
        for lmHome in [pointer, places.home + #"\.lmstudio"#].compactMap({ $0 }) {
            if let data = FileManager.default.contents(atPath: lmHome + #"\settings.json"#),
               let folder = AIModels.lmStudioDownloads(data) { lmStudio.append(folder) }
        }
        return WinAIModels.stores(local: places.local, home: places.home, ollama: ollama, lmStudio: lmStudio)
    }

    /// Every process of this sign-in session with its arguments; one whose arguments Windows refuses keeps its path only.
    /// nil when Windows gives no process list (T108): the scan then shows no Running tag (a model row is never ticked,
    /// DECISIONS "T103"), and the move right after a click refuses (`WinAIModels.release`, T113).
    static func running() -> [AIModels.RunningCommand]? {
        WorkProbe.read()?.map { AIModels.RunningCommand(path: $0.path, args: WorkProbe.arguments($0.pid) ?? []) }
    }

    /// A store folder's children; nil, with `unread` set, when it is there but cannot be listed; [] when it is not
    /// there at all (the app was never used here).
    static func listed(_ folder: String, unread: inout Bool) -> [DiskFolders.Child]? {
        if let kids = DiskFolders.children(of: folder) { return kids }
        if DiskFolders.exists(folder) { unread = true; return nil }
        return []
    }

    /// Ollama's manifests, `<host>\<namespace>\<model>\<tag>` under `dir` → contents, keyed with "/" between the parts
    /// as the shared rule reads them; [:] when Ollama never ran here, nil when a folder or a manifest is there but cannot be read.
    /// Every tag of a model folder is read: the Mac's walk once skipped the tags beside the first (LESSONS 2026-11-22).
    static func ollamaManifests(_ dir: String) -> [String: Data]? {
        guard DiskFolders.exists(dir) else { return [:] }
        var out: [String: Data] = [:]
        func walk(_ folder: String, _ rel: [String]) -> Bool {
            guard let kids = DiskFolders.children(of: folder) else { return false }
            for k in kids {
                if rel.count < 3 {
                    if k.isFolder, !walk(k.path, rel + [k.name]) { return false }
                } else if !k.isFolder, !k.name.hasPrefix("."), k.name.lowercased() != "desktop.ini" {  // Explorer's own file is no manifest
                    guard let data = FileManager.default.contents(atPath: k.path), data.count < 1_000_000 else { return false }
                    out[(rel + [k.name]).joined(separator: "/")] = data
                }
            }
            return true
        }
        return walk(dir, []) ? out : nil
    }

    /// What Ollama's server logs say of its stores and its blobs: the current log and the ones it rotated (server-1.log …).
    static func ollamaLogs(local: String) -> String {
        (DiskFolders.children(of: WinAIModels.ollamaLogs(local: local)) ?? []).filter {
            let n = $0.name.lowercased()
            return !$0.isFolder && n.hasPrefix("server") && n.hasSuffix(".log")
        }.map { lines(of: $0.path, naming: ["sha256-", "OLLAMA_MODELS:"]) }.joined(separator: "\n")
    }

    /// How much of a log is held at once.
    static let logPiece = 1 << 20

    /// The lines of a file that hold one of `marks`, read a piece at a time (T210, the Mac's `AIModelProbe.lines`): a server
    /// left in debug writes gigabytes, and each log was held whole. "" for a file that cannot be read.
    static func lines(of path: String, naming marks: [String]) -> String {
        guard let file = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? file.close() }
        let marks = marks.map { Data($0.utf8) }, newline = UInt8(ascii: "\n")
        var kept: [String] = [], rest = Data()
        func take(_ text: Data) {
            guard marks.contains(where: { text.range(of: $0) != nil }) else { return }
            for line in text.split(separator: newline) where marks.contains(where: { line.range(of: $0) != nil }) {
                // Without the CR of a line that ends in CR LF: Swift counts the two as one character, and the next line was read as its end (T223, B12).
                kept.append(String(decoding: line.last == UInt8(ascii: "\r") ? line.dropLast() : line, as: UTF8.self))
            }
        }
        while let piece = try? file.read(upToCount: logPiece), !piece.isEmpty {
            rest.append(piece)
            guard let end = rest.lastIndex(of: newline) else {
                // No line of a log is this long: a file that is something else is not gathered whole after all.
                guard rest.count > 4 * logPiece else { continue }
                rest = Data()
                break
            }
            take(rest[...end])
            rest = Data(rest[rest.index(after: end)...])
        }
        take(rest)
        return kept.joined(separator: "\n")
    }

    /// Every file and folder below a folder (what a running program may name), links never followed: two junctions back to
    /// the folder made the walk double at every level, and the scan never ended (T202, G2-5).
    /// - isWhole: false when a folder could not be listed: taken for an empty one, an emulator with such a folder went in part, for good (T254).
    static func below(_ folder: String) -> (files: [String], folders: [String], isWhole: Bool) {
        var files: [String] = [], folders: [String] = [], isWhole = true, stack = [folder]
        while let f = stack.popLast() {
            guard let inside = DiskFolders.children(of: f) else { isWhole = false; continue }
            for k in inside {
                if !k.isFolder { files.append(k.path); continue }
                folders.append(k.path)
                if !k.isLink { stack.append(k.path) }
            }
        }
        return (files, folders, isWhole)
    }

    /// Right before a model goes (`DiskFolders.moveToRecycleBin`): who holds it now, read again, and Docker's index
    /// rewritten without it. No problem = its files may move. `stores`: read again for this move (`stores(_:)`).
    /// - paths: the model's own files as they are now: one it shared with a model that has just gone was in neither row, and stayed on the
    ///   disk on no page, weights and all (T214, the Mac's T206).
    static func release(_ item: WinDiskItem, _ places: DiskFolders.Places, stores: WinAIModels.Stores,
                        running: () -> [AIModels.RunningCommand]? = { AIModelFolders.running() }) -> (problem: DiskProblem?, paths: [String]) {
        let index = WinAIModels.docker(home: places.home) + "\\models.json"
        // Before who holds it is asked: every manifest is read for this, and a model loaded meanwhile lost its weights (T251).
        let now = models(places, stores: stores)
        let step = WinAIModels.release(paths: item.paths, local: places.local, home: places.home, stores: stores,
                                       processes: running(), index: FileManager.default.contents(atPath: index))
        if let problem = step.problem { return (problem, []) }
        guard WinAIModels.isStillWhole(paths: item.paths, now: now.models, unread: now.unread) else { return (.touchedSinceTheScan(item.paths.first ?? ""), []) }
        let own = now.models.first { $0.paths.first == item.paths.first }?.paths ?? item.paths
        // Asked of each file before the first one goes: with its manifest gone or Docker's index rewritten, weights that were held stayed on the disk on no
        // page (T223, B14).
        for path in own { if let held = DiskFolders.stays(path) { return (.refused(held), []) } }
        if let data = step.newIndex {
            do { try AtomicFile.replace(URL(fileURLWithPath: index), with: data) } catch { return (.refused(Refusal(error)), []) }
        }
        return (nil, own)
    }

    private static func isFolder(_ path: String) -> Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &d) && d.boolValue
    }
}
