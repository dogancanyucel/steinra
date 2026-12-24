import Foundation
import Synchronization
import Testing
@testable import PulseCore
@testable import PulseProbes

/// T256: Claude's temporary folder in a made-up home, with its chats' records beside it.
@Suite struct ClaudeTempProbeTests {
    let home: String, base: String
    let fm = FileManager.default
    init() {
        // As macOS writes it, or no path found by a program would lie in it.
        home = DiskProbe.realPath(FileManager.default.temporaryDirectory.path) + "/pulse-chats-\(UUID().uuidString)"
        base = home + ClaudeTemp.base(user: getuid())
    }

    private func file(_ path: String, bytes: Int = 40_960) throws {
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: URL(fileURLWithPath: path))
    }
    private func age(_ path: String, days: Double) throws {
        let old = [FileAttributeKey.modificationDate: Date().addingTimeInterval(-days * 86_400)]
        let e = fm.enumerator(atPath: path)
        while let rel = e?.nextObject() as? String { try fm.setAttributes(old, ofItemAtPath: path + "/" + rel) }
        try fm.setAttributes(old, ofItemAtPath: path)
    }
    /// A chat's folder with a file in it, and its record in a project's folder of Claude Code's; both last used a day and a half ago.
    private func chat(_ id: String, in project: String?) throws -> String {
        let folder = ClaudeTemp.folder(session: id, base: base)
        try file(folder + "/scratchpad/copy/a.bin")
        try age(folder, days: 1.5)
        if let project { try file(record(id, project), bytes: 10); try age(record(id, project), days: 1.5) }
        return folder
    }
    private func record(_ id: String, _ project: String) -> String { home + "/.claude/projects/" + SessionActivity.transcriptFolderName(home + project) + "/" + id + ".jsonl" }
    /// A chat that began a moment ago, in the conversation of this folder.
    private func at(_ folder: String?, _ project: String = "elsewhere", name: String = "Chat", since: Date = Date()) -> ClaudeTemp.Chat {
        .init(name: name, project: project, started: since, folders: Set([folder].compactMap { $0 }))
    }
    private func scan(_ state: ClaudeTemp.Now?, now: Date = Date()) -> DiskGroup { DiskProbe.claudeChats(home: home, now: now, state: state, minimum: 1) }
    private func remove(_ item: DiskItem, _ state: ClaudeTemp.Now?, trash: @escaping @Sendable (String) throws -> Void = { try FileManager.default.removeItem(atPath: $0) }) -> DiskProbe.Outcome {
        DiskProbe.remove([item], home: home, actions: .init(moveToTrash: trash, erase: { _ in throw CocoaError(.fileWriteNoPermission) }, run: { _, _ in (0, nil) }, admin: { _ in },
                                                            hasFinishedFile: { _ in false }, claudeTemp: { _ in state }))
    }

    @Test func eachProjectsClosedChatsAreOneRowNamedByItsFolderOnTheDisk() throws {
        defer { try? fm.removeItem(atPath: home) }
        try fm.createDirectory(atPath: home + "/Desktop/Projects/ios -android games", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: home + "/Desktop/Projects/ios", withIntermediateDirectories: true)
        let a = try chat("a", in: "/Desktop/Projects/ios -android games"), b = try chat("b", in: "/Desktop/Projects/ios -android games")
        let open = try chat("open", in: "/Desktop/Projects/ios"), held = try chat("held", in: "/Desktop/Projects/ios"), gone = try chat("gone", in: "/Desktop/Projects/old one"), nobody = try chat("nobody", in: nil)
        let g = scan(.init(base: base, chats: [at(open)], held: [held: "adb"]))
        let rows = Dictionary(g.items.map { ($0.label, $0) }, uniquingKeysWith: { a, _ in a })
        #expect(g.note == nil && g.items.count == 4)
        let game = try #require(rows[.plain("ios -android games")])
        #expect(Set(game.paths) == [a, b] && game.use.state == .leftover && !game.ticked && (81_920...100_000).contains(game.bytes ?? 0), "\(game.bytes ?? 0)")
        #expect(rows[.plain("ios")]?.paths == [held] && rows[.plain("ios")]?.use.fact == .running("adb"), "what a program still uses says so")
        #expect(rows[.plain("Desktop-Projects-old-one")]?.paths == [gone], "a project that is gone keeps Claude's name for it")
        #expect(rows[.plain(base + "/s")]?.paths == [nobody], "a chat without a record")
        #expect(!g.items.contains { $0.paths.contains(open) } && Set(g.items.map(\.id)).count == 4)
    }

    /// Gnomando's chat was reset at 23:42 and went on in a new folder, its tests still running in the one before: the page called that one closed, 17 GB of it (the owner, 2026-12-24).
    @Test func aChatThatWasClearedIsStillTheSameChat() throws {
        defer { try? fm.removeItem(atPath: home) }
        let games = "/Desktop/Projects/games", films = "/Desktop/Projects/films"
        for p in [games, films] { try fm.createDirectory(atPath: home + p, withIntermediateDirectories: true) }
        let early = try chat("early", in: games), before = try chat("before", in: games), current = try chat("current", in: games), film = try chat("film", in: films)
        // Nothing in it changed for longer, but the conversation went on until five hours ago: its record says so. The chat's process is younger.
        try age(record("before", games), days: 0.2)
        let chat = at(current, "games", name: "Gnomando", since: Date().addingTimeInterval(-3600)), now = ClaudeTemp.Now(base: base, chats: [chat], held: [:]), g = scan(now)
        let row = try #require(g.items.first { $0.label == .plain("games") }), other = try #require(g.items.first { $0.label == .plain("films") })
        #expect(g.items.count == 2 && row.paths == [early] && row.use.state == .inUse && !row.ticked, "neither its folder nor the one before")
        guard case .chatsOpen(["Gnomando"], _)? = row.use.fact, case .chatsClosed? = other.use.fact else { Issue.record("\(g.items.map(\.use))"); return }
        // The chat went back to it since the scan; a chat of the other project was opened.
        try file(early + "/scratchpad/new.bin")
        #expect(remove(row, now).failed.first?.problems == [.touchedSinceTheScan(early)] && fm.fileExists(atPath: early))
        #expect(remove(other, .init(base: base, chats: [at(nil, "films")], held: [:])).failed.first?.problems == [.touchedSinceTheScan(film)] && fm.fileExists(atPath: film))
        // He was told that the chat is open, and said yes.
        try age(early, days: 1.5)
        #expect(remove(row, now).done == [row.id] && !fm.fileExists(atPath: early) && fm.fileExists(atPath: before) && fm.fileExists(atPath: current))
        #expect(remove(other, now).done == [other.id])
    }

    /// Which chats run cannot be told: nothing is called closed then, and nothing beside the chats' folders is offered.
    @Test func withoutKnowingWhoRunsNothingIsCalledClosed() throws {
        defer { try? fm.removeItem(atPath: home) }
        _ = try chat("a", in: nil)
        try file(base + "/their/x.bin"); try age(base + "/their", days: 3)
        let g = scan(nil)
        #expect(g.items.map(\.use.state) == [.unknown] && g.items.first?.label == .plain(base + "/s"))
        #expect(DiskUseRules.split(g.items)[.notInUse] == nil)
        let row = try #require(g.items.first)
        #expect(remove(row, nil).failed.first?.problems == [.refused(.processesUnread)] && fm.fileExists(atPath: row.paths[0]), "nor may it go")
    }

    @Test func whatLiesBesideTheChatsIsOfferedOnceADayHasPassed() throws {
        defer { try? fm.removeItem(atPath: home) }
        let old = base + "/their", fresh = base + "/suite", deep = base + "/tree", held = base + "/kept", own = base + "/claude-settings-1.json"
        for p in [old, fresh, deep, held] { try file(p + "/one/two/x.bin") }
        try file(own)
        for p in [old, deep, held, own] { try age(p, days: 1.5) }
        try file(deep + "/one/two/y.bin"); try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-86_400 * 1.5)], ofItemAtPath: deep)
        let g = scan(.init(base: base, chats: [], held: [held: "bash"]))
        let row = try #require(g.items.first)
        #expect(g.items.count == 1 && row.paths == [old] && row.label == .plain(base) && !row.ticked)
        #expect(row.use.state == .inUse, "used within two weeks: the page asks once more")
        // Somebody wrote there since the scan.
        try file(old + "/one/two/z.bin")
        #expect(remove(row, .init(base: base, chats: [], held: [:])).failed.first?.problems == [.touchedSinceTheScan(old)] && fm.fileExists(atPath: old))
    }

    @Test func anEmptyPlaceSaysSo() throws {
        #expect(scan(.init(base: base, chats: [], held: [:])).note == .nothingCached, "no Claude Code here")
    }

    /// Asked again right before: between the scan and the press a chat may have been opened again, and a job of a closed one may write there.
    @Test func whatIsInUseByNowStays() throws {
        defer { try? fm.removeItem(atPath: home) }
        let a = try chat("a", in: nil), b = try chat("b", in: nil), c = try chat("c", in: nil)
        let row = try #require(scan(.init(base: base, chats: [], held: [:])).items.first)
        #expect(Set(row.paths) == [a, b, c])
        let out = remove(row, .init(base: base, chats: [at(a)], held: [b: "python3"]))
        let problems = out.partly.first?.problems ?? []
        #expect(out.done.isEmpty && out.failed.isEmpty && problems.count == 2 && problems.contains(.touchedSinceTheScan(a)) && problems.contains(.refused(.appRunning("python3"))))
        #expect(fm.fileExists(atPath: a) && fm.fileExists(atPath: b) && !fm.fileExists(atPath: c) && (40_960...60_000).contains(out.movedToTrash), "only the third: \(out.movedToTrash)")
        // He was told that a program uses it, and said yes; an open chat's folder stays even so.
        var told = row; told.paths = [b]; told.use = DiskUse(.running("python3"), now: Date())
        #expect(remove(told, .init(base: base, chats: [at(b)], held: [b: "python3"])).failed.first?.problems == [.touchedSinceTheScan(b)])
        #expect(remove(told, .init(base: base, chats: [], held: [b: "python3"])).done == [told.id] && !fm.fileExists(atPath: b))
        // macOS cleared it meanwhile: nothing is left to do.
        #expect(remove(told, .init(base: base, chats: [], held: [:])) == { var o = DiskProbe.Outcome(); o.done = [told.id]; return o }())
    }

    @Test func nothingButThePlacesOwnThingsGoes() throws {
        defer { try? fm.removeItem(atPath: home) }
        let a = try chat("a", in: nil), link = ClaudeTemp.folder(session: "link", base: base), project = home + "/Desktop/Projects/film"
        try file(project + "/film.mov")
        try fm.createSymbolicLink(atPath: link, withDestinationPath: project)
        let state = ClaudeTemp.Now(base: base, chats: [], held: [:])
        #expect(scan(state).items.flatMap(\.paths) == [a], "a link to another place is not offered")
        for p in [link, base, base + "/s", a + "/scratchpad", project, base + "/-Users-me-x", base + "/claude-settings-1.json"] {
            if !fm.fileExists(atPath: p) { try file(p) }
            let row = DiskItem(category: .claudeChats, target: p, label: "x", paths: [p], bytes: 1, ticked: true, use: DiskUse(.chatsClosed(Date()), now: Date()))
            #expect(remove(row, state, trash: { p in Issue.record("moved \(p)") }).failed.first?.problems == [.outsideTheSafeFolders(p)], "\(p)")
        }
        // The chats' own folder made a link to another place: a folder there with such a name is not a chat's.
        let foreign = project + "/123456789012", s = base + "/s"
        try file(foreign + "/film.mov"); try fm.moveItem(atPath: s, toPath: base + "/kept"); try fm.createSymbolicLink(atPath: s, withDestinationPath: project)
        let lent = DiskItem(category: .claudeChats, target: s + "/123456789012", label: "x", paths: [s + "/123456789012"], bytes: 1, ticked: true, use: DiskUse(.chatsClosed(Date()), now: Date()))
        #expect(remove(lent, state).failed.first?.problems == [.outsideTheSafeFolders(s + "/123456789012")] && fm.fileExists(atPath: foreign + "/film.mov"))
        try fm.removeItem(atPath: s); try fm.moveItem(atPath: base + "/kept", toPath: s)
        // The whole place put elsewhere by a link: what lies behind it is still the place's.
        let moved = home + "/elsewhere"
        try fm.moveItem(atPath: base, toPath: moved); try fm.createSymbolicLink(atPath: base, withDestinationPath: moved)
        let row = DiskItem(category: .claudeChats, target: a, label: "x", paths: [a], bytes: 1, ticked: true, use: DiskUse(.chatsClosed(Date()), now: Date()))
        #expect(remove(row, state).done == [row.id], "its own files, wherever the whole place was put")
        #expect(!fm.fileExists(atPath: moved + "/s/" + (a as NSString).lastPathComponent) && fm.fileExists(atPath: project + "/film.mov"))
    }

    /// What this Mac's programs do there is read for real: a file this test holds open, and a program that works in a folder and has none open.
    @Test func aProgramsOpenFileAndItsWorkingFolderAreFound() throws {
        defer { try? fm.removeItem(atPath: home) }
        let a = try chat("a", in: nil), b = try chat("b", in: nil), c = try chat("c", in: nil)
        // Closed in the programs other tests start meanwhile: one that inherits it holds it for them.
        let held = FileHandle(fileDescriptor: open(a + "/scratchpad/copy/a.bin", O_RDONLY | O_CLOEXEC), closeOnDealloc: true)
        let sleep = Process()
        sleep.executableURL = URL(fileURLWithPath: "/bin/sleep"); sleep.arguments = ["60"]; sleep.currentDirectoryURL = URL(fileURLWithPath: b + "/scratchpad")
        try sleep.run()
        defer { sleep.terminate(); Subprocess.waitForExit(sleep, seconds: 60) }
        let used = try #require(ProcessProbe.used(below: base)), now = ClaudeTemp.Now(base: base, chats: [], used: used)
        #expect(now.held[a] != nil && now.held[b] == "sleep" && now.held[c] == nil)
        try held.close()
    }

    // MARK: which chats run

    private func session(_ pid: Int32, _ json: String, modified: Date = Date()) throws {
        let path = home + "/sessions/\(pid).json"
        try fm.createDirectory(atPath: home + "/sessions", withIntermediateDirectories: true)
        try Data(json.utf8).write(to: URL(fileURLWithPath: path))
        try fm.setAttributes([.modificationDate: modified], ofItemAtPath: path)
    }
    private func row(_ pid: Int32, _ path: String, parent: Int32 = 1) -> ProcessRow { ProcessRow(pid: pid, path: path, uid: getuid(), footprint: 0, ppid: parent) }

    @Test func everyChatThatRunsIsKnownOrNobodyIs() throws {
        defer { try? fm.removeItem(atPath: home) }
        let me = getpid(), cli = "/Users/me/Library/Application Support/Claude/claude-code/2.1.355/claude.app/Contents/MacOS/claude"
        func running(_ rows: [ProcessRow]) -> Set<String>? { ChatNames(folder: home + "/sessions").running(rows) { _ in [] }.map { $0.values.reduce(into: Set()) { $0.formUnion($1) } } }
        #expect(running([]) == [] && running([row(2, "/bin/zsh")]) == [], "no Claude Code at all")
        #expect(running([row(me, cli)]) == nil, "one that keeps no file")
        try session(me, #"{"sessionId":"x","hostSessionId":"local_y","name":"n"}"#)
        #expect(running([row(me, cli)]) == ["x", "local_y"])
        // Its search tool runs under its own name, below it and below its shell.
        #expect(running([row(me, cli), row(700_001, "/bin/zsh", parent: me), row(700_002, cli, parent: 700_001)]) == ["x", "local_y"])
        #expect(running([row(me, cli), row(700_003, cli)]) == nil, "a second one that nobody knows")
        #expect(running([row(me, cli), row(700_004, "/Applications/Claude.app/Contents/MacOS/Claude")]) == ["x", "local_y"], "the app itself is no chat")
        // A session that was killed left its file; its number runs something else now.
        try session(2_000_000_000, #"{"sessionId":"old"}"#)
        #expect(running([row(me, cli)]) == ["x", "local_y"])
        try session(me, #"{"name":"n"}"#, modified: Date().addingTimeInterval(1))
        #expect(running([row(me, cli)]) == nil && running([]) == nil, "a file that no longer says whose it is")
    }

    // MARK: what deleting copies gives back

    /// Nine chats' copies of one game read 176 GB by their files' sizes and gave back 39 (2026-12-23).
    @Test func copiesThatGoTogetherAreCountedOnce() throws {
        defer { try? fm.removeItem(atPath: home) }
        let mb = 1_048_576
        func written(_ path: String, _ bytes: Int) throws {
            try file(path, bytes: bytes)
            let f = try #require(FileHandle(forWritingAtPath: path)); fsync(f.fileDescriptor); try f.close()
        }
        try written(home + "/project/game.pck", 4 * mb); try written(home + "/a/own.bin", mb)
        for copy in ["/a/game.pck", "/b/game.pck"] {
            try fm.createDirectory(atPath: (home + copy as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try #require(clonefile(home + "/project/game.pck", home + copy, 0) == 0)
        }
        func own(_ parts: String...) -> Double { Double(DiskProbe.ownBytes(of: parts.map { home + $0 })) / Double(mb) }
        #expect((1.0...1.2).contains(own("/a", "/b")), "the project keeps the game's blocks: \(own("/a", "/b"))")
        #expect((5.0...5.3).contains(own("/a", "/b", "/project")), "all of them together: once: \(own("/a", "/b", "/project"))")
        for category in [DiskCategory.claudeChats, .trash] {
            let row = DiskItem(category: category, target: home, label: "x", paths: [home + "/a", home + "/b"], bytes: 1, ticked: true)
            #expect(DiskProbe.measured(row, row.paths, home: home) < UInt64(2 * mb), "what stands of a row is measured the same way")
        }
        try fm.removeItem(atPath: home + "/project")
        #expect((1.0...1.2).contains(own("/a")) && (5.0...5.3).contains(own("/a", "/b")), "the project is gone, and two copies are left")
        // In the Trash they are the same files.
        try fm.createDirectory(atPath: home + "/.Trash", withIntermediateDirectories: true)
        for folder in ["a", "b"] { try fm.moveItem(atPath: home + "/" + folder, toPath: home + "/.Trash/" + folder) }
        let trash = try #require(DiskProbe.scan(.trash, home: home).items.first)
        #expect((5.0...5.3).contains(Double(trash.bytes ?? 0) / Double(mb)), "\(trash.bytes ?? 0)")
    }
}
