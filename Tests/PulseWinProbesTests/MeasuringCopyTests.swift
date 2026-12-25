import Foundation
import Testing

/// F4 (2026-12-20): scripts that need a copy of Steinra for pictures, texts or cost (lang-shots.ps1, measure.ps1,
/// fit-check.ps1) run it beside the owner's Steinra instead of quitting his, so an agent's job that comes meanwhile
/// still finds Steinra. A copy that stays up for minutes must act on nothing his acts on. The app target has no test
/// module: its sources are read, each window ending at a structural marker (the function's or the case's end).
@Suite struct MeasuringCopyTests {
    static func source(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        // Comments out: a sentence naming a call must not pass for the call.
        return try String(contentsOf: root.appendingPathComponent("Sources/PulseWin/" + name), encoding: .utf8)
            .components(separatedBy: "\n").map { $0.components(separatedBy: "//").first ?? "" }.joined(separator: "\n")
    }

    /// From `start` to the first `end` after it.
    static func window(_ code: String, from start: String, to end: String) throws -> Substring {
        let head = try #require(code.range(of: start), "no \(start)")
        let tail = try #require(code.range(of: end, range: head.upperBound..<code.endIndex), "no \(end) after \(start)")
        return code[head.lowerBound..<tail.lowerBound]
    }

    static func before(_ first: String, _ second: String, in text: Substring) -> Bool {
        guard let a = text.range(of: first), let b = text.range(of: second) else { return false }
        return a.lowerBound < b.lowerBound
    }

    /// T202 (G6-6, G5-10): a copy's strip still took Windows' resume broadcast and wrote the laptop's mode, charge limit,
    /// lights and GPU from the choices it read at its start over his; its pills wrote his firmware and settings; and an
    /// Explorer restart made it reserve a second band and move his windows. Every writer starts by refusing in a copy.
    @Test func aCopyWritesNoFirmwareNorSettingsAndTakesNoBand() throws {
        let laptop = try Self.source("LaptopPage.swift"), visual = try Self.source("LaptopVisualCard.swift")
        let guardLine = "guard !measuringCopy else { return }"
        for (code, head) in [(laptop, "func applyLaptop("), (laptop, "func pickLaptopScreen("), (laptop, "func pickLaptopGPU("),
                             (laptop, "func pickLaptopMode("), (laptop, "func pickLaptopKeyboard("), (laptop, "func pickLighting("),
                             (laptop, "func pickLightPower("), (laptop, "func stepChargeLimit("), (laptop, "func switchGPU("),
                             (visual, "func pickVisual("), (visual, "func stepDimming(")] {
            let body = try Self.window(code, from: head, to: "\n}\n")
            let firstLine = body.split(separator: "\n").dropFirst().first.map(String.init) ?? ""
            #expect(firstLine.contains(guardLine), "\(head) does not start by refusing in a copy")
        }
        let state = try Self.window(try Self.source("State.swift"), from: "static func write(", to: "\n    }\n")
        #expect(state.contains("guard !measuringCopy, let folder else { return }"), "a copy writes his settings")
        let strip = try Self.source("Strip.swift")
        #expect(strip.contains("PBT_APMRESUMEAUTOMATIC), !measuringCopy { applyLaptop()"))
        let taskbar = try Self.window(strip, from: "case taskbarCreatedMessage:", to: "sweepBand()")
        #expect(Self.before("guard !measuringCopy else { return 0 }", "registerAppBar(anew: true)", in: taskbar), "a copy takes a band")
    }

