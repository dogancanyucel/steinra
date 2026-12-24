import Foundation

/// A simulator of an iPhone, an iPad, a Watch, a TV or a Vision that stands open: one start of it, its `launchd_sim` with the 160 to 240 programs of its
/// system under it. Every list showed those one by one and no page named the whole: two held 7.5 GB, one of them idle for half an hour (T272, 2026-12-24).
public struct OpenSimulator: Sendable, Equatable, Identifiable {
    public enum Use: Sendable, Equatable {
        /// A test or an app of his works in it, or a command works on it.
        case atWork
        /// An app of his stands open in it, by its name. `isIdle`: it did nothing since the read before; false on the first read, when nobody can tell.
        case open(String, isIdle: Bool)
        /// Its own system alone runs in it.
        case empty
    }

    /// `launchd_sim`, whose start is this start of the simulator.
    public var key: JobKey
    public var udid: String
    /// The folder of the set of simulators it belongs to: his, or one Xcode keeps for tests side by side and for previews.
    public var devices: String
    /// "iPhone 18 Pro" and "iOS 27.2"; its id and "" when its record cannot be read.
    public var device: String, system: String
    /// `launchd_sim` first.
    public var pids: [Int32]
    public var bytes: UInt64
    /// nil until two reads tell it.
    public var cpuPercent: Double?
    public var use: Use

    public init(key: JobKey, udid: String, devices: String, device: String, system: String = "", pids: [Int32] = [], bytes: UInt64 = 0,
                cpuPercent: Double? = nil, use: Use = .empty) {
        self.key = key; self.udid = udid; self.devices = devices; self.device = device; self.system = system
        self.pids = pids; self.bytes = bytes; self.cpuPercent = cpuPercent; self.use = use
    }

    /// Its device's folder: the same from start to start.
    public var id: String { devices + "/" + udid }
    /// Whether a row's id is a simulator's, as a saved choice of gamer mode keeps it.
    public static func isID(_ id: String) -> Bool { UUID(uuidString: String(id.lastPathPart)) != nil }
    /// One of the copies `xcodebuild` tests on side by side.
    var isClone: Bool { devices.hasSuffix("/XCTestDevices") }
    /// As Clean up disk writes it.
    public var name: String { system.isEmpty ? device : device + " · " + system }

    /// Whether he is offered to close it: never while a test or an app works in it, nor while nobody can tell.
    public var mayClose: Bool {
        switch use {
        case .atWork, .open(_, isIdle: false): false
        case .open, .empty: true
        }
    }

    /// Whether Free up memory suggests it by itself: one somebody has just started stands empty too, until an app is put in it.
    public func isLeftOpen(now: Date) -> Bool {
        use == .empty && key.started > 0 && now.timeIntervalSince1970 - key.started >= Simulators.settled
    }

    /// What closing it is, for the lists that close apps.
    public var candidate: Candidate { Candidate(name: name, appPath: id, bundleID: "", bytes: bytes, isFrontmost: false, simulator: key) }
}

/// Which simulators stand open and what works in them, told by the list of programs alone: `simctl` takes a third of a second and starts a service each time.
public enum Simulators {
    /// Below this, of one core, an app of his that stands open in it does nothing. Asked of his apps alone: the simulator's own system uses 1 to 64 % in the five seconds
    /// between two reads with nobody at it (2026-12-24).
    static let busyPercent = 5.0
    /// Between a simulator's start and the app that somebody puts in it lies a build.
    static let settled: TimeInterval = 600

