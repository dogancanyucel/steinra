import Foundation
import Testing
@testable import PulseCore

/// T51 notifications on Windows: the toast's XML and the page a click opens.
@Suite struct WinToastTests {
    @Test func aClickOpensTheMacsPageForEachAlert() {
        #expect(WinToast.page(for: .pressure) == .freeUp)
        #expect(WinToast.page(for: .leak) == .freeUp)
        #expect(WinToast.page(for: .jobMemory) == .freeUp)
        #expect(WinToast.page(for: .disk) == .disk)
        #expect(WinToast.page(for: .jobTime) == .jobs)
        #expect(WinToast.page(for: .timedJob) == .jobs)
        #expect(WinToast.page(for: .selftest) == .report && WinToast.page(for: .systemCrash) == .report)
    }

    /// T308 (the Mac's T299): while the disk fills up he looks for who writes; low, for what can go.
    @Test func aDiskThatFillsUpOpensMyJobs() {
        let now = Date(timeIntervalSince1970: 0)
        #expect(WinToast.page(for: Alert(kind: .disk, key: "filling", facts: .diskFilling(free: 1, total: 2, leftSeconds: 60, writer: nil), time: now)) == .jobs)
        #expect(WinToast.page(for: Alert(kind: .disk, key: "disk", facts: .disk(percentFree: 12, free: 1, total: 2), time: now)) == .disk)
        #expect(WinToast.page(for: Alert(kind: .pressure, key: "pressure", facts: nil, time: now)) == .freeUp)
    }

