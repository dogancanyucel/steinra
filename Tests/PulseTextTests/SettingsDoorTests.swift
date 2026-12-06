import Foundation
import Testing

/// T60 (owner, 2026-11-21: "why is there no language choice?", then "the gear should not be a separate window, it
/// should be inside the app"):
/// the language picker lives in Settings, which was reachable only from the app menu's Settings… (⌘,). Settings is now a
/// page of the main window, opened by the sidebar's gear, the menu bar preview's gear and ⌘,, never a window of its own.
/// The app target cannot be imported by a test, so the doors are read from the source, each window ending at the next
/// declaration. That the gear's word is macOS's own is `strings.py check-all`'s (`MACOS_NAMES`, run by CatalogTests).
@Suite struct SettingsDoorTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    func source(_ file: String) throws -> String {
        try String(contentsOf: Self.repo.appendingPathComponent(file), encoding: .utf8)
    }

    func body(_ file: String, from start: String, to end: String) throws -> Substring {
        let source = try source(file)
        let from = try #require(source.range(of: start), "\(file): \(start)")
        let to = try #require(source.range(of: end, range: from.upperBound..<source.endIndex), "\(file): \(end)")
        return source[from.upperBound..<to.lowerBound]
    }

    @Test func settingsIsAPageOfTheMainWindow() throws {
        let page = try body("Sources/Pulse/MainWindow.swift", from: "@ViewBuilder private var page: some View", to: "private var rail: some View")
        #expect(page.contains("case .settings: SettingsView()"))
    }

    @Test func theSidebarsGearOpensThePage() throws {
        let rail = try body("Sources/Pulse/MainWindow.swift", from: "private var rail: some View", to: "private func railPage(")
        #expect(rail.contains("railPage(.settings)"))
    }

    @Test func theMenuBarPreviewsGearOpensThePage() throws {
        let header = try body("Sources/Pulse/MenuPanel.swift", from: "private func header(", to: "private func gauge(")
        #expect(header.contains("MainWindowOpener.show(.settings)"))
        #expect(header.contains("t(.sidebarSettings)"))
    }

    /// No `Settings { }` scene: macOS would open it as a window of its own on ⌘,. The command opens the page instead.
    @Test func commandCommaOpensThePageAndNoSettingsWindowExists() throws {
        let app = try source("Sources/Pulse/PulseApp.swift")
        #expect(!app.contains("Settings {"))
        #expect(!app.contains("openSettings"))
        let command = try body("Sources/Pulse/PulseApp.swift", from: "CommandGroup(replacing: .appSettings)", to: "}\n        }")
        #expect(command.contains("MainWindowOpener.show(.settings)"))
        #expect(command.contains(#".keyboardShortcut(",", modifiers: .command)"#))
    }
}
