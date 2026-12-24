import Darwin
import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseProbes

/// T286: whom a build tool's daemon works for is told by the connection the two hold (`BuildDaemons`), asked of the kernel.
@Suite struct BuildLinksTests {
    /// Both ends of a connection over this Mac's own network, as Gradle's client and its daemon hold one.
    static func connection() throws -> (client: Int32, daemon: Int32) {
        let door = socket(AF_INET, SOCK_STREAM, 0), client = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(door) }
        var at = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
        (at.sin_len, at.sin_family, at.sin_addr.s_addr) = (UInt8(size), sa_family_t(AF_INET), inet_addr("127.0.0.1"))
        let daemon = withUnsafeMutablePointer(to: &at) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { a in
                bind(door, a, size) == 0 && listen(door, 1) == 0 && getsockname(door, a, &size) == 0 && connect(client, a, size) == 0 ? accept(door, nil, nil) : -1
            }
        }
        #expect(daemon >= 0, "set up")
        for end in [client, daemon] { _ = fcntl(end, F_SETFD, FD_CLOEXEC) }
        return (client, daemon)
    }

    @Test func aConnectionIsReadAtBothItsEnds() throws {
        let before = ProcessProbe.links(getpid()), (client, daemon) = try Self.connection()
        let new = ProcessProbe.links(getpid()).subtracting(before).filter { l in ProcessProbe.links(getpid()).contains(l.turned) }
        #expect(new.count >= 2, "\(new)")
        close(client); close(daemon)
        #expect(ProcessProbe.links(99_999_999).isEmpty)
    }

    /// Two programs called java, one under launchd with the main class of Gradle's daemon among its words, joined as a build joins them.
    @Test func aDaemonIsReadUnderItsClientWhileTheyAreJoined() throws {
        let folder = TestFolder("lent"), java = folder.url.appendingPathComponent("java"), home = folder.url.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        // `steinra mcp` reads what it is handed until that ends, and does nothing till then.
        try FileManager.default.copyItem(at: GateCommandTests.binary, to: java)
        let ends = try Self.connection(), said = Pipe(), away = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
        let shell = Process(), client = Process()
        (shell.executableURL, shell.arguments, shell.environment) = (URL(fileURLWithPath: "/bin/sh"), ["-c", "\"$0\" mcp org.gradle.launcher.daemon.bootstrap.GradleDaemon <&0 >/dev/null 2>&1 & echo $!", java.path], away)
        (shell.standardInput, shell.standardOutput) = (FileHandle(fileDescriptor: ends.daemon), said)
        (client.executableURL, client.arguments, client.environment) = (java, ["mcp", "-Dorg.gradle.appname=gradlew"], away)
        (client.standardInput, client.standardOutput) = (FileHandle(fileDescriptor: ends.client), FileHandle.nullDevice)
        try client.run()
        try shell.run()
        try #require(Subprocess.waitForExit(shell, seconds: 60))
        let word = String(decoding: said.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), daemon = try #require(Int32(word))
        defer { kill(daemon, SIGKILL); client.terminate() }
        close(ends.client); close(ends.daemon)
        var lent: ProcessRow?
        let deadline = ContinuousClock.now + .seconds(60)
        while ContinuousClock.now < deadline {
            lent = ProcessProbe().read(includeUnreadable: true)?.first { $0.pid == daemon }
            if lent?.isLent == true { break }
            usleep(50_000)
        }
        #expect(lent?.ppid == client.processIdentifier && lent?.isBuildDaemon == true)
        let plain = try #require(ProcessProbe().read()?.first { $0.pid == daemon })
        #expect(plain.ppid == 1 && !plain.isLent && !plain.isBuildDaemon, "memory by app asks nobody")
    }
}
