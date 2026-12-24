import Foundation
import Testing
import WinSDK
@testable import PulseCore
@testable import PulseWinProbes

/// T256 on Windows: Claude's temporary folder in a made-up home, with its chats' records beside it. The cases are the Mac's (ClaudeTempProbeTests), with Windows' own.
@Suite struct ClaudeTempFoldersTests {
    let root: String, places: DiskFolders.Places, base: String
    let fm = FileManager.default

    init() throws {
        let temp = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\")
        // As Windows reaches it, or nothing there would lie where its path says.
        root = try #require(DiskFolders.finalPath(temp.hasSuffix("\\") ? String(temp.dropLast()) : temp)) + "\\steinra-chats-" + UUID().uuidString
        places = DiskFolders.Places(local: root + "\\Home\\AppData\\Local", home: root + "\\Home")
        base = DiskFolders.claudeBase(places)
    }
    private func clean() { GateFilesWinTests.remove(URL(fileURLWithPath: root)) }

    private func file(_ path: String, bytes: Int = 40_960) throws {
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(count: bytes).write(to: URL(fileURLWithPath: path))
    }
    private func age(_ path: String, days: Double) throws {
        let old = [FileAttributeKey.modificationDate: Date().addingTimeInterval(-days * 86_400)]
        for rel in fm.subpaths(atPath: path) ?? [] { try fm.setAttributes(old, ofItemAtPath: path + "\\" + rel.replacingOccurrences(of: "/", with: "\\")) }
        try fm.setAttributes(old, ofItemAtPath: path)
    }
    private func record(_ id: String, _ project: String) -> String {
        places.home + "\\.claude\\projects\\" + SessionActivity.transcriptFolderName(places.home + project) + "\\" + id + ".jsonl"
    }
    /// A chat's folder with a file in it, and its record in a project's folder of Claude Code's; both last used a day and a half ago.
    private func chat(_ id: String, in project: String?) throws -> String {
        let folder = DiskFolders.native(ClaudeTemp.folder(session: id, base: base))
        try file(folder + "\\scratchpad\\copy\\a.bin")
        try age(folder, days: 1.5)
        if let project { try file(record(id, project), bytes: 10); try age(record(id, project), days: 1.5) }
        return folder
    }
    /// A chat that began a moment ago, in the conversation of this folder.
    private func at(_ folder: String?, _ project: String = "elsewhere", name: String = "Chat", since: Date = Date()) -> ClaudeTemp.Chat {
        .init(name: name, project: project, started: since, folders: Set([folder].compactMap { $0 }.map(shared)))
    }
    private func shared(_ path: String) -> String { path.replacingOccurrences(of: "\\", with: "/") }
    private func now(_ chats: [ClaudeTemp.Chat] = [], held: [String: String] = [:]) -> ClaudeTemp.Now {
        .init(base: base, chats: chats, held: Dictionary(uniqueKeysWithValues: held.map { (shared($0), $1) }))
    }
    private func scan(_ state: ClaudeTemp.Now?) -> WinDiskGroup { DiskFolders.claudeChats(places, state: state, now: Date(), minimum: 1) }
    /// Moved as his press would move it, but into nothing.
    private func remove(_ item: WinDiskItem, _ state: ClaudeTemp.Now?) -> (problems: [DiskProblem], went: Int) {
        DiskFolders.removeChats(item, places, state: { state }) { path in try? FileManager.default.removeItem(atPath: path); return DiskFolders.isGone(path) ? nil : .notPermitted }
    }
    private func row(_ paths: [String], _ fact: DiskUseFact?) -> WinDiskItem {
        WinDiskItem(category: .claudeChats, label: .plain("x"), paths: paths, bytes: 1, ticked: false, use: DiskUse(fact, now: Date()))
    }

    /// T260: Claude's folder is kept whole by its name, and was walked to its end first, for nothing: 33,000 files, and once more for its own section.
    @Test func whatIsKeptByItsNameIsNotWalkedThrough() throws {
        #expect(WinDiskRules.tempIsKept("Claude") && !WinDiskRules.tempIsKept("claude-old"))
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/PulseWinProbes/DiskFolders.swift"), encoding: .utf8)
        #expect(source.contains("for child in children where category != .temp || !WinDiskRules.tempIsKept(child.name) {\n                    let w = measure(child.path"))
    }

