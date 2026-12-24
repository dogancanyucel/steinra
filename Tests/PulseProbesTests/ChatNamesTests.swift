import Foundation
import Testing
@testable import PulseCore
@testable import PulseProbes

/// T210: the names the owner gave his Claude Code chats, from the file Claude Code keeps for each session that runs.
@Suite struct ChatNamesTests {
    static func folder() throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("chats-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }

    static func write(_ dir: String, _ pid: Int32, _ json: String, at date: Date = Date()) throws {
        let path = dir + "/\(pid).json"
        try json.write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
    }

    @Test func aRunningSessionIsNamedByItsChat() throws {
        let dir = try Self.folder(), me = getpid()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let chats = ChatNames(folder: dir), place = "/Users/o/Desktop/Projects/youtube-history"
        #expect(chats.name(me) == nil, "no file, no name")
        try Self.write(dir, me, #"{"pid":\#(me),"name":"dogancanyucelhistory","cwd":"\#(place)","sessionId":"x"}"#)
        #expect(chats.name(me) == "dogancanyucelhistory")
        // Renamed: read again, for its date or its size has changed.
        try Self.write(dir, me, #"{"name":"History","cwd":"\#(place)"}"#, at: Date().addingTimeInterval(1))
        #expect(chats.name(me) == "History")
        // A chat with no name of its own goes by its folder.
        try Self.write(dir, me, #"{"cwd":"\#(place)"}"#, at: Date().addingTimeInterval(2))
        #expect(chats.name(me) == nil)
    }

    /// T245: and whether it works.
    @Test func aRunningSessionSaysWhetherItWorks() throws {
        let dir = try Self.folder(), me = getpid(), chats = ChatNames(folder: dir)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        #expect(chats.state(me) == nil)
        try Self.write(dir, me, #"{"name":"a","status":"busy","statusUpdatedAt":1800000000000}"#)
        #expect(chats.state(me) == .working)
        try Self.write(dir, me, #"{"name":"a","status":"idle","statusUpdatedAt":1800000000000}"#, at: Date().addingTimeInterval(1))
        #expect(chats.state(me) == .idle(since: Date(timeIntervalSince1970: 1_800_000_000)))
    }

    /// T221: Claude Code writes the file in place; caught in the middle, the row showed the folder's name for one read.
    @Test func aFileCaughtHalfWrittenKeepsTheNameItHad() throws {
        let dir = try Self.folder(), me = getpid(), chats = ChatNames(folder: dir)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try Self.write(dir, me, #"{"name":"Noodlewhy"}"#)
        #expect(chats.name(me) == "Noodlewhy")
        try Self.write(dir, me, #"{"name":"Nood"#, at: Date().addingTimeInterval(1))
        #expect(chats.name(me) == "Noodlewhy" && ChatNames(folder: dir).name(me) == nil, "a reader that never saw it whole knows none")
    }

    /// T221: a job asked from a temporary folder is its session's: the first one above its process.
    @Test func theFolderOfTheSessionAboveAProcessIsFound() throws {
        let dir = try Self.folder(), child = Process()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        (child.executableURL, child.arguments) = (URL(fileURLWithPath: "/bin/sh"), ["-c", "/bin/sleep 20; true"])
        child.currentDirectoryURL = URL(fileURLWithPath: "/private/tmp")
        try child.run()
        defer { child.terminate() }
        let pid = child.processIdentifier
        #expect(ChatNames(folder: dir).sessionFolder(above: pid) == nil, "no session stands above it")
        try Self.write(dir, getpid(), #"{"name":"Noodlewhy"}"#)
        #expect(ChatNames(folder: dir).sessionFolder(above: pid) == ProcessProbe.cwd(getpid()))
        #expect(ChatNames(folder: dir).sessionFolder(above: getpid()) == nil, "above it, not itself")
        // T224: a chat without a name is a chat.
        try Self.write(dir, getpid(), #"{"cwd":"/x"}"#, at: Date().addingTimeInterval(1))
        #expect(ChatNames(folder: dir).sessionFolder(above: pid) == ProcessProbe.cwd(getpid()))
    }

    /// T237: its chat closes while the job waits: it stays that chat's, for the line and for the project put first, and so does the job once it runs.
    @Test func aJobStaysItsChatsOnceThatHasClosed() throws {
        let dir = try Self.folder(), child = Process()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        (child.executableURL, child.arguments) = (URL(fileURLWithPath: "/bin/sleep"), ["20"])
        try child.run()
        defer { child.terminate() }
        let client = JobKey(pid: child.processIdentifier, started: ProcessProbe.started(child.processIdentifier)), job = JobKey(pid: 99_998, started: Date(timeIntervalSince1970: 1_797_000_000))
        func asked(from folder: String, by client: JobKey, child: JobKey? = nil) -> GateRequest {
            GateRequest(id: "a", name: "x", folder: folder, command: ["x"], needRAM: nil, gpu: false, client: client, askedAt: Date(), child: child, via: "cli")
        }
        let chats = ChatNames(folder: dir), here = try #require(ProcessProbe.cwd(getpid())), nobodys = "/private/tmp/claude-501/x"
        #expect(chats.place(of: asked(from: nobodys, by: client)) == nobodys, "no chat stands above it")
        try Self.write(dir, getpid(), #"{"name":"Noodlewhy"}"#)
        #expect(chats.place(of: asked(from: "/Users/o/film", by: client)) == "/Users/o/film" && chats.place(of: asked(from: nobodys, by: client)) == here)
        try FileManager.default.removeItem(atPath: "\(dir)/\(getpid()).json")
        #expect(chats.place(of: asked(from: nobodys, by: client)) == here && ChatNames(folder: dir).place(of: asked(from: nobodys, by: client)) == nobodys, "closed: as it was first told")
        // It runs, and its `steinra run` has gone.
        chats.follow([:], askers: [job: client.pid], alive: [job])
        #expect(chats.folder(of: job) == here && chats.folder(of: client) == nil && chats.place(of: asked(from: nobodys, by: client, child: job)) == here)
    }

    /// T224: the ids by which a job finds its chat: the desktop app's, which stays through /clear, and the session's.
    @Test func aChatIsFoundByTheIdsItsCommandsCarry() throws {
        let dir = try Self.folder(), me = getpid()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try Self.write(dir, me, #"{"name":"Noodlewhy","sessionId":"s1","hostSessionId":"local_1"}"#)
        #expect(ChatNames(folder: dir).ids(me) == ["s1", "local_1"] && ChatNames(folder: dir).ids(99_998).isEmpty)
        try Self.write(dir, me, #"{"sessionId":"","hostSessionId":7}"#, at: Date().addingTimeInterval(1))
        #expect(ChatNames(folder: dir).ids(me).isEmpty)
    }

    /// T224, on a real process: what it was started with, read from macOS. `env` becomes the test's own command, which is no program of Apple's.
    @Test func aRunningProcessTellsWhoStartedIt() throws {
        func said(_ environment: [String: String]) throws -> (StartedBy?, [String]?) {
            let run = Process()
            (run.executableURL, run.arguments, run.environment) = (GateCommandTests.binary, ["mcp", "one more"], environment)
            (run.standardInput, run.standardOutput, run.standardError) = (Pipe(), Pipe(), Pipe())
            try run.run()
            defer { run.terminate(); Subprocess.waitForExit(run, seconds: 60) }
            let key = JobKey(pid: run.processIdentifier, started: ProcessProbe.started(run.processIdentifier))
            return (ProcessProbe.startedBy(key), ProcessProbe.arguments(key.pid))
        }
        let (its, words) = try said(["HOME": "/var/empty", "CLAUDE_CODE_SESSION_ID": "s1", "CLAUDE_CODE_HOST_SESSION_ID": "local_1", "SECRET": "x"])
        #expect(its == .chat(["s1", "local_1"]) && words == [GateCommandTests.binary.path, "mcp", "one more"])
        #expect(try said(["HOME": "/var/empty"]).0 == .noChat)
        #expect(ProcessProbe.startedBy(JobKey(pid: 99_998, started: nil)) == nil, "no such process")
    }

    /// T224: My jobs and the preview had a memory each, and named one render after two chats.
    @Test func thePageAndThePreviewRememberTheSameOwner() {
        let memory = OwnerMemory(), render = JobKey(pid: 7, started: Date(timeIntervalSince1970: 1_797_000_000))
        func told(_ name: String, _ chat: Int32) -> JobOwners.Found { .init(key: render, name: name, isAbove: false, owner: JobOwner(name: name, chat: chat)) }
        #expect(memory.take([told("Chat A", 1)])[7] == "Chat A", "the preview, while chat A was open")
        #expect(memory.take([])[7] == nil, "a reader that asked about nothing")
        #expect(memory.take([told("Chat B", 2)])[7] == "Chat A", "My jobs, opened after it")
        // Jobs that are over leave it.
        for pid in Int32(200_000)..<200_100 { _ = memory.take([.init(key: JobKey(pid: pid, started: nil), name: "x", isAbove: true)]) }
        #expect(memory.take([told("Chat C", 3)])[7] == "Chat C")
    }

    /// Left by a session that was killed: macOS hands the pid out again, and the chat's name stood on another's row.
    @Test func aFileOlderThanItsProcessIsAnotherSessions() throws {
        let dir = try Self.folder(), me = getpid(), json = #"{"name":"Old chat","cwd":"/Users/o/a"}"#
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let started = try #require(ProcessProbe.started(me))
        try Self.write(dir, me, json, at: started.addingTimeInterval(-60))
        try Self.write(dir, 99_998, json)   // no such process
        #expect(ChatNames(folder: dir).name(me) == nil && ChatNames(folder: dir).name(99_998) == nil)
        try Self.write(dir, me, json, at: started.addingTimeInterval(1))
        #expect(ChatNames(folder: dir).name(me) == "Old chat", "the same file, written by this process")
    }

    /// Any script of the owner's can write there, and Claude Code may change the file's shape.
    @Test func anotherShapeNamesNobodyAndOneLineIsAllItTakes() throws {
        let dir = try Self.folder(), me = getpid()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        for (i, json) in ["", "[1]", "{", #"{"name":7}"#, #"{"name":"  \n "}"#, #"{"name":null,"cwd":3}"#].enumerated() {
            try Self.write(dir, me, json, at: Date().addingTimeInterval(Double(i)))
            #expect(ChatNames(folder: dir).name(me) == nil, "\(json)")
        }
        try Self.write(dir, me, #"{"name":"a\nb\#(String(repeating: "c", count: 500))"}"#)
        let name = try #require(ChatNames(folder: dir).name(me))
        #expect(name.hasPrefix("a bccc") && name.count == JobName.limit)
        try Self.write(dir, me, #"{"name":"big","x":"\#(String(repeating: "c", count: ChatNames.largest))"}"#)
        #expect(ChatNames(folder: dir).name(me) == nil, "larger than any such file")
        // A pipe in its place would hold the read for ever.
        try FileManager.default.removeItem(atPath: dir + "/\(me).json")
        #expect(mkfifo(dir + "/\(me).json", 0o600) == 0 && ChatNames(folder: dir).name(me) == nil)
    }
}
