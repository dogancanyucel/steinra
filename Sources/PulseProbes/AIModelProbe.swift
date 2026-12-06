import Foundation
import PulseCore

/// T72: reads the local AI model stores for the disk cleanup; `AIModels` decides what a row is. Only reads.
enum AIModelProbe {
    static func scan(home: String, now: Date, processes: [AIModels.RunningCommand]) -> DiskGroup {
        var models: [AIModels.Model] = []
        var unread = false
        let o = AIModels.ollama(home: home)
        if let manifests = ollamaManifests(o + "/manifests") { models += AIModels.ollamaModels(root: o, manifests: manifests) }
        else { unread = true }
        let d = AIModels.docker(home: home)
        if let data = FileManager.default.contents(atPath: d + "/models.json") {
            if let index = AIModels.dockerIndex(data) {
                models += AIModels.dockerModels(root: d, index: index, bundleExists: { FileManager.default.fileExists(atPath: $0) })
            } else { unread = true }
        }
        // LM Studio: <root>/<publisher>/<model>/, every file in it the model's.
        for root in AIModels.lmStudio(home: home) {
            guard let publishers = DiskProbe.children(root) else { unread = true; continue }
            for publisher in publishers where isFolder(publisher) {
                guard let folders = DiskProbe.children(publisher) else { unread = true; continue }
                for m in folders where isFolder(m) {
                    models.append(AIModels.Model(app: .lmStudio, name: name(publisher) + "/" + name(m), target: m,
                                                 files: filesIn(m), paths: [m]))
                }
            }
        }
        for (app, root) in [(AIModelApp.gpt4All, AIModels.gpt4All(home: home)), (.whisper, AIModels.whisper(home: home))] {
            guard let kids = DiskProbe.children(root) else { unread = true; continue }
            for f in kids where AIModels.isModelFile(name(f), app: app) && !isFolder(f) {
                models.append(AIModels.Model(app: app, name: name(f), target: f, files: [f], paths: [f]))
            }
        }
        let loads = AIModels.ollamaLoads(ollamaLogs(home: home))
        let items = models.map { m -> DiskItem in
            // Only Ollama writes down when it loaded a model; the others' use stays unknown (file dates cannot tell,
            // `AIModels.ollamaLoads`), and unknown is never "not used".
            let logged = m.app == .ollama ? m.files.compactMap { f in
                loads[String((f as NSString).lastPathComponent.dropFirst("sha256-".count))] }.max() : nil
            let fact = AIModels.holder(m, processes: processes).map(DiskUseFact.running) ?? logged.map(DiskUseFact.loaded)
            let use = DiskUse(fact, now: now)
            return DiskItem(category: .aiModels, target: m.target, label: .plain(m.app.name + " · " + m.name), paths: m.paths,
                            bytes: m.paths.reduce(0) { $0 + Uninstaller.size(of: $1) },
                            ticked: DiskUseRules.ticked(.aiModels, use), use: use)
        }
        return DiskGroup(category: .aiModels, items: items, note: unread ? .folderUnread : nil)
    }

    /// Every process with its arguments; one whose arguments cannot be read (another user's) keeps its path only.
    static func running() -> [AIModels.RunningCommand] {
        ProcessProbe().read().map { AIModels.RunningCommand(path: $0.path, args: ProcessProbe.arguments($0.pid) ?? []) }
    }

    /// Ollama's manifests, `<host>/<namespace>/<model>/<tag>` under `dir` → contents; [:] when Ollama never ran here,
    /// nil when the folder is there but cannot be listed.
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
            guard level == 4, regular,
                  let data = FileManager.default.contents(atPath: dir + "/" + rel), data.count < 1_000_000 else { continue }
            out[rel] = data
        }
        return out
    }

    /// Ollama's server logs, the current one and the ones it rotated (server-1.log … server-5.log, ~0.3 MB on this Mac).
    static func ollamaLogs(home: String) -> String {
        let dir = home + "/.ollama/logs"
        return (DiskProbe.children(dir) ?? []).filter {
            let n = ($0 as NSString).lastPathComponent
            return n.hasPrefix("server") && n.hasSuffix(".log")
        }.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }.joined(separator: "\n")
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
