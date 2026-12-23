import Foundation
import Testing
@testable import PulseCore

/// T72: the local AI model stores read as data — names, own and shared files, Docker's index, who holds a model.
@Suite struct AIModelsTests {
    let home = "/Users/x"
    var ollama: String { AIModels.ollama(home: home) }
    let w1 = "sha256:" + String(repeating: "a", count: 64), w2 = "sha256:" + String(repeating: "b", count: 64)
    let lic = "sha256:" + String(repeating: "c", count: 64), cfg = "sha256:" + String(repeating: "d", count: 64)

    private func manifest(weights: String?, others: [String] = [], config: String? = nil) -> Data {
        var layers: [[String: Any]] = others.map { ["digest": $0, "mediaType": "application/vnd.ollama.image.license", "size": 10] }
        if let weights { layers.insert(["digest": weights, "mediaType": "application/vnd.ollama.image.model", "size": 100], at: 0) }
        var root: [String: Any] = ["schemaVersion": 2, "layers": layers]
        if let config { root["config"] = ["digest": config, "size": 300] }
        return try! JSONSerialization.data(withJSONObject: root)
    }
    private func blob(_ d: String) -> String { ollama + "/blobs/sha256-" + d.dropFirst(7) }

    @Test func ollamaNamesReadAsOllamaListShowsThem() {
        #expect(AIModels.ollamaName("registry.ollama.ai/library/gemma4/26b") == "gemma4:26b")
        #expect(AIModels.ollamaName("registry.ollama.ai/me/tool/latest") == "me/tool:latest")
        #expect(AIModels.ollamaName("hf.co/org/repo/q4") == "hf.co/org/repo:q4")
        #expect(AIModels.ollamaName("registry.ollama.ai/library/gemma4") == nil)
        #expect(AIModels.ollamaName("registry.ollama.ai/../gemma4/26b") == nil)
    }

    @Test func aCloudManifestHasNothingOnTheDiskAndABadDigestNeverBecomesAPath() throws {
        #expect(AIModels.ollamaManifest(manifest(weights: nil, config: cfg))?.cloud == true, "no layers: a cloud model")
        #expect(AIModels.ollamaManifest(Data("not json".utf8)) == nil)
        let m = try #require(AIModels.ollamaManifest(manifest(weights: w1, others: ["sha256:../../etc", lic], config: cfg)))
        #expect(m.digests == [cfg, w1, lic])
        #expect(m.weights == w1 && !m.cloud)
        #expect(AIModels.digestHex("sha256:" + String(repeating: "g", count: 64)) == nil)
    }

