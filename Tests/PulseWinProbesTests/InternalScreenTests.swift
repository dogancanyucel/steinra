import Foundation
import PulseCore
import Testing
@testable import PulseWinProbes

/// The refresh rate row's reads (T82 part 3), run against this machine: they hold on any Windows machine with a screen
/// on. The owner's laptop: one active path, built in, `\\.\DISPLAY1`, 24-144 Hz (PLAN.md "T82 part 3").
@Suite struct InternalScreenTests {
    /// Every active display path comes back with its GDI name. The first build passed `&target.header` to Windows, which
    /// got a copy of the header alone; every name read empty and no internal screen was found (2026-11-29).
    @Test func everyActivePathHasItsWindowsName() {
        let paths = InternalScreens.activePaths()
        #expect(!paths.isEmpty)
        for path in paths { #expect(path.device.hasPrefix(#"\\.\DISPLAY"#), "\(path)") }
    }

    /// A built-in screen found reads its rate in force among the rates it offers.
    @Test func theInternalScreenReadsItsRates() {
        guard InternalScreens.activePaths().contains(where: \.builtIn) else { return }  // a desktop or a shut lid: nothing to read
        let screen = InternalScreens.find()
        #expect(screen != nil)
        if let screen { #expect(screen.rates.contains(screen.rate) && screen.rate > 0, "\(screen)") }
    }
}