    /// T218: the project first is his Steinra's to put and to end; a copy shows the one that one published, and its press does nothing.
    @Test func aCopyPutsNoProjectFirst() throws {
        let gate = try Self.source("GateKeeper.swift")
        let put = try Self.window(gate, from: "func putProjectFirst(", to: "\n}\n")
        #expect(Self.before("guard !measuringCopy else { return }", "jobControl.putFirst(project)", in: put))
        #expect(Self.before("jobControl.putFirst(project)", "saveFirst()", in: put), "an update of Steinra would end it unseen")
        #expect(gate.contains("func saveFirst() { gateFirstUnsaved = JobsFile.first.save(") && gate.contains("if gateFirstUnsaved { saveFirst() }"), "one not written came back")
        let look = try Self.window(gate, from: "func lookAtGate(", to: "\n}\n")
        #expect(Self.before("JobsFile.first.load(", "GateDesk.look(", in: look) && look.contains("first: first, ignoresHeat: ignoresHeat"))
        #expect(Self.before("GateDesk.look(", "yieldToFirst(look, now: now)", in: look))
        // T223 (the Mac's T221): a job asked from a temporary folder is its chat's at the gate, and a waiting row says who asked for it.
        #expect(look.contains("place: { jobControl.place(of: $0) }"))
        let jobs = try Self.source("JobsControl.swift")
        #expect(jobs.contains("askers: jobAskerRows,\n") && jobs.contains("jobOwners.found(k.pid)?.owner.map { (k, $0) } }), nameless: nameless, owner: owner)\n"))
        #expect(jobs.contains("nameless: Set(askers.map(\\.client))) { owners.append($0); rows[$0.key] = $1 }\n    jobOwners.take(owners)\n    jobAskerRows = rows\n"))
        #expect(jobs.contains("askers = gateAsked") && Self.before("jobControl.gateAsked = askers", "jobControl.observe(processes: processes,", in: Substring(jobs)))
        #expect(gate.contains("(gateState?.running ?? []).compactMap { j in j.client.map { ($0, j.pid) } }"), "between its grant and its first read a job lost its name")
        #expect(jobs.contains("last: jobItems ?? [],"))
    }

