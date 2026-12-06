import Testing
@testable import PulseCore

@Suite struct GrouperTests {
    let me: UInt32 = 501
    func row(_ path: String, uid: UInt32 = 501, mb: UInt64 = 100) -> ProcessRow {
        ProcessRow(pid: 1, path: path, uid: uid, footprint: mb << 20)
    }
    func g(_ path: String, uid: UInt32 = 501, electron: Set<String> = []) -> AppGroup {
        Grouper.group(for: row(path, uid: uid), myUID: me, isElectron: { electron.contains($0) })
    }

    @Test func outerAppSkipsNestedHelperBundles() {
        let p = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"
        #expect(Grouper.outerApp(of: p) == "/Applications/Google Chrome.app")
        #expect(Grouper.displayName(of: p) == "Google Chrome")
        #expect(Grouper.displayName(of: "/opt/homebrew/bin/python3.12") == "python3.12")
    }

    /// `/usr/bin/python3` runs Xcode's Python.app: it was named "Xcode" with Xcode closed (T42, 2026-11-20).
    @Test func programsInsideXcodesDeveloperFolderAreTheirOwnApps() {
        let py = "/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python"
        #expect(Grouper.outerApp(of: py) == "/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app")
        #expect(Grouper.displayName(of: py) == "Python")
        #expect(g(py) == .pythonAI)
        let sim = "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator"
        #expect(Grouper.displayName(of: sim) == "Simulator")
        #expect(g(sim) == .xcode)
        // Xcode's own build tools are not apps: they stay Xcode's.
        let swiftc = "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend"
        #expect(Grouper.displayName(of: swiftc) == "Xcode")
        #expect(Grouper.outerApp(of: "/Applications/Xcode.app") == "/Applications/Xcode.app")
    }

    /// T57 (2026-11-21): both are byte searches now (My jobs' read asked them ~4,000 times every 5 s); they must answer
    /// as the Foundation search and `split(separator: "/").last` did, edges included.
    @Test func pathPartsAtTheEdges() {
        #expect(Grouper.outerApp(of: "/a.app/") == "/a.app")
        #expect(Grouper.outerApp(of: "x.app") == "x.app")
        #expect(Grouper.outerApp(of: ".app") == ".app")
        #expect(Grouper.outerApp(of: "/a.appx/b.app/c") == "/a.appx/b.app")
        #expect(Grouper.outerApp(of: "/no/app/here") == nil)
        #expect(Grouper.outerApp(of: "/Café.app/Contents/MacOS/å") == "/Café.app")
        #expect(Grouper.outerApp(of: "/Applications/Xcode.app/Contents/Developer/usr/bin/x") == "/Applications/Xcode.app")
        #expect("/a/b/".lastPathPart == "b")
        #expect("//x//".lastPathPart == "x")
        #expect("plain".lastPathPart == "plain")
        #expect("/".lastPathPart == "")
        #expect("".lastPathPart == "")
        #expect("/opt/Señor/å".lastPathPart == "å")
    }

    @Test func browsersIncludingTheirHelpersAndWebKit() {
        #expect(g("/Applications/Safari.app/Contents/MacOS/Safari") == .browsers)
        #expect(g("/Applications/Google Chrome.app/Contents/Frameworks/X.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper") == .browsers)
        #expect(g("/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent") == .browsers)
    }