    @Test func eachProjectsClosedChatsAreOneRowNamedByItsFolderOnTheDisk() throws {
        defer { clean() }
        for p in ["\\Desktop\\Projects\\ios -android games", "\\Desktop\\Projects\\ios"] { try fm.createDirectory(atPath: places.home + p, withIntermediateDirectories: true) }
        let a = try chat("a", in: "\\Desktop\\Projects\\ios -android games"), b = try chat("b", in: "\\Desktop\\Projects\\ios -android games")
        let open = try chat("open", in: "\\Desktop\\Projects\\ios"), held = try chat("held", in: "\\Desktop\\Projects\\ios")
        let gone = try chat("gone", in: "\\Desktop\\Projects\\old one"), nobody = try chat("nobody", in: nil)
        // A chat that wrote nothing leaves an empty folder: 296 of the laptop's 548.
        try fm.createDirectory(atPath: DiskFolders.native(ClaudeTemp.folder(session: "bare", base: base)) + "\\scratchpad", withIntermediateDirectories: true)
        // As old as the others: one just made is passed over as any chat's, for it has no record.
        try age(DiskFolders.native(ClaudeTemp.folder(session: "bare", base: base)), days: 1.5)
        let g = scan(now([at(open)], held: [held: "adb"])), rows = Dictionary(g.items.map { ($0.label, $0) }, uniquingKeysWith: { a, _ in a })
        #expect(g.note == nil && g.items.count == 4, "\(g.items.map(\.label))")
        let game = try #require(rows[.plain("ios -android games")])
        #expect(Set(game.paths) == [a, b] && game.use.state == .leftover && !game.ticked && game.bytes == 81_920, "\(game)")
        #expect(rows[.plain("ios")]?.paths == [held] && rows[.plain("ios")]?.use.fact == .running("adb"), "what a program still uses says so")
        #expect(rows[.plain("Desktop-Projects-old-one")]?.paths == [gone], "a project that is gone keeps Claude's name for it")
        #expect(rows[.plain(#"%LOCALAPPDATA%\Temp\claude\s"#)]?.paths == [nobody], "a chat without a record")
        #expect(!g.items.contains { $0.paths.contains(open) } && Set(g.items.map(\.tickKey)).count == 4)
        #expect(DiskFolders.claudeChats(places, state: now(), now: Date()).items.isEmpty, "a few kilobytes are no row")
    }

    /// Two rows of one project, what goes and what a program still uses, are two ticks.
    @Test func aHeldFolderHasATickOfItsOwn() throws {
        defer { clean() }
        let free = try chat("free", in: "\\Desktop\\film"), held = try chat("held", in: "\\Desktop\\film")
        let items = scan(now(held: [held: "ffmpeg"])).items
        #expect(items.count == 2 && Set(items.map(\.tickKey)).count == 2 && Set(items.map(\.label)).count == 1, "\(items.map(\.tickKey))")
        #expect(items.first { $0.paths == [free] }?.tickKey == "claudeChats:Desktop-film")
    }

    /// The Mac's Gnomando: its chat was cleared and went on in a new folder, its tests still running in the one before.
    @Test func aChatThatWasClearedIsStillTheSameChat() throws {
        defer { clean() }
        let games = "\\Desktop\\Projects\\games", films = "\\Desktop\\Projects\\films"
        for p in [games, films] { try fm.createDirectory(atPath: places.home + p, withIntermediateDirectories: true) }
        let early = try chat("early", in: games), before = try chat("before", in: games), current = try chat("current", in: games), film = try chat("film", in: films)
        // Nothing in it changed for longer, but the conversation went on until five hours ago: its record says so. The chat's process is younger.
        try age(record("before", games), days: 0.2)
        let state = now([at(current, "games", name: "Gnomando", since: Date().addingTimeInterval(-3600))]), g = scan(state)
        let row = try #require(g.items.first { $0.label == .plain("games") }), other = try #require(g.items.first { $0.label == .plain("films") })
        #expect(g.items.count == 2 && row.paths == [early] && row.use.state == .inUse && !row.ticked, "neither its folder nor the one before")
        guard case .chatsOpen(["Gnomando"], _)? = row.use.fact, case .chatsClosed? = other.use.fact else { Issue.record("\(g.items.map(\.use))"); return }
        // The chat went back to it since the scan; a chat of the other project was opened.
        try file(early + "\\scratchpad\\new.bin")
        #expect(remove(row, state).problems == [.touchedSinceTheScan(early)] && fm.fileExists(atPath: early))
        #expect(remove(other, now([at(nil, "films")])).problems == [.touchedSinceTheScan(film)] && fm.fileExists(atPath: film))
        // He was told that the chat is open, and said yes.
        try age(early, days: 1.5)
        #expect(remove(row, state) == ([], 1) && !fm.fileExists(atPath: early) && fm.fileExists(atPath: before) && fm.fileExists(atPath: current))
        #expect(remove(other, state) == ([], 1))
    }

