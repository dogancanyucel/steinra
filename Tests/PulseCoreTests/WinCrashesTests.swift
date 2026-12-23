import Foundation
import Testing
@testable import PulseCore

/// T86: Steinra's crashes read from Windows' event log. The events are this laptop's own (2026-11-29, a Steinra crash
/// at 05:39 local), as `Get-WinEvent ... ToXml()` printed them, with the user folder renamed.
@Suite struct WinCrashesTests {
    static let crash1000 = """
        <Event xmlns='http://schemas.microsoft.com/win/2004/08/events/event'><System><Provider Name='Application Error' Guid='{a0e9b465-b939-57d7-b27d-95d8e925ff57}'/><EventID>1000</EventID><Version>0</Version><Level>2</Level><Task>100</Task><Opcode>0</Opcode><Keywords>0x8000000000000000</Keywords><TimeCreated SystemTime='2026-11-29T04:39:37.4905711Z'/><EventRecordID>12625</EventRecordID><Correlation/><Execution ProcessID='20456' ThreadID='17220'/><Channel>Application</Channel><Computer>PC</Computer><Security UserID='S-1-5-21-1-2-3-1001'/></System><EventData><Data Name='AppName'>Steinra.exe</Data><Data Name='AppVersion'>0.0.0.0</Data><Data Name='AppTimeStamp'>6b0babe2</Data><Data Name='ModuleName'>swiftCore.dll</Data><Data Name='ModuleVersion'>6.4.3.20</Data><Data Name='ModuleTimeStamp'>6afee0ff</Data><Data Name='ExceptionCode'>c000001d</Data><Data Name='FaultingOffset'>00000000000cc13e</Data><Data Name='ProcessId'>0x519c</Data><Data Name='ProcessCreationTime'>0x1dd7fbb7c447e8e</Data><Data Name='AppPath'>C:\\Users\\me\\AppData\\Local\\Programs\\Steinra\\Steinra.exe</Data><Data Name='ModulePath'>C:\\Users\\me\\AppData\\Local\\Programs\\Swift\\Runtimes\\6.4.3\\usr\\bin\\swiftCore.dll</Data><Data Name='IntegratorReportId'>EECC634B-b20f-4491-b733-3f35790f3f4e</Data><Data Name='PackageFullName'></Data><Data Name='PackageRelativeAppId'></Data></EventData></Event>
        """
    static let report1001 = """
        <Event xmlns='http://schemas.microsoft.com/win/2004/08/events/event'><System><Provider Name='Windows Error Reporting' Guid='{0ead09bd-2157-539a-8d6d-c87f95b64d70}'/><EventID>1001</EventID><Version>0</Version><Level>4</Level><TimeCreated SystemTime='2026-11-29T04:39:44.1954316Z'/><Channel>Application</Channel></System><EventData><Data Name='Bucket'>2052709881816866043</Data><Data Name='EventName'>APPCRASH</Data><Data Name='P1'>Steinra.exe</Data><Data Name='AttachedFiles'>
        \\\\?\\C:\\ProgramData\\Microsoft\\Windows\\WER\\Temp\\WER.b0652d3f.tmp.dmp</Data><Data Name='StorePath'>\\\\?\\C:\\ProgramData\\Microsoft\\Windows\\WER\\ReportArchive\\AppCrash_Steinra.exe_9982bfc4_ab0aca14_8885cb11-cd79-4e8a-a73b-1f583b98656f</Data><Data Name='AnalysisSymbol'></Data><Data Name='ReportId'>eecc634b-b20f-4491-b733-3f35790f3f4e</Data></EventData></Event>
        """
    static let own = WinCrashes.OwnPaths(app: [#"C:\Users\me\AppData\Local\Programs\Steinra\Steinra.exe"#],
                                         helper: [#"C:\Users\me\.local\bin\steinra.exe"#])

    static func event(_ xml: String = crash1000) throws -> WinCrashes.Event { try #require(WinCrashes.parse(xml)) }

    @Test func anEventsXMLGivesItsIdTimeAndNamedData() throws {
        let e = try Self.event()
        #expect(e.id == 1000)
        let expected = try #require(ISO8601DateFormatter().date(from: "2026-11-29T04:39:37Z")).addingTimeInterval(0.4905711)
        #expect(abs(e.time.timeIntervalSince(expected)) < 0.000_01)
        #expect(e.data["AppName"] == "Steinra.exe")
        #expect(e.data["AppPath"] == #"C:\Users\me\AppData\Local\Programs\Steinra\Steinra.exe"#)
        #expect(e.data["PackageFullName"] == "")
        #expect(e.data.count == 15)
    }

    @Test func theInstalledSteinrasCrashIsTheAppsRecord() throws {
        let r = try #require(WinCrashes.record(try Self.event(), own: Self.own))
        #expect(r.id == "eecc634b-b20f-4491-b733-3f35790f3f4e", "the report id, lowercased, so a second read is the same incident")
        #expect(r.part == .app)
        #expect(r.kind == "0xc000001d in swiftCore.dll")
        #expect(r.version == nil, "Windows' 0.0.0.0 is no version")
        #expect(r.file == "", "no 1001 event read: no report folder known")
    }

    @Test func aCrashOfTheRunningBuildIsNamedWithItsVersion() throws {
        let same = WinCrashes.OwnBuild(stamp: "6B0BABE2", version: "0.1.0 (612)")
        #expect(WinCrashes.record(try Self.event(), own: Self.own, build: same)?.version == "0.1.0 (612)")
        let other = WinCrashes.OwnBuild(stamp: "6b0b782c", version: "0.1.0 (612)")
        #expect(WinCrashes.record(try Self.event(), own: Self.own, build: other)?.version == nil, "an older build's crash")
    }

    @Test func anotherProgramOfTheSameNameIsNotSteinra() throws {
        let elsewhere = Self.crash1000.replacingOccurrences(of: #"C:\Users\me\AppData\Local\Programs\Steinra\Steinra.exe"#,
                                                            with: #"D:\Games\Steinra\Steinra.exe"#)
        #expect(WinCrashes.record(try Self.event(elsewhere), own: Self.own) == nil)
    }

    @Test func theGateCommandsCrashIsTheHelpers() throws {
        let gate = Self.crash1000.replacingOccurrences(of: #"C:\Users\me\AppData\Local\Programs\Steinra\Steinra.exe"#,
                                                       with: #"c:/users/ME/.local/bin/STEINRA.exe"#)
        #expect(WinCrashes.record(try Self.event(gate), own: Self.own)?.part == .helper, "Windows paths ignore case and slash")
    }

    @Test func theReportEventNamesTheArchivedFolder() throws {
        let folders = WinCrashes.reportFolders([try Self.event(Self.report1001)])
        let folder = "AppCrash_Steinra.exe_9982bfc4_ab0aca14_8885cb11-cd79-4e8a-a73b-1f583b98656f"
        #expect(folders == ["eecc634b-b20f-4491-b733-3f35790f3f4e": folder])
        let r = try #require(WinCrashes.record(try Self.event(), own: Self.own, folders: folders))
        #expect(r.file == folder + #"\Report.wer"#, "only the folder's own name, no path of this PC")
    }

    @Test func onlyAnApplicationErrorIsACrash() throws {
        #expect(WinCrashes.record(try Self.event(Self.report1001), own: Self.own) == nil)
        let noReport = Self.crash1000.replacingOccurrences(of: "EECC634B-b20f-4491-b733-3f35790f3f4e", with: "")
        #expect(WinCrashes.record(try Self.event(noReport), own: Self.own) == nil, "no report id: nothing to count it by")
    }

    @Test func escapedTextAndCutEventsAreReadAsWindowsWroteThem() {
        let amp = Self.crash1000.replacingOccurrences(of: #"C:\Users\me\"#, with: #"C:\Users\you &amp; me\"#)
        #expect(WinCrashes.parse(amp)?.data["AppPath"] == #"C:\Users\you & me\AppData\Local\Programs\Steinra\Steinra.exe"#)
        #expect(WinCrashes.parse("<Event><System></System></Event>") == nil)
        #expect(WinCrashes.parse(String(Self.crash1000.prefix(200))) == nil)
    }

    /// The shared list rules hold for Windows' records too: one per incident, newest first.
    @Test func readingTheSameEventTwiceCountsOneCrash() throws {
        let r = try #require(WinCrashes.record(try Self.event(), own: Self.own))
        let once = Crashes.merge(.empty, found: [r], now: Date(timeIntervalSince1970: 0))
        let twice = Crashes.merge(once, found: [r], now: Date(timeIntervalSince1970: 10))
        #expect(twice.records.count == 1)
        #expect(Crashes.unseen(twice) == 1)
    }
}

/// T202 (G5-13): any program can write to the Application log. A report folder is one plain name, never a way out of
/// Windows' own report folders.
@Suite struct CrashFolderNameTests {
    @Test func aFolderThatLeadsOutIsNotKept() {
        func folders(_ store: String) -> [String: String] {
            WinCrashes.reportFolders([WinCrashes.Event(id: 1001, time: Date(timeIntervalSince1970: 0), data: ["ReportId": "A", "StorePath": store])])
        }
        let wer = "\\\\?\\C:\\ProgramData\\Microsoft\\Windows\\WER\\ReportArchive\\"
        #expect(folders(wer + "AppCrash_x.exe_1") == ["a": "AppCrash_x.exe_1"])
        for bad in ["AppCrash_x/../../secret", "AppCrash_..", "AppCrash_x:y"] { #expect(folders(wer + bad).isEmpty, "\(bad)") }
    }
}
