import Darwin
import Foundation
import Testing
@testable import PulseCore
@testable import PulseProbes

/// Smoke tests on the real Mac: each probe returns a plausible value, not a made-up one.
@Suite struct ProbeTests {
    @Test func memoryIsReadAndAddsUp() throws {
        let p = SystemProbe()
        let m = try #require(p.memory())
        #expect(m.total == ProcessInfo.processInfo.physicalMemory)
        #expect(m.used > 0 && m.used <= m.total)
        #expect(m.pressure != .unknown)
    }

    /// T47's bug report names the chip; an empty or cut name would reach the form as a blank or a stub.
    @Test func theChipIsNamed() throws {
        let chip = try #require(SystemProbe.chipName())
        #expect(chip.count >= 5 && !chip.contains("\0"), "\(chip)")
    }

    /// T148 N4: `a | b` and `a & b` of one script share their shell and process group; only the pipe tells them apart.
    @Test func thePipeBetweenTwoCommandsIsRead() async throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "/bin/sleep 20 | /usr/bin/tail -1 & /bin/sleep 21 & wait"]
        p.standardOutput = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        try p.run()
        var children: [ProcessRow] = []
        defer { for c in children { kill(c.pid, SIGKILL) }; p.terminate() }
        for _ in 0..<50 where children.count < 3 {
            try await Task.sleep(for: .milliseconds(100))
            children = (ProcessProbe().read() ?? []).filter { $0.ppid == p.processIdentifier && !$0.path.hasSuffix("sh") }
        }
        let tail = try #require(children.first { $0.path.hasSuffix("tail") }?.pid)
        let sleeps = children.filter { $0.path.hasSuffix("sleep") }.map(\.pid)
        try #require(sleeps.count == 2)
        let into = try #require(ProcessProbe.pipes(tail)?.input)
        #expect(sleeps.compactMap { ProcessProbe.pipes($0)?.output }.filter { $0 == into }.count == 1, "one feeds tail, one does not")
        #expect(sleeps.allSatisfy { ProcessProbe.pipes($0)?.input == nil })
        #expect(ProcessProbe.pipes(99_999_999) == PipeEnds(input: nil, output: nil), "gone: joined to nothing")
    }

    @Test func cpuNeedsTwoReadingsThenGivesAPercentage() async throws {
        let p = SystemProbe()
        #expect(p.cpuPercent() == nil)
        try await Task.sleep(for: .milliseconds(300))
        let c = try #require(p.cpuPercent())
        #expect(c >= 0 && c <= 100)
    }

    @Test func diskAndGPU() throws {
        let p = SystemProbe()
        let d = try #require(p.disk())
        #expect(d.free > 0 && d.free < d.total)
        let g = p.gpu().utilization
        #expect(g == nil || (0...100).contains(g!))
    }

    @Test func processesAreReadWithFootprints() {
        let rows = ProcessProbe().read() ?? []
        #expect(rows.count > 50)
        #expect(rows.contains { $0.pid == getpid() && $0.footprint > 0 })
    }

    @Test func sensorsGiveDieTemperaturesInARealRange() {
        let t = TemperatureSummary(sensors: SensorProbe().read())
        // nil is allowed (private API gone after an OS update); a number must be a real temperature.
        if let soc = t.socMax { #expect(soc > 10 && soc < 115) }
    }

    /// T148: a shell that becomes the program it was asked to run keeps its pid and start; the list must name the program.
    @Test func aShellThatBecomesItsProgramIsNamedAsTheProgram() async throws {
        let p = Process(), go = Pipe(), probe = ProcessProbe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-c", "read x; exec /bin/sleep 20"]
        p.standardInput = go
        try p.run()
        defer { p.terminate() }
        func path() -> String? { probe.read()?.first { $0.pid == p.processIdentifier }?.path }
        for _ in 0..<50 where path() != "/bin/zsh" { try await Task.sleep(for: .milliseconds(50)) }
        #expect(path() == "/bin/zsh")
        go.fileHandleForWriting.write(Data("go\n".utf8))
        for _ in 0..<50 where path() != "/bin/sleep" { try await Task.sleep(for: .milliseconds(50)) }
        #expect(path() == "/bin/sleep")
    }

    /// T145b: the shared probe names processes from its memo; every name must be what macOS gives for that pid now
    /// (asked here directly, not through the probe, so a fault in the probe cannot agree with itself).
    @Test func theSharedProbeNamesProcessesAsMacOSDoes() throws {
        _ = ProcessProbe.shared.read(includeUnreadable: true)
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        // A process may exec another program between the read and the question (a busy Mac, 2026-12-19): only a name
        // that stays wrong over three reads is the memo's fault.
        var wrong: Set<JobKey>?
        for _ in 0..<3 {
            let rows = try #require(ProcessProbe.shared.read(includeUnreadable: true))
            var asked = 0, differ: Set<JobKey> = []
            for row in rows {
                let len = proc_pidpath(row.pid, &buffer, UInt32(buffer.count))
                guard len > 0, ProcessProbe.started(row.pid) == row.started else { continue }  // ended or pid reused
                asked += 1
                if row.path != String(decoding: buffer.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self) { differ.insert(JobKey(row)) }
            }
            #expect(asked > 10, "most processes are still there")
            wrong = wrong?.intersection(differ) ?? differ
        }
        #expect(wrong == [], "a remembered path differs from macOS's")
    }
}