    @Test func withoutKnowingWhoRunsNothingIsCalledClosed() throws {
        defer { clean() }
        _ = try chat("a", in: nil)
        let item = try #require(scan(nil).items.first)
        #expect(item.use.state == .unknown && !item.ticked)
        #expect(remove(item, nil).problems == [.refused(.processesUnread)] && fm.fileExists(atPath: item.paths[0]), "nor may it go")
    }

    @Test func anEmptyPlaceSaysSo() throws {
        defer { clean() }
        #expect(scan(now()).note == .nothingCached, "no Claude Code here")
        try fm.createDirectory(atPath: DiskFolders.native(ClaudeTemp.folder(session: "bare", base: base)) + "\\scratchpad", withIntermediateDirectories: true)
        #expect(scan(now()).note == .nothingCached && scan(now()).items.isEmpty)
    }

    /// Asked again right before: between the scan and the press a chat may have been opened again, and a job of a closed one may write there.
    @Test func whatIsInUseByNowStays() throws {
        defer { clean() }
        let a = try chat("a", in: nil), b = try chat("b", in: nil), c = try chat("c", in: nil), d = try chat("d", in: nil)
        let item = try #require(scan(now()).items.first)
        #expect(Set(item.paths) == [a, b, c, d])
        // A file of the last one stands open in this very program.
        let open = try #require(hold(d + "\\scratchpad\\copy\\a.bin"))
        let out = remove(item, now([at(a)], held: [b: "python"]))
        CloseHandle(open)
        #expect(out.went == 1 && out.problems.count == 3 && out.problems.contains(.touchedSinceTheScan(a)) && out.problems.contains(.refused(.appRunning("python"))), "\(out)")
        #expect(out.problems.contains { if case .refused(.held) = $0 { true } else { false } }, "\(out.problems)")
        #expect([a, b, d].allSatisfy { fm.fileExists(atPath: $0) } && !fm.fileExists(atPath: c) && fm.fileExists(atPath: d + "\\scratchpad\\copy\\a.bin"), "only the third, and none in part")
        // He was told that a program uses it, and said yes; an open chat's folder stays even so.
        let told = row([b], .running("python"))
        #expect(remove(told, now([at(b)], held: [b: "python"])).problems == [.touchedSinceTheScan(b)])
        #expect(remove(told, now(held: [b: "python"])) == ([], 1) && !fm.fileExists(atPath: b))
        #expect(remove(told, now()) == ([], 0), "gone meanwhile: nothing is left to do")
    }

    /// Open as an editor or a backup holds a file: nobody else may delete it.
    private func hold(_ path: String) -> HANDLE? {
        let h = path.withCString(encodedAs: UTF16.self) { CreateFileW($0, GENERIC_READ, DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil) }
        return h == INVALID_HANDLE_VALUE ? nil : h
    }