    /// T229: how long the gate's jobs took is written down by his Steinra alone, and never on the UI thread; a copy reads it for its page.
    @Test func theLedgerIsKeptByHisSteinraAlone() throws {
        let gate = try Self.source("GateKeeper.swift")
        let copy = try Self.window(gate, from: "func readPublishedGate(", to: "\n}\n"), look = try Self.window(gate, from: "func lookAtGate(", to: "\n}\n")
        #expect(copy.contains("readPastRuns()") && copy.contains("_ = gateBook.look(") && !copy.contains("append("))
        #expect(look.contains("let ended = gateBook.look(") && look.contains("Task { for run in ended { await jobLedger.append(run) } }"))
        #expect(gate.components(separatedBy: "jobLedger.append(").count == 2 && gate.contains("Task { pastInbox.put(0, await jobLedger.pastIfRead()) }")
                && gate.contains("pastAsked = !gateBook.take(read.answer)"))
        #expect(gate.contains("JobLedger(base: URL(fileURLWithPath: $0, isDirectory: true))"), "beside Steinra's other files, not in the Mac's folder")
    }

    /// T223 (B7, E5, F1-3): one refusal for every press and one for every file, in place of a guard in each function, which three pages lacked.
    @Test func aCopysPressOnlyLooks() throws {
        let main = try Self.source("MainWindow.swift"), preview = try Self.source("Preview.swift")
        #expect(try Self.window(main, from: "func activateMain(_ target: MainTarget) {", to: "switch target {").contains("guard !measuringCopy || target.isLook else { return }"))
        #expect(try Self.window(preview, from: "func activate(_ target: PreviewTarget) {", to: "switch target {").contains("guard !measuringCopy || target.isLook else { return }"))
        for (source, acts) in [(main, ["force", "quit", "suggestedQuit", "diskClean", "diskAddFolder", "diskRemoveFromList", "loginQuit", "bgQuit", "updAppInstall", "updAppQuit", "goneMove", "unMove", "unUninstall", "gateCancel", "reportIdea", "reportSave"]),
                               (preview, ["gameMode", "gamerJobStop", "gamerQuit", "gamerSave", "laptopGPU"])] {
            let rule = try Self.window(source, from: "var isLook: Bool {", to: ": false"), denied = try #require(rule.range(of: ": true")).upperBound
            #expect(!rule.contains("default"), "a new press has to be decided")
            for act in acts { #expect(rule[denied...].contains("." + act + ",") || rule[denied...].hasSuffix("." + act), "\(act) acts from a copy") }
        }
        let start = Substring(try Self.source("main.swift"))
        #expect(Self.before("AtomicFile.isReadOnly = measuringCopy", "OneSteinra.claim(", in: start) && Self.before("AtomicFile.isReadOnly = measuringCopy", "startCrashRead(", in: start))
        #expect(try Self.source("LaptopPage.swift").contains("AsusLaptop.detect(asking: !measuringCopy)"), "a copy sends his keyboard its question")
    }

    /// T223, B7: `--own-folder` in a copy wrote the folder into his list, and it stayed there.
    @Test func aCopysFolderStaysItsOwn() throws {
        let add = try Self.window(try Self.source("OwnFoldersPage.swift"), from: "func addOwnFolders(", to: "\n}\n")
        #expect(Self.before("if measuringCopy { copysFolders = list; return refused }", "try file.save(list)", in: add))
        #expect(try Self.source("OwnFoldersPage.swift").contains("func ownFolders() -> [String] { copysFolders ?? ownFolderFile?.current() ?? [] }"))
    }

    /// T223: "Agents' jobs waiting to start: 1. If you quit now, they end" was asked of a copy, whose quit ends none.
    @Test func aCopysQuitAsksNothing() throws {
        #expect(try Self.source("State.swift").contains("let waiting = measuringCopy ? 0 : gateState?.endedByOwnerQuit("))
    }

    @Test func theScriptsFlagMakesACopy() throws {
        let state = try Self.source("State.swift")
        #expect(state.contains("let measuringCopy = [\"--measuring-copy\", \"--fit-check\", \"--paint-bench\"]"))
    }

    @Test func aCopyIsFoundByNoScriptAndHoldsNoJob() throws {
        let main = try Self.source("main.swift")
        // quit.ps1, a second launch and the installer find Steinra by its strip's class: never the copy's.
        #expect(main.contains("let stripClass = wideForever(measuringCopy ? \"SteinraStripCopy\" : \"SteinraStrip\")"))
        #expect(main.contains("if measuringCopy { jobControl.only = { _ in false } }"), "a copy's conductor may act on his jobs")
        #expect(main.contains("if !measuringCopy { listenForToastClicks() }"), "a copy takes his toasts' clicks")
    }

    @Test func aCopysTickServesNoGateAndWritesNoLaptop() throws {
        let refresh = try Self.window(try Self.source("Strip.swift"), from: "func refresh() {", to: "\n}\n")
        let copy = try Self.window(String(refresh), from: "guard !measuringCopy else {", to: "}")
        #expect(copy.contains("return"), "a copy's tick goes on to the laptop and the gate")
        #expect(Self.before("guard !measuringCopy else {", "watchLaptopPower()", in: refresh))
        #expect(Self.before("guard !measuringCopy else {", "lookAtGate()", in: refresh))
        // Its My jobs still draws the gate's jobs, from what his Steinra published.
        #expect(copy.contains("readPublishedGate()"))
        let read = try Self.window(try Self.source("GateKeeper.swift"), from: "func readPublishedGate(", to: "\n}\n")
        #expect(read.contains("gateState = gateFiles.state()"))
        for write in ["GateDesk.look", "pruneDone", "sendGateCancels", "markClosed"] {
            #expect(!read.contains(write), "a copy's gate read writes: \(write)")
        }
    }

    @Test func aCopysCloseTellsTheGateNothing() throws {
        let destroy = try Self.window(try Self.source("Strip.swift"), from: "case UINT(WM_DESTROY):", to: "default:")
        let early = try Self.window(String(destroy), from: "if measuringCopy {", to: "}")
        #expect(early.contains("return 0"), "a copy's close goes on to the gate and the job files")
        #expect(Self.before("if measuringCopy {", "gateFiles.markClosed", in: destroy))
        #expect(Self.before("if measuringCopy {", "JobsFile.kept.save", in: destroy))
    }

    @Test func aCopyWritesNoHistoryNoAlertNoReport() throws {
        let raise = try Self.window(try Self.source("Toasts.swift"), from: "func raise(_ alert: Alert) {", to: "\n}\n")
        #expect(Self.before("guard !measuringCopy else { return }", "logAlert(alert)", in: raise))
        let record = try Self.window(try Self.source("HistoryRecording.swift"), from: "func recordHistory(", to: "\n}\n")
        #expect(record.contains("let store = measuringCopy ? nil : activityStore"))
        // Every write goes through that store: none reaches the shared one by its own name.
        let after = try #require(record.range(of: "let store = measuringCopy ? nil : activityStore"))
        #expect(!record[after.upperBound...].contains("activityStore"), "a write in recordHistory skips the copy's guard")
        #expect(record.contains("if store != nil { saveSundayReportIfDue(now) }"), "a copy saves Sunday's report")
        // T179's live look found the disk scan's record unguarded: a copy run with `--scan` wrote one into his history.
        #expect(try Self.source("DiskPage.swift").contains("if !measuringCopy, let store = activityStore { Task { await store.append(record) } }"),
                "a copy records its disk scan")
    }
}
