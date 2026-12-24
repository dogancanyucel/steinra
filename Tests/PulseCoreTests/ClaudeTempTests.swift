import Foundation
import Testing
@testable import PulseCore

/// T256: whose a folder in Claude's temporary place is, and which may be offered.
@Suite struct ClaudeTempTests {
    let base = ClaudeTemp.base(user: 501)

    /// The first as Claude Code named it on this Mac (2026-12-23), the second by the same rule, reckoned with another program: it has zeros in front.
    @Test func aChatsFolderIsNamedByItsSessionsID() {
        #expect(base == "/private/tmp/claude-501")
        #expect(ClaudeTemp.folder(session: "fbfdf949-93f6-4b97-98f8-a45347096dbc", base: base) == base + "/s/371770578965")
        #expect(ClaudeTemp.folder(session: "00000000-0000-4000-8000-000000000081", base: base) == base + "/s/000838037303")
        for id in ["00000000-0000-4000-8000-000000000001", "a", ""] {
            #expect(ClaudeTemp.isChatFolder(ClaudeTemp.folder(session: id, base: base), base: base), "always twelve digits")
        }
    }

    @Test func onlyAChatsFolderItselfAndLooseThingsRightInThePlaceAreOffered() {
        func chat(_ p: String) -> Bool { ClaudeTemp.isChatFolder(base + p, base: base) }
        func loose(_ p: String) -> Bool { ClaudeTemp.isLoose(base + p, base: base) }
        #expect(chat("/s/371770578965"))
        for p in ["", "/s", "/s/", "/s/37177057896", "/s/3717705789651", "/s/37177057896a", "/s/371770578965/scratchpad", "/s/../371770578965", "/371770578965", "/s/٣٧١٧٧٠٥٧٨٩٦٥"] {
            #expect(!chat(p), "\(p)")
        }
        #expect(!ClaudeTemp.isChatFolder("/private/tmp/claude-502/s/371770578965", base: base), "another user's")
        #expect(loose("/their") && loose("/tmpzzxq5xei") && loose("/suite_full"))
        for p in ["", "/", "/s", "/s/371770578965", "/their/tree", "/-Users-me-Desktop-Projects-x", "/.dotnet", "/claude-settings-c2ecf737.json", "/cc-daemon-501", "/bash-edit-diff", "/plugin-tool-staging"] {
            #expect(!loose(p), "\(p)")
        }
        #expect(!ClaudeTemp.isLoose("/private/tmp/claude-5012/x", base: base))
    }

    /// Every file a program has open is put down to the folder or the loose thing it lies in; the first program found there names it.
    @Test func nowKnowsWhichFoldersAreOpenAndWhichAreHeld() {
        let now = ClaudeTemp.Now(base: base, chats: [],
                                 used: [("adb", base + "/s/848558492061/scratchpad/adb.log"), ("bash", base + "/s/848558492061"), ("Godot", base + "/their/tree/x"),
                                        ("claude", base + "/-Users-me/tasks/1.output"), ("bash", base + "/s"), ("bash", base), ("bash", "/private/tmp/other")])
        #expect(now.held == [base + "/s/848558492061": "adb", base + "/their": "Godot"])
    }

    @Test func aProjectsFoldersAreOneRowAndWhatARunningChatWorksWithIsInNone() {
        let f = { (n: Int) in base + "/s/00000000000\(n)" }, began = Date(timeIntervalSince1970: 1_000_000)
        func found(_ n: Int, _ project: String?, _ hours: Double?) -> ClaudeTemp.Found { .init(f(n), project: project, lastUsed: hours.map { began.addingTimeInterval($0 * 3600) }) }
        let chat = ClaudeTemp.Chat(name: "Gnomando", project: "Game", started: began, folders: [f(3)])
        let all = [found(5, "Game", -2), found(1, "Game", -9), found(2, "Game", -1), found(3, "Game", -30), found(4, "Films", 5), found(6, nil, -1), found(7, "Game", 1.7), found(8, "Game", nil), found(9, nil, 1)]
        let rows = ClaudeTemp.rows(all, now: .init(base: base, chats: [chat], held: [f(2): "adb", f(7): "bash"]))
        // 3 is its conversation's; 7 that of the one before it was cleared; of 8 nobody knows when it was used, of 9 whose it is.
        #expect(rows == [.init(project: "Films", folders: [f(4)]), .init(project: "Game", folders: [f(1), f(5)]), .init(project: nil, folders: [f(6)]),
                         .init(project: "Game", folders: [f(2)], holder: "adb")])
        // A clearing that started a new process an hour ago: what the chat used yesterday evening may still be its own, what lies for more than a day is not.
        let late = ClaudeTemp.Now(base: base, chats: [.init(name: "Cairn", project: "Game", started: began, folders: [])], held: [:], asked: began.addingTimeInterval(3600))
        #expect(late.isAtWork(f(1), project: "Game", lastUsed: began.addingTimeInterval(-5 * 3600)) && !late.isAtWork(f(1), project: "Game", lastUsed: began.addingTimeInterval(-25 * 3600)))
        #expect(!late.isAtWork(f(1), project: "Films", lastUsed: began), "another project's")
        #expect(ClaudeTemp.Now(base: base, chats: [chat, chat], held: [:]).names(in: "Game") == ["Gnomando"] && ClaudeTemp.Now(base: base, chats: [chat], held: [:]).names(in: "Films") == [])
    }

    /// Two chats of four asked found the only copy of something in what they had left (2026-12-23): a finished film, a saved game.
    @Test func aClosedChatsFolderIsALeftoverAndNeverTickedByAScan() {
        let now = Date(), use = DiskUse(.chatsClosed(now.addingTimeInterval(-600)), now: now)
        #expect(use.state == .leftover && DiskUseRules.side(use.state) == .notInUse && use.fact?.saysItRuns == false)
        #expect(DiskUse(.chatsOpen(["Gnomando"], now.addingTimeInterval(-20 * 86_400)), now: now).state == .inUse, "the chat is there: what it left is no leftover")
        #expect(!DiskUseRules.ticked(.claudeChats, use) && !DiskUseRules.ticked(.claudeChats, DiskUse(.used(now.addingTimeInterval(-200 * 86_400)), now: now)))
        #expect(!DiskCategory.claudeChats.permanent && !DiskCategory.claudeChats.isRebuiltCache)
    }
}
