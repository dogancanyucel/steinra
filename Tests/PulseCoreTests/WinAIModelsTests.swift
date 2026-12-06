import Foundation
import Testing
@testable import PulseCore

/// T103 (the Mac's T72 140da8a on Windows): the shared model rules give Windows paths every guard accepts, a model is
/// held by a process naming its file in any case or by Docker Desktop, its use comes only from Ollama's log, it is
/// never ticked, and Docker's index loses the model before its files go.
@Suite struct WinAIModelsTests {
    let local = "C:\\Users\\me\\AppData\\Local", home = "C:\\Users\\me"
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let w1 = "sha256:" + String(repeating: "a", count: 64), w2 = "sha256:" + String(repeating: "b", count: 64)
    let lic = "sha256:" + String(repeating: "c", count: 64)
    var ollama: String { WinAIModels.ollama(home: home) }
    var docker: String { WinAIModels.docker(home: home) }

    private func manifest(weights: String, others: [String] = []) -> Data {
        var layers: [[String: Any]] = others.map { ["digest": $0, "mediaType": "application/vnd.ollama.image.license"] }
        layers.insert(["digest": weights, "mediaType": "application/vnd.ollama.image.model"], at: 0)
        return try! JSONSerialization.data(withJSONObject: ["schemaVersion": 2, "layers": layers])
    }
    private func blob(_ d: String) -> String { ollama + "\\blobs\\sha256-" + d.dropFirst(7) }
    private func rows() -> [AIModels.Model] {
        WinAIModels.ollamaModels(home: home, manifests: [
            "registry.ollama.ai/library/gemma4/26b": manifest(weights: w1, others: [lic]),
            "registry.ollama.ai/library/gemma4/latest": manifest(weights: w1, others: [lic]),
            "registry.ollama.ai/library/llama3.2/3b": manifest(weights: w2, others: [lic])])
    }
    private func removable(_ p: String) -> Bool { WinDiskRules.isRemovable(p, resolved: p, local: local, home: home) }

