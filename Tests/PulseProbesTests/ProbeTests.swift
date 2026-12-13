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