    /// - previous: each process's `cpuNanos` at the read before, `interval` seconds ago.
    /// - record: a device's name and its runtime's id ("com.apple.CoreSimulator.SimRuntime.iOS-27-2"), by its folder; nil when it cannot be read.
    public static func open(_ rows: [ProcessRow], myUID: UInt32, previous: [Int32: UInt64] = [:], interval: TimeInterval = 0, now: Date = Date(),
                            arguments: (Int32) -> [String]?, record: (String) -> (name: String, runtime: String)?) -> [OpenSimulator] {
        let roots = rows.filter { $0.uid == myUID && $0.path.lastPathPart == "launchd_sim" }
        guard !roots.isEmpty else { return [] }  // nearly always: the list is not walked again
        let table = ProcessTree.children(rows)
        let commands = commands(in: rows.filter { $0.uid == myUID }, arguments: arguments)
        func percent(_ r: ProcessRow) -> Double? { ActiveWork.percent(r, previous: previous, interval: interval, now: now) }
        return pairs(roots.compactMap { root in
            // Unnamed, its programs stay in the lists one by one.
            guard let place = device(arguments(root.pid)) else { return nil }
            let tree = ProcessTree.members(of: root.pid, rows: rows, myUID: myUID, otherRoots: [], never: [], table: table), readings = tree.compactMap(percent)
            let said = record(place.devices + "/" + place.udid)
            var found = OpenSimulator(key: JobKey(root), udid: place.udid, devices: place.devices, device: said?.name ?? place.udid,
                                      system: said.map { $0.runtime.isEmpty ? "" : DiskRules.runtimeName($0.runtime) } ?? "", pids: tree.map(\.pid),
                                      bytes: tree.reduce(0) { $0 + $1.footprint }, cpuPercent: readings.isEmpty ? nil : readings.reduce(0, +))
            let own = tree.filter { ownApp($0.path) != nil }
            if tree.contains(where: { isTest($0.path) }) || commands.contains(where: { works($0, on: found) }) {
                found.use = .atWork
            } else if let app = own.max(by: { $0.footprint < $1.footprint }).flatMap({ ownApp($0.path) }) {
                let known = own.compactMap(percent)
                found.use = known.reduce(0, +) >= busyPercent ? .atWork : .open(app, isIdle: known.count == own.count)
            }
            return found
        })
    }

    /// A Watch's simulator works through the iPhone's it is paired with, and nothing in the list of programs says which that is: one at work keeps every one of the other kind.
    private static func pairs(_ found: [OpenSimulator]) -> [OpenSimulator] {
        func isBusy(_ system: String) -> Bool { found.contains { $0.use == .atWork && $0.system.hasPrefix(system) } }
        let watch = isBusy("watchOS "), phone = isBusy("iOS ")
        return found.map { s in
            var s = s
            if watch && s.system.hasPrefix("iOS ") || phone && s.system.hasPrefix("watchOS ") { s.use = .atWork }
            return s
        }
    }

    /// What an alert calls a program of a simulator that keeps taking memory: his app and where it runs, since he has a Mac app of the same name; the simulator for one of its
    /// system's, a web page's helper too.
    public static func leakName(_ path: String, in simulator: String) -> String { ownApp(path).map { $0 + " (" + simulator + ")" } ?? simulator }

    /// The simulator each of their programs belongs to, by its name.
    public static func names(_ open: [OpenSimulator]) -> [Int32: String] {
        Dictionary(open.flatMap { s in s.pids.map { ($0, s.name) } }, uniquingKeysWith: { a, _ in a })
    }

    /// `launchd_sim <set>/<id>/data/var/run/launchd_bootstrap.plist`.
    static func device(_ arguments: [String]?) -> (devices: String, udid: String)? {
        for word in arguments?.dropFirst() ?? [] {
            guard let end = word.range(of: "/data/var/run/")?.lowerBound, let slash = word[..<end].lastIndex(of: "/") else { continue }
            let udid = String(word[word.index(after: slash)..<end])
            if UUID(uuidString: udid) != nil { return (String(word[..<slash]), udid) }
        }
        return nil
    }

    /// The app of his that this program is: "…/data/Containers/Bundle/Application/<id>/Cairn.app/Cairn". Its widgets and other extensions the system starts when it likes; of the
    /// system's own apps Safari alone is opened by nobody but him or an agent (the calendar stood there by itself).
    static func ownApp(_ path: String) -> String? {
        if path.hasSuffix("/MobileSafari.app/MobileSafari") { return "Safari" }  // not words: an app's name
        guard path.contains("/data/Containers/Bundle/Application/"), let app = Grouper.outerApp(of: path), !path.dropFirst(app.count + 1).contains("/") else { return nil }
        return Grouper.displayName(of: path)
    }

    /// The program that runs an app's own tests, or the app that presses the buttons of another. (`testmanagerd` runs in every simulator from its start.)
    static func isTest(_ path: String) -> Bool { path.lastPathPart == "xctest" || path.contains("-Runner.app/") }

    // MARK: - The commands that work on one

    /// The arguments of every `simctl` and `xcodebuild` among them.
    static func commands(in rows: [ProcessRow], arguments: (Int32) -> [String]?) -> [[String]] {
        rows.filter { ["xcodebuild", "simctl"].contains($0.path.lastPathPart) }.compactMap { arguments($0.pid) }
    }

