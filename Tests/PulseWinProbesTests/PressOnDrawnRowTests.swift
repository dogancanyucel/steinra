import Foundation
import Testing

/// T229: a press on My jobs reaches the row it was made on. The places are `RowSlots`' (RowSlotsTests); this reads the app's sources (it has no test module):
/// every handler looks its row up where the last paint left it, every button is drawn with its row's place and none with a place in a list, and the demo's
/// rows lead nowhere.
@Suite struct PressOnDrawnRowTests {
    static func body(_ file: String, _ head: String) throws -> String { String(try MeasuringCopyTests.window(try MeasuringCopyTests.source(file), from: head, to: "\n}\n")) }

    @Test func everyHandlerAsksWhatWasDrawnThere() throws {
        for (head, look) in [("func pauseDrawnJob(", "guard let item = drawnJobs[index] else { return }"), ("func stopDrawnJob(", "guard let item = drawnJobs[index] else { return }"),
                             ("func forceDrawnJob(", "guard let item = drawnJobs[index], let asked = jobsAsked[item.key] else { return }"),
                             ("func addDrawnJob(", "guard let item = drawnJobs[index] else { return }"), ("func leaveDrawnJob(", "guard let item = drawnJobs[index] else { return }"),
                             ("func moveOrderEntry(", "guard let key = drawnOrderKeys[index] else { return }"), ("func takeOutOrderEntry(", "guard let key = drawnOrderKeys[index] else { return }")] {
            let first = try Self.body("JobsControl.swift", head).components(separatedBy: "\n").dropFirst().first ?? ""
            #expect(first.contains(look), "\(head) does not begin with the row as drawn")
        }
        let cancel = try Self.body("GateKeeper.swift", "func cancelGateJob(")
        #expect(cancel.contains("guard let job = drawnGateWaiting[index], shownGateWaiting.contains(where: { $0.id == job.id }) else { return }"))
        #expect(cancel.components(separatedBy: "drawnGateWaiting").count == 2 && cancel.contains("gateCancels.ask(.init(id: job.id, name: job.name))"))
        #expect(try Self.body("ChatCards.swift", "func putOfferedProjectFirst(").contains("guard let offer = drawnOffers[index] else { return }"))
    }

    @Test func everyButtonIsDrawnWithItsRowsPlace() throws {
        let cards = try MeasuringCopyTests.source("ChatCards.swift"), page = try MeasuringCopyTests.source("JobsPage.swift")
        for target in ["jobStop", "jobForce", "jobPause", "jobAdd", "jobLeave", "jobRow", "gateCancel", "gateRow"] {
            let places = cards.components(separatedBy: "." + target + "(").dropFirst().map { $0.prefix { $0 != ")" } }
            #expect(!places.isEmpty && places.allSatisfy { $0 == "place" || $0.hasPrefix("places.") }, "\(target): \(places)")
            #expect(!page.contains("." + target + "("))
        }
        for target in ["orderUp", "orderDown", "orderOut", "orderEntry"] { #expect(page.components(separatedBy: "." + target + "(place)").count == 2, "\(target)") }
        #expect(page.contains(#"orderSlots.take(entries.map(\.key), now: Date())"#) && page.contains("drawnOrderKeys = Dictionary(places.map { ($1, $0) }"))
    }

    @Test func whatIsDrawnIsWhatThePlacesSayAndTheDemoLeadsNowhere() throws {
        let place = try Self.body("ChatCards.swift", "func placeRows(")
        #expect(place.contains("demoJobsShown ? [:] : Dictionary(rows.compactMap { row in place(row).map { ($0, row) } }"))
        for line in ["drawnJobs = drawn(items) { places.jobs[$0.id] }", "drawnGateWaiting = drawn(waiting) { places.gate[$0.id] }", "drawnOffers = drawn(offers) { places.offers[$0] }"] {
            #expect(place.contains(line), "\(line)")
        }
        for name in ["drawnJobs", "drawnGateWaiting", "drawnOffers"] {
            let sets = try ["ChatCards.swift", "JobsPage.swift", "JobsControl.swift", "GateKeeper.swift", "FitCheck.swift"].map { try MeasuringCopyTests.source($0).components(separatedBy: " " + name + " = drawn(").count - 1 }
            #expect(sets == [1, 0, 0, 0, 0], "\(name) is set elsewhere: \(sets)")
        }
        // Made-up rows are the page's alone: his order's card, the project first and the last sentence stay off it.
        let page = try Self.body("JobsPage.swift", "func drawJobs(")
        for line in ["let first = demo ? nil :", "if !demo, let news = shownJobNews {", "if !demo, jobControl.order.isOn {", "demo ? DemoJobs.page(now: now)"] { #expect(page.contains(line), "\(line)") }
    }

    /// Free up memory reads its programs every 5 s, the biggest first: Quit and Enter on the row that had the keyboard asked about the program that had moved there.
    @Test func freeUpMemoryKeepsEachProgramsPlace() throws {
        for (head, look) in [("func quitDrawnRow(", "guard let row = drawnRows[index] else { return }"), ("func quitSuggestion(", "guard let row = drawnSuggestions[index] else { return }")] {
            let first = try Self.body("FreeUpMemoryPage.swift", head).components(separatedBy: "\n").dropFirst().first ?? ""
            #expect(first.contains(look), "\(head) does not begin with the row as drawn")
        }
        let page = try Self.body("FreeUpMemoryPage.swift", "func drawFreeUp(")
        for line in ["suggestionSlots.take(suggestions, by: rowKey, now: now)", "drawnSuggestions = suggested.rows", "rowSlots.take(shown, by: rowKey, now: now)", "drawnRows = listed.rows"] {
            #expect(page.contains(line), "\(line)")
        }
        for target in ["suggestedQuit", "quit", "row"] {
            let drawn = page.components(separatedBy: "target: ." + target + "(").dropFirst().map { $0.prefix { $0 != ")" } }
            #expect(drawn == ["slot"], "\(target) is drawn with \(drawn)")
        }
    }

    /// What the page counts and shows is what was last read; before that nothing is called empty.
    @Test func thePageShowsWhatWasRead() throws {
        let read = try Self.body("JobsPage.swift", "private func readCards(")
        for part in ["work: jobItems ?? []", "states: jobStates", "waiting: shownGateWaiting", "granted: granted", "owners: jobOwners", "agents: jobAgents", "projects: jobProjects", "first: shownFirst",
                     "isStopping: { jobsAsked[$0] != nil }", "past: gateBook.past ?? PastRuns()", "gateBook.worked($0)", "jobControl.pausedSeconds($0)"] { #expect(read.contains(part), "\(part)") }
        let page = try Self.body("JobsPage.swift", "func drawJobs(")
        #expect(page.contains("isRead = made || jobItems != nil") && page.contains("jobsRead: isRead, gateRead: made || gateState != nil)"))
        #expect(MeasuringCopyTests.before("if !isRead {", "} else if !cards.hasWork {", in: Substring(page)))
    }
}
