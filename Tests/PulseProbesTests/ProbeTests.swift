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
        p.arguments = ["-c", "/bin/sleep 120 | /usr/bin/tail -1 & /bin/sleep 121 & wait"]
        p.standardOutput = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        try p.run()
        var children: [ProcessRow] = []
        defer { for c in children { kill(c.pid, SIGKILL) }; p.terminate() }
        // At a load average of 320 the three had not begun in five seconds; with this suite slowed for another project, not in 18.
        for _ in 0..<900 where children.count < 3 {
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

    /// What tells a prompt he types into from `python3 <<EOF`: the first reads a terminal, the second a file or a pipe.
    @Test func onlyAProcessWhoseInputIsATerminalReadsOne() throws {
        let master = posix_openpt(O_RDWR | O_NOCTTY)
        try #require(master >= 0 && grantpt(master) == 0 && unlockpt(master) == 0)
        let terminal = open(String(cString: try #require(ptsname(master))), O_RDWR | O_NOCTTY)
        try #require(terminal >= 0)
        defer { close(terminal); close(master) }
        func reads(_ input: Any) throws -> Bool {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sleep")
            p.arguments = ["20"]
            p.standardInput = input
            try p.run()
            defer { p.terminate() }
            return ProcessProbe.atTerminal(p.processIdentifier)
        }
        #expect(try reads(FileHandle(fileDescriptor: terminal, closeOnDealloc: false)))
        #expect(try !reads(Pipe()))
        #expect(try !reads(FileHandle.nullDevice))
        #expect(try !reads(FileHandle(forReadingFrom: URL(fileURLWithPath: #filePath))))
        #expect(!ProcessProbe.atTerminal(99_999_999), "gone")
    }

    /// T236: whom he talks to. A program in front of its terminal that gets every key as it is pressed; not one that only writes there, nor one behind it.
    @Test func onlyAProgramInFrontOfATerminalWithoutLinesReadsTheKeys() throws {
        /// `script` gives its command a terminal of its own; its sleeps, by how long they are told to.
        func sleeps(_ count: Int, _ command: String, _ judge: ([String: Int32]) -> Void) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/script")
            p.arguments = ["-q", "/dev/null", "/bin/sh", "-c", command]
            (p.standardInput, p.standardOutput) = (FileHandle.nullDevice, FileHandle.nullDevice)
            try p.run()
            defer { p.terminate() }
            var found: [String: Int32] = [:]
            for _ in 0..<3_000 where found.count < count {  // a minute, as `soon` waits
                usleep(20_000)
                let rows = try #require(ProcessProbe().read(includeUnreadable: true)), under = ProcessTree.everything(under: p.processIdentifier, rows: rows, myUID: getuid())
                found = Dictionary(under.filter { $0.path == "/bin/sleep" }.compactMap { r in ProcessProbe.arguments(r.pid)?.last.map { ($0, r.pid) } }, uniquingKeysWith: { a, _ in a })
            }
            try #require(found.count == count, "set up: \(found)")
            judge(found)
        }
        try sleeps(2, "set -m; stty -icanon; /bin/sleep 21 & exec /bin/sleep 22") {
            #expect(ProcessProbe.readsKeys($0["22"] ?? 0) && !ProcessProbe.readsKeys($0["21"] ?? 0), "in front, and in the background of the same terminal")
        }
        // A script without job control starts its `&` job in its own group: there the job's input tells them apart (T239).
        try sleeps(2, "stty -icanon; /bin/sleep 24 & exec /bin/sleep 25") {
            #expect(ProcessProbe.readsKeys($0["25"] ?? 0) && ProcessProbe.atTerminal($0["25"] ?? 0) && !ProcessProbe.atTerminal($0["24"] ?? 0))
        }
        try sleeps(1, "exec /bin/sleep 23") { #expect(!ProcessProbe.readsKeys($0["23"] ?? 0), "whole lines: it only writes") }
        #expect(!ProcessProbe.readsKeys(getpid()) && !ProcessProbe.readsKeys(99_999_999), "no terminal, and gone")
    }

    @Test func cpuNeedsTwoReadingsThenGivesAPercentage() async throws {
        let p = SystemProbe()
        #expect(p.cpuPercent() == nil)
        try await Task.sleep(for: .milliseconds(600))
        let c = try #require(p.cpuPercent())
        #expect(c >= 0 && c <= 100)
    }

    /// T206: a page that opens cuts a sample short, and the next one's share covered the few milliseconds between the two; it stood on
    /// the card for 5 s and went into History.
    @Test func aShareOfTheProcessorIsNotTakenOverAFewMilliseconds() async throws {
        let p = SystemProbe(), start = ContinuousClock.now
        #expect(p.cpuPercent(at: start) == nil)
        try await Task.sleep(for: .milliseconds(300))
        let whole = try #require(p.cpuPercent(at: start + .seconds(2)))
        try await Task.sleep(for: .milliseconds(80))
        #expect(p.cpuPercent(at: start + .seconds(2.4)) == whole, "the last answer stands")
        #expect(p.cpuPercent(at: start + .seconds(2.6)) != nil)
        // The time of the first look counts from it, not from the one that was not taken.
        #expect(SystemProbe.leastWindow == 0.5)
    }

    /// T206: macOS answers 0, not nothing, when the service that counts what it could purge is not reached: "Startup disk is 0% free".
    @Test func aZeroForWhatMacOSCouldFreeIsNoAnswer() {
        #expect(SystemProbe.importantFree(0) == nil && SystemProbe.importantFree(nil) == nil && SystemProbe.importantFree(-1) == nil && SystemProbe.importantFree(200) == 200)
    }

    /// T299: on 2026-12-25 at 03:09 the SSD had 0.13 GB left for a program that writes, and Steinra said 15.4: Finder's number, with what macOS could purge.
    @Test func theFreeSpaceIsWhatAProgramCanWriteTo() throws {
        func plain() throws -> Double { Double(try #require(try URL(fileURLWithPath: "/System/Volumes/Data").resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity)) }
        let before = try plain(), read = try #require(SystemProbe().disk()), after = try plain()
        // Other programs write meanwhile: between the two, half a gigabyte to each side.
        #expect((min(before, after) - 5e8...max(before, after) + 5e8).contains(Double(read.free)))
        let total = try #require(try URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey]).volumeTotalCapacity)
        #expect(read.total == UInt64(total))
    }

    @Test func whatAProgramWroteIsRead() throws {
        func mine() throws -> UInt64 { try #require(ProcessProbe().read()?.first { $0.pid == getpid() }).written }
        /// - Returns: whether macOS counts 16 MB more of ours once they are on the disk.
        func isCounted() throws -> Bool {
            let before = try mine(), file = FileManager.default.temporaryDirectory.appendingPathComponent("written-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: file) }
            FileManager.default.createFile(atPath: file.path, contents: nil)
            let handle = try FileHandle(forWritingTo: file)
            for i in 0..<16 { try handle.write(contentsOf: Data((0..<(1 << 20)).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ i) })) }
            #expect(fcntl(handle.fileDescriptor, F_FULLFSYNC) == 0)
            try handle.close()
            return try mine() >= before + 16 << 20
        }
        // On a busy Mac another program's sync takes some of the pages to the disk first, and they are counted there (2026-12-28): one round of five without that is the proof.
        #expect(try (0..<5).contains { _ in try isCounted() })
        #expect(ProcessProbe().read(includeUnreadable: true)?.first { $0.pid == 1 }?.written == 0, "launchd is root's: macOS does not say")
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
        p.arguments = ["-c", "read x; exec /bin/sleep 120"]
        p.standardInput = go
        try p.run()
        defer { p.terminate() }
        func path() -> String? { probe.read()?.first { $0.pid == p.processIdentifier }?.path }
        for _ in 0..<1200 where path() != "/bin/zsh" { try await Task.sleep(for: .milliseconds(50)) }
        #expect(path() == "/bin/zsh")
        go.fileHandleForWriting.write(Data("go\n".utf8))
        for _ in 0..<1200 where path() != "/bin/sleep" { try await Task.sleep(for: .milliseconds(50)) }
        #expect(path() == "/bin/sleep")
    }

    /// T145b: the shared probe names processes from its memo; every name must be what macOS gives for that pid now
    /// (asked here directly, not through the probe, so a fault in the probe cannot agree with itself).
    @Test func theSharedProbeNamesProcessesAsMacOSDoes() throws {
        _ = ProcessProbe.shared.read(includeUnreadable: true)
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        // A process may exec another program between the read and the question (a busy Mac, 2026-12-19): only a name
        // that stays wrong over three reads is the memo's fault.
        var wrong: Set<JobKey>?, said: [JobKey: String] = [:]
        for _ in 0..<3 {
            let rows = try #require(ProcessProbe.shared.read(includeUnreadable: true))
            var asked = 0, differ: Set<JobKey> = []
            for row in rows {
                let len = proc_pidpath(row.pid, &buffer, UInt32(buffer.count))
                guard len > 0, ProcessProbe.started(row.pid) == row.started else { continue }  // ended or pid reused
                asked += 1
                let now = String(decoding: buffer.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
                if row.path != now { differ.insert(JobKey(row)); said[JobKey(row)] = "\(row.path) is \(now)" }
            }
            #expect(asked > 10, "most processes are still there")
            wrong = wrong?.intersection(differ) ?? differ
        }
        // Seen once in the whole suite on a loaded Mac, never alone (2026-12-23): which process it was, it did not say.
        #expect(wrong == [], "a remembered path differs from macOS's: \((wrong ?? []).compactMap { said[$0] })")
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
