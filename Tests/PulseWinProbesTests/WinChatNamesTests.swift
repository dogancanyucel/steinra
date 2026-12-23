import Foundation
import Testing
@testable import PulseWinProbes

/// T222 (the Mac's T210): a chat's name comes from Claude Code's own file for the session, and only while that session runs.
@Suite struct WinChatNamesTests {
    static func folder(_ files: [String: String]) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("chat-names-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, text) in files { try Data(text.utf8).write(to: dir.appendingPathComponent(name)) }
        return dir.path.replacingOccurrences(of: "/", with: "\\")
    }

    @Test func theNameTheOwnerGaveIsRead() throws {
        let long = String(repeating: "x", count: 4000)
        let dir = try Self.folder(["100.json": #"{"pid":100,"cwd":"C:\\Users\\me\\a","name":"steinra-agent w11","nameSource":"user"}"#,
                                   "101.json": #"{"pid":101,"cwd":"C:\\Users\\me\\a"}"#, "102.json": "not json", "103.json": #"{"name":"two\nlines"}"#,
                                   "104.json": #"{"name":""# + long + #""}"#, "105.json": #"{"name":7}"#])
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let names = WinChatNames(folder: dir, started: { _ in Date(timeIntervalSinceNow: -60) })
        #expect(names.name(100) == "steinra-agent w11")
        #expect(names.name(101) == nil && names.name(102) == nil && names.name(105) == nil && names.name(999) == nil)
        #expect(names.name(103) == "two lines" && (names.name(104)?.count ?? 0) < 200)
    }

    @Test func aFileLeftByAnotherSessionNamesNobody() throws {
        let dir = try Self.folder(["100.json": #"{"name":"old chat"}"#])
        defer { try? FileManager.default.removeItem(atPath: dir) }
        #expect(WinChatNames(folder: dir, started: { _ in Date(timeIntervalSinceNow: 60) }).name(100) == nil, "its pid was handed out again")
        #expect(WinChatNames(folder: dir, started: { _ in nil }).name(100) == nil, "it runs no more")
    }

    /// Q8: the session's own start tells whose the file is: a clock set back makes its date older than its process.
    @Test func theSessionsOwnStartTellsWhoseTheFileIs() throws {
        let began = Date(timeIntervalSinceNow: 3600), millis = Int((began.timeIntervalSince1970 + 0.8) * 1000)
        let dir = try Self.folder(["100.json": #"{"name":"mine","startedAt":\#(millis)}"#, "101.json": #"{"name":"old","startedAt":\#(millis - 7_200_000)}"#])
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let names = WinChatNames(folder: dir, started: { _ in began })
        #expect(names.name(100) == "mine" && names.name(101) == nil)
        // Half written: the name it had.
        try Data(#"{"name":"mi"#.utf8).write(to: URL(fileURLWithPath: dir + "\\100.json"))
        #expect(names.name(100) == "mine")
    }

    /// T223: the session writes its process's start down as Windows counts it. That decides, whatever the rest says; a question left standing at
    /// the start is no other session's.
    @Test func theProcessesOwnStartDecides() throws {
        let ticks: UInt64 = 134_424_385_426_588_959, began = WinChatNames.date(ticks: ticks), late = Int((began.timeIntervalSince1970 + 600) * 1000)
        let dir = try Self.folder(["100.json": #"{"name":"mine","procStart":"\#(ticks)","startedAt":\#(late)}"#, "101.json": #"{"name":"left","procStart":"\#(ticks - 90_000_000)","startedAt":\#(late)}"#,
                                   "102.json": #"{"name":"asked","startedAt":\#(late)}"#, "103.json": #"{"name":"odd","procStart":"x","startedAt":\#(late - 7_200_000)}"#])
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let names = WinChatNames(folder: dir, started: { _ in began })
        #expect(names.name(100) == "mine" && names.name(101) == nil && names.name(102) == "asked" && names.name(103) == nil)
    }

    /// T229: the ids a chat's commands carry, and whether it works, from the same file; another word than the two known ones, or no time, says nothing.
    @Test func aChatsIdsAndStateAreRead() throws {
        let dir = try Self.folder(["100.json": #"{"hostSessionId":"h","sessionId":"s","status":"busy","statusUpdatedAt":1766500000123}"#,
                                   "101.json": #"{"sessionId":"s2","hostSessionId":"","status":"idle","statusUpdatedAt":1766500000500}"#,
                                   "102.json": #"{"name":"old","status":"idle"}"#, "103.json": #"{"status":"compacting","statusUpdatedAt":1766500000500}"#])
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let chats = WinChatNames(folder: dir, started: { _ in Date(timeIntervalSince1970: 1_766_000_000) })
        #expect(chats.ids(100) == ["h", "s"] && chats.ids(101) == ["s2"] && chats.ids(102).isEmpty && chats.ids(999).isEmpty)
        #expect(chats.state(100) == .working && chats.state(101) == .idle(since: Date(timeIntervalSince1970: 1_766_500_000.5)))
        #expect(chats.state(102) == nil && chats.state(103) == nil && chats.state(999) == nil)
        // Its next turn: read again, not remembered.
        try Data(#"{"sessionId":"s2","hostSessionId":"","status":"busy","statusUpdatedAt":1766500009500}"#.utf8).write(to: URL(fileURLWithPath: dir + "\\101.json"))
        #expect(chats.state(101) == .working)
    }

    @Test func aNewNameIsSeen() throws {
        let dir = try Self.folder(["100.json": #"{"name":"one"}"#])
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let names = WinChatNames(folder: dir, started: { _ in Date(timeIntervalSinceNow: -60) })
        #expect(names.name(100) == "one")
        try Data(#"{"name":"another"}"#.utf8).write(to: URL(fileURLWithPath: dir + "\\100.json"))
        #expect(names.name(100) == "another")
    }

    @Test func thisProcessBeganBeforeNow() throws {
        let began = try #require(WinChatNames.start(ProcessInfo.processInfo.processIdentifier))
        #expect(began < Date() && began > Date(timeIntervalSinceNow: -86_400))
        #expect(WinChatNames.start(3) == nil, "no process has an odd pid")
    }
}
