import Testing
@testable import PulseCore

/// A drawn button's name: no shortcut letter for the dialog manager, and the name as written for a screen reader.
@Suite struct WinButtonNameTests {
    @Test func everyAmpersandIsLiteral() {
        #expect(WinButtonName.literal("Update drivers & apps") == "Update drivers && apps")
        #expect(WinButtonName.literal("AT&T Connect") == "AT&&T Connect")
        #expect(WinButtonName.literal("a && b") == "a &&&& b")
        #expect(WinButtonName.literal("Overview") == "Overview")
    }

    /// T102: UI Automation's proxy removes the first "&" only, so the reader's text doubles the first one only and the
    /// proxy gives back the name as written - two "&" included (T97's row named a program twice).
    @Test func aScreenReaderGetsTheNameAsWritten() {
        for name in ["Update drivers & apps", "Delphi Cars & Trucks — Delphi Cars & Trucks may stop working", "AT&T",
                     "a && b", "&", "Overview", ""] {
            #expect(WinButtonName.proxyName(WinButtonName.forReader(name)) == name, "\(name)")
        }
        #expect(WinButtonName.forReader("A & B & C") == "A && B & C")
        // The old answer, every "&" doubled, read wrong from the second "&" on.
        #expect(WinButtonName.proxyName(WinButtonName.literal("A & B & C")) == "A & B && C")
    }
}
