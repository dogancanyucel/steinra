import Foundation
import PulseCore
import Testing
@testable import PulseWinProbes

/// T103 (the Mac's T72 on Windows), on a made-up home in a throwaway folder: every tag of an Ollama model is read
/// (the Mac's walk once skipped the second), its size is what removing frees, its last load comes from Ollama's log
/// under %LOCALAPPDATA%\Ollama, Docker's, LM Studio's, GPT4All's and Whisper's models are rows and their other files are
/// not. Nothing here moves a file. The laptop has no model store but Docker's empty index (2026-12-05).
@Suite struct AIModelFoldersTests {
    let base: String
    let places: DiskFolders.Places
    let fm = FileManager.default
    let a = String(repeating: "a", count: 64), b = String(repeating: "b", count: 64), c = String(repeating: "c", count: 64)

    init() {
        let tmp = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\")
        base = (tmp.hasSuffix("\\") ? tmp : tmp + "\\") + "steinra-ai-" + UUID().uuidString
        places = DiskFolders.Places(local: base + "\\Local", home: base + "\\Home")
    }

    func write(_ path: String, _ data: Data) throws {
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        // Written in place, not through `createFile` (DiskFoldersTests: its rename failed under the suite's load).
        try data.write(to: URL(fileURLWithPath: path))
    }

    func manifest(_ weights: String, _ licence: String) -> Data {
        try! JSONSerialization.data(withJSONObject: ["schemaVersion": 2, "layers": [
            ["digest": "sha256:" + weights, "mediaType": "application/vnd.ollama.image.model"],
            ["digest": "sha256:" + licence, "mediaType": "application/vnd.ollama.image.license"]]])
    }

    func clean() { try? fm.removeItem(atPath: base) }

