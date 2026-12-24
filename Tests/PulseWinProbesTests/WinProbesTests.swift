import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// Windows' readings and the rules made from them (T51).
@Suite struct WinProbesTests {
    /// A 1,558-character PATH read as "not set" through the fixed 1,024 buffer, so `steinra.exe` fell back to Windows'
    /// own search and started WSL's bash (2026-11-28). A short value, one past the old buffer, and one far past it.
    @Test func anEnvironmentValueOfAnyLengthIsReadWhole() {
        for count in [5, 1024, 5000] {
            let name = "STEINRA_TEST_LONG_\(count)", value = String(repeating: "x", count: count)
            #expect(withWide(name) { n in withWide(value) { SetEnvironmentVariableW(n, $0) } })
            #expect(environmentValue(name) == value, "\(count) characters")
            _ = withWide(name) { SetEnvironmentVariableW($0, nil) }
        }
        #expect(environmentValue("STEINRA_TEST_NEVER_SET") == nil)
    }

    @Test func processesSumByProgramNameWhateverTheCase() {
        let programs = RunningPrograms.summed([
            ProcessSeen(name: "Code.exe", path: "", pid: 1, bytes: 100),
            ProcessSeen(name: "svchost.exe", path: "C:\\Windows\\svchost.exe", pid: 2, bytes: 5),
            ProcessSeen(name: "code.exe", path: "C:\\Code\\code.exe", pid: 3, bytes: 50),
        ], windowOwners: [3], inUse: [3])
        #expect(programs[0].places == ["C:\\Code\\code.exe"] && programs[0].each[1]?.hasWindow == false && programs[0].each[3]?.bytes == 50)
        #expect(programs.map { p in var p = p; p.each = [:]; return p } == [
            WinProgram(name: "Code.exe", path: "C:\\Code\\code.exe", pids: [1, 3], bytes: 150, hasWindow: true, isForeground: true),
            WinProgram(name: "svchost.exe", path: "C:\\Windows\\svchost.exe", pids: [2], bytes: 5, hasWindow: false, isForeground: false),
        ])
    }

    @Test func biggestFirstWithTheNameBetweenEquals() {
        let items: [(String, UInt64)] = [("b.exe", 10), ("A.exe", 10), ("c.exe", 99)]
        func names(_ byName: Bool) -> [String] {
            RunningPrograms.sorted(items, byName: byName, name: { $0.0 }, bytes: { $0.1 }).map { $0.0 }
        }
        #expect(names(false) == ["c.exe", "A.exe", "b.exe"])
        #expect(names(true) == ["A.exe", "b.exe", "c.exe"])
    }

    @Test func theCPUShareNeedsASpanAndStaysInRange() {
        #expect(WinMeter.busyPercent(idle: 0, total: 0) == nil)
        #expect(WinMeter.busyPercent(idle: 25, total: 100) == 75)
        // A counter that ran past the total (two reads straddling a tick) is idle, never a negative load.
        #expect(WinMeter.busyPercent(idle: 120, total: 100) == 0)
    }

    @Test func thermalZonesInKelvinOrTenths() {
        #expect(WinMeter.celsius(fromThermalZone: 359).map { abs($0 - 85.85) < 0.001 } == true)
        #expect(WinMeter.celsius(fromThermalZone: 3590).map { abs($0 - 85.85) < 0.001 } == true)
        // T202 (G5-5): 0 from a board without the sensor was shown as -273 °C.
        for none: Double in [0, 1, 199, 5000, -5] { #expect(WinMeter.celsius(fromThermalZone: none) == nil, "\(none)") }
    }

    /// T107: the GPU's own sensor in tenths of a degree (the owner's RTX 3050 Ti answered 507 while the zone read 81 °C);
    /// the integrated GPU's 0 and a value past 150 °C are no reading.
    @Test func gpuSensorInTenthsOfADegree() {
        #expect(WinMeter.celsius(deciCelsius: 507) == 50.7)
        #expect(WinMeter.celsius(deciCelsius: 0) == nil)
        #expect(WinMeter.celsius(deciCelsius: 1500) == nil)
    }

    /// T107: the temperature shown and judged is the hottest sensor that answered; a missing one is never read as cool.
    @Test func theShownTemperatureIsTheHottestSensor() {
        #expect(WinMeter.hottest(81, 50.7) == 81)
        #expect(WinMeter.hottest(70, 92) == 92)
        #expect(WinMeter.hottest(nil, 60) == 60)
        #expect(WinMeter.hottest(55, nil) == 55)
        #expect(WinMeter.hottest(nil, nil) == nil)
    }

    /// T107 + T116: a GPU at `Heat.hotAt` beside a board zone at 70 °C holds a job at the gate by the Mac's heat rule
    /// (read from the zone alone it started); 98 °C, which T105's old 90 °C line held, no longer does.
    @Test func aHotGPUHoldsTheGateWhenTheZoneIsCool() {
        func room(_ celsius: Double?) -> GateWait? {
            Gate.room(need: 1 << 30, gpu: false,
                      reading: .windows(availableRAM: 12 << 30, pressure: .normal, gpuBusy: 10, totalRAM: 16 << 30,
                                        renderRunning: false, cpuBusy: 10, celsius: celsius, gamerMode: false, commitFree: 14 << 30, takesSmall: false),
                      loading: [])
        }
        #expect(room(WinMeter.hottest(70, Heat.hotAt)) == .heat(celsius: Heat.hotAt))
        #expect(room(WinMeter.hottest(70, Heat.hotAt - 1)) == nil)
        #expect(room(70) == nil)
        #expect(room(nil) == nil, "an unread sensor holds nothing on its own (memory still does)")
    }

    /// T228: Windows says what it can still promise with every reading, and the page hands it to the gate, which holds a job by it.
    @Test func theGateIsToldWhatWindowsCanStillPromise() throws {
        let r = WinMeter().read(detailed: false)
        let promise = try #require(r.commitFree)
        #expect(promise > 0 && promise < r.total + (1 << 40), "\(promise)")
        let held = Gate.room(need: 4 << 30, gpu: false, reading: .windows(availableRAM: 12 << 30, pressure: .normal, gpuBusy: 10, totalRAM: 16 << 30, renderRunning: false, cpuBusy: 90,
                                                                          celsius: 60, gamerMode: false, commitFree: 3 << 29, takesSmall: false), loading: [])
        #expect(held == .memory(need: 4 << 30, available: 3 << 29, startsAt: 6 << 30, promised: true))
        #expect(try MeasuringCopyTests.source("JobsControl.swift").contains("gamerMode: gameModeOn, commitFree: readings.commitFree, takesSmall:"))
    }

    /// Memory is critical under 7 % available where Windows does not squeeze, whatever share Task Manager calls "in use"; unread memory is unknown.
    @Test func memoryIsCriticalUnderSevenPercentAvailable() {
        var r = WinReadings()
        r.total = 100; r.free = 7; r.used = 93
        #expect(WinWarnings.pressure(r) == .normal)
        r.free = 6; r.used = 94
        #expect(WinWarnings.pressure(r) == .critical)
        #expect(WinWarnings.pressure(WinReadings()) == .unknown)
        r.compression = .on
        #expect(WinWarnings.pressure(r) == .critical, "a made-up PC of 100 bytes: the amount decides, and stays under the 7 %")
    }

    /// T286: the meter says whether Windows squeezes, as Windows' own list of programs has it, from its first reading on; the line and the alert's words go by it.
    @Test func theLineHangsOnWhatTheMeterSaysOfCompression() throws {
        let read = WinMeter().read(detailed: false)
        #expect(read.compression != nil && read.compression == MemoryCompression.read())
        var r = WinReadings()
        (r.total, r.free) = (16_904_912_896, 900 << 20)  // the laptop, 5.6 % available
        #expect(WinWarnings.pressure(r) == .critical && WinWarnings.input(r).floorPercent == 7)
        r.compression = .on
        #expect(WinWarnings.pressure(r) == .normal && WinWarnings.input(r).floorPercent == 4)
        r.free = 640 << 20
        #expect(WinWarnings.pressure(r) == .critical)
        let page = try MeasuringCopyTests.source("ReportPage.swift")
        #expect(page.contains("\"floor\": windowsFloorText(WinWarnings.floorPercent(readings))"), "Weekly report says this PC's line")
    }

    /// T286: under the line for a look or two memory is not red yet: full, so a paused job stays paused, and no small one starts. The meter counts how long.
    @Test func memoryIsRedOnceItHasLasted() throws {
        var r = WinReadings()
        (r.total, r.free, r.compression) = (16_904_912_896, 640 << 20, .on)
        #expect(WinWarnings.pressure(r) == .critical, "nobody counted")
        for seconds in [0, 9.9] {
            r.shortFor = seconds
            #expect(WinWarnings.pressure(r) == .normal && WinWarnings.isFull(r) && !WinWarnings.takesSmall(r, shortAt: nil, now: Date()))
        }
        r.shortFor = WinMemoryRule.lasts
        #expect(WinWarnings.pressure(r) == .critical && !WinWarnings.isFull(r))
        r.free = 660 << 20
        #expect(WinWarnings.pressure(r) == .normal, "over the line, however long it was under it")
        // This very PC may be full while the suite runs: a small job starts there now.
        let here = WinMeter().read(detailed: false)
        #expect((here.shortFor != nil) == WinWarnings.isShort(here))
        let meter = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/PulseWinProbes/SystemReadings.swift"), encoding: .utf8)
        #expect(meter.contains("r.shortFor = spell.take(WinWarnings.isShort(r), at: Double(GetTickCount64()) / 1000)"))
    }

    /// T286: between its two lines memory is full without strain, and the conductor is told so wherever it looks.
    @Test func betweenTheTwoLinesMemoryIsFull() throws {
        func isFull(_ freeMB: UInt64, _ compression: WinCompression?) -> Bool {
            var r = WinReadings()
            (r.total, r.free, r.compression) = (16_904_912_896, freeMB << 20, compression)
            return WinWarnings.isFull(r)
        }
        #expect(isFull(900, .on))
        #expect(!isFull(900, .off) && !isFull(900, nil), "red, where Windows does not squeeze")
        #expect(!isFull(600, .on), "red here too")
        #expect(!isFull(1_200, .on), "room")
        #expect(!WinWarnings.isFull(WinReadings()), "unread")
        let control = try MeasuringCopyTests.source("JobsControl.swift")
        #expect(control.components(separatedBy: "jobControl.conduct(").count == 3)
        #expect(control.components(separatedBy: "isFull: WinWarnings.isFull(readings), now:").count == 3)
    }

    /// T286: whether a full memory takes a small job, and that the gate is told so: of this reading, of the last red one, and of what a job's earlier runs held.
    @Test func aFullMemoryTakesASmallJobOnlyWhileItIsCalm() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func takes(_ freeMB: UInt64, _ compression: WinCompression?, redAgo: TimeInterval? = nil) -> Bool {
            var r = WinReadings()
            (r.total, r.free, r.compression) = (16_904_912_896, freeMB << 20, compression)
            return WinWarnings.takesSmall(r, shortAt: redAgo.map { now - $0 }, now: now)
        }
        #expect(takes(900, .on))
        #expect(!takes(900, .off) && !takes(5_000, nil), "Windows makes no room there")
        #expect(!takes(600, .on), "red")
        #expect(!takes(900, .on, redAgo: 59) && takes(900, .on, redAgo: 60))
        #expect(!takes(900, .on, redAgo: -30), "the clock was set back since: not known to be over")
        #expect(!WinWarnings.takesSmall(WinReadings(), shortAt: nil, now: now), "unread")
        #expect(try MeasuringCopyTests.source("JobsControl.swift").contains("takesSmall: conductorOn && WinWarnings.takesSmall(readings, shortAt: memoryShortAt, now: Date())"))
        #expect(try MeasuringCopyTests.source("State.swift").contains("if input.pressure == .critical { memoryShortAt = Date() }"))
        #expect(try MeasuringCopyTests.source("GateKeeper.swift").contains("took: { gateBook.took($0) }"))
    }

    /// The Mac's AlertEngine on Windows' input: the disk at once under 15 % free, memory only after 30 s critical, and
    /// nothing read is nothing wrong.
    @Test func warningsAreTheMacsRuleOnWindowsReadings() {
        var engine = AlertEngine()
        var r = WinReadings()
        r.total = 100; r.free = 50; r.diskFree = 15; r.diskTotal = 100
        _ = engine.evaluate(WinWarnings.input(r), now: Date(timeIntervalSince1970: 0))
        #expect(engine.holding.isEmpty)
        r.diskFree = 14
        _ = engine.evaluate(WinWarnings.input(r), now: Date(timeIntervalSince1970: 2))
        #expect(engine.holding == [.disk])
        r.free = 3
        _ = engine.evaluate(WinWarnings.input(r), now: Date(timeIntervalSince1970: 4))
        _ = engine.evaluate(WinWarnings.input(r), now: Date(timeIntervalSince1970: 20))
        #expect(engine.holding == [.disk])
        _ = engine.evaluate(WinWarnings.input(r), now: Date(timeIntervalSince1970: 34))
        #expect(engine.holding == [.disk, .pressure])
        _ = engine.evaluate(WinWarnings.input(WinReadings()), now: Date(timeIntervalSince1970: 36))
        #expect(engine.holding.isEmpty)
    }

    /// The measured load run on the 16 GB laptop (2026-11-28, PLAN.md "T51 memory rule on Windows"): available MB by
    /// second while a test program took 9 GB. Windows began paging out at second 62 and thrashed from about 95; the
    /// rule must turn red once, 30 s into the run under the line, stay red through the short climbs back to ~1 GB, and
    /// clear when the memory was freed at 141. A 7,000-a-second file read with 6 GB free (the baseline) is never red.
    @Test func theMeasuredLoadRunTurnsRedOnceAndClears() {
        let total: UInt64 = 16_904_912_896
        let run: [(Int, UInt64)] = [
            (57, 2019), (58, 1774), (59, 1781), (60, 1528), (61, 1536), (62, 1305), (63, 1310), (64, 1073), (65, 1033),
            (66, 665), (67, 637), (68, 367), (69, 400), (70, 152), (71, 1023), (72, 607), (73, 709), (74, 455), (75, 565),
            (76, 292), (77, 440), (78, 341), (79, 792), (80, 508), (81, 543), (82, 318), (83, 612), (84, 454), (85, 446),
            (86, 312), (87, 726), (88, 623), (89, 492), (90, 487), (91, 393), (92, 717), (93, 447), (94, 535), (95, 489),
            (96, 374), (97, 642), (98, 520), (99, 413), (100, 285), (101, 1024), (102, 771), (103, 687), (104, 761),
            (105, 235), (106, 275), (107, 964), (108, 716), (109, 398), (110, 521), (111, 622), (112, 602), (113, 490),
            (114, 514), (115, 613), (116, 465), (117, 610), (118, 221), (119, 485), (120, 87), (121, 81), (122, 396),
            (123, 314), (124, 322), (125, 326), (126, 322), (128, 345), (129, 239), (130, 254), (131, 376), (132, 340),
            (133, 271), (134, 119), (135, 378), (136, 459), (137, 459), (138, 459), (139, 459), (140, 461), (141, 9695),
            (142, 9708), (143, 9672), (152, 9609),
        ]
        var engine = AlertEngine()
        var red: [Int] = []
        for (second, availableMB) in run {
            var r = WinReadings()
            r.total = total; r.free = availableMB << 20; r.used = total - r.free
            _ = engine.evaluate(WinWarnings.input(r), now: Date(timeIntervalSince1970: Double(second)))
            if engine.holding.contains(.pressure) { red.append(second) }
        }
        #expect(red.first == 94)
        #expect(red.last == 140)
        #expect(red.count == run.filter { $0.0 >= 94 && $0.0 <= 140 }.count)
        var calm = WinReadings()
        calm.total = total; calm.free = 5_581 << 20; calm.used = total - calm.free
        #expect(WinWarnings.pressure(calm) == .normal)
    }

    /// T286, measured on the laptop on 2026-12-24 with Windows' compression on (PLAN.md), available MB by second. Full: a program of 8 GB and a job of 1.5 GB beside it, each as
    /// fast as alone; the Steinra of that day turned red over it, and let no other job run. Strained: three programs use more than RAM holds, and a round through their
    /// memory takes 15 to 30 times as long. Red comes 30 s after the strain began, and stays through every second of it.
    @Test func fullMemoryIsNoStrainWhereWindowsSqueezes() {
        let total: UInt64 = 16_904_912_896
        let full: [(Int, UInt64)] = [
            (50, 1055), (51, 809), (52, 963), (53, 942), (54, 932), (55, 952), (56, 983), (57, 973), (58, 973), (59, 973), (60, 993), (61, 983),
            (62, 983), (63, 973), (64, 983), (65, 973), (66, 973), (67, 983), (68, 973), (69, 952), (70, 973), (71, 1034), (72, 1034), (73, 1024),
            (74, 1034), (75, 1034), (76, 1034), (77, 1044), (78, 1034), (79, 1024), (80, 1024), (81, 942), (82, 901), (83, 963), (84, 963),
            (85, 963), (86, 963), (87, 963), (88, 963), (89, 963), (90, 952), (91, 1004), (92, 1014), (93, 1014), (94, 993), (95, 993), (96, 993),
            (97, 993), (98, 983), (99, 983), (100, 963), (101, 973), (102, 973), (103, 973), (104, 973),
        ]
        let strained: [(Int, UInt64)] = [
            (1, 6687), (2, 2417), (3, 2417), (4, 2427), (5, 2488), (6, 2232), (7, 2355), (8, 1987), (9, 1628), (10, 1178), (11, 870), (12, 819),
            (13, 451), (14, 92), (15, 31), (16, 174), (17, 20), (19, 41), (20, 41), (21, 20), (22, 317), (23, 51), (24, 266), (25, 31), (26, 358),
            (27, 61), (28, 61), (29, 133), (30, 389), (31, 317), (32, 276), (33, 287), (34, 297), (35, 92), (36, 307), (37, 399), (38, 287),
            (39, 41), (40, 51), (41, 338), (42, 82), (43, 174), (44, 246), (45, 143), (46, 205), (47, 164), (48, 184), (49, 215), (50, 317),
            (51, 317), (52, 154), (53, 225), (54, 225), (56, 20), (57, 471), (58, 317), (59, 174), (60, 338), (61, 92), (62, 143), (63, 20),
        ]
        func red(_ run: [(Int, UInt64)], _ compression: WinCompression?) -> [Int] {
            var engine = AlertEngine()
            return run.compactMap { second, availableMB in
                var r = WinReadings()
                (r.total, r.free, r.used, r.compression) = (total, availableMB << 20, total - availableMB << 20, compression)
                _ = engine.evaluate(WinWarnings.input(r), now: Date(timeIntervalSince1970: Double(second)))
                return engine.holding.contains(.pressure) ? second : nil
            }
        }
        #expect(red(full, .on).isEmpty)
        #expect(red(full, .off).first == 80, "without compression the 7 % line stands")
        #expect(red(strained, .on) == strained.map(\.0).filter { $0 >= 43 })
    }

    /// An unread battery, or one Windows does not know, is not "no battery" (the preview said "no battery" on a laptop
    /// for its first 2 s, 2026-11-22).
    @Test func aBatteryNotReadIsNotNoBattery() {
        #expect(WinReadings().hasBattery == nil)
        #expect(WinMeter.hasBattery(flag: 255) == nil)
        #expect(WinMeter.hasBattery(flag: 128) == false)
        #expect(WinMeter.hasBattery(flag: 8) == true)  // charging
        #expect(WinMeter.hasBattery(flag: 0) == true)
    }

    /// Mains power is not charging: a battery held at its limit on the charger reads "plugged in" (2026-11-22).
    @Test func pluggedInIsNotCharging() {
        #expect(WinMeter.power(flag: 1, acLine: 1) == (pluggedIn: true, charging: false))
        #expect(WinMeter.power(flag: 9, acLine: 1) == (pluggedIn: true, charging: true))
        #expect(WinMeter.power(flag: 2, acLine: 0) == (pluggedIn: false, charging: false))
        #expect(WinMeter.power(flag: 255, acLine: 255) == (pluggedIn: false, charging: false))
    }

    @Test func historyKeepsTenMinutesAndSkipsWhatWasNotRead() {
        var history = WinHistory()
        var r = WinReadings()
        r.total = 1_073_741_824; r.used = 536_870_912; r.cpu = 10
        for _ in 0..<(WinHistory.capacity + 5) { history.add(r) }
        #expect(history.ram.count == WinHistory.capacity)
        #expect(history.ram.first == 0.5)
        #expect(history.cpu.count == WinHistory.capacity)
        #expect(history.gpu.isEmpty, "an unread GPU is a gap, not 0 %")
    }

    /// A normal quit reaches a program's own top-level window as `WM_CLOSE`, the message its close button sends, and
    /// leaves other programs' windows alone.
    @Test func aNormalQuitPostsCloseToTheProgramsWindow() throws {
        let className = wideForever("SteinraCloseProbe")
        var windowClass = WNDCLASSEXW()
        windowClass.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        windowClass.lpfnWndProc = { DefWindowProcW($0, $1, $2, $3) }
        windowClass.hInstance = GetModuleHandleW(nil)
        windowClass.lpszClassName = UnsafePointer(className)
        RegisterClassExW(&windowClass)
        let window = try #require(CreateWindowExW(0, className, className, DWORD(WS_OVERLAPPEDWINDOW), -32000, -32000,
                                                  100, 100, nil, nil, GetModuleHandleW(nil), nil))
        defer { DestroyWindow(window) }
        ShowWindow(window, SW_SHOWNOACTIVATE)
        let me = GetCurrentProcessId()
        #expect(TopWindows.read().contains { $0.handle == window && $0.pid == me })
        var path = [WCHAR](repeating: 0, count: 1024)
        let length = GetModuleFileNameW(nil, &path, DWORD(path.count))
        let myName = try #require(String(decoding: path.prefix(Int(length)), as: UTF16.self).split(separator: "\\").last)
        let started = try #require(Self.started(me))
        func program(_ pid: UInt32, _ name: String, start: Double) -> WinProgram {
            var p = WinProgram(name: name, path: "", pids: [pid], bytes: 0, hasWindow: true, isForeground: false)
            p.starts = [pid: start]
            return p
        }
        #expect(ProgramControl.askToClose(program(me &+ 1_000_003, String(myName), start: started)) == 0, "another pid's windows were asked")
        // The id now belongs to a program of another name (Windows reused it while the confirmation was open).
        #expect(ProgramControl.askToClose(program(me, "not-" + myName, start: started)) == 0, "a renamed id's windows were asked")
        // T202 (G3-3): or to a new process of the same program, which started after the read.
        #expect(ProgramControl.askToClose(program(me, String(myName), start: started - 5)) == 0, "a reused id's windows were asked")
        #expect(ProgramControl.askToClose(program(me, String(myName).uppercased(), start: started)) >= 1)
        // My jobs' Stop checks the start time: a process read with another one is a new process on the same id.
        let read = try #require(WorkProbe.read()?.first { $0.pid == Int32(me) })
        var reused = read
        reused.started = read.started?.addingTimeInterval(-60)
        #expect(WorkProbe.askToClose([reused]) == 0, "a reused id's windows were asked")
        #expect(WorkProbe.askToClose([read]) >= 1)
        var message = MSG()
        var closes = 0
        while PeekMessageW(&message, window, 0, 0, UINT(PM_REMOVE)) {
            if message.message == UINT(WM_CLOSE) { closes += 1 }
        }
        #expect(closes == 2, "the window got \(closes) WM_CLOSE, one per quit that was the same process")
    }

    /// Force quit ends the process only while its executable still has the program's name: an id Windows gave to a
    /// new process is left alone.
    /// A process's start as `RunningPrograms.read` keeps it.
    static func started(_ pid: UInt32) -> Double? {
        guard let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, pid) else { return nil }
        defer { CloseHandle(process) }
        return WorkProbe.started(process)?.timeIntervalSince1970
    }

    @Test func forceEndChecksTheNameBeforeEnding() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: RunningPrograms.windowsFolder() + "\\System32\\PING.EXE")
        child.arguments = ["-n", "30", "127.0.0.1"]
        child.standardOutput = FileHandle.nullDevice
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let pid = UInt32(child.processIdentifier)
        let started = try #require(Self.started(pid))
        func ping(_ name: String, start: Double?) -> WinProgram {
            var p = WinProgram(name: name, path: "", pids: [pid], bytes: 0, hasWindow: false, isForeground: false)
            if let start { p.starts = [pid: start] }
            return p
        }
        #expect(ProgramControl.forceEnd(ping("notping.exe", start: started)) == (0, 0))
        #expect(child.isRunning, "a process with another name was ended")
        // T202 (G3-3): the same program's name on an id a new process took (another start), or no start read at all.
        #expect(ProgramControl.forceEnd(ping("ping.exe", start: started - 5)) == (0, 0))
        #expect(ProgramControl.forceEnd(ping("ping.exe", start: nil)) == (0, 0))
        #expect(child.isRunning, "a reused id's process was ended")
        #expect(ProgramControl.forceEnd(ping("ping.exe", start: started)) == (1, 1))
        child.waitUntilExit()
        #expect(!child.isRunning)
    }

    /// T223: a layer over the whole screen that the mouse goes through, or that never takes the focus, is no program he works in.
    @Test func aLayerTheMouseGoesThroughIsNotOnScreen() throws {
        func window(_ style: Int32) throws -> HWND {
            try #require(withWide("STATIC") { CreateWindowExW(DWORD(style), $0, nil, WS_POPUP, 0, 0, 10, 10, nil, nil, nil, nil) })
        }
        let plain = try window(0), through = try window(Int32(WS_EX_TRANSPARENT)), still = try window(Int32(WS_EX_NOACTIVATE)), top = try window(Int32(WS_EX_TOPMOST))
        defer { for w in [plain, through, still, top] { DestroyWindow(w) } }
        #expect(TopWindows.isOnScreen(plain) && TopWindows.isOnScreen(top) && !TopWindows.isOnScreen(through) && !TopWindows.isOnScreen(still))
        #expect(TopWindows.has(top, Int32(WS_EX_TOPMOST)) && !TopWindows.has(plain, Int32(WS_EX_TOPMOST)))
    }

    /// T223: a helper that leaves by itself when the first one is ended is no refusal: counted by the ends Windows took, the program was "still open".
    @Test func aHelperThatLeavesByItselfIsNoRefusal() throws {
        func ping() throws -> Process {
            let child = Process()
            child.executableURL = URL(fileURLWithPath: RunningPrograms.windowsFolder() + "\\System32\\PING.EXE")
            child.arguments = ["-n", "30", "127.0.0.1"]
            child.standardOutput = FileHandle.nullDevice
            try child.run()
            return child
        }
        let first = try ping(), helper = try ping()
        defer { for p in [first, helper] where p.isRunning { p.terminate() } }
        let pids = [first, helper].map { UInt32($0.processIdentifier) }
        var program = WinProgram(name: "ping.exe", path: "", pids: pids, bytes: 0, hasWindow: false, isForeground: false)
        for pid in pids { program.starts[pid] = try #require(Self.started(pid)) }
        #expect(ProgramControl.running(program) == pids)
        // Both go with the first; the second's own turn finds nothing to end.
        let end = ProgramControl.forceEnd(program, wait: 5) { _, pid in
            guard pid == pids[0] else { return false }
            for p in [first, helper] { p.terminate(); p.waitUntilExit() }
            return true
        }
        #expect(end == (2, 2) && ProgramControl.running(program).isEmpty)
        #expect(ProgramControl.forceEnd(program) == (0, 0))
    }

    @Test func theWindowsFolderIsRead() {
        let folder = RunningPrograms.windowsFolder()
        #expect(folder.lowercased().hasSuffix("\\windows"), "\(folder)")
    }

    /// The real calls on this machine: memory, the disk and this test's own process.
    @Test func thisMachineAnswers() throws {
        let meter = WinMeter()
        let r = meter.read(detailed: true)
        #expect(r.total > 0 && r.used <= r.total)
        #expect((r.diskTotal ?? 0) > 0)
        let names = try #require(RunningPrograms.read()).map { $0.name.lowercased() }
        #expect(names.contains { $0.hasPrefix("pulsepackagetests") || $0.hasPrefix("swift") }, "\(names.prefix(5))")
    }

    /// "Report a bug" fills the form from these three readings; on this machine each must come back, and the memory
    /// fitted is at least what Windows can use.
    @Test func theMachineFactsAreRead() throws {
        let build = try #require(MachineFacts.windowsBuild())
        #expect(build.build >= 10_240)  // Windows 10's first build
        #expect(BugReport.windowsLine(build: build.build, revision: build.revision)?.hasPrefix("Windows 1") == true)
        let processor = try #require(MachineFacts.processorName())
        #expect(!processor.isEmpty)
        var status = MEMORYSTATUSEX()
        status.dwLength = DWORD(MemoryLayout<MEMORYSTATUSEX>.size)
        #expect(GlobalMemoryStatusEx(&status))
        let fitted = try #require(MachineFacts.installedMemory())
        #expect(fitted >= status.ullTotalPhys)
    }
}
