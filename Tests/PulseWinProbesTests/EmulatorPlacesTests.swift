import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// T254, what a fresh reader found over T251's rules: emulators that a variable moved, an `.ini` read otherwise than the emulator reads it, and a folder of an emulator, a
/// model or a place that nobody could list and that counted as empty.
extension CleanUpPlacesTests {
    var image: String { places.local + "\\Android\\Sdk\\system-images\\android-34\\google_apis\\x86_64" }
    var user: String { environmentValue("USERNAME") ?? "" }

    /// An image, and an emulator P that runs it: its `.ini` in one folder, its own folder in that one or another.
    func emulator(in place: String, folder: String? = nil, ini: String? = nil) throws -> String {
        let folder = folder ?? place + "\\P.avd"
        try file(image + "\\system.img", bytes: 900)
        try file(folder + "\\config.ini", text: "image.sysdir.1=system-images\\android-34\\google_apis\\x86_64\\\n")
        try big(folder + "\\userdata-qemu.img")
        try file(place + "\\P.ini", text: ini ?? "path=" + folder + "\n")
        return folder
    }
    func imageRow(_ p: DiskFolders.Places) throws -> WinDiskItem {
        try #require(DiskFolders.scan(p, running: [], programPaths: [], now: now, categories: [.androidImages], emulators: { [] }).first?.items.first)
    }
    func own(_ folder: String, _ paths: [String], _ p: DiskFolders.Places, running: [AIModels.RunningCommand]? = [AIModels.RunningCommand(path: "x", args: ["-avd", "P"])]) -> [DiskProblem]? {
        let row = WinDiskItem(category: .ownFolders, label: "x", paths: paths, bytes: 20, ticked: true, folder: folder)
        return DiskFolders.moveToRecycleBin([row], p, ownFolders: { [folder] }, emulators: { running }).first?.problems
    }
    var running: DiskProblem { .refused(.appRunning("Android Emulator")) }
    func deny(_ folder: String) throws { try #require(try run("icacls.exe", [folder, "/deny", user + ":(RD)"]) == 0) }
    func allow(_ folder: String) { _ = try? run("icacls.exe", [folder, "/remove:d", user]) }

    // MARK: emulators that a variable moved

    /// Android's documented way to keep them on another drive. The old place was left behind empty, read as "no emulator there is", and the scan ticked the image his
    /// emulator runs; its disk image stood among the large files and went with a folder of his while it ran.
    @Test func emulatorsMovedByAVariableAreKnown() throws {
        defer { clean() }
        let mine = places.home + "\\Disk"
        for (name, value, place) in [("ANDROID_AVD_HOME", mine + "\\a", mine + "\\a"), ("ANDROID_EMULATOR_HOME", mine + "\\b\\", mine + "\\b\\avd"),
                                     ("android_user_home", "\"" + mine + "\\c\"", mine + "\\c\\avd"), ("ANDROID_SDK_HOME", mine.replacingOccurrences(of: "\\", with: "/") + "/d", mine + "\\d\\.android\\avd"),
                                     ("ANDROID_PREFS_ROOT", mine + "\\e", mine + "\\e\\avd"), ("HOME", mine + "\\f", mine + "\\f\\.android\\avd")] {
            try? fm.removeItem(atPath: mine)
            try fm.createDirectory(atPath: avds, withIntermediateDirectories: true)
            let folder = try emulator(in: place), disk = folder + "\\userdata-qemu.img"
            var p = places
            p.androidVariables = [.init(name: name, value: value), .init(name: name, value: value)]  // his own and the machine's
            #expect(try imageRow(p).use.fact == .emulatorsUseIt(["P"]) && !imageRow(p).ticked, "\(name)")
            #expect(try rows(.androidEmulators).isEmpty, "kept elsewhere it has no row (T140)")
            #expect(LargeFiles.walk(places.home, hidden: true, places: winPlaces, own: DiskFolders.keptOffLargeFiles(p)).files.isEmpty, "\(name)")
            // With the folder it lies in, and with the emulators' own folder: then its `.ini` is a child of its own.
            #expect(own(mine, [String(place.prefix(mine.count + 2))], p) == [running], "\(name)")
            #expect(own(place, [folder, place + "\\P.ini"], p) == [running, running], "\(name)")
            #expect(fm.fileExists(atPath: disk) && fm.fileExists(atPath: place + "\\P.ini"), "\(name)")
        }
    }

    /// The `.ini` lists the emulator: moved while the folder stayed (No to Windows' question, a file held open, a folder nobody may list), the image it runs read
    /// "no emulator uses it", ticked (T257).
    @Test func theIniStaysWhileItsEmulatorDoes() throws {
        defer { clean() }
        try fm.createDirectory(atPath: avds, withIntermediateDirectories: true)
        let place = places.home + "\\Disk", folder = try emulator(in: place), ini = place + "\\P.ini"
        var p = places
        p.androidVariables = [.init(name: "ANDROID_AVD_HOME", value: place)]
        func stays(_ problems: [DiskProblem]?, _ why: DiskProblem, _ what: Comment) throws {
            #expect(problems == [why, why], what)
            #expect(fm.fileExists(atPath: ini) && fm.fileExists(atPath: folder + "\\config.ini"), what)
            #expect(try imageRow(p).use.fact == .emulatorsUseIt(["P"]) && !imageRow(p).ticked, what)
            try file(ini, text: "path=" + folder + "\n")
        }
        let handle = withWide(folder + "\\userdata-qemu.img") { CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), 0, nil) }
        try #require(handle != nil && handle != INVALID_HANDLE_VALUE)
        let open = LargeFiles.openIn(folder + "\\userdata-qemu.img") ?? [], held = own(place, [folder, ini], p, running: [])
        CloseHandle(handle)
        try stays(held, .refused(.held(WinPieceHold(restartDeletes: 0, openIn: open, openUnread: open.isEmpty))), "a file of it is open")
        try file(folder + "\\snapshots\\s.bin")
        try deny(folder + "\\snapshots")
        let closed = own(place, [folder, ini], p, running: [])
        allow(folder + "\\snapshots")
        try stays(closed, .refused(.notPermitted), "a folder of it cannot be listed")
        var asked: [String] = []
        let row = WinDiskItem(category: .ownFolders, label: "x", paths: [folder, ini], bytes: 20, ticked: true, folder: place)
        let no = DiskFolders.moveOwnFolder(row, saved: [place], p, processes: { [] }, recycle: { asked.append($0); return $0 == folder ? .cancelled : nil })
        #expect(asked == [folder] && no.went == 0, "\(asked)")
        try stays(no.problems, .refused(.cancelled), "he said No")
        #expect(own(place, [folder, ini], p, running: []) == nil && !fm.fileExists(atPath: folder) && !fm.fileExists(atPath: ini), "nothing keeps it: both go")
    }

    /// By name the `.ini` may come first, lie in another child, or name a folder that is not in this row at all.
    @Test func theIniGoesAfterItsEmulatorWhateverTheirNames() throws {
        defer { clean() }
        try fm.createDirectory(atPath: avds, withIntermediateDirectories: true)
        let mine = places.home + "\\Mine", place = mine + "\\Disk", ini = place + "\\P.ini"
        var p = places
        p.androidVariables = [.init(name: "ANDROID_AVD_HOME", value: place)]
        func move(_ paths: [String], in folder: String? = nil, refuse: String? = nil) -> (asked: [String], problems: [DiskProblem]) {
            var asked: [String] = []
            let row = WinDiskItem(category: .ownFolders, label: "x", paths: paths, bytes: 20, ticked: true, folder: folder ?? place)
            let done = DiskFolders.moveOwnFolder(row, saved: [folder ?? place], p, processes: { [] }, recycle: {
                asked.append($0)
                if $0 == refuse { return .cancelled }
                try? FileManager.default.removeItem(atPath: $0)
                return nil
            })
            return (asked, done.problems)
        }
        let late = try emulator(in: place, folder: place + "\\Z.avd")
        var done = move([ini, late], refuse: late)
        #expect(done.asked == [late] && done.problems == [.refused(.cancelled), .refused(.cancelled)] && fm.fileExists(atPath: ini), "\(done)")
        done = move([ini, late])
        #expect(done.asked == [late, ini] && done.problems.isEmpty, "\(done)")
        // In another child of his folder, which goes whole or not at all.
        let phones = mine + "\\Phones"
        _ = try emulator(in: place, folder: phones + "\\Z.avd")
        done = move([place, phones], in: mine, refuse: phones)
        #expect(done.asked == [phones] && done.problems == [.refused(.cancelled), .refused(.cancelled)] && fm.fileExists(atPath: ini), "\(done)")
        // Its emulator lies elsewhere and stands: no press of this row takes the one without the other.
        done = move([ini])
        #expect(done.asked.isEmpty && done.problems == [.refused(.unsafeLabel)], "\(done)")
        // Nothing stands where it points, and nothing beside it: he deleted the emulator himself.
        try fm.removeItem(atPath: phones)
        done = move([ini])
        #expect(done.asked == [ini] && done.problems.isEmpty, "\(done)")
        // It points nowhere (another code page, read wrong), and the folder of its name stands beside it.
        let beside = try emulator(in: place, ini: "path=" + base + "\\Gone\\P.avd\n")
        done = move([beside, ini], refuse: beside)
        #expect(done.asked == [beside] && done.problems == [.refused(.cancelled), .refused(.cancelled)], "\(done)")
        // With the folder both lie in, both go at once.
        done = move([place], in: mine)
        #expect(done.asked == [place] && done.problems.isEmpty, "\(done)")
        // On a drive that is out it may well stand.
        let unused = try #require("QRSTUVWXYZ".map { "\($0):" }.first { !DiskFolders.exists($0 + "\\") })
        try file(ini, text: "path=" + unused + "\\P.avd\n")
        done = move([ini])
        #expect(done.asked.isEmpty && done.problems == [.refused(.unsafeLabel)], "\(done)")
    }

    /// The image went by the same facts at the move.
    @Test func anImageOfAMovedEmulatorIsAskedForAtTheMoveToo() throws {
        defer { clean() }
        try fm.createDirectory(atPath: avds, withIntermediateDirectories: true)
        _ = try emulator(in: places.home + "\\Disk")
        var p = places
        p.androidVariables = [.init(name: "ANDROID_AVD_HOME", value: places.home + "\\Disk")]
        let row = WinDiskItem(category: .androidImages, label: "x", paths: [image], bytes: 900, ticked: true, use: DiskUse(.noEmulatorUsesIt, now: now))
        #expect(DiskFolders.moveToRecycleBin([row], p, now: now).first?.problems == [.touchedSinceTheScan(image)])
        #expect(fm.fileExists(atPath: image + "\\system.img"))
    }

    /// What a variable names and nobody can read may hold the emulator that runs the image.
    @Test func aNamedPlaceThatCannotBeReadIsNotKnown() throws {
        defer { clean() }
        try file(image + "\\system.img", bytes: 900)
        try fm.createDirectory(atPath: avds, withIntermediateDirectories: true)
        let closed = places.home + "\\Closed", open = places.home + "\\Open"
        for folder in [closed, open] { try fm.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        try #require(try imageRow(places).ticked, "no variable, no emulator: left over, or this test shows nothing")
        try deny(closed)
        defer { allow(closed) }
        let unused = try #require("QRSTUVWXYZ".map { "\($0):" }.first { !DiskFolders.exists($0 + "\\") })
        for value in [closed, places.home + "\\Gone", unused + "\\avd", "\\\\server\\share\\avd", "avd", "%NOT_SET%\\avd"] {
            var p = places
            p.androidVariables = [.init(name: "ANDROID_AVD_HOME", value: value)]
            let row = try imageRow(p)
            #expect(row.use.fact == nil && !row.ticked, "\(value)")
        }
        // A HOME on a drive that is out, or on another computer, may hold them too: only one that surely leads nowhere is passed over (T257).
        for value in [unused + "\\me", "\\\\server\\me", "//server/me"] {
            var p = places
            p.androidVariables = [.init(name: "HOME", value: value)]
            #expect(try imageRow(p).use.fact == nil, "HOME \(value)")
        }
        // A folder that is there and holds no emulators, an empty value, and a HOME that leads nowhere, which the emulator passes over, say nothing against it.
        for (name, value) in [("ANDROID_USER_HOME", open), ("ANDROID_AVD_HOME", " "), ("HOME", "/c/Users/me"), ("HOME", places.home + "\\Gone")] {
            var p = places
            p.androidVariables = [.init(name: name, value: value)]
            #expect(try imageRow(p).use.fact == .noEmulatorUsesIt, "\(name) \(value)")
        }
    }

    /// Each value of a variable is read: the one Steinra was started with, his and the machine's. TEMP stands in all three on every Windows.
    @Test func theVariablesAreReadFromEveryPlace() throws {
        let read = DiskFolders.Places.variables(["temp", "STEINRA_NO_SUCH"])
        // By its value each: his is the process's own on most PCs, so a source left out was not seen by the count of two (T257).
        let machine = #"SYSTEM\CurrentControlSet\Control\Session Manager\Environment"#
        let sources = [environmentValue("TEMP")] + [Registry.values(HKEY_CURRENT_USER, "Environment"), Registry.values(HKEY_LOCAL_MACHINE, machine)]
            .map { $0?.first { $0.name.uppercased() == "TEMP" }?.text }
        try #require(sources.allSatisfy { $0 != nil }, "TEMP is not in all three: \(sources)")
        #expect(read.map(\.value) == sources.compactMap { $0 } && read.allSatisfy { $0.name == "temp" && !$0.value.isEmpty && !$0.value.contains("%") }, "\(read)")
        #expect(DiskFolders.Places.current()?.androidVariables == DiskFolders.Places.variables(WinDiskRules.androidVariables))
        let source = try MeasuringCopyTests.window(try MeasuringCopyTests.source("../PulseWinProbes/DiskFolders.swift"), from: "static func current()", to: "\n        }\n")
        #expect(source.contains("androidVariables: variables(WinDiskRules.androidVariables)"), "where none is set the line above shows nothing")
    }

    /// `path.rel` starts from where the variable moved the emulators' settings. The folder left behind under his user folder is not the living one's: its `.ini` stays.
    @Test func theShortPathStartsWhereTheVariablePoints() throws {
        defer { clean() }
        let moved = places.home + "\\Disk", living = try emulator(in: moved + "\\avd"), old = avds + "\\P.avd"
        try file(moved + "\\avd\\P.ini", text: "path=" + base + "\\Gone\\P.avd\npath.rel=avd\\P.avd\n")
        try file(old + "\\config.ini", bytes: 30)
        try file(avds + "\\P.ini", text: "path=" + base + "\\Gone\\P.avd\npath.rel=avd\\P.avd\n")
        var p = places
        p.androidVariables = [.init(name: "ANDROID_EMULATOR_HOME", value: moved)]
        #expect(try imageRow(p).use.fact == .emulatorsUseIt(["P", "P"]), "two files name it")
        #expect(own(moved, [moved + "\\avd"], p) == [running] && fm.fileExists(atPath: living))
        #expect(DiskFolders.androidEmulators(p, processes: [], now: now).items.first?.paths == [old], "the leftover, without the living one's file")
        // On a drive that is out it may well be the living one too.
        let unused = try #require("QRSTUVWXYZ".map { "\($0):" }.first { !DiskFolders.exists($0 + "\\") })
        p.androidVariables = [.init(name: "ANDROID_EMULATOR_HOME", value: unused + "\\a")]
        #expect(DiskFolders.androidEmulators(p, processes: [], now: now).items.first?.paths == [old])
    }

    // MARK: the `.ini`

    /// Copied from a Mac or Linux, its whole path is no place on Windows: read as one on a drive that is out, the folder beside `.android` was never looked at.
    @Test func anIniFromAMacIsReadByItsShortPath() throws {
        defer { clean() }
        let folder = try emulator(in: avds, ini: "path=/Users/me/.android/avd/P.avd\npath.rel=avd/P.avd\n")
        #expect(try imageRow(places).use.fact == .emulatorsUseIt(["P"]))
        #expect(try rows(.androidEmulators).first?.paths == [folder, avds + "\\P.ini"])
    }

    /// An older Android Studio wrote it in Windows' own code page: a name with an accent made it no UTF-8, and its emulator was dropped without a word. And one a program
    /// holds shut names a folder nobody knows: what may be that folder does not go while an emulator runs.
    @Test func anIniThatIsNotUTF8OrHeldShutCountsAsOne() throws {
        defer { clean() }
        let mine = places.home + "\\Phones", folder = mine + "\\J\u{FC}rgen\\P.avd", ini = avds + "\\P.ini"
        _ = try emulator(in: avds, folder: folder)
        var bytes: [UInt8] = []
        for c in ("path=" + folder + "\n").unicodeScalars { bytes.append(UInt8(c.value)) }  // the file's own one-byte form
        try Data(bytes).write(to: URL(fileURLWithPath: ini))
        #expect(try imageRow(places).use.fact != .noEmulatorUsesIt)
        if [1252, 1254].contains(GetACP()) { #expect(try imageRow(places).use.fact == .emulatorsUseIt(["P"]), "read in Windows' own code page") }
        #expect(own(mine, [mine + "\\J\u{FC}rgen"], places) == [running])
        try #require(fm.fileExists(atPath: folder), "it went")
        // Another code page than this Windows': the name comes out wrong, and nothing stands there.
        try Data(bytes.map { $0 == 0xFC ? 0xFE : $0 }).write(to: URL(fileURLWithPath: ini))
        #expect(DiskFolders.mayMissAnEmulator(places) && own(mine, [mine + "\\J\u{FC}rgen"], places) == [running])
        try #require(fm.fileExists(atPath: folder), "it went")
        try file(ini, text: "path=" + folder + "\n")
        #expect(!DiskFolders.mayMissAnEmulator(places))
        let note = mine + "\\note.txt", held = withWide(ini) { CreateFileW($0, DWORD(GENERIC_READ), 0, nil, DWORD(OPEN_EXISTING), 0, nil) }
        try file(note)
        try #require(held != nil && held != INVALID_HANDLE_VALUE)
        defer { CloseHandle(held) }
        let other = AIModels.RunningCommand(path: "x", args: ["@Another"])
        #expect(own(mine, [mine + "\\J\u{FC}rgen", note], places, running: [other]) == [running], "which one it is nobody can say")
        #expect(!fm.fileExists(atPath: note), "what holds no emulator goes")
        try #require(fm.fileExists(atPath: folder))
        #expect(own(mine, [mine + "\\J\u{FC}rgen"], places, running: [AIModels.RunningCommand(path: "x", args: ["other.exe"])]) == nil && !fm.fileExists(atPath: folder), "no emulator runs")
    }

    /// The emulators' folder is there and cannot be listed: that is not "no emulators".
    @Test func anEmulatorsFolderThatCannotBeListedIsNotKnown() throws {
        defer { clean() }
        let mine = places.home + "\\Phones", folder = try emulator(in: avds, folder: mine + "\\x\\P.avd")
        try deny(avds)
        defer { allow(avds) }
        #expect(own(mine, [mine + "\\x"], places) == [running])
        #expect(fm.fileExists(atPath: folder + "\\userdata-qemu.img"))
        // Nor is its disk image a large file then: which emulators there are nobody can say.
        #expect(DiskFolders.mayMissAnEmulator(places))
        let kept = DiskFolders.keptOffLargeFiles(places), disk = WinLargeFile(path: folder + "\\userdata-qemu.img", bytes: OldFiles.minimumBytes, touched: now)
        #expect(LargeFiles.walk(places.home, hidden: true, places: winPlaces, own: kept).files.count == 1, "or the next line shows nothing")
        let walked = LargeFiles.walk(places.home, hidden: true, places: winPlaces, own: kept, noEmulators: true)
        #expect(walked.files.isEmpty && walked.unread, "20 GB left out without a word stood on no page (T257)")
        #expect(!LargeFiles.walk(places.home, hidden: true, places: winPlaces, own: kept + [folder], noEmulators: true).unread, "one that is known is left out by its name")
        #expect(LargeFiles.moveToRecycleBin([disk], depth: .deep, places: winPlaces, offered: kept, noEmulators: true, now: now).first?.problems == [.outsideTheSafeFolders(disk.path)])
        allow(avds)
        #expect(!DiskFolders.mayMissAnEmulator(places))
        let page = try MeasuringCopyTests.source("DiskPage.swift")
        #expect(page.components(separatedBy: "keptOffLargeFiles").count == 4 && page.components(separatedBy: "mayMissAnEmulator").count == 4, "each asker of the one asks the other")
    }

    /// His `.android` leads to a drive that is out: the emulators there are not "none".
    @Test func emulatorsBehindADeadLinkAreNotKnown() throws {
        defer { clean() }
        let far = base + "\\Far"
        try fm.createDirectory(atPath: far, withIntermediateDirectories: true)
        try junction(places.home + "\\.android", to: far)
        #expect(!DiskFolders.mayMissAnEmulator(places), "reached, and nothing there")
        try fm.removeItem(atPath: far)
        #expect(DiskFolders.mayMissAnEmulator(places))
    }

    /// A server that is away holds the reader up for 21 seconds at each question (measured 2026-12-23 with this address, kept free for examples).
    @Test func noServerIsAskedForAnEmulator() throws {
        defer { clean() }
        try file(image + "\\system.img", bytes: 900)
        try file(avds + "\\P.avd\\config.ini", bytes: 30)
        try file(avds + "\\P.ini", text: "path=\\\\192.0.2.1\\share\\P.avd\n")
        let started = Date()
        #expect(try rows(.androidEmulators).first?.paths == [avds + "\\P.avd"])
        #expect(try imageRow(places).use.fact == nil)
        _ = DiskFolders.keptOffLargeFiles(places)
        #expect(Date().timeIntervalSince(started) < 10)
    }

    // MARK: what cannot be listed is not empty

    /// One of its folders cannot be listed: what lies in it was not asked, and the emulator went in part, for good. A folder a program stands in likewise.
    @Test func anEmulatorThatCannotBeReadWholeStaysWhole() throws {
        defer { clean() }
        let folder = try emulator(in: avds), inside = folder + "\\snapshots", kept = [folder + "\\config.ini", folder + "\\userdata-qemu.img", inside + "\\s.bin", avds + "\\P.ini"]
        try file(inside + "\\s.bin")
        let row = try #require(try rows(.androidEmulators).first)
        try deny(inside)
        var asked = 0
        let done = DiskFolders.removeEmulator(row, places, processes: { asked += 1; return [] })
        allow(inside)
        #expect(done.problem == .refused(.notPermitted) && done.went == 0 && asked == 0, "\(done), asked \(asked): who runs is asked after the walk")
        #expect(kept.allSatisfy { fm.fileExists(atPath: $0) }, "\(kept.filter { !fm.fileExists(atPath: $0) }) went")
        // A program that stands in a folder holds the folder, no file.
        let handle = withWide(inside) { CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil, DWORD(OPEN_EXISTING), DWORD(FILE_FLAG_BACKUP_SEMANTICS), nil) }
        try #require(handle != nil && handle != INVALID_HANDLE_VALUE)
        let stood = DiskFolders.removeEmulator(row, places, processes: { [] })
        CloseHandle(handle)
        if case .refused(.held)? = stood.problem {} else { Issue.record("held: \(stood)") }
        #expect(stood.went == 0 && kept.allSatisfy { fm.fileExists(atPath: $0) }, "\(kept.filter { !fm.fileExists(atPath: $0) }) went")
    }

    /// An emulator with its disk image open runs, whatever the list says: one started as administrator shows neither path nor command line.
    @Test func anOpenEmulatorIsInUseAtTheScan() throws {
        defer { clean() }
        let folder = try emulator(in: avds)
        guard case .neverStarted? = try rows(.androidEmulators).first?.use.fact else { Issue.record("the setup"); return }
        let handle = withWide(folder + "\\userdata-qemu.img") { CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), 0, nil) }
        try #require(handle != nil && handle != INVALID_HANDLE_VALUE)
        defer { CloseHandle(handle) }
        // This test holds it, no emulator does: a backup or a scanner read as "Android Emulator is running now" (T257).
        let holder = try #require(LargeFiles.openIn(folder + "\\userdata-qemu.img")?.first, "Windows names no holder: this test shows nothing")
        #expect(try rows(.androidEmulators).first?.use.fact == .running(holder) && holder != "Android Emulator")
        #expect(DiskFolders.scan(places, running: [], programPaths: [], now: now, categories: [.androidEmulators],
                                 emulators: { [AIModels.RunningCommand(path: "x", args: ["-avd", "P"])] }).first?.items.first?.use.fact == .running("Android Emulator"))
    }

    /// Windows gives neither path nor command line of a program started as administrator (12 of this session's on the laptop, 2026-12-23): an emulator among them was in no list.
    @Test func anEmulatorStartedAsAdministratorIsInTheList() throws {
        let read = [WinProcess(pid: 7, ppid: 1, path: "C:\\Sdk\\emulator\\emulator.exe"), WinProcess(pid: 8, ppid: 1, path: "C:\\x\\notes.exe")]
        let listed = [(7, "emulator.exe"), (8, "notes.exe"), (9, "qemu-system-x86_64.exe"), (10, "csrss.exe")].map { ProcessList.Entry(pid: DWORD($0.0), parent: 1, name: $0.1) }
        let found = DiskFolders.emulatorProcesses(read, listed) { $0 == 7 ? ["emulator.exe", "@P"] : nil }
        #expect(found == [.init(path: "C:\\Sdk\\emulator\\emulator.exe", args: ["emulator.exe", "@P"]), .init(path: "qemu-system-x86_64.exe", args: [])])
        #expect(DiskFolders.emulatorProcesses() != nil)
    }

    /// Windows gives the session of a program only to who may open it, and it is one started as administrator that nobody may: it was filtered out of the list it was
    /// looked for in (T257; 7 of this session's 250 processes on the laptop, every one of them). `csrss.exe` is such a one in every session.
    @Test func aProgramNobodyMayOpenIsOfThisSession() throws {
        let listed = try #require(ProcessList.read()), mine = Set(try #require(WorkProbe.links()).map(\.pid))
        let closed = try #require(listed.first { $0.name.lowercased() == "csrss.exe" && mine.contains(Int32(bitPattern: $0.pid)) })
        let handle = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, closed.pid)
        if let handle { CloseHandle(handle) }
        try #require(handle == nil, "it opens: this test shows nothing")
        let found = try #require(DiskFolders.ofThisSession(listed))
        #expect(found.contains(closed) && found.contains { $0.pid == GetCurrentProcessId() })
        #expect(!found.contains { $0.name.lowercased() == "services.exe" }, "Windows' own session")
    }

    /// Explorer's own file about a folder is no emulator that cannot be read; the `.ini` of one that is named so is one.
    @Test func explorersOwnFileIsNoEmulator() throws {
        defer { clean() }
        try file(image + "\\system.img", bytes: 900)
        let text = "[.ShellClassInfo]\r\nIconResource=C:\\x.ico,0\r\n", ini = avds + "\\desktop.ini"
        for data in [Data(text.utf8), Data([0xFF, 0xFE]) + text.data(using: .utf16LittleEndian)!] {
            try file(ini)
            try data.write(to: URL(fileURLWithPath: ini))
            #expect(try imageRow(places).use.fact == .noEmulatorUsesIt)
            #expect(!DiskFolders.mayMissAnEmulator(places))
        }
        try fm.moveItem(atPath: try emulator(in: avds), toPath: avds + "\\desktop.avd")
        try fm.removeItem(atPath: avds + "\\P.ini")
        try file(ini, text: "path=" + avds + "\\desktop.avd\n")
        #expect(try imageRow(places).use.fact == .emulatorsUseIt(["desktop"]))
        let held = withWide(ini) { CreateFileW($0, DWORD(GENERIC_READ), 0, nil, DWORD(OPEN_EXISTING), 0, nil) }
        try #require(held != nil && held != INVALID_HANDLE_VALUE)
        defer { CloseHandle(held) }
        #expect(try imageRow(places).use.fact == nil, "held shut it may be one")
    }

    /// A model with a folder that cannot be listed: whether an app holds a file of it nobody can ask.
    @Test func aModelThatCannotBeReadWholeStays() throws {
        defer { clean() }
        let model = places.home + "\\.lmstudio\\models\\maker\\model", closed = model + "\\parts"
        try file(model + "\\w.gguf", bytes: 500)
        try file(closed + "\\x.bin")
        let row = try #require(try rows(.aiModels).first), stores = AIModelFolders.stores(places, ollamaLog: "")
        try deny(closed)
        let done = AIModelFolders.release(row, places, stores: stores, running: { [] }), listed = AIModelFolders.models(places, stores: stores)
        allow(closed)
        #expect(done.problem == .refused(.notPermitted) && listed.models.count == 1 && listed.unread)
        #expect(AIModelFolders.release(row, places, stores: stores, running: { [] }).problem == nil, "the setup")
    }

    /// Which projects an engine's editor opened last stands in Unreal's own folder: shut, or a project's file shut, it is not "no project needs it".
    @Test func anEngineWhoseProjectsCannotBeReadIsUnknown() throws {
        defer { clean() }
        let engine = base + "\\PF\\Epic Games\\UE_5.8", project = base + "\\Games\\Sinew.uproject", data = WinDiskRules.unrealData(local: places.local)
        let settings = WinDiskRules.editorSettings(data + "\\5.8"), list = WinDiskRules.launcherInstalled(programData: places.programData!)
        try file(engine + "\\" + WinDiskRules.engineMarker, bytes: 0)
        try file(list, text: "{\"InstallationList\": [{\"InstallLocation\": \"\(engine.replacingOccurrences(of: "\\", with: "\\\\"))\", \"AppName\": \"UE_5.8\"}]}")
        try file(project, text: #"{"EngineAssociation": "5.8"}"#)
        try file(settings, text: "RecentlyOpenedProjectFiles=(ProjectName=\"" + project.replacingOccurrences(of: "\\", with: "/") + "\",LastOpenTime=x)\r\n")
        #expect(try rows(.unrealEngines).first?.use.fact == .projectsUseIt(["Sinew"]), "the setup")
        try deny(data)
        let closed = try rows(.unrealEngines).first?.use.fact
        allow(data)
        #expect(closed == nil, "Unreal's folder: \(String(describing: closed))")
        for path in [settings, project] {
            let held = withWide(path) { CreateFileW($0, DWORD(GENERIC_READ), 0, nil, DWORD(OPEN_EXISTING), 0, nil) }
            try #require(held != nil && held != INVALID_HANDLE_VALUE)
            let fact = try rows(.unrealEngines).first?.use.fact
            CloseHandle(held)
            #expect(fact == nil, "\(path): \(String(describing: fact))")
        }
        // Shut since the scan: what he was told of it no longer holds.
        let row = WinDiskItem(category: .unrealEngines, label: "Unreal Engine 5.8", paths: [engine], bytes: 1, ticked: true, use: DiskUse(.used(now.addingTimeInterval(-60 * 86_400)), now: now))
        try deny(data)
        let removed = DiskFolders.removeEngine(row, places, programs: { [] }, recycle: { _ in nil }, write: { _, _ in }).problem
        allow(data)
        #expect(removed == .touchedSinceTheScan(engine))
        // One in his Documents, found by the walk alone.
        let other = places.home + "\\Documents\\Unreal Projects\\New\\New.uproject"
        try file(settings, text: "\r\n")
        try file(other, text: #"{"EngineAssociation": "5.8"}"#)
        let held = withWide(other) { CreateFileW($0, DWORD(GENERIC_READ), 0, nil, DWORD(OPEN_EXISTING), 0, nil) }
        try #require(held != nil && held != INVALID_HANDLE_VALUE)
        defer { CloseHandle(held) }
        #expect(try rows(.unrealEngines).first?.use.fact == nil)
    }

    /// LM Studio's folder of one publisher cannot be listed: its models were in no list, and went with a folder of his.
    @Test func aPublisherThatCannotBeListedIsKeptOffHisFolders() throws {
        defer { clean() }
        let weights = places.home + "\\Weights", maker = weights + "\\maker", model = weights + "\\other\\model"
        try big(maker + "\\model\\w.gguf")
        try file(model + "\\readme.txt")
        try file(model + "\\parts\\x.bin")
        try file(places.home + "\\.lmstudio\\settings.json", text: #"{"downloadsFolder": "\#(weights.replacingOccurrences(of: "\\", with: "\\\\"))"}"#)
        #expect(DiskFolders.ownFolderRefusal(model, saved: [], places) == nil, "no weights: no model of LM Studio's, or this test shows nothing")
        for closed in [maker, model] {
            try deny(closed)
            let refusal = DiskFolders.ownFolderRefusal(closed, saved: [], places), problems = own(weights, [closed], places)
            allow(closed)
            #expect(refusal == .alreadyOffered && problems == [.outsideTheSafeFolders(closed)] && fm.fileExists(atPath: closed), "\(closed)")
        }
        try deny(weights)
        defer { allow(weights) }
        #expect(DiskFolders.ownFolderRefusal(weights, saved: [], places) == .alreadyOffered)
    }

    // MARK: a folder of his that is a link

    /// His folder is a junction, and the place of another section is known by where it lies: each child counts by both its names.
    @Test func aChildOfALinkedFolderCountsByWhereItLies() throws {
        defer { clean() }
        let far = places.home + "\\Far", mine = places.home + "\\L"
        try file(far + "\\AI\\blobs\\sha256-x")
        let folder = try emulator(in: avds, folder: far + "\\P.avd")
        try junction(mine, to: far)
        var p = places
        p.ollamaModels = [far + "\\AI"]
        #expect(own(mine, [mine + "\\AI", mine + "\\P.avd"], p) == [.outsideTheSafeFolders(mine + "\\AI"), running])
        #expect(fm.fileExists(atPath: far + "\\AI\\blobs\\sha256-x") && fm.fileExists(atPath: folder + "\\config.ini"))
    }
}
