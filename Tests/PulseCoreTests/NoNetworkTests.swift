import Foundation
import Testing
@testable import PulseCore

/// Steinra goes online in one place only: its own updates (T204, owner 2026-12-22; Homebrew is a program of its own). It is not
/// App Sandboxed (see DECISIONS.md), so the OS does not enforce it; this test does, by refusing any networking API elsewhere.
@Suite struct NoNetworkTests {
    /// The one file of each system that may, and the only words it may use for it.
    static let updates: [String: Set<String>] = ["UpdateFetch.swift": ["URLSession", "URLRequest"], "WinUpdateFetch.swift": ["WinHttp", "winhttp.dll"]]
    static let forbidden = ["URLSession", "import Network", "NWConnection", "NWPathMonitor", "CFSocket", "CFStream",
                            "socket(", "getaddrinfo", "WKWebView", "URLRequest", "import WebKit", "SCNetworkReachability",
                            "WinHttp", "winhttp.dll", "WinINet", "InternetOpen", "URLDownloadToFile", "WSAStartup",
                            "NSURLConnection", "CFHTTP", "/usr/bin/curl", "\"curl\"", "/usr/bin/nc", "\"nc\"", "wget",
                            // Foundation Models' Private Cloud Compute model runs on Apple's machines (T46 measured it, 2026-11-21).
                            "PrivateCloudCompute"]

    @Test func sourcesUseNoNetworkingAPI() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(files.count >= 10)
        var hits: [String] = []
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8)
            for word in Self.forbidden where text.contains(word) { hits.append("\(f.lastPathComponent): \(word)") }
        }
        #expect(Set(hits) == Set(Self.updates.flatMap { file, words in words.map { "\(file): \($0)" } }), "networking API in Pulse: \(hits)")
    }

    /// Windows' reader: over TLS wherever the address says https, with cookies, sign-ins and following by itself off, no certificate
    /// check switched off, the library Windows' own, and each address it is sent on to held to the rule before it is asked.
    @Test func windowsReaderSwitchesNoCheckOff() throws {
        let reader = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/PulseWinProbes/WinUpdateFetch.swift"), encoding: .utf8)
        #expect(reader.contains("0x40 | (secure ? 0x0080_0000 : 0)") && reader.contains("var off: DWORD = 1 | 2 | 4") && reader.contains("http.option(request, 63, &off"))
        #expect(reader.components(separatedBy: "http.option(").count == 2, "another option is set: a certificate check may be off")
        #expect(reader.components(separatedBy: "LoadLibrary").count == 2 && reader.contains("LoadLibraryExW($0, nil, 0x800)"))
        #expect(reader.contains("rules.allowed(url) else { return .elsewhere }") && reader.contains("rules.allowed(next) else { return .elsewhere }"))
    }

    /// The API list misses a remote address handed to a file read: `Data(contentsOf: URL(string: "https://…"))` downloads
    /// without any networking API named. So no string may hold a web address, except the links in ThisApp.swift, which
    /// the browser opens: About's two (T39 section 1, 2026-11-20) and the sidebar's Sponsor and Updates (T54) and Report a bug (T47).
    @Test func noWebAddressOutsideTheAboutLinks() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        var hits: [String] = []
        for f in files {
            for lit in ThisAppTests.literals(in: try String(contentsOf: f, encoding: .utf8))
            where lit.contains("http://") || lit.contains("https://") || lit.contains("ftp://") {
                if f.lastPathComponent == "ThisApp.swift" && [ThisApp.website, ThisApp.youTube, ThisApp.sponsors, ThisApp.releases, ThisApp.releaseList, ThisApp.newIssue].contains(String(lit.dropFirst().dropLast())) {
                    continue
                }
                // An XML namespace is a name, never fetched: Task Scheduler's, which a task definition must carry
                // (WinOutsideJob.taskXML), seen here as the quoted value of its `xmlns=` in WinStartup.swift only.
                let taskNamespace = "http://schemas.microsoft.com/windows/2004/02/mit/task"
                if f.lastPathComponent == "WinStartup.swift", String(lit.dropFirst().dropLast()) == taskNamespace,
                   try String(contentsOf: f, encoding: .utf8).contains("xmlns=\"" + taskNamespace + "\"") {
                    continue
                }
                hits.append("\(f.lastPathComponent): \(lit)")
            }
        }
        #expect(hits.isEmpty, "a web address in Steinra: \(hits)")
    }
}