    @Test func theToastCarriesTitleBodyAndLanguage() {
        #expect(WinToast.xml(title: "Memory is short", body: "Quit what you can lose.", language: "en", opens: .freeUp)
                == "<toast launch=\"freeUp\"><visual lang=\"en\">"
                + "<binding template=\"ToastGeneric\"><text>Memory is short</text>"
                + "<text>Quit what you can lose.</text></binding></visual></toast>")
    }

    @Test func newsThatAsksNothingOfHimHasNoSound() {
        let silent = WinToast.xml(title: "a", body: "b", language: "en", launch: "jobs", isSilent: true)
        #expect(silent.hasSuffix("</visual><audio silent=\"true\"/></toast>"))
        #expect(!WinToast.xml(title: "a", body: "b", language: "en", launch: "jobs").contains("<audio"), "an alert is heard")
    }

    @Test func aNameWithMarkupCannotBreakTheToast() {
        let xml = WinToast.xml(title: "Cars & Trucks <beta>", body: "\"Job\" 'x'", language: "zh-Hans", opens: .report)
        #expect(xml.contains("<text>Cars &amp; Trucks &lt;beta&gt;</text>"))
        #expect(xml.contains("<text>&quot;Job&quot; &apos;x&apos;</text>"))
        #expect(!xml.contains("& "))
    }

    /// Weekly report's card shows for every reason Windows gives for not showing toasts, never when they show, and
    /// never on an answer that could not be read.
    @Test func theOffCardShowsForEveryOffReasonOnly() {
        #expect(WinToast.showsOffCard(setting: 0) == false)
        for off: Int32 in [1, 2, 3, 4] { #expect(WinToast.showsOffCard(setting: off)) }
        #expect(WinToast.showsOffCard(setting: nil) == false)
        #expect(WinToast.settingsAddress == "ms-settings:notifications")
    }

    @Test func aClickNamesItsPageAndNothingElse() {
        for page in RailPage.allCases { #expect(WinToast.page(launch: WinToast.launch(page)) == page) }
        #expect(WinToast.page(launch: " report\n") == .report)
        #expect(WinToast.page(launch: "") == nil)
        #expect(WinToast.page(launch: "../../x") == nil)
        #expect(WinToast.page(launch: "Report") == nil)
    }

    /// install.ps1 writes the class Windows calls on a click; it must be the one Steinra registers.
    @Test func theInstallerRegistersTheActivatorSteinraListensOn() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = try String(contentsOf: root.appendingPathComponent("scripts/windows/install.ps1"), encoding: .utf8)
        #expect(script.contains("$activator = '\(WinToast.activatorCLSID)'"))
        #expect(script.contains("$appId = '\(WinToast.appID)'"))
        // The Setup (T84) names the same two on its Start menu entry and its activator key.
        let setup = try String(contentsOf: root.appendingPathComponent("packaging/windows/Steinra.iss"), encoding: .utf8)
        #expect(setup.contains("#define AppID \"\(WinToast.appID)\""))
        #expect(setup.contains("#define Activator \"\(WinToast.activatorCLSID)\""))
    }

    /// Laptop 2026-12-05: the uninstaller left a running Steinra and its files. It now closes the strip window the app
    /// registers, with the code the strip reads as the owner's quit.
    @Test func theUninstallerQuitsSteinraAsItsOwnerWould() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let setup = try String(contentsOf: root.appendingPathComponent("packaging/windows/Steinra.iss"), encoding: .utf8)
        let app = try String(contentsOf: root.appendingPathComponent("Sources/PulseWin/main.swift"), encoding: .utf8)
        let strip = try String(contentsOf: root.appendingPathComponent("Sources/PulseWin/Strip.swift"), encoding: .utf8)
        #expect(setup.contains("function InitializeUninstall(): Boolean;"))
        #expect(setup.contains("FindWindowByClassName('SteinraStrip')") && app.contains("let stripClass = wideForever(measuringCopy ? \"SteinraStripCopy\" : \"SteinraStrip\")"))
        #expect(setup.contains("PostMessage(Strip, 16, 2, 0);") && strip.contains("if wParam == 2 { closingBy = .owner }"))
    }

    /// Laptop 2026-12-06 (T122): `winget install` ran the Setup silently; Restart Manager closed the running Steinra and
    /// the only launch line skips silent installs, so the strip stayed gone until the next sign-in. A silent install now
    /// starts the strip as the sign-in task does.
    @Test func aSilentInstallStartsTheStripAgain() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let setup = try String(contentsOf: root.appendingPathComponent("packaging/windows/Steinra.iss"), encoding: .utf8)
            .replacingOccurrences(of: "\r\n", with: "\n")
        let task = try String(contentsOf: root.appendingPathComponent("scripts/windows/startup-task.ps1"), encoding: .utf8)
        let start = try #require(setup.range(of: "\n[Run]\n"))
        let end = try #require(setup.range(of: "\n[UninstallRun]\n", range: start.upperBound..<setup.endIndex))
        let run = setup[start.upperBound..<end.lowerBound]
        #expect(run.contains("Filename: \"{app}\\Steinra.exe\"; Parameters: \"--background\"; WorkingDir: \"{app}\"; Flags: nowait; Check: WizardSilent"))
        #expect(task.contains("$taskArgument = '--background'"))
    }

    /// T367: the Setup came to 38 KB under its budget because the gate's command, which shares most of its code with Steinra.exe, stood 69 MB
    /// behind it, further than the packer looks back. The two stand side by side.
    @Test func theSetupPacksTheTwoProgramsSideBySide() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let setup = try String(contentsOf: root.appendingPathComponent("packaging/windows/Steinra.iss"), encoding: .utf8)
        let packed = setup.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("Source: \"{#Stage}\\") }.map { $0.dropFirst(18).prefix { $0 != "\"" } }
        #expect(packed.prefix(2) == ["Steinra.exe", "steinra-gate.exe"] && packed.contains("runtime\\*.dll"), "\(packed)")
    }

    /// 2026-12-06: Windows logged every rule alert as a toast but never the gate's T44 notice, so an agent's
    /// `steinra run --at` was told on the Mac and silent on Windows. The gate's look must feed its timed jobs through
    /// `TimedNotices` to `raise`, as the Mac's GateKeeper hands them to its notifier.
    @Test func aTimedJobIsToldOnWindowsAsOnTheMac() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let keeper = try String(contentsOf: root.appendingPathComponent("Sources/PulseWin/GateKeeper.swift"), encoding: .utf8)
        let start = try #require(keeper.range(of: "func lookAtGate("))
        let end = try #require(keeper.range(of: "\n}\n", range: start.upperBound..<keeper.endIndex))
        let body = keeper[start.upperBound..<end.lowerBound]
        #expect(body.contains("for job in timedNotices.toTell(look.timed) { raise(TimedNotices.alert(job, now: now)) }"))
        #expect(keeper.contains("var gateTimedNotices: TimedNotices?"))
        // Written back after the telling, or the same job is told at every look (T223: with that line gone nothing was red).
        let told = try #require(body.range(of: "raise(TimedNotices.alert(job, now: now)) }"))
        #expect(body[told.upperBound...].contains("gateTimedNotices = timedNotices"))
    }

    @Test func theAppIDIsTheBundleID() {
        #expect(WinToast.appID == "com.dogancanyucel.steinra")
    }
}

/// T202 (G5-7): XML allows no control character, not even escaped: a job name with one lost its toast.
@Suite struct ToastControlCharacterTests {
    @Test func aControlCharacterBecomesASpace() {
        #expect(WinToast.escaped("a\u{1}b\u{0}c\u{FFFF}") == "a b c ")
        #expect(WinToast.escaped("one\ttwo\r\nthree") == "one\ttwo\r\nthree")
        #expect(WinToast.escaped("<Élodie & 👩‍💻>") == "&lt;Élodie &amp; 👩‍💻&gt;")
    }
}