/// Read-only: scans a real installed app and checks every piece passes the guard. Nothing is moved.
@Suite struct UninstallScanTests {
    @Test func scanOfARealAppFindsTheBundleAndOnlySafePaths() throws {
        let home = NSHomeDirectory()
        let apps = Uninstaller.installedApps().compactMap(Uninstaller.identity(of:)).filter { UninstallRules.canUninstall($0) }
        let app = try #require(apps.first)
        let scan = Uninstaller.scan(app)
        #expect(!scan.receiptsUnread)
        let found = scan.found
        #expect(found.contains { $0.leftover.kind == .app && $0.leftover.path == app.path })
        for f in found where f.leftover.kind != .receipt {
            #expect(UninstallRules.isRemovable(f.leftover.path, home: home), "\(f.leftover.path)")
        }
        if ProcessInfo.processInfo.environment["PULSE_PRINT_SCAN"] != nil {
            for a in apps.prefix(40) where a.name.contains(ProcessInfo.processInfo.environment["PULSE_PRINT_SCAN"]!) {
                for f in Uninstaller.scan(a).found { print("SCAN \(a.name) \(f.leftover.match.rawValue) \(f.leftover.kind.rawValue) \(f.bytes / 1_000_000) MB \(f.leftover.path)") }
            }
        }
    }
}

/// T33: the health check's reads on this Mac (measured 2026-11-18: SMART Verified, no Time Machine, updates waiting).
@Suite struct HealthProbeTests {
    @Test func theBootDiskReportsItsSmartStatus() {
        // nil only when diskutil cannot run (inside Claude Code's sandbox); the internal disk always reports one.
        let s = HealthProbe.smart()
        #expect(s == nil || s == .verified)
    }

    @Test func macOSsLastUpdateCheckIsReadable() throws {
        let u = try #require(HealthProbe.updates())
        #expect(u.checked != nil)
    }

    @Test func timeMachineGivesAnAnswer() {
        // This Mac has no destination; another Mac may have one. Either is an answer, nil only if tmutil failed.
        if let b = HealthProbe.backup() {
            if case .last(let d) = b { #expect(d <= Date()) }
        }
    }

    @Test func loginHelpersCountEachStartingJobOnce() {
        let helpers = BackgroundProbe.startingAtLogin(BackgroundProbe.read())
        #expect(helpers.allSatisfy { !$0.item.domain.isApple && ($0.item.runAtLoad || $0.item.keepAlive) })
        if let n = BackgroundProbe.startingCount(helpers) { #expect(n <= helpers.count) }
    }
}
