import Foundation
@testable import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// Game mode's Windows calls (T114) on throwaway processes: the priority lowered and raised back, never on a stranger,
/// never over a class someone else chose; a child started under a lowered process found and raised with it; the power
/// mode overlay read in the form its setter takes.
@Suite(.serialized) struct GameModeProbeTests {
    /// A PowerShell that starts one child PowerShell after `delay` ms and both wait; returns the parent. Both live 120 s
    /// (the test ends them): with 20 s the child was gone, or not yet started, under a full Defender scan's load
    /// (failed once in 1156, 2026-12-06).
    func startParent(delayMs: Int) throws -> Process {
        let parent = Process()
        parent.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe")
        parent.arguments = ["-NoProfile", "-Command",
                            "Start-Sleep -Milliseconds \(delayMs); Start-Process powershell -ArgumentList '-NoProfile','-Command','Start-Sleep 120' -NoNewWindow; Start-Sleep 120"]
        try parent.run()
        return parent
    }

    @Test func lowersRaisesAndLeavesOthersAlone() throws {
        let parent = try startParent(delayMs: 2500)
        defer { parent.terminate() }
        Sleep(800)
        let key = WorkProbe.key(parent.processIdentifier)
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

        // The child the lowered parent starts takes its class from Windows, and is found down the tree. Waited for, not
        // slept on: under the full suite's load the parent's own start took past a fixed 3 s (failed once in 1131,
        // 2026-12-06; passed 3 of 3 alone).
        var processes: [WinProcess] = []
        var found: JobKey?
        let deadline = Date().addingTimeInterval(60)
        while found == nil, Date() < deadline {
            Sleep(250)
            processes = WorkProbe.read() ?? []
            // The child PowerShell itself (a console host Windows may start beside it is not the one asked).
            found = WinGameMode.inherited(processes, lowered: lowered, since: since).first { key in
                processes.contains { $0.pid == key.pid && $0.path.lowercased().hasSuffix("powershell.exe") }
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