    /// Claude.app is an Electron app; it must land in Claude, not Electron.
    @Test func claudeBeforeElectron() {
        #expect(g("/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper",
                  electron: ["/Applications/Claude.app"]) == .claude)
        #expect(g("/Users/x/.local/bin/claude") == .claude)
        #expect(g("/Users/x/.claude/local/node_modules/.bin/claude") == .claude)
    }

    @Test func electronAppsOtherAppsAndSystem() {
        #expect(g("/Applications/Slack.app/Contents/MacOS/Slack", electron: ["/Applications/Slack.app"]) == .electron)
        #expect(g("/Applications/Pages.app/Contents/MacOS/Pages") == .apps)
        #expect(g("/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder") == .system)
        #expect(g("/Applications/Pages.app/Contents/MacOS/Pages", uid: 0) == .system)
    }

    @Test func pythonAIBlenderUnrealXcode() {
        #expect(g("/opt/homebrew/Cellar/python@3.12/3.12.7/Frameworks/Python.framework/Versions/3.12/bin/python3.12") == .pythonAI)
        #expect(g("/Applications/Ollama.app/Contents/Resources/ollama") == .pythonAI)
        #expect(g("/Applications/Blender.app/Contents/MacOS/Blender") == .blenderUnreal)
        #expect(g("/Users/Shared/Epic Games/UE_5.8/Engine/Binaries/Mac/UnrealEditor.app/Contents/MacOS/UnrealEditor") == .blenderUnreal)
        #expect(g("/Applications/Xcode.app/Contents/MacOS/Xcode") == .xcode)
        #expect(g("/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend") == .xcode)
    }

    @Test func summaryAddsUpAndPutsTheUnreadableRemainderInSystem() {
        let rows = [row("/Applications/Safari.app/Contents/MacOS/Safari", mb: 300),
                    row("/Applications/Safari.app/Contents/MacOS/Safari", mb: 200),
                    row("/Applications/Pages.app/Contents/MacOS/Pages", mb: 100)]
        let s = Grouper.summarize(rows, myUID: me, unreadable: 1000 << 20, isElectron: { _ in false })
        #expect(s.map(\.group) == [.system, .browsers, .apps])
        #expect(s.reduce(0) { $0 + $1.bytes } == 1600 << 20)
        let safari = try! #require(s.first { $0.group == .browsers }?.items.first)
        #expect(safari.name == "Safari" && safari.processCount == 2 && safari.bytes == 500 << 20)
    }

    @Test func zeroRemainderAddsNoEmptySystemRow() {
        let s = Grouper.summarize([row("/Applications/Pages.app/Contents/MacOS/Pages")], myUID: me, unreadable: 0, isElectron: { _ in false })
        #expect(s.map(\.group) == [.apps])
    }

    /// T56: the memo gives the very answers the full work gives, path by path, for the owner's and others' processes.
    @Test func rememberedKindsAreTheSameKinds() {
        let paths = ["/Applications/Safari.app/Contents/MacOS/Safari", "/Applications/Slack.app/Contents/MacOS/Slack",
                     "/Applications/Claude.app/Contents/MacOS/Claude", "/usr/libexec/trustd", "/opt/homebrew/bin/python3.12",
                     "/Applications/Blender.app/Contents/MacOS/Blender", "/Applications/Pages.app/Contents/MacOS/Pages"]
        let rows = paths.flatMap { [row($0, uid: me), row($0, uid: 0)] }
        let electron: (String) -> Bool = { $0.hasSuffix("/Slack.app") }
        let memo = GroupMemo()
        for _ in 0..<2 {  // the second pass answers from memory
            for r in rows {
                let k = memo.kind(of: r, myUID: me, isElectron: electron)
                #expect(k.0 == Grouper.group(for: r, myUID: me, isElectron: electron) && k.1 == Grouper.displayName(of: r.path),
                        "\(r.path) uid \(r.uid)")
            }
        }
        #expect(memo.count == rows.count)
        let plain = Grouper.summarize(rows, myUID: me, unreadable: 5 << 20, isElectron: electron)
        #expect(Grouper.summarize(rows, myUID: me, unreadable: 5 << 20, isElectron: electron, memo: memo) == plain)
    }

    /// The same app run by another user is System; remembered as the owner's it would stay in Other apps.
    @Test func theOwnersAndOthersProcessesAreRememberedApart() {
        let memo = GroupMemo()
        let pages = "/Applications/Pages.app/Contents/MacOS/Pages"
        #expect(memo.kind(of: row(pages, uid: me), myUID: me, isElectron: { _ in false }).0 == .apps)
        #expect(memo.kind(of: row(pages, uid: 0), myUID: me, isElectron: { _ in false }).0 == .system)
    }

    @Test func theMemoForgetsPastItsLimitInsteadOfGrowing() {
        let memo = GroupMemo(limit: 3)
        for i in 0..<10 { _ = memo.kind(of: row("/tmp/build-\(i)/tool"), myUID: me, isElectron: { _ in false }) }
        #expect(memo.count <= 3)
        #expect(memo.kind(of: row("/tmp/build-9/tool"), myUID: me, isElectron: { _ in false }).1 == "tool")
    }
}
