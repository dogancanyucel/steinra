import Foundation
import Testing
@testable import PulseCore

/// The `.reg` backup a removed registry key leaves in the Recycle Bin (T51): Registry Editor's own format, every value
/// written so it imports back exactly.
@Suite struct WinRegFileTests {
    func utf16(_ s: String, nul: Bool = true) -> [UInt8] {
        (Array(s.utf16) + (nul ? [0] : [])).flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
    }

    @Test func stringsAreQuotedWithBackslashesAndQuotesEscaped() {
        #expect(WinRegFile.line(.init(name: "Path", type: 1, bytes: utf16(#"C:\a "b""#))) == #""Path"="C:\\a \"b\"""#)
        #expect(WinRegFile.line(.init(name: "", type: 1, bytes: utf16("x"))) == #"@="x""#)
        #expect(WinRegFile.line(.init(name: "Empty", type: 1, bytes: [])) == #""Empty"="""#)
    }

    @Test func aDwordIsEightHexDigits() {
        #expect(WinRegFile.line(.init(name: "N", type: 4, bytes: [0x0A, 0, 0, 0])) == #""N"=dword:0000000a"#)
        #expect(WinRegFile.line(.init(name: "N", type: 4, bytes: [0xFF, 0xFF, 0xFF, 0xFF])) == #""N"=dword:ffffffff"#)
    }

    @Test func everythingElseIsWrittenAsItsBytesWithItsType() {
        #expect(WinRegFile.line(.init(name: "B", type: 3, bytes: [1, 0xAB])) == #""B"=hex:01,ab"#)
        #expect(WinRegFile.line(.init(name: "E", type: 2, bytes: utf16("%A%"))) == #""E"=hex(2):25,00,41,00,25,00,00,00"#)
        #expect(WinRegFile.line(.init(name: "Q", type: 11, bytes: [1, 0, 0, 0, 0, 0, 0, 0])) == #""Q"=hex(b):01,00,00,00,00,00,00,00"#)
        #expect(WinRegFile.line(.init(name: "D", type: 4, bytes: [1, 2])) == #""D"=hex(4):01,02"#, "a short DWORD keeps its bytes")
    }

    @Test func aStringThatCannotBeQuotedExactlyKeepsItsBytes() {
        let twoLines = WinRegFile.line(.init(name: "S", type: 1, bytes: utf16("a\nb")))
        #expect(twoLines.hasPrefix(#""S"=hex(1):"#))
        let odd = WinRegFile.line(.init(name: "S", type: 1, bytes: [0x41]))
        #expect(odd == #""S"=hex(1):41"#)
        let inner = WinRegFile.line(.init(name: "S", type: 1, bytes: utf16("a") + utf16("b")))
        #expect(inner.hasPrefix(#""S"=hex(1):"#), "a NUL inside would be cut on import")
    }

    @Test func theFileHasTheHeaderAndEachKeyInOrder() {
        let text = WinRegFile.text([
            .init(path: #"HKEY_CURRENT_USER\Software\Audacity"#, values: [.init(name: "", type: 1, bytes: utf16("x"))]),
            .init(path: #"HKEY_CURRENT_USER\Software\Audacity\Sub"#, values: []),
        ])
        #expect(text == "Windows Registry Editor Version 5.00\r\n\r\n[HKEY_CURRENT_USER\\Software\\Audacity]\r\n@=\"x\"\r\n"
                + "\r\n[HKEY_CURRENT_USER\\Software\\Audacity\\Sub]\r\n")
        #expect(Array(WinRegFile.fileBytes("W").prefix(4)) == [0xFF, 0xFE, 0x57, 0x00])
        // T223: asked where the text is made, so no caller can leave it out.
        let name = "x\"=\"y\"\r\n[HKEY_LOCAL_MACHINE\\SOFTWARE\\X]"
        #expect(WinRegFile.text([.init(path: "HKEY_CURRENT_USER\\Software\\A", values: [.init(name: name, type: 1, bytes: [])])]) == nil)
        #expect(WinRegFile.text([.init(path: "HKEY_CURRENT_USER\\Software\\" + name, values: [])]) == nil)
    }
}
