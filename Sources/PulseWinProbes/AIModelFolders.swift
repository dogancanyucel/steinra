import Foundation
import PulseCore

/// Clean up disk on Windows, local AI models (T103, the Mac's `AIModelProbe`): reads the model stores `WinAIModels`
/// names - Ollama's manifests and server logs, Docker's models.json, LM Studio's, GPT4All's and Whisper's folders - and,
/// right before a model goes, who holds it and Docker's index. `WinAIModels` decides what a row is; this only reads,
/// except the one rewrite of Docker's models.json that Docker's own delete makes.
public enum AIModelFolders {
    public static func scan(_ places: DiskFolders.Places, now: Date = Date()) -> WinDiskGroup {
        let home = places.home, local = places.local
        let log = ollamaLogs(local: local)
        let stores = self.stores(places, ollamaLog: log)
        var models: [AIModels.Model] = []
        var unread = false
        for store in stores.ollama {
            if let manifests = ollamaManifests(store + "\\manifests") {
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
        // LM Studio: <root>\<publisher>\<model>\, every file in it the model's; a folder with no weights is no model.
        for root in stores.lmStudio {
            guard let publishers = listed(root, unread: &unread) else { continue }
            for publisher in publishers where publisher.isFolder {
                guard let folders = listed(publisher.path, unread: &unread) else { continue }
                for m in folders where m.isFolder {
                    let inside = files(in: m.path)
                    guard AIModels.isLMStudioModel(inside) else { continue }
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
    /// as the shared rule reads them; [:] when Ollama never ran here, nil when a folder is there but cannot be listed.
    /// Every tag of a model folder is read: the Mac's walk once skipped the tags beside the first (LESSONS 2026-11-22).
    static func ollamaManifests(_ dir: String) -> [String: Data]? {
        guard DiskFolders.exists(dir) else { return [:] }
        var out: [String: Data] = [:]
        func walk(_ folder: String, _ rel: [String]) -> Bool {
            guard let kids = DiskFolders.children(of: folder) else { return false }
            for k in kids {
                if rel.count < 3 {
                    if k.isFolder, !walk(k.path, rel + [k.name]) { return false }
                } else if !k.isFolder, let data = FileManager.default.contents(atPath: k.path), data.count < 1_000_000 {
                    out[(rel + [k.name]).joined(separator: "/")] = data
                }
            }
            return true
        }
        return walk(dir, []) ? out : nil
    }

    /// Ollama's server logs, the current one and the ones it rotated (server-1.log …).
    static func ollamaLogs(local: String) -> String {
        (DiskFolders.children(of: WinAIModels.ollamaLogs(local: local)) ?? []).filter {
            let n = $0.name.lowercased()
            return !$0.isFolder && n.hasPrefix("server") && n.hasSuffix(".log")
        }.compactMap { try? String(contentsOfFile: $0.path, encoding: .utf8) }.joined(separator: "\n")
    }

    /// Every file below a model folder (what a running program may name), links never followed.
    static func files(in folder: String) -> [String] {
        var out: [String] = [], stack = [folder]
        while let f = stack.popLast() {
            for k in DiskFolders.children(of: f) ?? [] { if k.isFolder { stack.append(k.path) } else { out.append(k.path) } }
        }
        return out
    }

    /// Right before a model goes (`DiskFolders.moveToRecycleBin`): who holds it now, read again, and Docker's index
    /// rewritten without it. nil = its files may move. `stores`: read again for this move (`stores(_:)`).
    static func release(_ item: WinDiskItem, _ places: DiskFolders.Places, stores: WinAIModels.Stores) -> DiskProblem? {
        let index = WinAIModels.docker(home: places.home) + "\\models.json"
        let step = WinAIModels.release(paths: item.paths, local: places.local, home: places.home, stores: stores,
                                       processes: running(), index: FileManager.default.contents(atPath: index))
        if let problem = step.problem { return problem }
        guard let data = step.newIndex else { return nil }
        do { try data.write(to: URL(fileURLWithPath: index), options: .atomic) } catch { return .refused(Refusal(error)) }
        return nil
    }

    private static func isFolder(_ path: String) -> Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &d) && d.boolValue
    }
}
