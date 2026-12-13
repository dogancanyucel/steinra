import Foundation
import Synchronization
import Testing
@testable import PulseCore
@testable import PulseProbes

/// T72 against a real temporary folder tree: Ollama's and Docker's stores read, a held model refused, Docker's index
/// rewritten before its files go.
@Suite struct AIModelProbeTests {
    final class Log: Sendable {
        let calls = Mutex<[String]>([])
        func add(_ s: String) { calls.withLock { $0.append(s) } }
        var all: [String] { calls.withLock { $0 } }
    }

    let home: String
    let hex = (a: String(repeating: "a", count: 64), b: String(repeating: "b", count: 64), c: String(repeating: "c", count: 64),
               d: String(repeating: "d", count: 64))
    var ollama: String { AIModels.ollama(home: home) }
    var docker: String { AIModels.docker(home: home) }

    init() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-ai-\(UUID().uuidString)").path
        let fm = FileManager.default
        func write(_ rel: String, _ data: Data) throws {
            try fm.createDirectory(atPath: (rel as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            fm.createFile(atPath: rel, contents: data)
        }
        func manifest(_ weights: String) -> Data {
            Data(#"{"config":{"digest":"sha256:\#(hex.c)"},"layers":[{"digest":"sha256:\#(weights)","mediaType":"application/vnd.ollama.image.model"}]}"#.utf8)
        }
        try write(ollama + "/manifests/registry.ollama.ai/library/gemma4/26b", manifest(hex.a))
        try write(ollama + "/manifests/registry.ollama.ai/library/llama3.2/3b", manifest(hex.b))
        // A second tag beside another in one model folder, as gemma4's e4b and 26b sit on the owner's Mac: the walk
        // once stopped at the first tag file of a folder and never read gemma4:26b (18.6 GB).
        try write(ollama + "/manifests/registry.ollama.ai/library/llama3.2/1b", manifest(hex.d))
        try write(ollama + "/blobs/sha256-" + hex.d, Data(count: 10_000))
        try write(ollama + "/blobs/sha256-" + hex.a, Data(count: 200_000))
        try write(ollama + "/blobs/sha256-" + hex.b, Data(count: 100_000))
        try write(ollama + "/blobs/sha256-" + hex.c, Data(count: 300))
        try write(docker + "/models.json", Data("""
            {"models":[{"id":"sha256:\(hex.a)","tags":["ai/smollm2:latest"],"files":["sha256:\(hex.b)"]}]}
            """.utf8))
        try write(docker + "/manifests/sha256/" + hex.a, Data("{}".utf8))
        try write(docker + "/blobs/sha256/" + hex.b, Data(count: 50_000))
        try write(home + "/.ollama/logs/server-2.log", Data("""
            time=2026-11-10T10:27:39.874+01:00 level=INFO msg="using llama-server for model" model=\(ollama)/blobs/sha256-\(hex.a)
            """.utf8))
        try write(home + "/.cache/whisper/base.pt", Data(count: 1_000))
        try write(home + "/.cache/whisper/notes.txt", Data(count: 10))
        try write(home + "/.lmstudio/models/pub/Model-GGUF/model.gguf", Data(count: 2_000))
    }

    private func actions(_ log: Log, running: [AIModels.RunningCommand]? = []) -> DiskProbe.Actions {
        DiskProbe.Actions(moveToTrash: { log.add("trash " + $0) }, erase: { log.add("erase " + $0) },
                          run: { _, _ in (0, nil) }, admin: { log.add("admin " + $0) }, hasFinishedFile: { _ in false },
                          processes: { running })
    }

    @Test func everyStoreIsReadOneRowPerModelWithWhatRemovingFrees() throws {
        let g = AIModelProbe.scan(home: home, now: Date(), processes: [])
        #expect(g.note == nil)
        #expect(Set(g.items.map(\.label)) == ["Ollama · gemma4:26b", "Ollama · llama3.2:1b", "Ollama · llama3.2:3b", "Docker · ai/smollm2:latest",
                                              "Whisper · base.pt", "LM Studio · pub/Model-GGUF"])
        let gemma = try #require(g.items.first { $0.label == "Ollama · gemma4:26b" })
        #expect(gemma.paths == [ollama + "/manifests/registry.ollama.ai/library/gemma4/26b", ollama + "/blobs/sha256-" + hex.a],
                "the config both manifests name stays")
        #expect((gemma.bytes ?? 0) >= 200_000)
        #expect(gemma.use.fact.map { if case .loaded = $0 { true } else { false } } == true, "dated by Ollama's log")
        #expect(g.items.first { $0.label == "Ollama · llama3.2:3b" }?.use.state == .unknown, "no log line: unknown, never unused")
        #expect(g.items.first { $0.label == "Whisper · base.pt" }?.use.state == .unknown, "a file's dates cannot tell")
        #expect(g.items.allSatisfy { !$0.ticked })
    }

    /// T123 (the laptop's 490823d9): no process list right before the move is unknown, never "nothing runs" — read as
    /// empty, a model Ollama had loaded went to the Trash under it.
    @Test func aModelStaysWhenMacOSGivesNoProcessList() throws {
        let g = AIModelProbe.scan(home: home, now: Date(), processes: nil)
        let gemma = try #require(g.items.first { $0.label == "Ollama · gemma4:26b" })
        let log = Log()
        let out = DiskProbe.remove([gemma], home: home, actions: actions(log, running: nil))
        #expect(log.all.isEmpty)
        #expect(out.failed.first?.problems == [.refused(.processesUnread)])
        #expect(out.done.isEmpty)
    }

    @Test func aLoadedModelIsInUseAndItsRemovalRefused() throws {
        let runner = AIModels.RunningCommand(path: "/Applications/Ollama.app/Contents/Resources/ollama",
                                             args: ["ollama", "runner", "--model", ollama + "/blobs/sha256-" + hex.a])
        let g = AIModelProbe.scan(home: home, now: Date(), processes: [runner])
        let gemma = try #require(g.items.first { $0.label == "Ollama · gemma4:26b" })
        #expect(gemma.use.state == .inUse && gemma.use.fact == .running("Ollama"))
        let log = Log()
        let out = DiskProbe.remove([gemma], home: home, actions: actions(log, running: [runner]))
        #expect(log.all.isEmpty)
        #expect(out.failed.first?.problems == [.refused(.appRunning("Ollama"))])
        let freed = DiskProbe.remove([gemma], home: home, actions: actions(log))
        #expect(freed.done == [gemma.id])
        #expect(log.all == gemma.paths.map { "trash " + $0 })
    }

    @Test func aDockerModelLeavesItsIndexBeforeItsFilesGoAndNeverWhileDockerRuns() throws {
        let g = AIModelProbe.scan(home: home, now: Date(), processes: [])
        let smol = try #require(g.items.first { $0.label == "Docker · ai/smollm2:latest" })
        let desktop = AIModels.RunningCommand(path: "/Applications/Docker.app/Contents/MacOS/Docker Desktop.app/Contents/MacOS/Docker Desktop", args: [])
        let log = Log()
        let refused = DiskProbe.remove([smol], home: home, actions: actions(log, running: [desktop]))
        #expect(refused.failed.first?.problems == [.refused(.appRunning("Docker"))])
        #expect(try String(contentsOfFile: docker + "/models.json", encoding: .utf8).contains(hex.a), "untouched while Docker runs")
        let out = DiskProbe.remove([smol], home: home, actions: actions(log))
        #expect(out.done == [smol.id])
        #expect(log.all == smol.paths.map { "trash " + $0 })
        let index = try #require(AIModels.dockerIndex(try Data(contentsOf: URL(fileURLWithPath: docker + "/models.json"))))
        #expect(index.isEmpty)
    }

    /// T124 (the laptop's b01c15f3 and 2b89a96c): models in a folder Ollama or LM Studio was moved to are listed, each
    /// row naming the folder; a folder there with no weights is no model; the variable comes from the caller, so a
    /// scan of a made-up home never reads the real Mac's; and a moved store's model goes only while the store is read
    /// again right before the move.
    @Test func aMovedStoresModelsAreListedNamedAndGoOnlyWhileItIsAStore() throws {
        let ext = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-ai-ext-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: ext); try? FileManager.default.removeItem(atPath: home) }
        let fm = FileManager.default
        func write(_ p: String, _ data: Data) throws {
            try fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            fm.createFile(atPath: p, contents: data)
        }
        let byVariable = ext + "/ollama", byLog = ext + "/old-ollama", lm = ext + "/lm"
        let manifest = Data(#"{"config":{"digest":"sha256:\#(hex.c)"},"layers":[{"digest":"sha256:\#(hex.a)","mediaType":"application/vnd.ollama.image.model"}]}"#.utf8)
        for store in [byVariable, byLog] {
            try write(store + "/manifests/registry.ollama.ai/library/qwen3/8b", manifest)
            try write(store + "/blobs/sha256-" + hex.a, Data(count: 1_000))
        }
        try write(home + "/.ollama/logs/server.log", Data("""
            time=2026-12-01T09:00:00.000+01:00 level=INFO msg="server config" env="map[OLLAMA_MAX_QUEUE:512 OLLAMA_MODELS:\(byLog) OLLAMA_NOHISTORY:false]"
            """.utf8))
        try write(home + "/.lmstudio/settings.json", Data(#"{"downloadsFolder":"\#(lm)","hfToken":"never read"}"#.utf8))
        try write(lm + "/pub2/Real/model.gguf", Data(count: 500))
        try write(lm + "/pub2/Empty/readme.txt", Data(count: 5))

        func text(_ l: DiskLabel) -> String { if case .plain(let t) = l { t } else { "" } }
        let g = AIModelProbe.scan(home: home, now: Date(), processes: [], ollamaModels: [byVariable])
        let labels = Set(g.items.map { text($0.label) })
        #expect(labels.isSuperset(of: ["Ollama · qwen3:8b (\(byVariable))", "Ollama · qwen3:8b (\(byLog))",
                                       "LM Studio · pub2/Real (\(lm))"]))
        #expect(!labels.contains { $0.contains("Empty") }, "no weights, no model")
        #expect(!AIModelProbe.scan(home: home, now: Date(), processes: []).items.contains { text($0.label).contains(byVariable) },
                "the variable is the caller's")

        let qwen = try #require(g.items.first { text($0.label) == "Ollama · qwen3:8b (\(byVariable))" })
        let log = Log()
        let refused = DiskProbe.remove([qwen], home: home, actions: actions(log))
        #expect(log.all.isEmpty && refused.failed.first?.problems == [.outsideTheSafeFolders(qwen.target)],
                "a store not read again as one lets nothing go")
        var a = actions(log)
        a.aiStores = { AIModelProbe.stores(home: $0, ollamaModels: [byVariable], ollamaLog: AIModelProbe.ollamaLogs(home: $0)) }
        let out = DiskProbe.remove([qwen], home: home, actions: a)
        #expect(out.done == [qwen.id])
        #expect(log.all == qwen.paths.map { "trash " + $0 })
    }
}
