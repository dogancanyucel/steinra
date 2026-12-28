import Foundation
@testable import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// Game mode's Windows calls (T114) on throwaway processes: the priority lowered and raised back, never on a stranger,
/// never over a class someone else chose; a child started under a lowered process found and raised with it; the power
/// mode overlay read in the form its setter takes.
@Suite(.serialized) struct GameModeProbeTests {
    /// A cmd.exe that starts one child ping.exe once the test writes it a line, then waits on its standard input again, so `terminate()` ends it and leaves no process of its own behind; returns the
    /// parent and that pipe (the caller keeps it open). The child lives 120 s; the test ends it. cmd and ping start in milliseconds, where a PowerShell parent and child each loaded .NET: with
    /// 1.4 GB free and other agents' jobs the child had not started in 60 s (T125, 2026-12-12). It waited for two seconds with a ping of its own before: in a suite under load that one started
    /// after the parent was lowered, was taken for the child and had ended before it was asked (2026-12-28).
    func startParent() throws -> (process: Process, input: Pipe) {
        let parent = Process()
        let input = Pipe()
        parent.executableURL = URL(fileURLWithPath: RunningPrograms.windowsFolder() + "\\System32\\cmd.exe")
        // `ping -n N` lives about N - 1 seconds.
        parent.arguments = ["/d", "/c", "set /p _= & start /b ping -n 121 127.0.0.1 >nul & set /p _="]
        parent.standardInput = input
        try parent.run()
        return (parent, input)
    }

    @Test func lowersRaisesAndLeavesOthersAlone() throws {
        let (parent, input) = try startParent()
        defer { parent.terminate(); try? input.fileHandleForWriting.close() }
        Sleep(800)
        let key = WorkProbe.key(parent.processIdentifier)
        // Set to normal here, not taken from the suite: the owner's Steinra slows a hot or short machine's jobs, the
        // suite among them, to idle, and its children inherit that (88 °C, 2.9 GB free: the parent read 64, 2026-12-19).
        let setter = try #require(OpenProcess(DWORD(PROCESS_SET_INFORMATION), false, DWORD(key.pid)))
        SetPriorityClass(setter, DWORD(NORMAL_PRIORITY_CLASS))
        CloseHandle(setter)
        #expect(GameModeProbe.priority(key) == WinGameMode.normalPriority)
        // Another start time is another process holding the pid: nothing reaches it.
        let stranger = JobKey(pid: key.pid, started: Date(timeIntervalSince1970: key.started - 60))
        #expect(GameModeProbe.lower([stranger]).isEmpty)
        let since = Date()
        let lowered = GameModeProbe.lower([key])
        #expect(lowered == [SlowedProcess(key: key, priority: WinGameMode.normalPriority)])
        #expect(GameModeProbe.priority(key) == WinGameMode.belowNormalPriority)
        // Already lowered: not normal, so not lowered twice (its class before would read wrong).
        #expect(GameModeProbe.lower([key]).isEmpty)
        try input.fileHandleForWriting.write(contentsOf: Data("\r\n".utf8))

        // The child the lowered parent starts takes its class from Windows, and is found down the tree. Waited for, not
        // slept on: under the full suite's load the parent's own start took past a fixed 3 s (failed once in 1131,
        // 2026-12-06; passed 3 of 3 alone).
        var processes: [WinProcess] = []
        var found: JobKey?
        let deadline = Date().addingTimeInterval(60)
        while found == nil, Date() < deadline {
            Sleep(250)
            processes = WorkProbe.read() ?? []
            // The child ping itself (a console host Windows may start beside it is not the one asked).
            found = WinGameMode.inherited(processes, lowered: lowered, since: since).first { key in
                processes.contains { $0.pid == key.pid && $0.path.lowercased().hasSuffix("\\ping.exe") }
            }
        }
        let child = try #require(found, "the lowered parent started its child within 60 s")
        defer { WorkProbe.end([WorkProbe.process(child)]) }
        #expect(GameModeProbe.priority(child) == WinGameMode.belowNormalPriority)
        #expect(GameModeProbe.raise(lowered + [SlowedProcess(key: child, priority: WinGameMode.normalPriority)]) == 2)
        #expect(GameModeProbe.priority(key) == WinGameMode.normalPriority)
        #expect(GameModeProbe.priority(child) == WinGameMode.normalPriority)

        // A class changed meanwhile (here idle, as My jobs' conductor sets) is not taken back to normal.
        let again = GameModeProbe.lower([key])
        let handle = try #require(OpenProcess(DWORD(PROCESS_SET_INFORMATION), false, DWORD(key.pid)))
        SetPriorityClass(handle, DWORD(IDLE_PRIORITY_CLASS))
        CloseHandle(handle)
        #expect(GameModeProbe.raise(again) == 0)
        #expect(GameModeProbe.priority(key) == UInt32(IDLE_PRIORITY_CLASS))
    }

    /// The overlay reads as the lowercased GUID text without braces that `AsusLaptop.setOverlay` takes.
    @Test func theOverlayReadsAsTheSettersText() throws {
        let overlay = try #require(GameModeProbe.overlay())
        #expect(overlay.count == 36 && overlay == overlay.lowercased() && !overlay.contains("{"))
    }

    /// The per-app GPU list and Game Bar's games read without a refusal on this machine.
    @Test func theGPUListReads() {
        #expect(GameModeProbe.gpuPreferences() != nil)
        _ = GameModeProbe.knownGames()
    }
}
