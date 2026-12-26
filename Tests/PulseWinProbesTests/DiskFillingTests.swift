import Foundation
import Testing

/// T308 (the Mac's T299): the disk that fills up on Windows, from the strip's look to the toast, My jobs and the preview. The app target has no test module: its sources are read.
@Suite struct DiskFillingTests {
    static func source(_ name: String) throws -> String { try MeasuringCopyTests.source(name) }

    /// The disk is asked at every look, before the alert rule judges the same reading; the list of programs only while it fills up, and not at each look.
    @Test func theDiskIsJudgedBeforeTheAlertRuleHearsOfIt() throws {
        let strip = try MeasuringCopyTests.window(try Self.source("Strip.swift"), from: "func refresh() {", to: "\n}\n")
        #expect(MeasuringCopyTests.before("lookAtDisk(read)", "readings = read", in: strip))
        #expect(try Self.source("State.swift").contains("(input.filling, input.writer) = (diskFilling?.fall, diskFilling?.writer)\n        if input.pressure"))
        let file = try Self.source("DiskFilling.swift"), look = try MeasuringCopyTests.window(file, from: "func lookAtDisk(", to: "\n}\n")
        #expect(MeasuringCopyTests.before("guard let fall = diskFall.filling else {", "WorkProbe.read(closed:", in: look) && look.contains("writerAskedAt?.isWithin(writerPace, of: now)"))
        #expect(MeasuringCopyTests.before("diskWriters.biggest(list + closed, now: now, filling: fall) { chats(of: $0, in: list) }", "rememberWritten(list + closed, at: now)", in: look), "held against an earlier list, never itself")
        // What each had written before the fall comes from the minute's walk.
        #expect(try Self.source("HistoryRecording.swift").contains("rememberWritten(processes + reads.closed, at: reads.readAt)"))
    }

    /// Owner, 2026-12-25: over a disk that fills up Steinra only tells him; it holds no job back and pauses none.
    @Test func itIsToldAndNoJobIsHeldForIt() throws {
        #expect(try Self.source("Toasts.swift").contains("page: WinToast.page(for: alert))"))
        let page = try MeasuringCopyTests.window(try Self.source("JobsPage.swift"), from: "func drawJobs(", to: "\n}\n")
        #expect(MeasuringCopyTests.before("if !demo, let fillingWords { y = drawFillingBand(", "drawFirstBand(", in: page), "above everything he can press")
        for file in ["JobsControl.swift", "GateKeeper.swift", "GameMode.swift"] { #expect(try !Self.source(file).contains("diskFilling"), "\(file)") }
    }

    /// T318 (the Mac's T316 and T304): what Windows moves to the page file holds new jobs back, the gate's and the order's; what makes that file bigger is who fills the disk.
    @Test func memoryThatRunsOverHoldsNewJobsAndIsNamed() throws {
        let file = try Self.source("DiskFilling.swift"), look = try MeasuringCopyTests.window(file, from: "func lookAtDisk(", to: "\n}\n")
        #expect(MeasuringCopyTests.before("    pageFileWatch.take(r.pageFileUsed, at: now)\n    pageFileGrowth.take(r.pageFileSize, at: now)\n", "guard let fall", in: look), "at each look, not only in a fall")
        #expect(look.contains("DiskWriter.swap(pageFileGrowth.grown, filling: fall)\n    var writer = pageFile ?? diskFilling?.writer\n") && look.contains("if pageFile == nil, !(writerAskedAt"))
        #expect(try Self.source("JobsControl.swift").contains("    room.isSpilling = pageFileWatch.isSpilling\n    return room\n"))
        let keeper = try MeasuringCopyTests.window(try Self.source("GateKeeper.swift"), from: "func lookAtGate(", to: "\n}\n")
        #expect(keeper.contains("pressed: order.pressed, spilled: pageFileWatch.grown, holds: jobControl.holds(),") && keeper.contains("mostOf: { gateMost[$0] }, took: { gateBook.took($0) },"))
        #expect(MeasuringCopyTests.before("    countGateMemory()\n", "GateDesk.look(", in: keeper) && keeper.contains("jobControl.gateLoading = Gate.loading(look.running, now: now)\n"))
        #expect(try Self.source("GateKeeper.swift").contains("let pids = ((gateState ?? gateFiles.state())?.running ?? [])"), "the first look too")
        // Read with every window closed: the strip's own reading has both.
        let meter = try MeasuringCopyTests.window(try MeasuringCopyTests.source("../PulseWinProbes/SystemReadings.swift"), from: "public func read(detailed: Bool)", to: "if detailed {")
        #expect(meter.contains("r.pageFileSize = ") && meter.contains("r.pageFileUsed = "))
    }

    @Test func thePreviewHasRoomForItsRow() throws {
        let preview = try Self.source("Preview.swift")
        #expect(preview.contains("let warning = (warnings.isEmpty ? 0.0 : 50) + (fillingWords == nil ? 0 : 50)"))
        let paint = try MeasuringCopyTests.window(preview, from: "func paintPreview(", to: "\n}\n")
        #expect(MeasuringCopyTests.before("notice(fillingWords.title, RailPage.jobs.title, .fillingJobs)", "notice(first.text,", in: paint))
        #expect(paint.components(separatedBy: "y += 40 + 10").count == 2, "one row's height for both")
        #expect(preview.contains("case .fillingJobs:\n        showPage(.jobs)\n        showMain()\n"))
        // Both are measured in every language, with who writes and without.
        let states = try Self.source("FitStates.swift")
        #expect(states.contains("[RailPage.jobs, nil].map { page in") && states.contains("fillingWords = filling\n"))
    }
}