    @Test func everyStoreGivesOneRowPerModelWithItsSizeAndOllamasLoad() throws {
        defer { clean() }
        let o = WinAIModels.ollama(home: places.home), lib = o + "\\manifests\\registry.ollama.ai\\library"
        try write(lib + "\\gemma4\\26b", manifest(a, c))
        try write(lib + "\\gemma4\\latest", manifest(a, c))
        try write(lib + "\\qwen3\\8b", manifest(b, c))
        try write(o + "\\blobs\\sha256-" + a, Data(count: 5000))
        try write(o + "\\blobs\\sha256-" + b, Data(count: 3000))
        try write(o + "\\blobs\\sha256-" + c, Data(count: 10))
        let log = "time=2026-12-01T09:00:00.000+01:00 level=INFO msg=\"starting llama server\" cmd=\"C:\\\\x\\\\ollama.exe runner --model "
            + o.replacingOccurrences(of: "\\", with: "\\\\") + "\\\\blobs\\\\sha256-" + b + "\"\n"
        try write(WinAIModels.ollamaLogs(local: places.local) + "\\server.log", Data(log.utf8))
        let d = WinAIModels.docker(home: places.home)
        try write(d + "\\models.json", try JSONSerialization.data(withJSONObject: ["models": [
            ["id": "sha256:" + a, "tags": ["ai/smollm2:latest"], "files": ["sha256:" + b]]]]))
        try write(d + "\\manifests\\sha256\\" + a, Data(count: 200))
        try write(d + "\\blobs\\sha256\\" + b, Data(count: 700))
        try write(places.home + "\\.lmstudio\\models\\lmstudio-community\\Phi-4\\phi-4.gguf", Data(count: 900))
        try write(places.home + "\\.lmstudio\\models\\lmstudio-community\\Phi-4\\sub\\mmproj.gguf", Data(count: 100))
        try write(WinAIModels.gpt4All(local: places.local) + "\\Llama-3.gguf", Data(count: 400))
        try write(WinAIModels.gpt4All(local: places.local) + "\\GPT4All.ini", Data(count: 4))
        try write(places.home + "\\.cache\\whisper\\base.pt", Data(count: 300))

        let g = AIModelFolders.scan(places)
        #expect(g.category == .aiModels && g.note == nil)
        let byName = Dictionary(uniqueKeysWithValues: g.items.map { item -> (String, WinDiskItem) in
            guard case .plain(let name) = item.label else { return ("", item) }
            return (name, item)
        })
        #expect(Set(byName.keys) == ["Ollama · gemma4:26b, gemma4:latest", "Ollama · qwen3:8b", "Docker · ai/smollm2:latest",
                                      "LM Studio · lmstudio-community/Phi-4", "GPT4All · Llama-3.gguf", "Whisper · base.pt"],
                "both gemma4 tags are read, and GPT4All's settings file is no model")
        let gemma = try #require(byName["Ollama · gemma4:26b, gemma4:latest"])
        #expect(gemma.bytes == UInt64(5000 + 2 * manifest(a, c).count), "its weights and both manifests; the shared licence stays")
        #expect(gemma.use.fact == nil, "no log line names its weights")
        let qwen = try #require(byName["Ollama · qwen3:8b"])
        #expect(qwen.use.fact?.date != nil, "Ollama's log under %LOCALAPPDATA%\\Ollama dates its last load")
        #expect(byName["Docker · ai/smollm2:latest"]?.bytes == 900)
        #expect(byName["LM Studio · lmstudio-community/Phi-4"]?.bytes == 1000)
        #expect(g.items.allSatisfy { !$0.ticked }, "a model is never ticked")
        for item in g.items {
            for p in item.paths {
                let real = try #require(DiskFolders.finalPath(p), "\(p)")
                #expect(WinDiskRules.isRemovable(p, resolved: real, local: places.local, home: places.home), "\(p)")
            }
        }
        #expect(DiskFolders.scan(places, running: [], categories: [.aiModels]).first?.items.count == 6,
                "Clean up disk's scan reads the category through the same reader")
    }

    @Test func aHomeWithNoStoreHasNothingAndDockersEmptyIndexIsNoRow() throws {
        defer { clean() }
        #expect(AIModelFolders.scan(places) == WinDiskGroup(category: .aiModels, items: [], note: .nothingCached))
        // The laptop's own store, 2026-12-05.
        try write(WinAIModels.docker(home: places.home) + "\\models.json", Data("{\n  \"models\": []\n}".utf8))
        #expect(AIModelFolders.scan(places) == WinDiskGroup(category: .aiModels, items: [], note: .nothingCached))
        try write(WinAIModels.docker(home: places.home) + "\\models.json", Data("not an index".utf8))
        #expect(AIModelFolders.scan(places).note == .folderUnread, "an index of another shape is unread, never empty")
    }

    /// T109: an Ollama store its server log names, LM Studio's home from its pointer and the My Models folder its
    /// settings name are read like the defaults; their rows name the folder, pass the move guard with the stores read
    /// for the move, and a folder with no weights in a moved LM Studio store is no row.
    @Test func movedStoresAreListedNamedAndMayMove() throws {
        defer { clean() }
        let moved = base + "\\Moved Models\\ollama", lmHome = base + "\\LMHome", picked = base + "\\Picked"
        try write(moved + "\\manifests\\registry.ollama.ai\\library\\qwen3\\8b", manifest(b, c))
        try write(moved + "\\blobs\\sha256-" + b, Data(count: 3000))
        try write(moved + "\\blobs\\sha256-" + c, Data(count: 10))
        let quoted = moved.replacingOccurrences(of: "\\", with: "\\\\")
        let log = "time=2026-12-01T09:00:00.000+01:00 level=INFO source=routes.go:1331 msg=\"server config\" "
            + "env=\"map[OLLAMA_LOAD_TIMEOUT:5m0s OLLAMA_MODELS:" + quoted + " OLLAMA_NOHISTORY:false]\"\n"
        try write(WinAIModels.ollamaLogs(local: places.local) + "\\server.log", Data(log.utf8))
        try write(places.home + "\\.lmstudio-home-pointer", Data((lmHome + "\r\n").utf8))
        try write(lmHome + "\\settings.json", try JSONSerialization.data(withJSONObject: ["downloadsFolder": picked]))
        try write(lmHome + "\\models\\pub\\Phi-4\\phi-4.gguf", Data(count: 900))
        try write(picked + "\\bartowski\\Qwen\\qwen.gguf", Data(count: 700))
        try write(picked + "\\bartowski\\notes\\readme.txt", Data(count: 5))

        let g = AIModelFolders.scan(places)
        let names = g.items.compactMap { item -> String? in if case .plain(let n) = item.label { return n }; return nil }
        #expect(Set(names) == ["Ollama · qwen3:8b (" + moved + ")", "LM Studio · pub/Phi-4 (" + lmHome + "\\models)",
                               "LM Studio · bartowski/Qwen (" + picked + ")"],
                "each moved store read, its rows named by folder; a folder without weights is no model")
        let stores = AIModelFolders.stores(places, ollamaLog: AIModelFolders.ollamaLogs(local: places.local))
        for item in g.items {
            for p in item.paths {
                let real = try #require(DiskFolders.finalPath(p), "\(p)")
                #expect(WinDiskRules.isRemovable(p, resolved: real, local: places.local, home: places.home, aiStores: stores), "\(p)")
                #expect(AIModelFolders.release(item, places, stores: stores).problem == nil, "\(p)")
            }
        }
    }

    /// T113: OLLAMA_MODELS comes in with the places (`Places.current()` reads it beside %LOCALAPPDATA%), so a store it
    /// names is read, and a scan of made-up places never lists the real machine's store - before, the reader asked the
    /// process and the registry itself, and a laptop with OLLAMA_MODELS set failed this suite (3 tests, 7 issues).
    @Test func theStoreOllamaModelsNamesComesWithThePlaces() throws {
        defer { clean() }
        let moved = base + "\\Variable Store"
        try write(moved + "\\manifests\\registry.ollama.ai\\library\\qwen3\\8b", manifest(b, c))
        try write(moved + "\\blobs\\sha256-" + b, Data(count: 3000))
        try write(moved + "\\blobs\\sha256-" + c, Data(count: 10))
        var named = places
        named.ollamaModels = [moved]
        let names = AIModelFolders.scan(named).items.compactMap { item -> String? in
            if case .plain(let n) = item.label { return n }; return nil
        }
        #expect(names == ["Ollama · qwen3:8b (" + moved + ")"])
        #expect(AIModelFolders.scan(places) == WinDiskGroup(category: .aiModels, items: [], note: .nothingCached),
                "the same home without the variable has no store")
    }
}
