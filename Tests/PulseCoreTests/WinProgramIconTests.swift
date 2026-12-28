import Foundation
import Testing
@testable import PulseCore

/// T333: each program's own icon on Windows' Uninstall apps, as on the Mac's page.
@Suite struct WinProgramIconTests {
    @Test func thePlaceIsReadAsInstallersWriteIt() {
        typealias Place = WinProgramIcon.Place
        // As they stand on the laptop, 2026-12-27.
        #expect(WinProgramIcon.place(#"C:\Program Files\Audacity\audacity.exe"#) == Place(file: #"C:\Program Files\Audacity\audacity.exe"#))
        #expect(WinProgramIcon.place(#"C:\Office\OSETUP.DLL,1"#) == Place(file: #"C:\Office\OSETUP.DLL"#, index: 1))
        #expect(WinProgramIcon.place(#""C:\Program Files\Split\s.exe",-2"#) == Place(file: #"C:\Program Files\Split\s.exe"#, index: -2))
        #expect(WinProgramIcon.place(#""D:\SteamLibrary\Launcher.exe""#) == Place(file: #"D:\SteamLibrary\Launcher.exe"#))
        // A comma in a folder's name is no index.
        #expect(WinProgramIcon.place(#"C:\Games\Rock, Paper\game.exe"#) == Place(file: #"C:\Games\Rock, Paper\game.exe"#))
        #expect(WinProgramIcon.place(#"\\server\share\app.exe,0"#) == nil, "asked for over the network")
        #expect(WinProgramIcon.place("app.exe") == nil && WinProgramIcon.place("") == nil)
    }

    @Test func aProductsKeysAreWindowsInstallers() throws {
        let node = WinInstalled(source: .machine, key: "{00E7FE65-2A5B-42F9-844F-E6CF421A59BA}", name: "Node.js")
        let keys = try #require(WinProgramIcon.productKeys(node))
        #expect(keys.machine == #"SOFTWARE\Classes\Installer\Products\56EF7E00B5A29F2448F46EFC24A195AB"#)
        #expect(keys.user == #"Software\Microsoft\Installer\Products\56EF7E00B5A29F2448F46EFC24A195AB"#)
        #expect(WinProgramIcon.productKeys(WinInstalled(source: .machine, key: "Audacity_is1", name: "Audacity")) == nil)
    }

    @Test func theLogoStaysInItsPackage() {
        func logo(_ text: String) -> String? { WinProgramIcon.logo(inManifest: text) }
        #expect(logo(#"<Logo>Assets\Store.png</Logo><uap:VisualElements Square150x150Logo="a.png" Square44x44Logo="assets/Small.png" />"#) == #"assets\Small.png"#)
        #expect(logo(#"<Logo>Assets\Store.png</Logo>"#) == #"Assets\Store.png"#)
        #expect(logo(#"Square44x44Logo="..\..\other.png""#) == nil && logo(#"Square44x44Logo="C:\x.png""#) == nil && logo(#"Square44x44Logo="\\server\x.png""#) == nil)
        #expect(logo("") == nil)
    }

    @Test func theLogoForTheSizeAndTheDarkGround() {
        func best(_ files: [String], _ pixels: Int) -> String? { WinProgramIcon.bestLogo(named: "Logo.png", files: files, pixels: pixels) }
        let all = ["Logo.scale-100.png", "Logo.scale-200.png", "Logo.scale-400.png", "Logo.targetsize-16.png", "Logo.targetsize-32.png", "Logo.targetsize-256.png",
                   "Logo.targetsize-32_altform-unplated.png", "Logo.altform-unplated_targetsize-48.png", "Logo.targetsize-256_altform-unplated.png",
                   "Logo.targetsize-32_altform-lightunplated.png", "Logo.scale-200_contrast-black.png", "Logo.scale-100_altform-colorful_theme-light.png"]
        #expect(best(all, 30) == "Logo.targetsize-32_altform-unplated.png")
        #expect(best(all, 36) == "Logo.altform-unplated_targetsize-48.png")
        #expect(best(all, 60) == "Logo.targetsize-256_altform-unplated.png")
        #expect(best(["Logo.scale-100.png", "Logo.scale-200.png", "Logo.targetsize-16.png"], 60) == "Logo.scale-200.png")
        #expect(best(["Logo.targetsize-16.png", "Logo.targetsize-32.png"], 60) == "Logo.targetsize-32.png", "the largest when none is large enough")
        #expect(best(["Logo.targetsize-32.png", "Logo.targetsize-32_altform-unplated.png"], 60) == "Logo.targetsize-32_altform-unplated.png")
        #expect(best(["logo.PNG"], 30) == "logo.PNG")
        #expect(best(["LogoWide.png", "Logo.targetsize-32_altform-lightunplated.png", "Logo.scale-200_contrast-white.png", "Other.png"], 30) == nil)
        // A number no logo has: 44 times it is more than an Int holds, and the smallest Int has no opposite.
        #expect(best(["Logo.scale-\(Int.max).png", "Logo.targetsize-\(Int.min).png", "Logo.targetsize-0.png", "Logo.scale-100.png"], 60) == "Logo.scale-100.png")
    }

    /// GDI draws an old icon through its mask and a new one through its alpha: seen on black and on white both give the same picture.
    @Test func thePictureIsWhatBlackAndWhiteShow() throws {
        // Clear, opaque red, half of a grey: 128 of 255 over white leaves 127 of it.
        let picture = try #require(ProgramPicture(side: 2, onBlack: [0xFF00_0000, 0x00FF_0000, 0x0040_4040, 0x0000_0000], onWhite: [0xFFFF_FFFF, 0x00FF_0000, 0x00BF_BFBF, 0x0000_0000]))
        #expect(picture.pixels == [0, 0xFFFF_0000, 0x8040_4040, 0xFF00_0000])
        #expect(ProgramPicture(side: 1, onBlack: [0], onWhite: [0xFF_FFFF]) == nil, "nothing to see in it: the page's own sign says more")
        #expect(ProgramPicture(side: 2, pixels: [0xFFFF_FFFF]) == nil && ProgramPicture(side: 0, pixels: []) == nil)
    }

    @Test func aSmallerPictureIsTheAverage() throws {
        let four = try #require(ProgramPicture(side: 4, pixels: (0..<16).map { $0 % 4 < 2 ? 0xFFFF_FFFF : 0 }))
        #expect(four.shrunk(to: 2).pixels == [0xFFFF_FFFF, 0, 0xFFFF_FFFF, 0])
        // Three from four: the middle column takes half of the second and half of the third.
        #expect(four.shrunk(to: 3).pixels.prefix(3) == [0xFFFF_FFFF, 0x8080_8080, 0])
        #expect(four.shrunk(to: 4) == four && four.shrunk(to: 9) == four && four.shrunk(to: 0) == four)
        let flat = try #require(ProgramPicture(side: 48, pixels: Array(repeating: 0xFF12_3456, count: 48 * 48)))
        #expect(Set(flat.shrunk(to: 30).pixels) == [0xFF12_3456], "an even ground stays even at an odd size")
    }
}
