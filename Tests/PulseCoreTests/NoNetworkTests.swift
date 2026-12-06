import Foundation
import Testing
@testable import PulseCore

/// Owner, 2026-11-12: "no network access". Pulse is not App Sandboxed (see DECISIONS.md), so the OS does not enforce it;
/// this test does, by refusing any networking API in the sources.
@Suite struct NoNetworkTests {
    static let forbidden = ["URLSession", "import Network", "NWConnection", "NWPathMonitor", "CFSocket", "CFStream",
                            "socket(", "getaddrinfo", "WKWebView", "URLRequest", "import WebKit", "SCNetworkReachability",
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
        #expect(hits.isEmpty, "networking API in Pulse: \(hits)")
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
                if f.lastPathComponent == "ThisApp.swift" && [ThisApp.website, ThisApp.youTube, ThisApp.sponsors, ThisApp.releases, ThisApp.newIssue].contains(String(lit.dropFirst().dropLast())) {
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