    @Test func ollamaRowsCarryWindowsPathsThatTheGuardAccepts() throws {
        let r = rows()
        #expect(r.map(\.name) == ["gemma4:26b, gemma4:latest", "llama3.2:3b"])
        let gemma = try #require(r.first)
        #expect(gemma.paths == [ollama + "\\manifests\\registry.ollama.ai\\library\\gemma4\\26b",
                                ollama + "\\manifests\\registry.ollama.ai\\library\\gemma4\\latest", blob(w1)],
                "both tags and the weights go; the licence llama3.2 also names stays")
        for m in r {
            #expect(!(m.paths + m.files + [m.target]).contains { $0.contains("/") }, "\(m.name)")
            #expect(m.paths.allSatisfy(removable), "\(m.name)")
        }
    }

    @Test func dockerRowsCarryWindowsPathsAndItsBundleWhenThere() throws {
        let entry = AIModels.DockerEntry(id: w1, tags: ["ai/smollm2:latest"], files: [w2])
        var asked: [String] = []
        let m = try #require(WinAIModels.dockerModels(home: home, index: [entry]) { asked.append($0); return true }.first)
        let hex = String(repeating: "a", count: 64)
        #expect(asked == [docker + "\\bundles\\sha256\\" + hex], "the bundle is looked for at its Windows path")
        #expect(m.paths == [docker + "\\manifests\\sha256\\" + hex, docker + "\\bundles\\sha256\\" + hex,
                            docker + "\\blobs\\sha256\\" + String(repeating: "b", count: 64)])
        #expect(m.paths.allSatisfy(removable))
        #expect(WinAIModels.dockerID(manifest: m.target, home: home) == w1)
        #expect(WinAIModels.dockerID(manifest: m.target.uppercased(), home: home) == w1, "Windows names ignore case")
        #expect(WinAIModels.dockerID(manifest: blob(w1), home: home) == nil)
    }

    @Test func storesIndexesAndNeighboursAreNeverRemovable() {
        for p in [ollama, ollama + "\\blobs", ollama + "\\manifests", docker + "\\models.json", docker + "\\layout.json",
                  home + "\\.ollama\\history", home + "\\.ollama\\id_ed25519", home + "\\.lmstudio\\settings.json",
                  WinAIModels.gpt4All(local: local)] {
            #expect(!removable(p), "\(p)")
        }
        #expect(removable(home + "\\.lmstudio\\models\\pub\\model"))
        #expect(removable(WinAIModels.gpt4All(local: local) + "\\Llama-3.gguf"))
        #expect(removable(home + "\\.cache\\whisper\\base.pt"))
    }

    @Test func aProcessNamingAFileInAnyCaseOrDockerDesktopHoldsAModel() throws {
        let gemma = try #require(rows().first)
        let runner = AIModels.RunningCommand(path: "C:\\Users\\me\\AppData\\Local\\Programs\\Ollama\\ollama.exe",
                                             args: ["ollama.exe", "runner", "--model", blob(w1).uppercased()])
        #expect(WinAIModels.holder(gemma, processes: [runner]) == "Ollama")
        let other = AIModels.RunningCommand(path: "C:\\x\\ollama.exe", args: ["ollama.exe", "serve"])
        #expect(WinAIModels.holder(gemma, processes: [other]) == nil)
        let dockerModel = AIModels.Model(app: .docker, name: "m", target: docker + "\\manifests\\sha256\\x", files: [], paths: [])
        let desktop = AIModels.RunningCommand(path: "C:\\Program Files\\Docker\\Docker\\Docker Desktop.exe", args: [])
        #expect(WinAIModels.holder(dockerModel, processes: [desktop]) == "Docker")
        #expect(WinAIModels.holder(dockerModel, processes: [other]) == nil)
        #expect(WinAIModels.holder(gemma, processes: [desktop]) == nil, "Docker Desktop holds only Docker's models")
    }

    @Test func useComesOnlyFromOllamasLogOrAHolderAndNoModelIsEverTicked() throws {
        let gemma = try #require(rows().first)
        let hex = String(repeating: "a", count: 64)
        let old = WinAIModels.item(gemma, bytes: 10, loads: [hex: now.addingTimeInterval(-90 * 86_400)], processes: [], now: now)
        #expect(old.use.fact == .loaded(now.addingTimeInterval(-90 * 86_400)))
        #expect(DiskUseRules.side(old.use.state) == .notInUse && !old.ticked, "unused for 90 days and still unticked")
        #expect(old.label == .plain("Ollama · gemma4:26b, gemma4:latest") && old.paths == gemma.paths && old.category == .aiModels)
        let held = WinAIModels.item(gemma, bytes: 10, loads: [:],
                                    processes: [AIModels.RunningCommand(path: "C:\\o.exe", args: [blob(w1)])], now: now)
        #expect(held.use.fact == .running("Ollama"))
        let lm = AIModels.Model(app: .lmStudio, name: "pub/m", target: home + "\\.lmstudio\\models\\pub\\m", files: [], paths: [])
        let unknown = WinAIModels.item(lm, bytes: nil, loads: [hex: now], processes: [], now: now)
        #expect(unknown.use.fact == nil && DiskUseRules.side(unknown.use.state) == .unknown, "file dates are never a use")
    }

    /// T109: a moved store is taken in its plain form, once, after the defaults; one that would put the owner's own
    /// files in reach - a drive's root, the home, %LOCALAPPDATA% or a folder above them - or is not a plain path is
    /// dropped.
    @Test func aMovedStoreIsTakenOnlyWhenItCannotWidenWhatMayMove() {
        let s = WinAIModels.stores(local: local, home: home,
                                   ollama: ["D:/AI/ollama/", "\"D:\\AI\\ollama\"", ollama.uppercased(), "D:\\", "C:\\Users",
                                            home, local, "relative\\models", "\\\\server\\share\\m", "", "E:\\o\\..\\x"],
                                   lmStudio: ["X:\\LM Studio\\models", "C:\\", "C:\\Users\\me\\AppData"])
        #expect(s.ollama == [ollama, "D:\\AI\\ollama"], "the default once (case-blind), the moved one once, the rest dropped")
        #expect(s.lmStudio == WinAIModels.lmStudio(home: home) + ["X:\\LM Studio\\models"])
        #expect(s.isMoved("d:\\ai\\ollama", home: home) && !s.isMoved(ollama, home: home))
        #expect(WinAIModels.stores(local: local, home: home, ollama: [], lmStudio: []) == .defaults(home: home))
    }

    @Test func aMovedStoresModelsAreRemovableNamedAndReleasedButItsNeighboursAreNot() throws {
        let moved = "D:\\AI Models\\ollama", lm = "X:\\LM Studio\\models"
        let s = WinAIModels.stores(local: local, home: home, ollama: [moved], lmStudio: [lm])
        let r = WinAIModels.ollamaModels(store: moved, manifests: [
            "registry.ollama.ai/library/qwen3/8b": manifest(weights: w2, others: [lic])])
            .map { WinAIModels.named($0, store: moved, stores: s, home: home) }
        let qwen = try #require(r.first)
        #expect(qwen.name == "qwen3:8b (D:\\AI Models\\ollama)", "a moved store's row names its folder")
        let tag: String = moved + "\\manifests\\registry.ollama.ai\\library\\qwen3\\8b"
        let weights: String = moved + "\\blobs\\sha256-" + String(w2.dropFirst(7))
        let licence: String = moved + "\\blobs\\sha256-" + String(lic.dropFirst(7))
        #expect(Set(qwen.paths) == [tag, weights, licence], "its manifest, weights and licence, which no other model there names")
        func removable(_ p: String, _ stores: WinAIModels.Stores?) -> Bool {
            WinDiskRules.isRemovable(p, resolved: p, local: local, home: home, aiStores: stores)
        }
        #expect(qwen.paths.allSatisfy { removable($0, s) })
        #expect(!qwen.paths.contains { removable($0, nil) }, "without the stores read for this move, outside every root")
        #expect(removable(lm + "\\pub\\model", s))
        for p in [moved, moved + "\\blobs", moved + "\\id_ed25519", "D:\\AI Models\\other", lm, "X:\\LM Studio\\settings.json"] {
            #expect(!removable(p, s), "\(p)")
        }
        let defaultRow = try #require(rows().first)
        #expect(WinAIModels.named(defaultRow, store: ollama, stores: s, home: home) == defaultRow, "a default store's row keeps its name")
        #expect(WinAIModels.app(of: qwen.paths[1], local: local, home: home, stores: s) == .ollama)
        #expect(WinAIModels.app(of: lm + "\\pub\\model", local: local, home: home, stores: s) == .lmStudio)
        let runner = AIModels.RunningCommand(path: "C:\\o\\ollama.exe", args: ["--model", qwen.paths[1].lowercased()])
        let held = WinAIModels.release(paths: qwen.paths, local: local, home: home, stores: s, processes: [runner], index: nil)
        #expect(held.problem == .refused(.appRunning("Ollama")), "a moved store's model is held as a default one is")
        let free = WinAIModels.release(paths: qwen.paths, local: local, home: home, stores: s, processes: [], index: nil)
        #expect(free.problem == nil)
        let unknown = WinAIModels.release(paths: qwen.paths, local: local, home: home, processes: [], index: nil)
        #expect(unknown.problem == .outsideTheSafeFolders(qwen.paths[0]), "a store not read this time is outside")
    }

    @Test func releaseRefusesAHeldModelAndTakesDockersOutOfItsIndex() throws {
        let other = "sha256:" + String(repeating: "e", count: 64)
        let index = try JSONSerialization.data(withJSONObject: ["models": [["id": w1, "tags": ["a"], "files": []],
                                                                           ["id": other, "tags": ["b"], "files": []]],
                                                            "version": 1])
        let manifest = docker + "\\manifests\\sha256\\" + String(repeating: "a", count: 64)
        let free = WinAIModels.release(paths: [manifest], local: local, home: home, processes: [], index: index)
        #expect(free.problem == nil)
        let kept = try #require(free.newIndex.flatMap(AIModels.dockerIndex))
        #expect(kept.map(\.id) == [other])
        let desktop = AIModels.RunningCommand(path: "C:\\P\\Docker Desktop.exe", args: [])
        let busy = WinAIModels.release(paths: [manifest], local: local, home: home, processes: [desktop], index: index)
        #expect(busy.problem == .refused(.appRunning("Docker")) && busy.newIndex == nil)
        let ollamaFree = WinAIModels.release(paths: rows()[0].paths, local: local, home: home, processes: [], index: index)
        #expect(ollamaFree.problem == nil && ollamaFree.newIndex == nil, "only Docker's index is rewritten")
        let outside = WinAIModels.release(paths: [home + "\\Documents\\x"], local: local, home: home, processes: [], index: nil)
        #expect(outside.problem == .outsideTheSafeFolders(home + "\\Documents\\x"))
    }

    /// T113: no process list from Windows right before a model goes (T108) is unknown, never "nothing holds it": the
    /// model stays, and Docker's index is not rewritten while Docker Desktop may own it. Before, a refused walk read as
    /// an empty list and Ollama's loaded weights or Docker's models.json were moved under the running app.
    @Test func noProcessListKeepsTheModel() {
        let unread = Refusal.held(WinPieceHold(restartDeletes: 0, openIn: [], openUnread: true))
        let ollamaRow = WinAIModels.release(paths: rows()[0].paths, local: local, home: home, processes: nil, index: nil)
        #expect(ollamaRow.problem == .refused(unread) && ollamaRow.newIndex == nil)
        let index = try? JSONSerialization.data(withJSONObject: ["models": [["id": w1, "tags": ["a"], "files": []]]])
        let manifest = docker + "\\manifests\\sha256\\" + String(repeating: "a", count: 64)
        let dockerRow = WinAIModels.release(paths: [manifest], local: local, home: home, processes: nil, index: index)
        #expect(dockerRow.problem == .refused(unread) && dockerRow.newIndex == nil, "Docker's index stays as it is")
    }
}
