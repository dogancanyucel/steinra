import Foundation
import Testing
@testable import PulseCore

/// T210 (owner, 2026-12-22, over a render whose row said only "in the background": which agent renders, its name is not written).
@Suite struct AgentNamesTests {
    static let home = "/Users/o", projects = home + "/Desktop/Projects/"

    static func names(_ sessions: [(folder: String, name: String)], jobs: [String] = [], root: String? = nil) -> AgentNames {
        AgentNames(sessions: sessions.map { .init(folder: $0.folder, name: $0.name) }, folders: jobs, root: root, home: home)
    }

    /// T221: a render started in `youtube-history/010`, its chat closed, was "010"; and one chat in the folder of all projects named every one.
    @Test func whatLiesUnderTheProjectsFolderIsAProject() {
        let root = String(Self.projects.dropLast()), other = (folder: Self.projects + "Steam-games", name: "Gatherfall-games")
        let who = Self.names([other, (root, "Everything")], root: root)
        #expect(who.name(of: Self.projects + "youtube-history/010/blender") == "youtube-history" && who.name(of: Self.projects + "a") == "a")
        #expect(who.name(of: Self.projects + "Steam-games/Sinew") == "Gatherfall-games" && who.name(of: root) == nil)
        #expect(who.name(of: Self.home + "/code/tool") == "tool", "elsewhere by its own name")
    }

    /// T221: two chats in one folder, one of them closes: its render was the other's from then on.
    @Test func anOwnerToldByTheFolderStaysTheFirstOneTold() {
        let render = JobKey(pid: 7, started: Date(timeIntervalSince1970: 1_797_000_000)), again = JobKey(pid: 7, started: Date(timeIntervalSince1970: 1_797_000_900))
        var owners = JobOwners()
        owners.take([.init(key: render, name: "noodlewhy", isAbove: false)])
        owners.take([.init(key: render, name: "Shorts", isAbove: false)])
        #expect(owners[7] == "noodlewhy")
        owners.take([.init(key: render, name: "Claude Code · Noodlewhy", isAbove: true)])
        #expect(owners[7] == "Claude Code · Noodlewhy", "somebody above it says so, renamed or not")
        owners.take([.init(key: again, name: "Shorts", isAbove: false)])
        #expect(owners[7] == "Shorts" && owners[8] == nil, "another process of the same pid")
        // Its chat likewise, until one is open again under that name (T226).
        func told(_ name: String, _ chat: Int32) -> JobOwners.Found { .init(key: again, name: name, isAbove: false, owner: JobOwner(name: name, chat: chat)) }
        owners.take([]); owners.take([told("Noodlewhy", 1)]); owners.take([told("Shorts", 2)])
        #expect(owners.found(7)?.owner == JobOwner(name: "Noodlewhy", chat: 1) && owners[7] == "Noodlewhy")
        owners.take([told("Noodlewhy", 3)])
        #expect(owners.found(7)?.owner == JobOwner(name: "Noodlewhy", chat: 3))
    }

    /// T224: started in a Terminal tab in the folder of a chat, a render went to that chat's card once the tab was closed; and a chat he renamed kept
    /// its old name on what it had started.
    @Test func aTerminalsJobIsNoChatsAndAChatGoesByTheNameItHasNow() {
        let render = JobKey(pid: 7, started: Date(timeIntervalSince1970: 1_797_000_000)), other = JobKey(pid: 9, started: Date(timeIntervalSince1970: 1_797_000_100))
        func told(_ name: String, _ chat: Int32) -> JobOwners.Found { .init(key: render, name: name, isAbove: false, owner: JobOwner(name: name, chat: chat)) }
        var owners = JobOwners()
        owners.take([.init(key: render, name: "Terminal", isAbove: true)])
        owners.take([told("Film", 3)])
        #expect(owners[7] == "Terminal" && owners.found(7)?.owner == nil)
        owners.take([]); owners.take([told("Film", 3)]); owners.take([told("Film 2", 3)])
        #expect(owners[7] == "Film 2" && owners.found(7)?.owner == JobOwner(name: "Film 2", chat: 3))
        // One memory for two readers: what this one did not ask about stays.
        owners.take([.init(key: other, name: "x", isAbove: true)], keepingOthers: true)
        #expect(owners.count == 2 && owners.only([other]).keys == [other] && owners[7] == "Film 2")
    }

    /// T224: what Claude Code writes into the environment of each command it runs.
    @Test func aProcessSaysWhichChatStartedIt() {
        #expect(StartedBy(environment: ["PATH=/bin", "CLAUDE_CODE_HOST_SESSION_ID=local_1", "CLAUDE_CODE_SESSION_ID=a=b", "HOME=/x"]) == .chat(["local_1", "a=b"]))
        #expect(StartedBy(environment: ["HOME=/x", "TERM_PROGRAM=Apple_Terminal"]) == .noChat && StartedBy(environment: ["PATH=/bin", "CLAUDE_CODE_SESSION_ID="]) == .noChat)
        #expect(StartedBy(environment: ["Path=C:\\Windows", "USERPROFILE=C:\\Users\\me"]) == .noChat, "as Windows writes it")
        #expect(StartedBy(environment: []) == nil && StartedBy(environment: ["executable_path=/bin/bash", "ptr_munge="]) == nil, "macOS keeps its own programs' back")
    }

