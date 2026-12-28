import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// T333: the icons themselves, from files every Windows has and from ones written here.
@Suite struct ProgramIconsTests {
    /// A PNG of 2 x 2 pixels, RGBA 255 128 0 255, made with Python's zlib and struct.
    static let orange = "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAEUlEQVR4nGP438DwH4QZYAwAWsoJ+e+uaqEAAAAASUVORK5CYII="
    static let explorer = (environmentValue("SystemRoot") ?? #"C:\Windows"#) + #"\explorer.exe"#

    private func folder() throws -> String {
        let path = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\") + "steinra-icons-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return StartupItems.long(path)
    }

    private func onThreadWithCOM<T>(_ body: () throws -> T) rethrows -> T {
        let started = CoInitializeEx(nil, DWORD(COINIT_MULTITHREADED.rawValue))
        defer { if started >= 0 { CoUninitialize() } }
        return try body()
    }

    @Test func aProgramsIconIsReadAtTheSizeAsked() throws {
        for pixels in [24, 30, 48, 72] {
            let picture = try #require(ProgramIcons.read(WinInstalled(source: .machine, key: "E", name: "E", displayIcon: "\"\(Self.explorer)\",0"), pixels: pixels))
            #expect(picture.side == pixels)
            #expect(Set(picture.pixels).count > 10, "a picture, not one colour")
            #expect(picture.pixels[0] >> 24 < 128, "File Explorer's corner lets the row through")
            #expect(picture.pixels.allSatisfy { p in [16, 8, 0].allSatisfy { p >> UInt32($0) & 0xFF <= p >> 24 + 1 } }, "colours are multiplied by their alpha")
        }
    }

    @Test func whatNamesNoIconHasNone() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        try "not a picture".write(toFile: folder + "\\words.ico", atomically: false, encoding: .utf8)
        func read(_ icon: String?, at: String? = nil) -> ProgramPicture? {
            ProgramIcons.read(WinInstalled(source: .user, key: "K", name: "K", installLocation: at, displayIcon: icon), pixels: 24)
        }
        #expect(read(nil) == nil && read(folder + "\\gone.exe") == nil && read(folder + "\\words.ico") == nil && read(folder) == nil)
        #expect(read(nil, at: folder) == nil && read(nil, at: "") == nil && read(nil, at: #"\\server\share"#) == nil)
    }

    /// With no DisplayIcon the program its folder is named for, or the entry; of an installed one never just any program there, of one run from a folder its main one.
    @Test func theFoldersOwnProgram() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        for name in ["aaa-helper.exe", "My Tool.exe"] { try FileManager.default.copyItem(atPath: Self.explorer, toPath: folder + "\\" + name) }
        func own(_ source: WinInstalled.Source, _ name: String) -> String? {
            ProgramIcons.ownProgram(WinInstalled(source: source, key: "K", name: name, installLocation: "\"\(folder)\\\""))
        }
        #expect(own(.machine, "MyTool") == folder + "\\My Tool.exe")
        #expect(own(.machine, "Another") == nil)
        #expect(own(.portable, "Another") == folder + "\\aaa-helper.exe")
        #expect(ProgramIcons.read(WinInstalled(source: .user, key: "K", name: "MyTool", installLocation: folder), pixels: 24)?.side == 24)
    }

    /// OneDrive's online-only file: opened for its icon or its version text, Windows would download the whole program.
    @Test func aProgramOnlyInTheCloudIsNotOpened() throws {
        let folder = try folder(), program = folder + "\\Tool.exe"
        defer { try? FileManager.default.removeItem(atPath: folder) }
        try FileManager.default.copyItem(atPath: Self.explorer, toPath: program)
        func icon() -> ProgramPicture? { ProgramIcons.read(WinInstalled(source: .portable, key: folder, name: "Tool", installLocation: folder), pixels: 24) }
        #expect(icon() != nil && StartupItems.versionText(program, "CompanyName") == "Microsoft Corporation")
        #expect(withWide(program) { SetFileAttributesW($0, DWORD(FILE_ATTRIBUTE_OFFLINE)) })
        #expect(StartupItems.isOnlyInTheCloud(program) && !StartupItems.isOnlyInTheCloud(folder) && !StartupItems.isOnlyInTheCloud(folder + "\\gone.exe"))
        #expect(icon() == nil)
        #expect(StartupItems.versionText(program, "CompanyName") == nil)
    }

    /// A Store app's logo, from a package written here: two orange pixels' worth of PNG at the size its name says.
    @Test func aStoreAppsLogo() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let png = try #require(Data(base64Encoded: Self.orange))
        try FileManager.default.createDirectory(atPath: folder + "\\Assets", withIntermediateDirectories: true)
        try png.write(to: URL(fileURLWithPath: folder + "\\Assets\\Logo.targetsize-48_altform-unplated.png"))
        let entry = WinInstalled(source: .store, key: "A_1.0_x64__abc", name: "A", installLocation: folder)
        try onThreadWithCOM {
            #expect(ProgramIcons.read(entry, pixels: 24) == nil, "no manifest yet")
            try #"<Package><uap:VisualElements Square44x44Logo="Assets\Logo.png"/></Package>"#.write(toFile: folder + "\\AppxManifest.xml", atomically: false, encoding: .utf8)
            let picture = try #require(ProgramIcons.read(entry, pixels: 24))
            #expect(picture == ProgramPicture(side: 2, pixels: Array(repeating: 0xFFFF_8000, count: 4)))
        }
    }

    /// A small package beside a program of the desktop: its manifest names a file that lies with the program (Copilot's), or counts from the folder above (Visual Studio Code's). Both had
    /// the page's own sign on the laptop, 2026-12-27.
    @Test func aLogoOutsideItsPackage() throws {
        let folder = try folder(), program = try self.folder()
        defer { for f in [folder, program] { try? FileManager.default.removeItem(atPath: f) } }
        let png = try #require(Data(base64Encoded: Self.orange))
        try FileManager.default.createDirectory(atPath: program + "\\Visual", withIntermediateDirectories: true)
        try png.write(to: URL(fileURLWithPath: program + "\\Visual\\Logo.scale-100.png"))
        try #"<Package><uap:VisualElements Square44x44Logo="Visual\Logo.png"/></Package>"#.write(toFile: folder + "\\AppxManifest.xml", atomically: false, encoding: .utf8)
        func side(_ outside: String?) -> Int? { onThreadWithCOM { ProgramIcons.logo(package: folder, fullName: "A_1.0_x64__abc", pixels: 24) { $0 == "A_1.0_x64__abc" ? outside : nil }?.side } }
        #expect(side(nil) == nil, "it lies nowhere Windows names")
        #expect(side(program) == 2)
        #expect(side(program + "\\appx") == 2, "from the folder above")
        #expect(side(folder) == nil)
        #expect(withWide(program + "\\Visual\\Logo.scale-100.png") { SetFileAttributesW($0, DWORD(FILE_ATTRIBUTE_OFFLINE)) })
        #expect(side(program) == nil, "only in the cloud: Windows would download it")
        #expect(ProgramIcons.outsideFolder("No.Such.Package_1.0.0.0_x64__8wekyb3d8bbwe") == nil && ProgramIcons.outsideFolder("") == nil)
    }
}
