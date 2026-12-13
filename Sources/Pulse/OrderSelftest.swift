import Darwin
import Foundation
import PulseCore
import PulseText
import PulseProbes

/// `--order-selftest`: the run order end to end inside the signed app, on throwaway shells Pulse starts itself — the
/// agent cannot click inside Pulse. With no room on the Mac, A and B join the order (B must wait paused) and C, started
/// later, must join the end by itself after 10 s and wait; with room, B and C must run too (T30); red pressure must
/// pause C, the newest let run; A is stopped (B must be #1 and run), "Resume all" must wake C. The Mac's room is set by
/// the test (`readingOverride`), so the run does not depend on what else the Mac is doing. Then the conductor (T30) on
/// two more commands: red slows the newer, then pauses it; the older is never touched; calm undoes both, step by step;
/// then the same with a hot chip (T94), which holds between the heat lines. Prints one line per check, then quits:
/// exit 0 when every check held. Run it from a terminal or a Claude Code shell: C's `sleep` is listed as a command only
/// when a shell of yours is above Pulse.
@MainActor enum OrderSelftest {
    static func run() async -> Int32 {
        let control = WorkControl.shared
        var failed = 0
        func check(_ what: String, _ ok: Bool) {
            print((ok ? "ok    " : "FAIL  ") + what)
            if !ok { failed += 1 }
        }
        func spawn(_ script: String) -> Process? {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", script]
            do { try p.run(); return p } catch { print("FAIL  could not start a test job: \(error)"); return nil }
        }
        func rows() -> [ProcessRow] { ProcessProbe().read(includeUnreadable: true) ?? [] }
        func stopped(_ pid: Int32) -> Bool? { rows().first { $0.pid == pid }?.isStopped }
        func look() async { await control.readAndObserve() }
        func target(_ p: Process, _ name: String) -> WorkControl.Target {
            WorkControl.Target(key: JobKey(pid: p.processIdentifier, started: ProcessProbe.started(p.processIdentifier)), name: name)
        }

        // A loop that ends itself on SIGTERM, as a program that closes cleanly does.
        let loop = "trap 'exit 3' TERM; while :; do sleep 0.2; done"
        // Only the test's own jobs may join: another session's command must never be paused by a test.
        let me = getpid()
        control.arrivalFilter = { key in
            var pid = key.pid
            for _ in 0..<4 {
                guard let parent = rows().first(where: { $0.pid == pid })?.ppid else { return false }
                if parent == me { return true }
                pid = parent
            }
            return false
        }
        let gb: UInt64 = 1 << 30
        let noRoom = GateReading(availableRAM: 1 * gb, pressure: .normal, gpuBusy: 5, totalRAM: 32 * gb)
        let room = GateReading(availableRAM: 20 * gb, pressure: .normal, gpuBusy: 5, totalRAM: 32 * gb)
        let red = GateReading(availableRAM: 1 * gb, pressure: .critical, gpuBusy: 5, totalRAM: 32 * gb)
        control.readingOverride = noRoom
        guard let a = spawn(loop), let b = spawn(loop) else { return 1 }
        defer {
            for p in [a, b] where p.isRunning { kill(p.processIdentifier, SIGKILL) }
            control.wakeEverythingBeforeQuit()
        }
        try? await Task.sleep(for: .milliseconds(500))
        await look()
        control.addToOrder(target(a, "selftest A"))
        control.addToOrder(target(b, "selftest B"))
        try? await Task.sleep(for: .milliseconds(500))
        check("A is #1 and runs", control.order.position(of: target(a, "").key) == 0 && stopped(a.processIdentifier) == false)
        check("B is #2 and waits paused", control.order.position(of: target(b, "").key) == 1 && stopped(b.processIdentifier) == true)

        // C starts while the order is on: its `sleep` is listed after 10 s, then joins 10 s later.
        guard let c = spawn("sleep 120; true") else { return 1 }
        defer { if c.isRunning { kill(c.processIdentifier, SIGKILL) } }
        var cSleep: Int32?
        for _ in 0..<40 {
            try? await Task.sleep(for: .seconds(1))
            cSleep = rows().first { $0.ppid == c.processIdentifier }?.pid
            if let s = cSleep, control.order.entries.contains(where: { $0.key.pid == s }) { break }
        }
        let joined = cSleep.map { s in control.order.entries.contains { $0.key.pid == s } } ?? false
        check("C started later and joined the end by itself", joined && control.order.entries.last?.key.pid == cSleep)
        check("C waits paused", cSleep.flatMap(stopped) == true)

        control.readingOverride = room
        await look()
        try? await Task.sleep(for: .milliseconds(300))
        check("With room, B and C run too and keep their places",
              stopped(b.processIdentifier) == false && cSleep.flatMap(stopped) == false
                && control.order.position(of: target(b, "").key) == 1 && control.order.entries.last?.key.pid == cSleep)

        // Red is the conductor's alone (checked below): the order does not pause again what it let run.
        control.readingOverride = red
        await look()
        try? await Task.sleep(for: .milliseconds(300))
        check("Red does not make the order pause B or C again",
              cSleep.flatMap(stopped) == false && stopped(b.processIdentifier) == false)
        control.readingOverride = noRoom

        control.stop(target(a, "selftest A"))
        for _ in 0..<20 where a.isRunning { try? await Task.sleep(for: .milliseconds(250)) }
        check("A ended by its own handler on Stop", !a.isRunning && a.terminationStatus == 3)
        for _ in 0..<5 {
            try? await Task.sleep(for: .seconds(1))
            if stopped(b.processIdentifier) == false { break }
        }
        check("B became #1 and runs", control.order.position(of: target(b, "").key) == 0 && stopped(b.processIdentifier) == false)

        // T123: the owner's Pause on #1 holds; left in the order, its next step woke #1 again.
        control.pause(target(b, "selftest B"))
        for _ in 0..<2 { await look(); try? await Task.sleep(for: .seconds(1)) }
        check("Pausing #1 takes it out of the order and it stays paused",
              control.order.position(of: target(b, "").key) == nil && stopped(b.processIdentifier) == true)

        control.resumeAll()
        check("Resume all woke B and C and ended the order",
              cSleep.flatMap(stopped) == false && stopped(b.processIdentifier) == false && !control.order.isOn)
        if let s = cSleep { kill(s, SIGKILL) }

        // D is paused by Pulse, then woken from outside (a Quit wakes an app first): Pulse must stop calling it paused.
        guard let d = spawn(loop) else { return 1 }
        defer { if d.isRunning { kill(d.processIdentifier, SIGKILL) } }
        try? await Task.sleep(for: .milliseconds(300))
        await look()
        let dKey = target(d, "selftest D").key
        control.pause(target(d, "selftest D"))
        check("D is paused by \(ThisApp.name)", control.isPaused(dKey) && stopped(d.processIdentifier) == true)
        kill(d.processIdentifier, SIGCONT)
        await look()
        check("D woken from outside is no longer shown paused", !control.isPaused(dKey))
        try? await Task.sleep(for: .milliseconds(300))
        check("D's other processes run again too", !rows().contains { $0.ppid == d.processIdentifier && $0.isStopped })
        // T30, the conductor on two of the test's own commands: E (older, the most needed) and F (newer, the least).
        guard let e = spawn("sleep 300; true") else { return 1 }
        defer { if e.isRunning { kill(e.processIdentifier, SIGKILL) } }
        try? await Task.sleep(for: .seconds(1.2))
        guard let f = spawn("sleep 300; true") else { return 1 }
        defer { if f.isRunning { kill(f.processIdentifier, SIGKILL) } }
        var eSleep: Int32?, fSleep: Int32?
        for _ in 0..<20 {
            try? await Task.sleep(for: .seconds(1))
            await look()
            eSleep = rows().first { $0.ppid == e.processIdentifier }?.pid
            fSleep = rows().first { $0.ppid == f.processIdentifier }?.pid
            if let es = eSleep, let fs = fSleep, control.work.contains(where: { $0.pid == es }),
               control.work.contains(where: { $0.pid == fs }) { break }
        }
        guard let es = eSleep, let fs = fSleep else {
            check("the conductor's test jobs are listed", false)
            return 1
        }
        // getpriority(PRIO_DARWIN_PROCESS) reports 0 for another process even in background mode (measured
        // 2026-11-16); its scheduling priority shows it: 31 at full speed, 4 in background mode.
        func background(_ pid: Int32) -> Bool {
            let text = Subprocess.run("/bin/ps", ["-o", "pri=", "-p", String(pid)], timeout: 5).stdout
            return Int(text.trimmingCharacters(in: .whitespacesAndNewlines)).map { $0 < 10 } ?? false
        }
        let t = Date(), step = Conductor.stepEvery
        await control.conduct(reading: red, now: t, byTest: true)
        check("Red slows F, the newest; E runs at full speed", background(fs) && !background(es) && stopped(fs) == false)
        await control.conduct(reading: red, now: t + step, byTest: true)
        check("Red 30 s on pauses F", stopped(fs) == true)
        await control.conduct(reading: red, now: t + 2 * step, byTest: true)
        check("E, the most needed, is never touched", !background(es) && stopped(es) == false)
        await control.conduct(reading: room, now: t + 2 * step + 1, byTest: true)
        await control.conduct(reading: room, now: t + 3 * step + 1, byTest: true)
        check("30 s of calm resumes F, still slowed", stopped(fs) == false && background(fs))
        await control.conduct(reading: room, now: t + 4 * step + 1, byTest: true)
        check("30 s more brings F back to full speed", !background(fs) && !control.conductor.isActing)
        // T94: a hot chip with room and calm memory acts like red; between the heat lines nothing is undone.
        func heat(_ c: Double) -> GateReading {
            GateReading(availableRAM: 20 * gb, pressure: .normal, gpuBusy: 5, totalRAM: 32 * gb, hottestSoC: c)
        }
        // A full step after the last undo (t + 4 step + 1): the conductor takes one step per 30 s, undo or not.
        let h = t + 6 * step
        // Read off `Heat`, so moving a line moves these checks with it.
        let hot = Heat.hotAt, between = Heat.coolBelow + 2, cool = Int(Heat.coolBelow)
        await control.conduct(reading: heat(hot), now: h, byTest: true)
        check("\(Int(hot)) °C slows F; E runs at full speed", background(fs) && !background(es) && stopped(fs) == false)
        await control.conduct(reading: heat(hot), now: h + step, byTest: true)
        check("\(Int(hot)) °C 30 s on pauses F", stopped(fs) == true)
        await control.conduct(reading: heat(between), now: h + 2 * step + 1, byTest: true)
        await control.conduct(reading: heat(between), now: h + 3 * step + 1, byTest: true)
        check("\(Int(between)) °C, between the lines, undoes nothing", stopped(fs) == true && !background(es))
        await control.conduct(reading: heat(85), now: h + 3 * step + 2, byTest: true)
        await control.conduct(reading: heat(85), now: h + 4 * step + 2, byTest: true)
        check("30 s under \(cool) °C resumes F, still slowed", stopped(fs) == false && background(fs))
        await control.conduct(reading: heat(85), now: h + 5 * step + 2, byTest: true)
        check("30 s more under \(cool) °C brings F back to full speed", !background(fs) && !control.conductor.isActing)
        kill(es, SIGKILL); kill(fs, SIGKILL)
        print(failed == 0 ? "order selftest: all checks held" : "order selftest: \(failed) failed")
        return failed == 0 ? 0 : 1
    }
}
