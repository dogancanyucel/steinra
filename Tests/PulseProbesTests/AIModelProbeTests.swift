import Foundation
import Synchronization
import Testing
import TestSupport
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

    let made = TestFolder("pulse-ai")
    let home: String
    let hex = (a: String(repeating: "a", count: 64), b: String(repeating: "b", count: 64), c: String(repeating: "c", count: 64),
               d: String(repeating: "d", count: 64))
    var ollama: String { AIModels.ollama(home: home) }
    var docker: String { AIModels.docker(home: home) }

    init() throws {
        home = made.path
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
        // The owner's own project under the folder LM Studio was pointed at, weights deep inside it (T196).
        try write(lm + "/Game/tools/assets/voice.gguf", Data(count: 500))
        try write(lm + "/Game/tools/main.py", Data(count: 5))

        func text(_ l: DiskLabel) -> String { if case .plain(let t) = l { t } else { "" } }
        let g = AIModelProbe.scan(home: home, now: Date(), processes: [], ollamaModels: [byVariable])
        let labels = Set(g.items.map { text($0.label) })
        #expect(labels.isSuperset(of: ["Ollama · qwen3:8b (\(byVariable))", "Ollama · qwen3:8b (\(byLog))",
                                       "LM Studio · pub2/Real (\(lm))"]))
        #expect(!labels.contains { $0.contains("Empty") }, "no weights, no model")
        #expect(!labels.contains { $0.contains("Game") }, "a project with weights deep inside it is no model of LM Studio's")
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

    /// T196: every kept log was held whole in memory, whatever its size: a server left in debug writes gigabytes. Only the
    /// lines asked about - a blob's load, the store's folder on the log's first lines - are kept, read a piece at a time.
    @Test func aLongLogIsReadPieceByPieceAndSaysTheSame() throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        var whole = "time=2026-11-01T09:00:00.000+01:00 level=INFO msg=\"server config\" env=\"map[OLLAMA_MODELS:/Volumes/Big/ollama OLLAMA_NOHISTORY:false]\"\n"
        var n = 0
        while whole.utf8.count < 3 * AIModelProbe.logPiece {
            n += 1
            // Of no even length, so the pieces end inside lines and inside "é".
            whole += n % 97 == 0 ? "time=2026-12-01T09:00:00.000+01:00 level=INFO model=/é/sha256-\(String(format: "%064x", n))\n"
                                 : "time=2026-12-01T09:00:00.000+01:00 level=DEBUG msg=\"vérifié \(n)\"\n"
        }
        whole += "time=2026-12-02T09:00:00.000+01:00 level=INFO model=/x/sha256-\(hex.b)"  // the line still being written
        #expect(FileManager.default.createFile(atPath: home + "/.ollama/logs/server.log", contents: Data(whole.utf8)))
        let read = AIModelProbe.ollamaLogs(home: home), loads = AIModels.ollamaLoads(read), asWhole = AIModels.ollamaLoads(whole)
        #expect(asWhole.count == n / 97 + 1 && asWhole.allSatisfy { loads[$0.key] == $0.value })
        #expect(loads[hex.a] != nil, "the other kept log")
        #expect(AIModels.ollamaLoggedStores(read) == ["/Volumes/Big/ollama"])
        #expect(read.utf8.count < whole.utf8.count / 20, "\(read.utf8.count) of \(whole.utf8.count) bytes kept")
        // Each piece is let go as the next is read: a 302 MB log stood in memory whole, 307 MB against 6 (measured 2026-12-22).
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/PulseProbes/AIModelProbe.swift"), encoding: .utf8)
        #expect(source.contains("while autoreleasepool(invoking: more) {}"))
    }

    /// T206: `ollama cp gemma4:26b mine` after the scan makes a second model of the same weights: removing the first took them away
    /// from it. A manifest that cannot be understood may name any file: no model of its store is listed.
    @Test func aModelAnotherOneSharesSinceTheScanStays() throws {
        let library = ollama + "/manifests/registry.ollama.ai/library", log = Log(), fm = FileManager.default
        let gemma = try #require(AIModelProbe.scan(home: home, now: Date(), processes: []).items.first { $0.label == "Ollama · gemma4:26b" })
        for name in ["mine", "a-first"] {
            try fm.createDirectory(atPath: library + "/" + name, withIntermediateDirectories: true)
            try fm.copyItem(atPath: library + "/gemma4/26b", toPath: library + "/" + name + "/latest")
            #expect(DiskProbe.remove([gemma], home: home, actions: actions(log)).failed.first?.problems == [.touchedSinceTheScan(gemma.target)], "\(name)")
            try fm.removeItem(atPath: library + "/" + name)
        }
        #expect(log.all.isEmpty)
        fm.createFile(atPath: library + "/gemma4/.DS_Store", contents: Data("x".utf8))
        #expect(AIModelProbe.scan(home: home, now: Date(), processes: []).items.contains(gemma), "the Finder's own file is no manifest")
        fm.createFile(atPath: library + "/gemma4/odd", contents: Data("not json".utf8))
        let g = AIModelProbe.scan(home: home, now: Date(), processes: [])
        #expect(g.note == .folderUnread && !g.items.contains { "\($0.label)".contains("Ollama") } && g.items.contains { $0.label == "Whisper · base.pt" })
    }

    /// T206: two models that share a licence file: with the first gone the second is its only owner, and was refused as "changed since the
    /// scan". And a manifest that cannot be read at the press lists nothing: whose the files are nobody can say.
    @Test func twoTickedModelsThatShareAFileBothGo() throws {
        let log = Log(), trash = home + "/Trash", scanned = AIModelProbe.scan(home: home, now: Date(), processes: []).items
        try FileManager.default.createDirectory(atPath: trash, withIntermediateDirectories: true)
        let pair = try ["Ollama · gemma4:26b", "Ollama · llama3.2:3b", "Ollama · llama3.2:1b"].map { name in try #require(scanned.first { $0.label == .plain(name) }, "\(scanned.map(\.label))") }
        #expect(!pair.flatMap(\.paths).contains { $0.hasSuffix(hex.c) }, "the file all three share is nobody's own")
        var real = actions(log)
        real.moveToTrash = { path in
            log.add("trash " + path)
            try FileManager.default.moveItem(atPath: path, toPath: trash + "/\(UUID().uuidString)")
        }
        let odd = ollama + "/manifests/registry.ollama.ai/library/gemma4/odd"
        FileManager.default.createFile(atPath: odd, contents: Data("not json".utf8))
        #expect(DiskProbe.remove([pair[0]], home: home, actions: real).failed.first?.problems == [.touchedSinceTheScan(pair[0].target)] && log.all.isEmpty)
        try FileManager.default.removeItem(atPath: odd)
        #expect(DiskProbe.remove(pair, home: home, actions: real).done == pair.map(\.id))
        #expect(!FileManager.default.fileExists(atPath: ollama + "/blobs/sha256-" + hex.c), "with its last user the shared file goes too: no row would list it")
        #expect(try FileManager.default.contentsOfDirectory(atPath: ollama + "/blobs").isEmpty)
    }

    /// T206: a store that cannot be read whole says nothing of another store: the first one's models could never go.
    @Test func anUnreadStoreHoldsOnlyItsOwnModels() throws {
        let second = home + "/Elsewhere/ollama", broken = second + "/manifests/registry.ollama.ai/library/x/odd"
        try FileManager.default.createDirectory(atPath: (broken as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: broken, contents: Data("not json".utf8))
        let gemma = try #require(AIModelProbe.scan(home: home, now: Date(), processes: []).items.first { $0.label == "Ollama · gemma4:26b" })
        let read = AIModelProbe.models(home: home, stores: AIModelProbe.stores(home: home, ollamaModels: [second], ollamaLog: ""))
        #expect(read.unread.contains(second) && !read.unread.contains(ollama), "\(read.unread)")
        var a = actions(Log())
        a.aiStores = { AIModelProbe.stores(home: $0, ollamaModels: [second], ollamaLog: "") }
        #expect(DiskProbe.remove([gemma], home: home, actions: a).done == [gemma.id])
    }

    /// GPT4All and LM Studio load a model into themselves: no argument names it.
    @Test func aModelsOwnAppHoldsItWhileItRuns() {
        for (app, bundle) in [(AIModelApp.gpt4All, "/Applications/gpt4all/bin/gpt4all.app"), (.lmStudio, "/Applications/LM Studio.app"), (.docker, "/Applications/Docker.app")] {
            let model = AIModels.Model(app: app, name: "m", target: "/m", files: ["/m"], paths: ["/m"])
            #expect(AIModels.holder(model, processes: [AIModels.RunningCommand(path: bundle + "/Contents/MacOS/x", args: [])]) == app.name)
            #expect(AIModels.holder(model, processes: [AIModels.RunningCommand(path: "/Applications/Other.app/Contents/MacOS/x", args: [])]) == nil)
        }
    }
}
