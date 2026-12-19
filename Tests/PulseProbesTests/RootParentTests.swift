import Darwin
import Foundation
import Testing
@testable import PulseCore
@testable import PulseProbes

/// The parent of a process that is not ours: a Terminal tab's shell hangs under a root `login`.
@Suite struct RootParentTests {
    /// macOS's own screen puts a root `login` between itself and the job, as Terminal does between itself and a tab's
    /// shell: the walk up needs the parent of a process that is not ours.
    @Test func aJobInScreenIsFoundThroughTheRootLogin() throws {
        func screen(_ args: [String]) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/screen")
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            Subprocess.waitForExit(p, seconds: 5)
        }
        let name = "steinra-test-\(getpid())"
        try screen(["-dmS", name, "/usr/bin/tail", "-f", "/dev/null"])
        defer { try? screen(["-S", name, "-X", "quit"]) }
        func job(_ rows: [ProcessRow]) -> (tail: ProcessRow, login: ProcessRow)? {
            let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
            for tail in rows where tail.path == "/usr/bin/tail" {
                if let login = byPID[tail.ppid], login.path == "/usr/bin/login", login.uid == 0, login.ppid > 1,
                   ProcessProbe.arguments(login.ppid)?.contains(name) == true { return (tail, login) }
            }
            return nil
        }
        var rows: [ProcessRow] = []
        for _ in 0..<100 where job(rows) == nil {
            usleep(50_000)
            rows = ProcessProbe().read(includeUnreadable: true) ?? []
        }
        let found = try #require(job(rows), "the root login's parent is unread")
        let work = ActiveWork.find(rows, previous: [:], interval: 0, myUID: getuid(), now: Date().addingTimeInterval(60), cwd: { _ in nil })
        #expect(work.first { $0.pid == found.tail.pid }?.detail == "screen")
        // screen gone, its login and the job run on: left behind, and not the test's to leave.
        defer { kill(found.tail.pid, SIGKILL) }
        try screen(["-S", name, "-X", "quit"])
        for _ in 0..<100 where ProcessProbe.parent(found.tail.pid) == found.login.pid && kill(pid_t(found.login.ppid), 0) == 0 { usleep(50_000) }
        let after = try #require(ProcessProbe().read(includeUnreadable: true))
        let left = ActiveWork.find(after, previous: [:], interval: 0, myUID: getuid(), now: Date().addingTimeInterval(60),
                                   underLaunchd: LaunchdProbe().says, cwd: { _ in nil })
        #expect(left.first { $0.pid == found.tail.pid }?.isLeftBehind == true)
    }
}