    @Test func nothingButTheChatsFoldersGoes() throws {
        defer { clean() }
        let a = try chat("a", in: nil), link = DiskFolders.native(ClaudeTemp.folder(session: "link", base: base)), project = places.home + "\\Desktop\\film"
        try file(project + "\\film.mov")
        func junction(_ at: String, to: String) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\cmd.exe")
            p.arguments = ["/c", "mklink", "/J", at, to]
            p.standardOutput = FileHandle.nullDevice
            try p.run(); p.waitUntilExit()
            try #require(p.terminationStatus == 0 && DiskFolders.exists(at), "setup: the junction")
        }
        try junction(link, to: project)
        #expect(scan(now()).items.flatMap(\.paths) == [a], "a link to another place is not offered")
        let place = DiskFolders.native(base)
        try file(place + "\\bash-edit-diff\\x.txt"); try file(place + "\\s\\loose.txt")
        for p in [link, place, place + "\\s", a + "\\scratchpad", project, place + "\\bash-edit-diff", place + "\\s\\loose.txt", a + "\\..\\..\\..", a + "."] {
            let out = DiskFolders.removeChats(row([p], .chatsClosed(Date())), places, state: { now() }) { p in Issue.record("moved \(p)"); return nil }
            #expect(out.problems == [.outsideTheSafeFolders(p)] && out.went == 0, "\(p): \(out)")
        }
        // The general guard goes on keeping all of it: only a chat's own folder goes, and only from its own row.
        #expect(!WinDiskRules.isRemovable(a, resolved: a, local: places.local, home: places.home))
        #expect(fm.fileExists(atPath: project + "\\film.mov"))
    }

    /// What this PC's programs do there is read for real: a program that works in a folder, and a file this test holds open.
    @Test func aProgramsWorkingFolderAndItsOpenFileAreFound() throws {
        defer { clean() }
        let a = try chat("a", in: nil), b = try chat("b", in: nil), c = try chat("c", in: nil)
        let ping = Process()
        ping.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\PING.EXE")
        ping.arguments = ["-n", "60", "127.0.0.1"]
        ping.currentDirectoryURL = URL(fileURLWithPath: b + "\\scratchpad")
        ping.standardOutput = FileHandle.nullDevice
        try ping.run()
        defer { ping.terminate(); ping.waitUntilExit() }
        let names = WinChatNames(folder: root + "\\nobody", started: { _ in nil })
        // The Claude Code sessions of this PC are not this test's: only its own program is asked of.
        var state: ClaudeTemp.Now?
        let isFound = GateCommandWinTests.until(10) {
            let mine = (WorkProbe.read() ?? []).filter { $0.pid == Int32(ping.processIdentifier) }
            state = DiskFolders.claudeNow(places, list: mine, chats: names, folder: WorkProbe.folder, arguments: { _ in nil })
            return state?.held.isEmpty == false
        }
        #expect(isFound && state?.held == [shared(b): "PING"], "\(String(describing: state?.held))")
        let open = try #require(hold(a + "\\scratchpad\\copy\\a.bin"))
        let items = scan(try #require(state)).items
        CloseHandle(open)
        #expect(items.count == 3 && items.first { $0.paths == [b] }?.use.fact == .running("PING") && items.first { $0.paths == [c] }?.use.state == .leftover, "\(items)")
        #expect(items.first { $0.paths == [a] }?.use.fact?.saysItRuns == true, "its open file tells: \(items)")
    }

    @Test func aProgramsFolderIsKnownHoweverItIsWritten() {
        let written = (places.local + "\\TEMP\\Claude\\s\\123456789012\\scratchpad").uppercased()
        #expect(DiskFolders.inClaudesPlace(written, base: base) == base + "/S/123456789012/SCRATCHPAD")
        #expect(DiskFolders.inClaudesPlace(places.local + "\\Temp\\claude2\\s", base: base) == nil && DiskFolders.inClaudesPlace(DiskFolders.native(base), base: base) == nil)
    }

    /// uv links the files of its cache into an environment it makes in a chat's folder: the folder gone, the cache still holds them.
    @Test func aFileWithASecondNameElsewhereGivesNothingBack() throws {
        defer { clean() }
        let a = try chat("a", in: nil), own = places.local + "\\uv\\cache\\x.bin"
        try file(own, bytes: 1_000_000)
        try #require(withWide(a + "\\scratchpad\\x.bin") { new in withWide(own) { CreateHardLinkW(new, $0, nil) } }, "setup: the second name")
        try age(a, days: 1.5)
        #expect(scan(now()).items.first?.bytes == 40_960)
        #expect(WinDiskRules.hardLinks(.claudeChats, root: ""), "what stands of a row after a clean-up is measured the same way")
    }

    /// Claude Code's name for a project's folder is read back on the disk, on another drive too; what is not there keeps that name.
    @Test func aProjectIsNamedByItsFolder() throws {
        defer { clean() }
        try fm.createDirectory(atPath: places.home + "\\Desktop\\Steam Games\\sinew.w11", withIntermediateDirectories: true)
        func name(_ folder: String) -> String { DiskFolders.projectName(SessionActivity.transcriptFolderName(folder), places) }
        #expect(name(places.home + "\\Desktop\\Steam Games\\sinew.w11") == "sinew.w11")
        #expect(name(places.home + "\\Desktop\\gone") == "Desktop-gone" && name("Q:\\no such drive") == "Q--no-such-drive")
        #expect(name(root) == (root as NSString).lastPathComponent, "outside his user folder")
    }

    /// From the scan to the Recycle Bin, as the page calls them.
    @Test func aTickedRowGoesToTheRecycleBin() throws {
        defer { clean(); TestRecycleBin.purge(containing: (root as NSString).lastPathComponent) }
        let folder = DiskFolders.native(ClaudeTemp.folder(session: "a", base: base)), open = DiskFolders.native(ClaudeTemp.folder(session: "b", base: base))
        try file(folder + "\\scratchpad\\big.bin", bytes: 12_000_000); try age(folder, days: 3)
        try file(open + "\\scratchpad\\big.bin", bytes: 12_000_000)
        let state = now([at(open)]), group = try #require(DiskFolders.scan(places, running: [], categories: [.claudeChats], claudeTemp: { _ in state }).first)
        let item = try #require(group.items.first)
        #expect(group.items.count == 1 && item.paths == [folder] && item.bytes == 12_000_000 && !item.ticked, "never by itself")
        #expect(DiskFolders.moveToRecycleBin([item], places, claudeTemp: { _ in nil }).first?.problems == [.refused(.processesUnread)] && fm.fileExists(atPath: folder))
        #expect(DiskFolders.moveToRecycleBin([item], places, claudeTemp: { _ in state }).isEmpty && !fm.fileExists(atPath: folder) && fm.fileExists(atPath: open))
    }

    /// The page has no test module: one look before the tick, at the folders of the very row, and a tick that is his alone.
    @Test func aRowShowsItsFoldersInFileExplorer() throws {
        let page = try String(contentsOf: StopAfterQuestionsTests.file.deletingLastPathComponent().appendingPathComponent("DiskPage.swift"), encoding: .utf8)
        #expect(page.contains("} else if item.category == .claudeChats {") && page.contains("target: .diskShowFiles(row), region: diskDetailRegion"))
        #expect(try StopAfterQuestionsTests.window(page, from: "func showDrawnDiskFiles(", to: "\n}").contains("selectInExplorer(drawnDiskItems[index].paths)"))
        #expect(!WinDiskCategory.claudeChats.tickedByDefault && !WinDiskCategory.claudeChats.permanent && !WinDiskCategory.claudeChats.isRebuiltCache)
    }

    // MARK: which chats run

    @Test func everyChatThatRunsIsKnownOrNobodyIs() throws {
        defer { clean() }
        let sessions = root + "\\sessions", cli = "C:\\Users\\me\\AppData\\Roaming\\Claude\\claude-code\\2.1.355\\claude.exe", bash = "C:\\Program Files\\Git\\bin\\bash.exe"
        let began = Date(timeIntervalSinceNow: -60)
        func session(_ pid: Int32, _ json: String) throws { try file(sessions + "\\\(pid).json", bytes: 0); try Data(json.utf8).write(to: URL(fileURLWithPath: sessions + "\\\(pid).json")) }
        func p(_ pid: Int32, _ path: String, parent: Int32 = 1) -> WinProcess { WinProcess(pid: pid, ppid: parent, path: path, started: began) }
        /// Each time as Steinra has just started: nothing is remembered.
        func running(_ list: [WinProcess]) -> Set<String>? {
            WinChatNames(folder: sessions, started: { _ in began }).running(list) { _ in ["x"] }.map { $0.values.reduce(into: Set()) { $0.formUnion($1) } }
        }
        #expect(running([]) == [] && running([p(5, bash)]) == [], "no Claude Code at all")
        #expect(running([p(9, cli)]) == nil, "one that keeps no file")
        try session(9, #"{"sessionId":"x","hostSessionId":"local_y","name":"n"}"#)
        #expect(running([p(9, cli)]) == ["x", "local_y"])
        // Its search tool runs under its own name, below it and below its shell.
        #expect(running([p(9, cli), p(10, bash, parent: 9), p(11, cli, parent: 10)]) == ["x", "local_y"])
        #expect(running([p(9, cli), p(12, cli)]) == nil, "a second one that nobody knows")
        #expect(running([p(9, cli), p(13, "C:\\Program Files\\WindowsApps\\Claude_1.0_x64__pzs8sxrjxfjjc\\app\\Claude.exe")]) == ["x", "local_y"], "the app itself is no chat")
        #expect(running([p(9, cli), p(14, "C:\\Program Files\\nodejs\\node.exe")]) == ["x", "local_y"])
        // A session that was killed left its file; its number runs something else now, or nothing.
        try session(20, #"{"sessionId":"old"}"#); try session(5, #"{"sessionId":"older"}"#)
        #expect(running([p(9, cli), p(5, bash)]) == ["x", "local_y"])
        try session(9, #"{"name":"n"}"#)
        #expect(running([p(9, cli)]) == nil, "a file that no longer says whose it is")
    }
}
