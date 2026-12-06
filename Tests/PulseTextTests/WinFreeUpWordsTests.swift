import Testing
@testable import PulseCore
@testable import PulseText

/// T51: the Windows Free up memory notes say Windows' facts - never the Mac's "Part of macOS" or "check My jobs"; a
/// program that may run a job asks to save the work in it instead. (Windows has had a My jobs page since T51; the
/// note still names the step the owner takes on that program's own window.)
@Suite(.serialized) struct WinFreeUpWordsTests {
    init() { English.use() }

    @Test func windowsNotesSayWindowsFacts() {
        #expect(WinFreeUp.Note.partOfWindows.text == "Part of Windows")
        #expect(WinFreeUp.Note.noWindow.text == "No window to close — it runs in the background")
        #expect(WinFreeUp.Note.mayRunAJob.text == "May be running one of your jobs — save your work in it first")
        #expect(WinFreeUp.Note.suggested.text == "Suggested")
    }

    @Test func everyNoteHasItsOwnWords() {
        let notes: [WinFreeUp.Note] = [.suggested, .keptRunning, .endsClaudeSessions, .partOfWindows, .noWindow, .mayRunAJob]
        let words = notes.map(\.text)
        #expect(Set(words).count == notes.count, "\(words)")
        #expect(!words.contains { $0.contains("macOS") || $0.contains("My jobs") }, "\(words)")
    }
}
