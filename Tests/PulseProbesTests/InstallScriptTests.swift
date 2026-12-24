import Foundation
import Testing
@testable import PulseProbes

/// T294 (owner, 2026-12-24: why is the permission asked for again and again): macOS ties what he allowed Steinra to the signature of the copy that had it. On 2026-12-13 a copy signed
/// otherwise was installed in its place, and he was asked for everything anew.
@Suite struct InstallScriptTests {
    @Test func aCopySignedOtherwiseIsNotInstalled() throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("install-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        func app(_ name: String, version: String) throws -> String {
            let contents = dir.appendingPathComponent(name + ".app/Contents")
            try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
            try fm.copyItem(atPath: "/usr/bin/true", toPath: contents.appendingPathComponent("MacOS/x").path)
            let info: NSDictionary = ["CFBundleIdentifier": "com.dogancanyucel.steinra.installtest", "CFBundleExecutable": "x", "CFBundleVersion": version]
            #expect(info.write(to: contents.appendingPathComponent("Info.plist"), atomically: true))
            let path = dir.appendingPathComponent(name + ".app").path
            // Signed by nobody, a copy's requirement is its own content: another build is another signature.
            try #require(Subprocess.run("/usr/bin/codesign", ["--force", "--sign", "-", path], timeout: 60).succeeded)
            return path
        }
        let installed = try app("installed", version: "1"), other = try app("other", version: "2"), same = dir.appendingPathComponent("same.app").path
        try fm.copyItem(atPath: installed, toPath: same)
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/install.sh")
        func fits(_ new: String, _ old: String) -> Subprocess.Outcome { Subprocess.run("/bin/bash", [script.path, "--fits", new, old], timeout: 60).outcome }
        #expect(fits(same, installed) == .exited(0) && fits(other, installed) == .exited(3))
        #expect(fits(same, dir.path + "/none.app") == .exited(3), "a signature that cannot be read is not the same")
        // Asked before anything is touched, and the one way round it is named for his word.
        let text = try String(contentsOf: script, encoding: .utf8)
        let ask = try #require(text.range(of: "! fits \"$NEW\" \"$APP\"; then")), first = try #require(text.range(of: "ditto \"$NEW\""))
        #expect(ask.lowerBound < first.lowerBound && text.contains("OTHER_SIGNATURE:-0"))
        #expect(text.contains("RUN=\"^$APP/Contents/MacOS/Steinra\""), "not every process whose command names the app")
    }
}