    @Test func twoTagsOfOneModelAreOneRowAndASharedLicenceStays() throws {
        let rows = AIModels.ollamaModels(root: ollama, manifests: [
            "registry.ollama.ai/library/gemma4/26b": manifest(weights: w1, others: [lic], config: cfg),
            "registry.ollama.ai/library/gemma4/latest": manifest(weights: w1, others: [lic], config: cfg),
            "registry.ollama.ai/library/llama3.2/3b": manifest(weights: w2, others: [lic]),
            "registry.ollama.ai/library/gpt-oss/120b-cloud": manifest(weights: nil, config: cfg)])
        #expect(rows.map(\.name) == ["gemma4:26b, gemma4:latest", "llama3.2:3b"])
        let gemma = rows[0], llama = rows[1]
        #expect(gemma.paths == [ollama + "/manifests/registry.ollama.ai/library/gemma4/26b",
                                ollama + "/manifests/registry.ollama.ai/library/gemma4/latest", blob(w1)],
                "its weights go with it; the config the cloud manifest names stays, and so does the shared licence")
        #expect(llama.paths == [ollama + "/manifests/registry.ollama.ai/library/llama3.2/3b", blob(w2)])
        #expect(Set(gemma.files) == [blob(w1), blob(lic), blob(cfg)])
    }

    @Test func ollamasLogSaysWhenEachBlobWasLastLoaded() throws {
        let a = String(repeating: "a", count: 64), b = String(repeating: "b", count: 64)
        // The two shapes Ollama wrote on the owner's Mac (paths shortened), and lines that name no blob or no time.
        let log = """
            time=2026-11-03T17:10:00.000+01:00 level=INFO source=server.go:400 msg="starting llama server" cmd="/x/ollama runner --model /u/.ollama/models/blobs/sha256-\(a) --port 1"
            time=2026-11-10T10:27:39.874+01:00 level=INFO source=server.go:107 msg="using llama-server for model" model=/u/.ollama/models/blobs/sha256-\(a)
            time=2026-11-10T10:27:56.170+01:00 level=INFO msg="waiting for llama-server to become available"
            [GIN] sha256-\(b) without a time
            time=2026-11-04T09:00:00.000+01:00 level=INFO msg="loaded" model=/u/.ollama/models/blobs/sha256-\(b.prefix(20))
            """
        let loads = AIModels.ollamaLoads(log)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        #expect(loads == [a: try #require(iso.date(from: "2026-11-10T09:27:39.874Z"))], "the newest load; b is never named whole")
    }

    @Test func dockersIndexLosesOnlyTheRemovedModel() throws {
        let data = Data("""
            {"models": [{"id": "\(w1)", "tags": ["ai/smollm2:latest"], "files": ["\(w1)", "\(lic)"], "extra": 1},
                        {"id": "\(w2)", "tags": [], "files": ["\(w2)", "\(lic)"]}], "other": "kept"}
            """.utf8)
        let index = try #require(AIModels.dockerIndex(data))
        #expect(index.map(\.tags) == [["ai/smollm2:latest"], []])
        let kept = try #require(AIModels.dockerIndex(data, without: w1))
        let root = try #require(try JSONSerialization.jsonObject(with: kept) as? [String: Any])
        #expect(root["other"] as? String == "kept")
        #expect((root["models"] as? [[String: Any]])?.map { $0["id"] as? String } == [w2])
        #expect(AIModels.dockerIndex(data, without: cfg) == nil, "a model the index does not hold")

        let d = AIModels.docker(home: home)
        let rows = AIModels.dockerModels(root: d, index: index, bundleExists: { $0.hasSuffix(String(repeating: "a", count: 64)) })
        let smol = try #require(rows.first { $0.name == "ai/smollm2:latest" })
        let hexA = String(repeating: "a", count: 64)
        #expect(smol.paths == [d + "/manifests/sha256/" + hexA, d + "/bundles/sha256/" + hexA, d + "/blobs/sha256/" + hexA],
                "the blob the other model also lists stays")
        #expect(rows.contains { $0.name == String(repeating: "b", count: 12) }, "an untagged model is named by its id")
        #expect(AIModels.dockerID(manifest: smol.target, home: home) == w1)
        #expect(AIModels.dockerID(manifest: ollama + "/manifests/x", home: home) == nil)
    }

    @Test func aModelIsHeldWhileARunnerNamesItsFileOrDockerDesktopRuns() {
        let gemma = AIModels.Model(app: .ollama, name: "gemma4:26b", target: "t", files: [blob(w1), blob(lic)], paths: [blob(w1)])
        let docker = AIModels.Model(app: .docker, name: "smol", target: "t", files: [], paths: ["p"])
        // Measured 2026-11-22 with llama3.2:3b loaded: Ollama starts llama.cpp's server with the blob's path.
        let runner = AIModels.RunningCommand(path: "/Applications/Ollama.app/Contents/Resources/llama-server",
                                             args: ["/Applications/Ollama.app/Contents/Resources/llama-server", "--model", blob(w1),
                                                    "--port", "53734", "--host", "127.0.0.1", "-ngl", "0"])
        let desktop = AIModels.RunningCommand(path: "/Applications/Docker.app/Contents/MacOS/com.docker.backend", args: [])
        let serve = AIModels.RunningCommand(path: "/usr/local/bin/ollama", args: ["ollama", "serve"])
        #expect(AIModels.holder(gemma, processes: [runner]) == "Ollama")
        #expect(AIModels.holder(gemma, processes: [serve, desktop]) == nil, "a server with nothing loaded holds nothing")
        #expect(AIModels.holder(docker, processes: [desktop]) == "Docker")
        #expect(AIModels.holder(docker, processes: [runner]) == nil)
    }

    @Test func modelFilesAreRemovableButNeverAStoreItsIndexOrOutside() {
        func removable(_ p: String) -> Bool { DiskRules.isRemovable(p, home: home, hasFinishedFile: { _ in false }, resolve: { $0 }) }
        #expect(removable(blob(w1)))
        #expect(removable(ollama + "/manifests/registry.ollama.ai/library/gemma4/26b"))
        #expect(removable(home + "/.lmstudio/models/lmstudio-community/Qwen3-8B-GGUF"))
        #expect(removable(home + "/.cache/whisper/large-v3.pt"))
        #expect(!removable(ollama + "/blobs"))
        #expect(!removable(ollama))
        #expect(!removable(home + "/.ollama/id_ed25519"), "Ollama's key sits beside the store")
        #expect(!removable(AIModels.docker(home: home) + "/models.json"), "the index is rewritten, never moved")
        #expect(AIModels.app(of: blob(w1), home: home) == .ollama)
        #expect(AIModels.app(of: home + "/.cache/huggingface/hub/x", home: home) == nil)
    }

    /// T124 (the laptop's b01c15f3): a store the owner moved Ollama or LM Studio to is a store, plainly written, never
    /// "/", a volume's root, the home or a folder above it; its files may go only while it is read as a store.
    @Test func aMovedStoreIsTakenOnlyAsAPlainFolderAwayFromTheHome() {
        let s = AIModels.stores(home: home, ollama: ["/Volumes/Big/ollama/", "\"/Volumes/Big/ollama\"", "/", "/Volumes/Big",
                                                    home, "/Users", "relative/models", "~/models", "/Volumes/Big/../x",
                                                    "/a//b", ""],
                                lmStudio: ["/Volumes/Big/lm", home + "/Models"])
        #expect(s.ollama == [ollama, "/Volumes/Big/ollama"])
        #expect(s.lmStudio == AIModels.lmStudio(home: home) + ["/Volumes/Big/lm", home + "/Models"])
        #expect(s.isMoved("/Volumes/Big/ollama", home: home) && !s.isMoved(ollama, home: home))
        let moved = "/Volumes/Big/ollama/blobs/sha256-" + w1
        func removable(_ p: String, _ stores: AIModels.Stores?) -> Bool {
            DiskRules.isRemovable(p, home: home, hasFinishedFile: { _ in false }, aiStores: stores, resolve: { $0 })
        }
        #expect(removable(moved, s))
        #expect(!removable(moved, nil), "a store no longer read as one lets nothing go")
        #expect(!removable("/Volumes/Big/ollama/blobs", s))
        #expect(AIModels.app(of: moved, home: home, stores: s) == .ollama)
        #expect(AIModels.app(of: "/Volumes/Big/lm/pub/m", home: home, stores: s) == .lmStudio)
        #expect(AIModels.app(of: moved, home: home) == nil)
        let m = AIModels.Model(app: .ollama, name: "qwen3:8b", target: moved, files: [], paths: [])
        #expect(AIModels.named(m, store: "/Volumes/Big/ollama", stores: s, home: home).name == "qwen3:8b (/Volumes/Big/ollama)")
        #expect(AIModels.named(m, store: ollama, stores: s, home: home).name == "qwen3:8b")
    }

    @Test func onlyModelFilesAtTheTopOfGPT4AllAndWhisperAreModels() {
        #expect(AIModels.isModelFile("Meta-Llama-3-8B.Q4_0.gguf", app: .gpt4All))
        #expect(!AIModels.isModelFile("GPT4All.ini", app: .gpt4All))
        #expect(AIModels.isModelFile("large-v3.pt", app: .whisper))
        #expect(!AIModels.isModelFile("large-v3.pt", app: .gpt4All))
    }

    /// T109: the folder Ollama's server logged at each start, in the three shapes seen - Windows' Go-quoted path
    /// (ollama/ollama issue 8892, 0.5.7), the slog line with a folder holding spaces, and a Mac path.
    @Test func ollamasLoggedStoresAreEveryFolderItsServerStartedWith() {
        let log = #"""
        2025/02/06 15:34:24 routes.go:1187: INFO server config env="map[CUDA_VISIBLE_DEVICES: OLLAMA_MAX_QUEUE:512 OLLAMA_MODELS:C:\\Users\\you\\.ollama\\models OLLAMA_MULTIUSER_CACHE:false OLLAMA_NOHISTORY:false ROCR_VISIBLE_DEVICES:]"
        time=2026-12-01T09:00:00.000+01:00 level=INFO source=routes.go:1331 msg="server config" env="map[OLLAMA_LOAD_TIMEOUT:5m0s OLLAMA_MODELS:D:\\AI Models\\ollama OLLAMA_NOHISTORY:false OLLAMA_NOPRUNE:false]"
        time=2026-12-02T09:00:00.000+01:00 level=INFO source=routes.go:1331 msg="server config" env="map[OLLAMA_MODELS:D:\\AI Models\\ollama OLLAMA_NOHISTORY:false]"
        time=2026-12-02T09:00:01.000+01:00 level=INFO msg="OLLAMA_MODELS:E:\\not\\a\\config line"
        time=2026-12-03T09:00:00.000+01:00 level=INFO msg="server config" env="map[OLLAMA_MAX_QUEUE:512 OLLAMA_MODELS:/Users/me/.ollama/models]"
        """#
        #expect(AIModels.ollamaLoggedStores(log) == [#"C:\Users\you\.ollama\models"#, #"D:\AI Models\ollama"#,
                                                     "/Users/me/.ollama/models"],
                "each folder once, oldest first, a space inside a folder name kept, a line that is not the config ignored")
        #expect(AIModels.ollamaLoggedStores("") == [])
        #expect(AIModels.ollamaLoggedStores(#"msg="server config" env="map[OLLAMA_MODELS: OLLAMA_NOHISTORY:false]""#) == [],
                "an empty value is no store")
    }

    /// T109: LM Studio's home pointer and My Models folder; the settings file's other keys (tokens) are never read.
    @Test func lmStudiosPointerAndMyModelsFolderAreRead() throws {
        #expect(AIModels.lmStudioHome(pointer: "X:\\LM Studio\r\n") == "X:\\LM Studio")
        #expect(AIModels.lmStudioHome(pointer: "\"/Volumes/Big/lmstudio\"\n") == "/Volumes/Big/lmstudio")
        #expect(AIModels.lmStudioHome(pointer: "  \n") == nil)
        let settings = try JSONSerialization.data(withJSONObject: ["downloadsFolder": "D:\\Models", "hfDownloadToken": "x"])
        #expect(AIModels.lmStudioDownloads(settings) == "D:\\Models")
        #expect(AIModels.lmStudioDownloads(Data("{\"downloadsFolder\": \" \"}".utf8)) == nil)
        #expect(AIModels.lmStudioDownloads(Data("{\"downloadsFolder\": 3}".utf8)) == nil)
        #expect(AIModels.lmStudioDownloads(Data("not json".utf8)) == nil)
    }

    @Test func anLMStudioFolderIsAModelOnlyWithWeightsInIt() {
        #expect(AIModels.isLMStudioModel(["D:\\M\\pub\\phi\\phi-4.Q4_K_M.gguf"], in: "D:\\M\\pub\\phi"))
        #expect(AIModels.isLMStudioModel(["/m/pub/qwen-mlx/model.safetensors", "/m/pub/qwen-mlx/config.json"], in: "/m/pub/qwen-mlx"))
        #expect(!AIModels.isLMStudioModel(["D:\\Photos\\2024\\May\\a.jpg", "D:\\Photos\\2024\\May\\gguf"], in: "D:\\Photos\\2024\\May"))
        #expect(!AIModels.isLMStudioModel([], in: "/m/pub/empty"))
        // T196: LM Studio keeps a model's weights right in its folder. Deeper ones are something else's: a project under a
        // folder the owner pointed LM Studio at was offered whole.
        #expect(!AIModels.isLMStudioModel(["/Users/me/Projects/game/tools/assets/voice.gguf", "/Users/me/Projects/game/tools/main.py"],
                                          in: "/Users/me/Projects/game/tools"))
        #expect(!AIModels.isLMStudioModel(["D:\\Projects\\game\\tools\\assets\\voice.gguf"], in: "D:\\Projects\\game\\tools"))
        #expect(AIModels.isLMStudioModel(["/m/pub/qwen/1_Pooling/config.json", "/m/pub/qwen/model.safetensors"], in: "/m/pub/qwen"))
    }

    @Test func aModelIsNeverTickedForTheOwnerWhateverItsUse() {
        let old = DiskUse(.loaded(Date(timeIntervalSince1970: 0)), now: Date())
        #expect(old.state != .inUse)
        #expect(!DiskUseRules.ticked(.aiModels, old))
        #expect(!DiskUseRules.ticked(.aiModels, DiskUse(.noModelUsesThem, now: Date())))
    }
}