    /// Whether this `simctl` or `xcodebuild` may work on it now. One that could mean another as well counts here, since all it does is keep this one open: `booted` beside
    /// two, a test beside clones. A build for it too: an app is about to be put in it.
    static func works(_ command: [String], on s: OpenSimulator) -> Bool {
        guard isSimctl(command) else { return isTesting(command) && s.isClone || destinations(command).contains { isMeant($0, s) } }
        // What `spawn` and `launch` start stands beside it for hours, long after the chat that asked: a log, the Claude app's look at how the device is held. `shutdown` is
        // Steinra's own, for the five seconds it takes.
        guard let verb = words(command).first, !["spawn", "launch", "shutdown"].contains(verb) else { return false }
        return words(command).dropFirst().contains { names($0, s) || $0 == "booted" }
    }

    /// Whether it is meant for it and for no other: a job's memory is counted by that.
    /// - alone: no other stands open, so `booted` is this one.
    static func isFor(_ command: [String], _ s: OpenSimulator, alone: Bool) -> Bool {
        isSimctl(command) ? words(command).dropFirst().contains { names($0, s) || $0 == "booted" && alone } : tests(command, on: s)
    }

    /// Whether this is an `xcodebuild` that tests on it. The clones it tests on side by side have ids of their own, in a set of Xcode's that nothing else opens: they are
    /// any test's that asks for a simulator.
    static func tests(_ command: [String], on s: OpenSimulator) -> Bool {
        isTesting(command) && destinations(command).contains { s.isClone ? isSimulator($0) : isMeant($0, s) }
    }

    private static func isSimctl(_ command: [String]) -> Bool { command.first.map(ActiveWork.exe) == "simctl" }

    /// A `simctl`'s own words: its verb first, without `--set <folder>`.
    private static func words(_ command: [String]) -> ArraySlice<String> {
        var words = command.dropFirst()
        while let flag = words.first, flag.hasPrefix("--") { words = words.dropFirst(flag.contains("=") ? 1 : 2) }
        return words
    }

    private static func names(_ word: String, _ s: OpenSimulator) -> Bool { word.caseInsensitiveCompare(s.udid) == .orderedSame || word == s.device }

    /// Options of `xcodebuild` whose value may be called "test" too.
    private static let named: Set<String> = ["-scheme", "-target", "-testPlan", "-configuration", "-project", "-workspace", "-derivedDataPath", "-resultBundlePath"]

    private static func isTesting(_ command: [String]) -> Bool {
        command.first.map(ActiveWork.exe) == "xcodebuild"
            && zip(command, command.dropFirst()).contains { ($1 == "test" || $1 == "test-without-building") && !named.contains($0) }
    }

    /// What `xcodebuild` was asked to build for, each as its facts: "platform=iOS Simulator,name=iPhone 18 Pro,OS=27.2", or "id=…".
    private static func destinations(_ command: [String]) -> [[String: String]] {
        guard command.first.map(ActiveWork.exe) == "xcodebuild" else { return [] }
        return zip(command, command.dropFirst()).filter { $0.0 == "-destination" }.map { _, value in
            Dictionary(value.split(separator: ",").compactMap { part -> (String, String)? in
                let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                return pair.count == 2 ? (pair[0].lowercased(), pair[1]) : nil
            }, uniquingKeysWith: { a, _ in a })
        }
    }

    private static func isSimulator(_ destination: [String: String]) -> Bool { destination["platform"].map { $0.hasSuffix("Simulator") } ?? true }

    private static func isMeant(_ destination: [String: String], _ s: OpenSimulator) -> Bool {
        if let id = destination["id"] { return id.caseInsensitiveCompare(s.udid) == .orderedSame }
        guard destination["name"] == s.device, isSimulator(destination) else { return false }
        return destination["os"].map { $0 == "latest" || s.system.hasSuffix(" " + $0) } ?? true
    }

    /// The simulators a job's own `xcodebuild` tests on. They stand under launchd, not under the job, and hold most of what its tests take.
    static func tested(by members: [ProcessRow], of open: [OpenSimulator], arguments: (Int32) -> [String]?) -> [OpenSimulator] {
        guard !open.isEmpty else { return [] }
        let commands = commands(in: members, arguments: arguments)
        return open.filter { s in commands.contains { tests($0, on: s) } }
    }
}
