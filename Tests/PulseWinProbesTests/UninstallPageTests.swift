import Foundation
import Testing

/// T333 (owner, 2026-12-27): Windows' Uninstall apps is the Mac's page, two columns side by side. Where they stand is `UninstallColumnsTests`'; the app target has no test module, so that
/// the page draws, scrolls and is walked by them is read from its sources.
@Suite struct UninstallPageTests {
    static func page() throws -> String { String(try PressOnDrawnRowTests.body("UninstallPage.swift", "func drawUninstall(")) }

    @Test func theLeftColumnIsTheMacs() throws {
        let page = try Self.page()
        #expect(page.contains("let c = UninstallColumns(pad: pad, inner: inner, top: y, view: pageViewHeight(p))"))
        // The leftovers' row and the search stand above the list and do not scroll with it.
        for (first, second) in [("p.card(p.box(c.listX,", "drawGoneRow("), ("drawGoneRow(", "drawProgramSearch("), ("drawProgramSearch(", "column(uninstallSideRegion,"),
                                ("column(uninstallSideRegion,", "column(uninstallDetailRegion,")] {
            #expect(MeasuringCopyTests.before(first, second, in: Substring(page)), "\(first) before \(second)")
        }
        #expect(page.contains("column(uninstallSideRegion, x: c.listX, w: c.listWidth, top: listTop, bottom: c.bottom - 8) { drawProgramList("))
        #expect(page.contains("column(uninstallDetailRegion, x: c.detailX, w: c.detailWidth, top: c.top, bottom: c.bottom, takesKeys: true)"), "Page Down scrolls what is read")
        for shown in ["goneOpen ? drawGone(", "uninstallChosen != nil ? drawChosenProgram(", ": drawNothingPicked("] { #expect(page.contains(shown), "\(shown)") }
    }

    /// The end of what was drawn stood for its height: a column scrolled past its last row by all that stands above it.
    @Test func aColumnIsAsTallAsWhatIsInIt() throws {
        let page = try Self.page()
        #expect(page.contains("let content = end - top\n") && page.contains("content: content, takesKeys: takesKeys)") && page.contains("regionOffset(id, content: content, view: bottom - top)"))
        #expect(page.contains("var part = $0; part.region = id; return part"), "a row knows what scrolls it: hidden it is pressed by nothing, and Tab brings it into sight")
        #expect(page.components(separatedBy: "ScrollRegion(").count == 2, "one way to make a column")
        // Clean up disk's columns say their height themselves.
        let disk = try MeasuringCopyTests.source("DiskPage.swift")
        for head in ["func drawDiskSide(", "func drawDiskDetail("] {
            let ends = try MeasuringCopyTests.window(disk, from: head, to: "\n}\n").components(separatedBy: "\n").filter { $0.contains("return y") }
            #expect(!ends.isEmpty && ends.allSatisfy { $0.contains("return y - top") }, "\(head) \(ends)")
        }
    }

    /// Malayalam's two buttons over the leftovers ran 19 pt past the right column at 820 pt, and the text check, which knew the window's edge alone, said nothing.
    @Test func whatIsInAColumnStaysInIt() throws {
        let card = try PressOnDrawnRowTests.body("UninstallPage.swift", "func drawHeadCard(")
        #expect(card.contains("RowControls(widths: buttons.map { p.width($0.words, 12, FW_SEMIBOLD) + 28 }, left: left, end: x + w - 16, minimum: buttons.isEmpty ? 0 : 200)\n"))
        #expect(card.contains("let at = controls.inline ? y + (h - 28) / 2 : y + 16 + room + 12 + Double(place.line) * 36\n") && card.contains("x: place.right, y: at, fromRight: true,"))
        let check = try MeasuringCopyTests.window(try MeasuringCopyTests.source("FitCheck.swift"), from: "func checkParts() {", to: "guard !rail.isActive")
        #expect(check.contains("let column = part.region.flatMap { id in scrollRegions.first { $0.id == id } }?.box") && check.contains("right = column?.right ?? Double(client.right)"))
        #expect(check.contains("part.box.right > right + 0.5 else { continue }"))
    }

    /// The leftovers' column is the Mac's `LeftoversView`: a card with the title and the two buttons, what it is about, the answer, and sections with a sign and a colour of their own. It
    /// had kept the look of the page it once was: a bare title, the buttons under the words at the left, headings in small capitals.
    @Test func theLeftoversAreTheMacs() throws {
        let mac = try String(contentsOf: GraphiteLookTests.sources.deletingLastPathComponent().appendingPathComponent("Pulse/LeftoversView.swift"), encoding: .utf8)
        let page = try MeasuringCopyTests.source("GonePage.swift"), column = try PressOnDrawnRowTests.body("GonePage.swift", "func drawGone(")
        for (first, second) in [("drawHeadCard(p,", "t(.lfIntroWindows)"), ("t(.lfIntroWindows)", "if let message = goneMessage"), ("if let message = goneMessage", "drawGoneHeading(p, section,"),
                                ("drawGoneHeading(p, section,", "p.card(b, corner: Graphite.row)")] {
            #expect(MeasuringCopyTests.before(first, second, in: Substring(column)), "\(first) before \(second)")
        }
        for (first, second) in [("NeonCard {", "Text(t(.lfIntro))"), ("Text(t(.lfIntro))", "if let m = page.message"), ("if let m = page.message", "sectionView(section, rows)")] {
            #expect(MeasuringCopyTests.before(first, second, in: Substring(mac)), "the Mac's: \(first) before \(second)")
        }
        for colour in ["case .unused: Neon.green", "case .check: Neon.amber", "case .inUse: Neon.red"] { #expect(mac.contains(colour), "\(colour)") }
        for look in ["case .unused: (Ink.green, ", "case .check: (Ink.amber, ", "case .inUse: (Graphite.dangerWords, "] { #expect(page.contains(look), "\(look)") }
        #expect(column.contains("Graphite.tick * p.k, ink, alpha: 0.9)") && column.contains("section == .unused ? Graphite.dim : ink)"))
    }

    /// Two columns of one number would scroll together, on one page or over a change of page.
    @Test func everyColumnHasItsOwnNumber() throws {
        var numbers: [String] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: GraphiteLookTests.sources.path) where name.hasSuffix(".swift") {
            numbers += try MeasuringCopyTests.source(name).matches(of: /\b\w+Region = (\d+)/).map { String($0.output.1) }
        }
        #expect(numbers.count == 4 && Set(numbers).count == numbers.count, "\(numbers)")
    }

    @Test func aPickAndASearchBeginAtTheTop() throws {
        #expect(try PressOnDrawnRowTests.body("UninstallPage.swift", "func chooseDrawnProgram(").contains("regionScroll[uninstallDetailRegion] = 0"))
        #expect(try PressOnDrawnRowTests.body("GonePage.swift", "func openGone(").contains("regionScroll[uninstallDetailRegion] = 0"))
        #expect(try PressOnDrawnRowTests.body("SearchField.swift", "func searchFieldChanged(").contains("regionScroll[uninstallSideRegion] = 0"), "scrolled down it showed the last of what was found")
        #expect(try PressOnDrawnRowTests.body("DiskPage.swift", "func openUninstall(forDrawnApp").contains("regionScroll[uninstallSideRegion] = 0"))
    }

    /// A search that found nothing in a section left its heading standing over nothing, and the leftovers' row grew by a line as it was picked, which moved the search and the list under it.
    @Test func nothingStandsEmptyOrMovesUnderAPress() throws {
        let list = try PressOnDrawnRowTests.body("UninstallPage.swift", "func drawProgramList("), row = try PressOnDrawnRowTests.body("GonePage.swift", "func drawGoneRow(")
        #expect(list.contains("let shown = list?.filter { WinUninstallRules.matches($0, search: uninstallSearch) }") && list.contains("        for entry in shown {\n"))
        #expect(MeasuringCopyTests.before("if refusal == nil, shown?.isEmpty == true { return }", "p.eyebrow(title,", in: Substring(list)))
        #expect(row.contains("wrappedHeight(p.context, title, p.f(13, FW_SEMIBOLD), width: (w - 50) * p.k)"))
    }

    /// One red Uninstall, on the picked program's card: the Mac's rows have none. How much of what is left is ticked, and the button that moves it, stand on the card as well.
    @Test func theOneUninstallIsOnTheCard() throws {
        let source = try MeasuringCopyTests.source("UninstallPage.swift")
        #expect(source.components(separatedBy: "target: .unUninstall)").count == 2 && source.components(separatedBy: ".filledDestructive").count == 2)
        let page = try PressOnDrawnRowTests.body("UninstallPage.swift", "func drawChosenProgram("), card = try PressOnDrawnRowTests.body("UninstallPage.swift", "func drawHeadCard(")
        #expect(page.contains("    if uninstallAsks, !locked { buttons.append(HeadButton(words: t(.unUninstall), "))
        #expect(page.contains("let counts = !after || pieces.isEmpty ? nil : tf(.unParts, "), "no count before it was looked, and none of nothing")
        #expect(page.contains("    if counts != nil { buttons.append(HeadButton(words: t(.unMoveButtonWindows), ") && page.components(separatedBy: "target: .unMove)").count == 2)
        // The icons are as large as the Mac's, on the card and in the list, and the card is laid out around its own as there.
        let mac = try String(contentsOf: GraphiteLookTests.sources.deletingLastPathComponent().appendingPathComponent("Pulse/UninstallView.swift"), encoding: .utf8)
        let sizes = mac.matches(of: /FileIcons\.icon\(.*\)\)\.resizable\(\)\.frame\(width: (\d+), height: \d+\)/).map { String($0.output.1) }
        #expect(sizes == ["24", "56"], "\(sizes)")
        #expect(source.contains("\nlet headPicture = 56.0\n") && card.contains("let left = x + 16 + headPicture + 14") && card.contains("room = max(headPicture, wordsH)") && page.contains("side: headPicture,"))
        #expect(source.contains("drawProgramPicture(p, entry, x: x + 8, y: y + (h - 24) / 2, side: 24,"))
        // A piece's path is plain and its size dim, there and here: bold paths and sizes in the accent shouted over the one button.
        #expect(mac.contains("Text(f.leftover.path).font(.system(size: 12)).foregroundStyle(theme.text)") && page.contains("pad + inner - 14 - 118 - textX, 44), 12, FW_NORMAL, Ink.white)"))
        #expect(mac.contains("Text(Format.diskBytes(f.bytes)).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(theme.dim)"))
        #expect(page.contains("p.text(size, p.box(pad + inner - 14 - 110, y, 110, 44), 11, FW_SEMIBOLD, Graphite.dim,"))
    }

    /// He closed the program's own uninstaller, or it failed: with no way back in the page, the picked program could not be asked again and was said to have left nothing behind.
    @Test func aProgramStillInstalledIsAskedAgain() throws {
        let source = try MeasuringCopyTests.source("UninstallPage.swift")
        #expect(source.contains("var uninstallAsks: Bool { uninstallStage == .before || uninstallStage == .after && uninstallStillThere }"))
        #expect(try PressOnDrawnRowTests.body("UninstallPage.swift", "func uninstallChosenProgram(").contains("guard let entry = uninstallChosen, uninstallAsks, "))
        #expect(source.contains("isInstalled: InstalledApps.isBack(entry, shownInstalled: false, now: now)") && source.contains("uninstallStillThere = isInstalled\n"))
        #expect(source.contains("uninstallStillThere ? tf(.unFoundBodyWindows") && source.contains("after && !uninstallStillThere ? tf(.unNothingLeftWindows"))
        // Not known yet as the uninstaller ends: only the look that follows says so.
        #expect(source.components(separatedBy: "(uninstallStage, uninstallStillThere) = (.after, false)").count == 5 && !source.contains("uninstallStage = .after\n                    startPiecesRead()"))
    }

    /// While an uninstaller runs or something moves no other row is picked, and all of them say so. And what was removed is not left standing by a list read before it went.
    @Test func thePageStaysWithWhatRuns() throws {
        let source = try MeasuringCopyTests.source("UninstallPage.swift")
        #expect(source.contains("var uninstallHolds: Bool { uninstallStage == .running || uninstallStage == .moving || goneMoving }"))
        for (file, head) in [("UninstallPage.swift", "func chooseDrawnProgram("), ("GonePage.swift", "func openGone("), ("DiskPage.swift", "func openUninstall(forDrawnApp")] {
            #expect(try PressOnDrawnRowTests.body(file, head).contains("!uninstallHolds else {"), "\(head)")
        }
        #expect(source.contains("isPale: locked || holds)") && source.contains("locked || holds ? Graphite.dim : Ink.white"))
        #expect(source.contains("guard !uninstallReading else { uninstallReadAgain = uninstallReadAgain || changed; return }"))
        #expect(source.contains("if uninstallReadAgain { uninstallReadAgain = false; startUninstallRead() }") && source.components(separatedBy: "startUninstallRead(changed: true)").count == 4)
    }

    /// By the keyboard: from the picked row to what is said of it, and to the search field where the eye finds it. It stood after every program: made outside the drawn order, it was the last.
    @Test func tabFollowsThePage() throws {
        let page = try Self.page()
        #expect(page.contains("parts = UninstallColumns.order(parts, detail: detail, picked: goneOpen ? 0 : ") && page.contains("return drawnPrograms[row].id == uninstallChosen?.id"))
        #expect(try MeasuringCopyTests.source("UninstallPage.swift").contains("parts.append(Drawn(box: field, target: .searchField)"))
        let window = try MeasuringCopyTests.source("MainWindow.swift")
        #expect(window.contains("part.target.id < MainIDBand.none && part.target.id != searchFieldID {"), "a button over the text box would take its clicks")
        #expect(MeasuringCopyTests.before("placeSearchField(window, showing: currentPage == .uninstall)", "WindowOrder.arrange(order.compactMap { $0 == searchFieldID ? searchField :", in: Substring(window)))
    }

    /// Each program's own icon, in the list and on the card; read off the window's thread, once, and never while the text check measures.
    @Test func theIconsAreReadOnceBesideTheWindow() throws {
        let source = try MeasuringCopyTests.source("UninstallPage.swift"), pictures = try MeasuringCopyTests.source("ProgramPictures.swift")
        #expect(source.components(separatedBy: "drawProgramPicture(p, entry, ").count == 3 && !source.contains("ECAA"))
        #expect(source.contains("case .pictures(let read): takePictures(read)"))
        for head in ["func drawProgramPicture(", "func expectProgramPicture("] {
            #expect(MeasuringCopyTests.before("guard !drawsNothing else { return }", "programPicture(p, entry, side: side, inSight: ", in: try MeasuringCopyTests.window(pictures, from: head, to: "\n}\n")), "\(head)")
        }
        let known = try MeasuringCopyTests.window(pictures, from: "func programPicture(", to: "\n}\n")
        #expect(MeasuringCopyTests.before("if let known = programPictures[key] { return known }", "wantedPictures.append(", in: known), "one without an icon would be asked for at every paint")
        #expect(pictures.contains("programPictures.updateValue(picture, forKey: key)"), "nil set by its place in the dictionary is no answer kept")
        let ask = try MeasuringCopyTests.window(pictures, from: "func askForPictures(", to: "\n}\n")
        #expect(MeasuringCopyTests.before("Thread {", "ProgramIcons.read(", in: ask) && ask.contains("guard !picturesReading, !wanted.isEmpty, let mainWindow else { return }"))
        #expect(pictures.components(separatedBy: "ProgramIcons.read(").count == 2)
        // Scrolled to, a row has its icon already: those out of sight are read too, behind what he sees and what he picks.
        #expect(ask.contains("(wantedPictures + laterPictures).prefix(picturesAtOnce)") && source.contains("} else { expectProgramPicture(p, entry, side: 24) }"))
    }
}
