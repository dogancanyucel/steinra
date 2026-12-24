import Testing
@testable import PulseCore

/// T287: Steinra notices by itself that Windows' memory compression is off, and says so once.
@Suite struct WinCompressionTests {
    @Test func theProcessThatHoldsSqueezedMemorySaysWhetherItIsOn() {
        #expect(WinCompression.state(processes: ["[System Process]", "System", "Registry", "Memory Compression", "chrome.exe"]) == .on)
        #expect(WinCompression.state(processes: ["[System Process]", "System", "Registry", "chrome.exe"]) == .off)
        #expect(WinCompression.state(processes: nil) == nil)
        #expect(WinCompression.state(processes: ["chrome.exe"]) == nil, "a list without Windows' first program was not read whole")
    }

    @Test func anUnreadListIsNeitherAFaultNorAllWell() {
        #expect(WinCompression.status(nil, word: nil) == .unknown && WinCompression.status(nil, word: .kept) == .unknown)
        #expect(!WinCompression.isOffered(nil, word: nil) && !WinCompression.isToBeTold(nil, word: nil))
        #expect(!WinCompression.isOffered(nil, word: .kept, asked: true))
    }

    @Test func offItIsToldOnceAndOfferedUntilHeKeepsItOff() {
        #expect(WinCompression.isToBeTold(.off, word: nil))
        #expect(!WinCompression.isToBeTold(.off, word: .told) && !WinCompression.isToBeTold(.off, word: .kept))
        #expect(WinCompression.isOffered(.off, word: nil) && WinCompression.isOffered(.off, word: .told))
        #expect(!WinCompression.isOffered(.off, word: .kept))
        #expect(WinCompression.isOffered(.off, word: .kept, asked: true), "Health check's row leads him back to it")
        #expect(WinCompression.status(.off, word: nil) == .attention && WinCompression.status(.off, word: .told) == .attention)
        #expect(WinCompression.status(.off, word: .kept) == .info, "his choice needs no looking after")
    }

    @Test func turnedOnByHimselfItIsNoLongerKeptOff() {
        #expect(WinCompression.word(.kept, turnedOn: true) == .told, "no second notice, but the row and the card again")
        #expect(WinCompression.word(.kept, turnedOn: false) == .kept, "Windows refused: his choice stands")
        #expect(WinCompression.word(.told, turnedOn: true) == .told && WinCompression.word(nil, turnedOn: true) == nil)
    }

    @Test func onNothingIsSaidWhateverWasSaidBefore() {
        for word in [nil, WinCompression.Word.told, .kept] {
            #expect(!WinCompression.isToBeTold(.on, word: word) && !WinCompression.isOffered(.on, word: word))
            #expect(WinCompression.status(.on, word: word) == .good && !WinCompression.isOffered(.on, word: word, asked: true))
        }
    }

    /// It runs with an administrator's rights: a module of the same name in his documents must not be taken for Windows' own, and one step that fails must not pass for done.
    @Test func theStepTakesItsCommandsFromWindowsAloneAndStopsAtTheFirstRefusal() throws {
        let (tool, parameters) = WinCompression.turnOn
        #expect(tool == #"WindowsPowerShell\v1.0\powershell.exe"#)
        #expect(parameters.filter { $0 == "\"" }.count == 2 && parameters.hasSuffix("\""), "one quoted command")
        let order = ["-NoProfile", "$ErrorActionPreference = 'Stop'", #"$env:PSModulePath = $PSHOME + '\Modules'"#, "Set-Service SysMain -StartupType Automatic", "Start-Service SysMain", "Enable-MMAgent -MemoryCompression"]
        var rest = Substring(parameters)
        for part in order {
            let found = try #require(rest.range(of: part), "\(part) in its place")
            rest = rest[found.upperBound...]
        }
    }
}
