import Foundation
import Testing

/// T145b (2026-12-19): My jobs drew every row's buttons again on each 5 s read with nothing changed (12 `JobControls` a
/// read, counted on build 1156), because `WorkControl.observe` set every property, the 1,160-process list and the run
/// order's step included; and the page's body read the snapshot and the gate, so a waiting job's GPU percent drew the
/// whole page on every gate look. These read the app's source: the app target has no test target of its own.
@Suite struct JobsRedrawTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    static func source(_ path: String) throws -> String {
        try String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8)
    }

    /// The text from `start` to `end` (a structural marker), so a window never ends by a character count.
    static func window(_ source: String, from start: String, to end: String) throws -> Substring {
        let from = try #require(source.range(of: start))
        let to = try #require(source.range(of: end, range: from.upperBound..<source.endIndex))
        return source[from.upperBound..<to.lowerBound]
    }

    @Test func thePageBodyReadsNothingThatChanges() throws {
        let body = try Self.window(Self.source("Sources/Pulse/JobsView.swift"), from: "struct JobsView: View {",
                                   to: ".whileSeen { await store.loop() }")
        for read in ["store.snapshot", "GateKeeper", "store.clock", "store.control.", "Date()"] {
            #expect(!body.contains(read), "the page's body reads \(read): every change of it draws the whole page")
        }
    }

    /// T201: a page that counts itself as a viewer, or loops, for as long as it is there went on reading for days in a window nobody could see:
    /// minimized, or covered. Only the menu bar preview may, which closes instead.
    @Test func aPageReadsOnlyWhileItsWindowCanBeSeen() throws {
        #expect(try Self.window(Self.source("Sources/Pulse/MainWindow.swift"), from: "struct MainWindow: View {", to: "@ViewBuilder private var page").contains(".watchesWhetherSeen()"))
        let folder = Self.repo.appendingPathComponent("Sources/Pulse"), preview: Set = ["MenuPanel.swift", "GamerSection.swift"]
        let pages = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".swift") && !preview.contains($0) }
        #expect(pages.count > 40)
        for name in pages where !["WindowSeen.swift", "Monitor.swift"].contains(name) {
            let lines = try Self.source("Sources/Pulse/" + name).components(separatedBy: "\n")
            #expect(!lines.contains { $0.contains("viewerAppeared(") }, "\(name) asks for readings by itself: showsReadings()")
            for (i, line) in lines.enumerated() where line.contains(".task {") || line.contains(".task(id:") {
                // The task's own lines: this one, or down to the brace that closes it.
                let indent = line.prefix { $0 == " " }, closed = line.hasSuffix("}")
                let task = closed ? [line] : Array(lines[i...].prefix { $0 != indent + "}" })
                #expect(!task.contains { $0.contains("loop()") || $0.contains("while ") }, "\(name):\(i + 1) loops while the page is there: whileSeen { }")
            }
        }
        let seen = try Self.source("Sources/Pulse/WindowSeen.swift")
        #expect(seen.contains("guard let changed = note.object as? NSWindow, changed === window else { return }\n                seen = changed.occlusionState.contains(.visible)"))
        #expect(seen.contains(".onAppear { count(seen) }\n            .onChange(of: seen) { count(seen) }\n            .onDisappear { count(false) }"))
        #expect(seen.contains(".task(id: Run(id: id, seen: seen)) { if seen { await work() } }"))
    }

    /// T210 (owner, 2026-12-22: which agent renders, its name is not written), T226: every job stands on the card of the chat it belongs to, asked of its
    /// process and not of its folder alone (T221).
    @Test func everyJobIsAskedWhoseItIs() throws {
        let control = try Self.window(Self.source("Sources/Pulse/WorkControl.swift"), from: "func observe(rows:", to: "private var living")
        #expect(control.contains("state?.waiting.compactMap(\\.client) ?? []) + (GateKeeper.shared.state?.running.compactMap(\\.client) ?? [])"))
        #expect(control.contains("Set(renderPIDs + reservations.map(\\.pid) + (lock.map { [$0.pid] } ?? []) + atGate)"), "the heavy job that waits for memory too (T224)")
        #expect(control.contains("startedBy: { key in step.asks(.startedBy, key.pid) { ProcessProbe.startedBy(key) } }") && control.contains("OwnerMemory.shared.take(whose)") && control.contains("asked: nameless, owner: { whose.append($0) }"))
        #expect(control.contains("AgentNames.Session(folder: $0, name: s.detail, pid: s.pid)"), "a folder tells the chat itself")
        let board = try Self.window(Self.source("Sources/Pulse/ChatCards.swift"), from: "private static func read(", to: "\n    }\n")
        #expect(board.contains("owners: control.owners, agents: control.agents, projects: control.projects, first: gate.first"))
        let paused = try Self.window(Self.source("Sources/Pulse/JobsView.swift"), from: "private struct PausedSessionRows: View {", to: "\n}\n")
        #expect(paused.contains("agents.name(of: p.cwd)"), "a session paused")
        #expect(try Self.source("Sources/Pulse/Sampler.swift").contains("job.agent = whose[r.state.pid]"), "the preview's renders")
        #expect(try Self.source("Sources/Pulse/Sampler.swift").contains("OwnerMemory.shared.take(ActiveWork.owners(of: Set(pids)"), "by the memory My jobs has (T224)")
        #expect(try Self.source("Sources/Pulse/WorkControl.swift").contains("chatName: { pid in step.asks(.chat, pid) { ChatNames.shared.name(pid) } }"), "the rows of the process list")
    }

    /// The board is built again at each read; what it hands on is texts and handles, and no part under it reads the lists or a clock (T145b, T226).
    @Test func onlyTheBoardReadsTheListsAndItsClock() throws {
        let file = try Self.source("Sources/Pulse/ChatCards.swift")
        let board = try Self.window(file, from: "struct JobsBoard: View {", to: "\n}\n")
        #expect(board.contains("now = store.clock") && !board.replacing("DemoJobs.page(now: Date())", with: "").contains("Date()"), "its times move with each read, by the read's own clock")
        for part in ["struct JobTiles: View {", "struct ChatCards: View {", "struct JobLine: Equatable, Identifiable {", "private struct ChatCard: View {", "private struct CardHead: View {", "private struct ChatJobRow: View {"] {
            let own = try Self.window(file, from: part, to: "\n}")
            for read in ["store.", "Date()", "control.work", "control.sessions", "GateKeeper.shared.shown", "renderUse"] { #expect(!own.contains(read), "\(part) reads \(read)") }
        }
        let refresh = try Self.window(Self.source("Sources/Pulse/JobsView.swift"), from: "func refresh() async -> Bool {", to: "guard showsFreeUp else { return true }")
        #expect(refresh.contains("clock = readAt"), "every read moves the clock")
    }

    /// T226: his Stop's question was the row's own, and went with it when the job's card changed or its chat fell idle.
    @Test func theQuestionBeforeAStopIsThePages() throws {
        let rows = try Self.source("Sources/Pulse/WorkRows.swift"), controls = try Self.window(rows, from: "struct JobControls: View {", to: "\n}\n")
        #expect(!controls.contains("confirmationDialog") && !controls.contains("@State") && controls.contains("asking.stop = target") && controls.contains("asking.force = target"))
        #expect(!controls.contains("control.stop(") && !controls.contains("control.forceQuit("), "nothing ends without his yes")
        #expect(try Self.source("Sources/Pulse/JobsView.swift").contains(".modifier(AsksBeforeEnding(asking: asking, control: store.control))"))
    }

    @Test func workControlTellsViewsOnlyWhatChanged() throws {
        let file = try Self.source("Sources/Pulse/WorkControl.swift")
        // Properties views read; every other stored property is the class's own and not observed.
        let viewRead: Set<String> = ["renderRuns", "work", "sessions", "order", "orderWait", "slowed", "held", "stopping", "news", "stopped", "renderTargets", "projects", "agents", "owners"]
        // After `Target`, whose fields are a value type's, not the class's.
        let members = try Self.window(file, from: "static let forceAfter", to: "// MARK: - Reading")
        var stored: [String] = []
        for line in members.split(separator: "\n") {
            let words = line.split(separator: " ")
            guard let v = words.firstIndex(of: "var"), !words.contains("static"), !line.contains("{"),
                  !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { continue }
            let name = String(words[v + 1].prefix { $0.isLetter || $0.isNumber })
            stored.append(name)
            #expect(viewRead.contains(name) || line.contains("@ObservationIgnored"),
                    "\(name) is set on every read: observed, it draws every view of the class again")
        }
        #expect(viewRead.isSubset(of: Set(stored)), "the list above names real properties")
        let observe = try Self.window(file, from: "func observe(rows:", to: "private var living")
        for name in ["work", "sessions", "stopped", "renderTargets", "projects", "agents", "owners"] {
            for line in observe.split(separator: "\n") where line.contains(" \(name) = ") {
                #expect(line.contains("if \(name) != "), "\(name) is set only when it changed: \(line)")
            }
        }
        #expect(!file.contains("order.step("), "the order steps a copy, assigned back only when it changed")
        // A waiting job's reason carries live numbers: in the order, they drew every row's buttons on each gate look.
        let step = try Self.window(file, from: "private func stepOrder(now: Date)", to: "return step")
        #expect(step.contains("next.withoutReason") && step.contains("if orderWait != next.waitReason"))
        let release = try Self.window(file, from: "private func release(_ key: JobKey) {", to: "ProcessControl.send(.resume")
        #expect(release.contains("held[key] != nil"), "removing a missing key still tells the views")
    }
}
