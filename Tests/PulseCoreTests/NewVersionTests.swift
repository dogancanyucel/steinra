import Foundation
import Testing
@testable import PulseCore

/// T204: what an update may be, from an answer nobody vouches for.
@Suite struct NewVersionTests {
    static func release(_ tag: String, _ files: [(String, Int)], draft: Bool = false, prerelease: Bool = false, state: String = "uploaded") -> [String: Any] {
        ["tag_name": tag, "draft": draft, "prerelease": prerelease,
         "assets": files.map { ["name": $0.0, "size": $0.1, "state": state, "browser_download_url": "https://evil.example/x"] as [String: Any] }]
    }
    static func mac(_ v: String, bytes: Int = 8_469_006) -> [(String, Int)] { [("Steinra-\(v).dmg", bytes), ("Steinra-\(v).dmg.sig", 89)] }
    static func windows(_ v: String) -> [(String, Int)] { [("Steinra-\(v)-Setup.exe", 20_777_280), ("Steinra-\(v)-Setup.exe.sig", 89)] }
    static func look(_ list: [[String: Any]], _ system: NewVersion.System = .mac, installed: String = "0.1.5") throws -> NewVersion.Look {
        NewVersion.look(releases: try JSONSerialization.data(withJSONObject: list), system: system, installed: installed)
    }
    static func version(_ look: NewVersion.Look) -> String? { if case .newer(let o) = look { o.version.description } else { nil } }

    /// GitHub's order and "latest" say nothing: each system takes its own newest file, compared as numbers.
    @Test func eachSystemIsOfferedItsOwnNewestSignedFile() throws {
        let list = [Self.release("v0.1.9", Self.mac("0.1.9")), Self.release("v0.1.10", Self.mac("0.1.10")), Self.release("v0.1.7", Self.windows("0.1.7")),
                    Self.release("v0.1.8", Self.mac("0.1.8") + Self.windows("0.1.8"))]
        let offer = NewVersion.Offer(version: try #require(NewVersion.Number("0.1.10")), system: .mac, bytes: 8_469_006)
        #expect(try Self.look(list) == .newer(offer))
        #expect(offer.file == "https://github.com/dogancanyucel/steinra/releases/download/v0.1.10/Steinra-0.1.10.dmg" && offer.signature == offer.file + ".sig",
                "never the address in the answer")
        #expect(Self.version(try Self.look(list, .windows)) == "0.1.8")
    }

    @Test func anOlderOrTheSameVersionIsNeverOffered() throws {
        for tag in ["v0.1.5", "v0.1.5.0", "v0.1.4", "v0.0.99"] {
            #expect(try Self.look([Self.release(tag, Self.mac(String(tag.dropFirst())))]) == .nothingNewer, "\(tag)")
        }
    }

    @Test func aDraftATrialOrAnUnsignedFileIsNoUpdate() throws {
        let file = Self.mac("0.2.0")
        for release in [Self.release("v0.2.0", file, draft: true), Self.release("v0.2.0", file, prerelease: true), Self.release("v0.2.0", [file[0]]),
                        Self.release("v0.2.0", file, state: "starter"), Self.release("v0.2.0", Self.mac("0.2.0", bytes: 0)),
                        Self.release("v0.2.0", Self.mac("0.2.0", bytes: NewVersion.maxFile + 1)), Self.release("v0.2.0", Self.windows("0.2.0"))] {
            #expect(try Self.look([release]) == .nothingNewer, "\(release)")
        }
        var unsaid = Self.release("v0.2.0", file)
        unsaid["draft"] = nil
        #expect(try Self.look([unsaid]) == .nothingNewer, "not said to be public: not taken")
    }

    /// An answer that is no list of releases is not "up to date": a rate limit's message, a page, nothing.
    @Test func whatIsNoListOfReleasesIsUnknown() throws {
        for text in [#"{"message": "API rate limit exceeded"}"#, "<html>", "", "[]", "[1]", #"[{"tag_name": "nightly", "assets": []}]"#] {
            #expect(NewVersion.look(releases: Data(text.utf8), system: .mac, installed: "0.1.5") == .unknown, "\(text)")
        }
        #expect(try Self.look([Self.release("v0.2.0", Self.mac("0.2.0"))], installed: "") == .unknown, "this copy's own version unread")
        #expect(NewVersion.look(releases: Data(repeating: 0x20, count: NewVersion.maxList) + Data("[]".utf8), system: .mac, installed: "0.1.5") == .unknown)
    }

    /// It goes into a file name and an address.
    @Test func aVersionIsTwoToFourNumbersAndNothingElse() throws {
        for bad in ["", "1", "1.", ".1", "1..2", "1.2.3.4.5", "0.2-beta", "0.2 ", "v0.2", "0.2/../../x", "-1.2", "1.２", "0.1234567"] {
            #expect(NewVersion.Number(bad) == nil, "\(bad)")
        }
        let order = try ["0.1", "0.1.1", "0.1.9", "0.1.10", "0.2", "1.0", "10.0"].map { try #require(NewVersion.Number($0)) }
        #expect(order == order.shuffled().sorted() && NewVersion.Number("0.2") == NewVersion.Number("0.2.0"))
    }

    @Test func oneSignatureCoversOneFileForOneSystemAndVersion() throws {
        func text(_ system: NewVersion.System, _ v: String, _ bytes: Int, _ sha: String) throws -> Data {
            NewVersion.Offer(version: try #require(NewVersion.Number(v)), system: system, bytes: bytes).statement(sha256: sha)
        }
        #expect(String(decoding: try text(.mac, "0.1.6", 12, "AB"), as: UTF8.self) == "Steinra update\nmac\n0.1.6\n12\nab\n")
        let all = try [text(.mac, "0.1.6", 12, "ab"), text(.windows, "0.1.6", 12, "ab"), text(.mac, "0.1.7", 12, "ab"), text(.mac, "0.1.6", 13, "ab"), text(.mac, "0.1.6", 12, "ac")]
        #expect(Set(all).count == all.count)
    }

    @Test func onlyGitHubsOwnAddressesAreAsked() throws {
        let offer = NewVersion.Offer(version: try #require(NewVersion.Number("0.1.6")), system: .mac, bytes: 1)
        for good in [ThisApp.releaseList, offer.file, offer.signature, "https://release-assets.githubusercontent.com/x?sp=r", "https://GitHub.com:443/x"] {
            #expect(NewVersion.mayAsk(try #require(URL(string: good))), "\(good)")
        }
        for bad in ["http://github.com/x", "https://evil.example/x", "https://github.com.evil.example/x", "https://evilgithubusercontent.com/x", "https://github.com" + "@evil.example/x",
                    "https://me:pw" + "@github.com/x", "https://github.com:8443/x", "file:///etc/passwd", "ftp://github.com/x", "https:///x"] {
            #expect(!NewVersion.mayAsk(try #require(URL(string: bad))), "\(bad)")
        }
    }
}
