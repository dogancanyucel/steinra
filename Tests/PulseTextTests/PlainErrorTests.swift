import Foundation
import Testing
@testable import PulseText
import PulseCore
#if canImport(PulseProbes)
import PulseProbes
#endif

/// No exception text reaches the owner (change scan T14); since T20 the reasons are facts (`Refusal`) and their words
/// are the catalog's.
@Suite struct PlainErrorTests {
    init() { English.use() }

    @Test func fileErrorsReadAsPlainReasons() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-missing-\(UUID().uuidString)")
        // Windows' Foundation has no trashItem (T51 spike); removing a missing file gives the same "no such file" error.
        #if canImport(Darwin)
        do { try FileManager.default.trashItem(at: missing, resultingItemURL: nil); Issue.record("no error") }
        catch { #expect(PlainError.text(error) == "it is no longer there") }
        #else
        do { try FileManager.default.removeItem(at: missing); Issue.record("no error") }
        catch { #expect(PlainError.text(error) == "it is no longer there") }
        #endif
        #expect(PlainError.text(CocoaError(.fileWriteOutOfSpace)) == "the disk is full")
        #expect(PlainError.text(Refusal.cancelled) == "Cancelled — nothing was changed.")
        // The build's own system is named: Windows' pages said "macOS refused" until 2026-11-28.
        #if os(Windows)
        let system = "Windows"
        #else
        let system = "macOS"
        #endif
        #expect(PlainError.text(NSError(domain: "x", code: 42, userInfo: [NSLocalizedDescriptionKey: "The operation couldn’t be completed."]))
                == "\(system) refused (error 42)")
        #expect(Refusal.processesUnread.text == "\(system) did not say which programs are running — try again.")
        #expect(Refusal.notPermitted.text == "\(system) did not allow \(ThisApp.name) to change it")
        // A guard's refusal: launchd's words are the Mac's only; Windows names Steinra's own safety rules.
        #if os(Windows)
        #expect(Refusal.unsafeLabel.text == "\(ThisApp.name) did not change it: its safety rules do not allow it")
        #else
        #expect(Refusal.unsafeLabel.text == "Refused: the label contains characters launchd does not use.")
        #endif
        #expect(Refusal.stillInstalled("OBS Studio").text == "OBS Studio is installed — this may still be its")
    }

    /// T223: "Windows refused (error 2147958010)" is a number no page of Windows' knows.
    @Test func windowsErrorsReadAsWindowsWritesThem() {
        #expect(Refusal.codeText(0x8007_3CFA, onWindows: true) == "0x80073CFA" && Refusal.codeText(5, onWindows: true) == "5")
        #expect(Refusal.codeText(-43, onWindows: false) == "-43", "the Mac's own are written so")
        #expect(Refusal.codeText(Int(Int32(bitPattern: 0x8007_0005)), onWindows: true) == "0x80070005", "access denied, as the Recycle Bin's call gives it")
        #expect(Refusal.codeText(Int(Int32(bitPattern: 0xC000_0005)), onWindows: true) == "0xC0000005", "a crash's exit code")
        #expect(Refusal.codeText(Int.min, onWindows: true) == String(Int.min))
    }

    /// The tool's failures in words: never empty, the tool's own stderr as it came.
    @Test func toolFailuresReadAsSentences() {
        #expect(Refusal.toolSaid("err").text == "err")
        #expect(Refusal.timedOut(tool: "sleep", seconds: 1).text == "sleep gave no answer in 1 sec, so \(ThisApp.name) stopped it.")
        #expect(Refusal.couldNotStart(tool: "tool").text == "\(ThisApp.name) could not start tool.")
        #expect(Refusal.exitedSilently(tool: "osascript", code: 1).text == "osascript stopped with code 1 and gave no reason.")
        #expect(Refusal.automationNotAllowed.text.hasPrefix("\(ThisApp.name) is not allowed to control System Events."))
        #expect(Refusal.systemEventsWaiting(.timedOut(tool: "System Events", seconds: 180)).text
                == "System Events gave no answer in 3 min, so \(ThisApp.name) stopped it. If macOS is asking whether \(ThisApp.name) may control System Events, answer it, then Refresh.")
        #expect(Refusal.adminPartNotDone(.cancelled).text.hasSuffix("were not: Cancelled — nothing was changed."))
    }
}
