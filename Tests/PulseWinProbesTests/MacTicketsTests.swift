import Foundation
import PulseCore
import Testing
@testable import PulseWinProbes

/// T210: the Mac's `Port: win` tickets of 2026-12-22. The app target has no test module: its rules are read from the
/// sources, each window ending at a structural marker (`MeasuringCopyTests.window`); the probes run on made-up folders.
@Suite struct MacTicketsTests {
    let base: String
    let fm = FileManager.default

    init() {
        let tmp = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\")
        base = (tmp.hasSuffix("\\") ? tmp : tmp + "\\") + "steinra-tickets-" + UUID().uuidString
    }

    func write(_ path: String, _ text: String) throws {
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    }

    /// A clock set back leaves every "last time" ahead of now: compared by a plain difference, the gate looked at nothing and
    /// no waiting job started until the clock was back. In the whole app a difference that decides something is taken without
    /// its sign (`Date.isWithin`, or `abs`).
    @Test func aClockSetBackHoldsNothing() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/PulseWin")
        let files = try fm.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".swift") }
        #expect(files.count > 40, "the app's sources are not where this test reads them")
        var signed: [String] = []
        for file in files {
            for line in try MeasuringCopyTests.source(file).components(separatedBy: "\n")
            where (line.contains("timeIntervalSince(") || line.contains("timeIntervalSinceNow")) && !line.contains("abs(")
                && [" < ", " <= ", " > ", " >= "].contains(where: line.contains) {
                signed.append(file + ": " + line.trimmingCharacters(in: .whitespaces))
            }
        }
        #expect(signed.isEmpty, "\(signed)")
        let gate = try MeasuringCopyTests.source("GateKeeper.swift")
        #expect(gate.components(separatedBy: "guard !gateLookedAt.isWithin(gatePace, of: now) else { return }").count == 3)
        #expect(gate.contains("Gate.loading(look.running, now: now)"), "by the shared rule, which judges the time so")
    }

    /// Add to order and its up and down pause the jobs that wait: read first, or a render started since runs on. The key is
    /// taken before the read, which may move what the row's place names.
    @Test func aPlaceInTheOrderReadsTheJobsBeforeItPauses() throws {
        let code = try MeasuringCopyTests.source("JobsControl.swift")
        let add = try MeasuringCopyTests.window(code, from: "func addDrawnJob(", to: "\n}\n")
        #expect(MeasuringCopyTests.before("let item = drawnJobs[index]", "readJobs()", in: add))
        #expect(MeasuringCopyTests.before("readJobs()", "jobControl.add(", in: add))
        let move = try MeasuringCopyTests.window(code, from: "func moveOrderEntry(", to: "\n}\n")
        #expect(MeasuringCopyTests.before("let key = drawnOrderKeys[index]", "readJobs()", in: move))
        #expect(MeasuringCopyTests.before("readJobs()", "jobControl.move(key,", in: move))
    }

    /// Before Windows gave the first list of programs Free up memory said there was nothing to close.
    @Test func freeUpMemoryClaimsNothingBeforeItsFirstList() throws {
        let draw = try MeasuringCopyTests.source("FreeUpMemoryPage.swift")
        #expect(draw.contains("if suggestions.isEmpty, !rows.isEmpty, jobItems != nil {") && !draw.contains("if suggestions.isEmpty {"))
        #expect(draw.contains("rows.isEmpty || jobItems == nil ? dash : size(WinFreeUp.freedBytes(rows))"))
    }

    /// An app's update that never began, winget being gone, says so instead of "did not finish updating".
    @Test func aMissingWingetIsNamedForAnAppToo() throws {
        let take = try MeasuringCopyTests.window(try MeasuringCopyTests.source("UpdatesApps.swift"), from: "func takeAppInstall(", to: "\n}\n")
        #expect(MeasuringCopyTests.before("case .couldNotStart where WingetApps.exe() == nil: text = t(.updWingetMissingWindows)",
                                          "case .couldNotStart: text = Refusal.couldNotStart(tool: \"winget\").text", in: take))
        #expect(take.contains("case .timedOut: text = tf(.updAppNoAnswerWindows, name)"), "only a run that began can be unfinished")
    }

    @Test func aPersonalFolderIsKnownWhereverItLies() {
        let personal = ["D:\\Mine\\Documents", "C:\\Users\\me\\OneDrive\\Desktop"]
        #expect(WinDiskRules.holdsPersonal("d:\\mine\\documents", personal: personal))
        #expect(WinDiskRules.holdsPersonal("D:\\Mine", personal: personal), "a folder above it goes with it")
        #expect(!WinDiskRules.holdsPersonal("D:\\Mine\\Documents\\UE_5.8", personal: personal), "an engine kept inside it is an engine")
        #expect(!WinDiskRules.holdsPersonal("D:\\Mine\\Doc", personal: personal))
    }

    /// The Launcher's list is a file any program can write: Documents moved to another drive, with an engine's version file
    /// put in it, was offered as an engine version whole.
    @Test func documentsMovedToAnotherDriveIsNoEngine() throws {
        defer { try? fm.removeItem(atPath: base); TestRecycleBin.purge(containing: (base as NSString).lastPathComponent) }
        let documents = base + "\\Drive\\Mine\\Documents", engine = base + "\\Drive\\UE_5.8"
        let places = DiskFolders.Places(local: base + "\\Local", home: base + "\\Home", programData: base + "\\ProgramData", personal: [documents])
        for folder in [documents, engine] { try write(folder + "\\" + WinDiskRules.engineMarker, "x") }
        func entry(_ folder: String, _ name: String) -> [String: String] { ["InstallLocation": folder, "AppName": name] }
        let list = try JSONSerialization.data(withJSONObject: ["InstallationList": [entry(documents, "UE_5.4"), entry(engine, "UE_5.8")]])
        try write(WinDiskRules.launcherInstalled(programData: places.programData!), String(decoding: list, as: UTF8.self))
        let rows = DiskFolders.unrealEngines(places, programPaths: [], now: Date()).items
        #expect(rows.flatMap(\.paths) == [engine])
        let asked = WinDiskItem(category: .unrealEngines, label: "x", paths: [documents], bytes: 1, ticked: true)
        #expect(DiskFolders.removeEngine(asked, places, programs: { [] }).problem == .outsideTheSafeFolders(documents))
        #expect(fm.fileExists(atPath: documents + "\\" + WinDiskRules.engineMarker))
    }

    /// Every kept log was held whole in memory: only the lines asked about are kept, with the same answers.
    @Test func aLongOllamaLogIsReadPieceByPieceAndSaysTheSame() throws {
        defer { try? fm.removeItem(atPath: base) }
        let local = base + "\\Local", store = "D:\\\\Big\\\\ollama"
        func load(_ n: Int) -> String {
            "time=2026-12-01T09:00:00.000+01:00 level=INFO msg=\"starting llama server\" cmd=\"C:\\\\x\\\\ollama.exe runner --model "
                + store + "\\\\é\\\\blobs\\\\sha256-" + String(repeating: "0", count: 64 - String(n, radix: 16).count) + String(n, radix: 16) + "\""
        }
        var lines = ["time=2026-11-01T09:00:00.000+01:00 level=INFO msg=\"server config\" env=\"map[OLLAMA_LOAD_TIMEOUT:5m0s OLLAMA_MODELS:"
            + store + " OLLAMA_NOHISTORY:false]\""]
        var bytes = 0, n = 0
        while bytes < 3 * AIModelFolders.logPiece {
            n += 1
            lines.append(n % 97 == 0 ? load(n) : "time=2026-12-01T09:00:00.000+01:00 level=DEBUG msg=\"vérifié \(n)\"")
            bytes += lines[lines.count - 1].utf8.count + 1
        }
        lines.append(load(n + 97))  // the line still being written: no newline after it
        let whole = lines.joined(separator: "\n")
        try write(WinAIModels.ollamaLogs(local: local) + "\\server.log", whole)
        try write(WinAIModels.ollamaLogs(local: local) + "\\server-1.log", load(1) + "\n")
        let read = AIModelFolders.ollamaLogs(local: local), loads = AIModels.ollamaLoads(read), asWhole = AIModels.ollamaLoads(whole)
        #expect(asWhole.count == n / 97 + 1, "the made-up log is not read as Ollama's")
        #expect(asWhole.allSatisfy { loads[$0.key] == $0.value } && loads.count == asWhole.count + 1, "the other kept log counts too")
        #expect(!AIModels.ollamaLoggedStores(whole).isEmpty && AIModels.ollamaLoggedStores(read) == AIModels.ollamaLoggedStores(whole))
        #expect(read.utf8.count < whole.utf8.count / 20, "\(read.utf8.count) of \(whole.utf8.count) bytes kept")
    }
}