    @Test func aProjectIsNamedWhoeverWorksThere() {
        let who = Self.names([(Self.projects + "noodlewhy", "Shorts")])
        #expect(who.project(of: Self.projects + "noodlewhy/out") == JobOwner(name: "noodlewhy") && who.project(of: "/private/tmp") == nil && who.project(of: nil) == nil)
    }

    /// T226: a card is a chat's by its process: of two that share a name and a folder nobody can say which.
    @Test func aFolderTellsTheChatItself() {
        let place = Self.projects + "noodlewhy"
        func who(_ sessions: [(String, Int32)]) -> JobOwner? {
            AgentNames(sessions: sessions.map { .init(folder: place, name: $0.0, pid: $0.1) }, home: Self.home).owner(of: place + "/out")
        }
        #expect(who([("Noodlewhy", 5)]) == JobOwner(name: "Noodlewhy", chat: 5))
        #expect(who([("Noodlewhy", 5), ("Noodlewhy", 6)]) == JobOwner(name: "Noodlewhy") && who([("Noodlewhy", 5), ("Shorts", 6)]) == JobOwner(name: "noodlewhy"))
    }

    @Test func aJobIsNamedByTheSessionAtWorkInItsFolder() {
        let history = Self.projects + "youtube-history", who = Self.names([(history, "dogancanyucelhistory"), (Self.projects + "Steam-games", "Gatherfall-games")])
        #expect(who.name(of: history) == "dogancanyucelhistory")
        #expect(who.name(of: history + "/010-cambrian/blender") == "dogancanyucelhistory", "a folder inside it")
        #expect(who.name(of: history + "-2") == "youtube-history-2", "another project whose name begins alike")
    }

    @Test func withNoSessionThereTheProjectNamesIt() {
        let history = Self.projects + "youtube-history", other = (folder: Self.projects + "Steam-games", name: "Gatherfall-games")
        #expect(Self.names([other]).name(of: history) == "youtube-history")
        // A job was asked from the project's own folder: one in a folder inside it is the same project's.
        #expect(Self.names([other], jobs: [history]).name(of: history + "/010-cambrian") == "youtube-history")
    }

    @Test func twoSessionsNobodyCanTellApartLeaveItToTheProject() {
        let place = Self.projects + "noodlewhy"
        #expect(Self.names([(place, "Noodlewhy"), (place, "Shorts")]).name(of: place) == "noodlewhy")
        #expect(Self.names([(place, "Noodlewhy"), (place, "Noodlewhy")]).name(of: place) == "Noodlewhy", "one name for both")
        let nested = Self.names([(place, "Noodlewhy"), (place + "/tools", "Tools")])
        #expect(nested.name(of: place + "/tools/x") == "Tools" && nested.name(of: place + "/out") == "Noodlewhy", "the nearest one")
    }

    @Test func aSessionInACopyOfTheRepositoryNamesTheRepositorysJobs() {
        let place = Self.projects + "noodlewhy", copy = place + "/.claude/worktrees/w11-606540"
        let alone = Self.names([(copy, "Noodlewhy")])
        for folder in [copy, copy + "/out", place, place + "/tools"] { #expect(alone.name(of: folder) == "Noodlewhy", "\(folder)") }
        let both = Self.names([(place, "Noodlewhy"), (copy, "Shorts")])
        #expect(both.name(of: copy) == "Shorts" && both.name(of: place) == "Noodlewhy")
        // Two copies: neither is nearer to the repository itself.
        let two = Self.names([(copy, "Noodlewhy"), (place + "/.claude/worktrees/w12", "Shorts")])
        #expect(two.name(of: place) == "noodlewhy" && two.name(of: copy) == "Noodlewhy")
    }

    @Test func aFolderThatIsNoProjectsNamesNobody() {
        let who = Self.names([(Self.home, "Home chat"), (Self.projects + "a", "A")])
        for folder in [nil, "/", "/tmp", "/private/tmp", "/private/tmp/x", "/private/var/folders/x", "/Users", Self.home, Self.home + "/Desktop"] {
            #expect(who.name(of: folder) == nil, "\(folder ?? "unread")")
        }
    }

    /// Two buttons of one name could not be told apart (the laptop's T218).
    @Test func twoProjectsThatWouldReadAlikeShowTheirFolders() {
        let a = Self.projects + "shop/web", b = Self.projects + "blog/web", c = Self.projects + "app"
        #expect(Self.names([(c, "Shop")], jobs: [a, b]).titles([a, b, c]) == ["shop/web", "blog/web", "Shop"])
        #expect(Self.names([(a, "Shop"), (c, "shop")]).titles([a, c]) == ["web", "app"], "two chats of one name")
    }

    /// Windows writes one folder in several ways (the shared rule, `FolderParts`).
    @Test func aWindowsFolderFindsItsSessionHoweverItIsWritten() {
        let who = AgentNames(sessions: [.init(folder: "C:\\Users\\o\\Projects\\Noodlewhy", name: "Noodlewhy chat")], home: "C:\\Users\\o")
        #expect(who.name(of: "c:/users/o/projects/noodlewhy/tools") == "Noodlewhy chat" && who.name(of: "C:\\Users\\o") == nil)
    }

    /// A session in the home folder, or where he keeps all his projects, stands around every job of them.
    @Test func aSessionAboveEveryProjectNamesNoneOfThem() {
        let all = String(Self.projects.dropLast())
        let who = Self.names([(Self.home, "Home chat"), (all, "Everything")], jobs: [Self.projects + "a", Self.projects + "b"])
        #expect(who.name(of: Self.projects + "a") == "a" && who.name(of: Self.projects + "b/x") == "b")
    }
}
