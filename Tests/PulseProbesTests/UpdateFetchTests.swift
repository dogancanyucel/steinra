import Foundation
import Synchronization
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseProbes

/// T204: what Steinra asks the network for, and how it takes a bad answer, on a server of the test's own.
@Suite struct UpdateFetchTests {
    let folder = TestFolder("update-fetch")
    let body = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })
    var file: URL { folder.url.appendingPathComponent("Steinra-0.1.6.dmg") }

    init() throws { try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true) }

    /// GitHub's rule with the test's own server in GitHub's place.
    func rules(_ server: TestServer, patience: TimeInterval = 10) -> UpdateFetch.Rules {
        var rules = UpdateFetch.Rules()
        let port = Int(server.port)
        rules.allowed = { $0.host == "127.0.0.1" && $0.port == port }
        rules.patience = patience
        return rules
    }

    @Test func theAnswerComesWholeAndNothingAboutTheUserIsSent() async throws {
        let body = body, server = try await TestServer { $0 == "/list" ? TestServer.ok(body) : TestServer.refusal(404) }
        for _ in 0..<2 { #expect(await UpdateFetch.data(server.address + "/list", most: body.count, rules: rules(server)) == .success(body)) }
        #expect(await UpdateFetch.save(server.address + "/list", as: file, most: body.count, rules: rules(server)) == nil)
        #expect(try Data(contentsOf: file) == body)
        #expect(server.requests.count == 3)
        for head in server.requests {
            let lines = head.split(separator: "\r\n").map { $0.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) } }
            let said = Dictionary(lines.dropFirst().filter { $0.count == 2 }.map { ($0[0].lowercased(), $0[1]) }, uniquingKeysWith: { $0 + $1 })
            #expect(lines.first?.first == "GET /list HTTP/1.1")
            #expect(said["user-agent"] == "Steinra" && said["accept-language"] == "en" && said["cookie"] == nil, "\(head)")
            #expect(Set(said.keys).isSubset(of: ["host", "user-agent", "accept", "accept-language", "accept-encoding", "connection"]), "\(head)")
        }
    }

    @Test func moreThanWasOfferedIsNotTaken() async throws {
        let body = body, server = try await TestServer { $0 == "/said" ? TestServer.ok(body) : TestServer.endless(body) }
        for path in ["/said", "/unsaid"] {
            #expect(await UpdateFetch.data(server.address + path, most: body.count - 1, rules: rules(server)) == .failure(.tooLarge), "\(path)")
            #expect(await UpdateFetch.save(server.address + path, as: file, most: body.count - 1, rules: rules(server)) == .tooLarge, "\(path)")
            #expect(!FileManager.default.fileExists(atPath: file.path), "nothing is left of it")
        }
        #expect(await UpdateFetch.data(server.address + "/unsaid", most: body.count, rules: rules(server)) == .success(body))
    }

    @Test func anotherAddressIsNeverAsked() async throws {
        let body = body, other = try await TestServer { _ in TestServer.ok(body) }, away = other.address
        let server = try await TestServer { $0 == "/away" ? TestServer.sentOn(to: away + "/x") : $0 == "/here" ? TestServer.sentOn(to: "/file") : TestServer.ok(body) }
        #expect(await UpdateFetch.data(server.address + "/here", most: body.count, rules: rules(server)) == .success(body), "sent on within the same server")
        #expect(await UpdateFetch.data(server.address + "/away", most: body.count, rules: rules(server)) == .failure(.elsewhere))
        #expect(await UpdateFetch.data(away, most: body.count) == .failure(.elsewhere), "the app's own rule: GitHub only")
        #expect(other.requests == [])
    }

    @Test func aRefusalOrABrokenAnswerLeavesNoFile() async throws {
        let body = body, server = try await TestServer { path in
            switch path {
            case "/often": TestServer.refusal(403)
            case "/gone": TestServer.refusal(404)
            case "/cut": TestServer.ok(Data(body.prefix(1000)), length: body.count)
            default: nil
            }
        }
        let wanted: [(String, UpdateFetch.Failure)] = [("/often", .status(403)), ("/gone", .status(404)), ("/cut", .noAnswer), ("/silent", .noAnswer)]
        for (path, failure) in wanted {
            #expect(await UpdateFetch.save(server.address + path, as: file, most: body.count, rules: rules(server, patience: path == "/silent" ? 1 : 60)) == failure, "\(path)")
            #expect(!FileManager.default.fileExists(atPath: file.path), "\(path)")
        }
    }

    /// The folder is the owner's, but a link put there must not turn a download into a write somewhere else.
    @Test func aFileAlreadyThereIsNotWrittenOver() async throws {
        let body = body, server = try await TestServer { _ in TestServer.ok(body) }, precious = folder.url.appendingPathComponent("precious")
        try Data("mine".utf8).write(to: precious)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: precious)
        #expect(await UpdateFetch.save(server.address + "/file", as: file, most: body.count, rules: rules(server)) == .notSaved(.notPermitted))
        #expect(await UpdateFetch.save(server.address + "/file", as: precious, most: body.count, rules: rules(server)) == .notSaved(.notPermitted))
        #expect(try Data(contentsOf: precious) == Data("mine".utf8) && server.requests == [])
    }

    /// Held back on purpose is not "GitHub did not answer", and a full disk is not the network's fault.
    @Test func whyADownloadEndedIsToldApart() {
        func unavailable(_ reason: Int) -> URLError { URLError(.dataNotAllowed, userInfo: [NSURLErrorNetworkUnavailableReasonKey: reason]) }
        #expect(UpdateFetch.reason(nil) == nil && UpdateFetch.reason(URLError(.timedOut)) == .noAnswer && UpdateFetch.reason(URLError(.notConnectedToInternet)) == .noAnswer)
        #expect(UpdateFetch.reason(unavailable(1)) == .spared && UpdateFetch.reason(unavailable(2)) == .spared, "a phone's connection, Low Data Mode")
        let full = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        #expect(UpdateFetch.isFull(full) && UpdateFetch.isFull(NSError(domain: NSCocoaErrorDomain, code: 512, userInfo: [NSUnderlyingErrorKey: full])))
        #expect(!UpdateFetch.isFull(NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))) && !UpdateFetch.isFull(CocoaError(.fileWriteNoPermission)))
    }

    /// T206: cancelled before it began, a transfer can end before anybody waits for its end: Steinra then waited for it until it closed,
    /// and asked for no update any more.
    @Test func aDownloadThatEndedBeforeAnybodyWaitedStillSaysSo() async throws {
        let transfer = UpdateFetch.Transfer(most: 10, allowed: { _ in true }, take: { _ in true })
        let session = URLSession(configuration: .ephemeral, delegate: transfer, delegateQueue: nil)
        session.dataTask(with: try #require(URL(string: "http://127.0.0.1:9/file"))).cancel()
        session.finishTasksAndInvalidate()
        try await Task.sleep(for: .milliseconds(300))
        // Not awaited here: a wait that never ends would hold the whole suite.
        let answer = Mutex<UpdateFetch.Failure??>(nil)
        Task { let end = await withCheckedContinuation { transfer.wait($0) }; answer.withLock { $0 = .some(end) } }
        for _ in 0..<6_000 where answer.withLock({ $0 }) == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(answer.withLock { $0 } == .some(.noAnswer))
    }

    /// The owner's switch goes off while a file comes.
    @Test func aCancelledDownloadEndsAtOnce() async throws {
        let server = try await TestServer { _ in nil }, file = file, rules = rules(server, patience: 60)
        let task = Task { await UpdateFetch.save(server.address + "/file", as: file, most: 10, rules: rules) }
        for _ in 0..<6_000 where server.requests == [] { try await Task.sleep(for: .milliseconds(10)) }
        task.cancel()
        let began = ContinuousClock.now
        #expect(await task.value == .noAnswer && ContinuousClock.now - began < .seconds(30), "long before the server's patience is over")
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}
