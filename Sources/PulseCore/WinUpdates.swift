import Foundation

/// One driver or firmware update Windows Update offers this PC (T94 part 1, owner 2026-11-29: an Updates page that
/// scans, finds and installs BIOS and driver updates through Windows Update; DECISIONS "T94"). Read from WUA's
/// IUpdate / IWindowsDriverUpdate by name; every field Windows may leave out is optional, never a guessed value.
public struct WinDriverUpdate: Equatable, Sendable {
    /// WUA's UpdateID (a GUID): what the elevated install is told to install.
    public var id: String
    public var title: String
    /// IWindowsDriverUpdate.DriverClass: "Firmware" for an ASUS BIOS capsule, "Net", "OtherHardware", ...
    public var driverClass: String?
    /// IWindowsDriverUpdate.DriverModel: the device the driver is for.
    public var device: String?
    /// IWindowsDriverUpdate.DriverVerDate: the driver's own date.
    public var date: Date?
    /// IUpdate.MaxDownloadSize in bytes.
    public var bytes: Int64?

    public init(id: String, title: String, driverClass: String? = nil, device: String? = nil, date: Date? = nil, bytes: Int64? = nil) {
        self.id = id
        self.title = title
        self.driverClass = driverClass
        self.device = device
        self.date = date
        self.bytes = bytes
    }

    /// A firmware capsule (the BIOS / UEFI and other device firmware): installed only on mains power with enough
    /// battery, after two confirmations, since a cut-short flash can leave the PC unable to start.
    public var isFirmware: Bool { driverClass?.caseInsensitiveCompare("Firmware") == .orderedSame }  // not words: WUA's class name
}

/// What Windows Update's answer to one install was (WUA's OperationResultCode, with its HRESULT on a failure).
public enum WinUpdateOutcome: Equatable, Sendable {
    case installed
    /// Installed, and Windows must restart to finish (IUpdateInstallationResult.RebootRequired).
    case needsRestart
    case failed(hresult: Int32)
    /// The update has terms to accept first; Steinra never accepts them for the person: Windows Update's own page does.
    case needsTerms
    /// Gone from Windows Update's offer since the page's search (installed elsewhere, or withdrawn).
    case notOffered
    /// Firmware not started: the elevated copy's own power check, right before the install, found the PC on battery,
    /// low or unknown (the page's check may be minutes old once Windows' prompt is answered).
    case powerBlocked
}

public enum WinUpdates {
    /// What the Updates page is doing, and what each of its buttons waits for. One install at a time everywhere; a
    /// search holds only the Installs that need its answer: an app's or a maker updater's Install goes through winget,
    /// so Windows Update's search never holds it (measured 2026-12-06: that search took 10 min under a full Defender
    /// scan and every app's Install stayed hidden meanwhile, though winget's list had come in).
    public struct Activity: Equatable, Sendable {
        public var searchingDrivers: Bool
        public var searchingApps: Bool
        public var installing: Bool

        public init(searchingDrivers: Bool = false, searchingApps: Bool = false, installing: Bool = false) {
            self.searchingDrivers = searchingDrivers
            self.searchingApps = searchingApps
            self.installing = installing
        }

        /// Check for updates asks both again, so it waits for everything.
        public var checkWaits: Bool { searchingDrivers || searchingApps || installing }
        /// A driver's or firmware's Install acts on Windows Update's answer.
        public var driverInstallWaits: Bool { searchingDrivers || installing }
        /// An app's or a maker updater's Install acts on winget's list.
        public var appInstallWaits: Bool { searchingApps || installing }
    }

    /// The search the page runs on its button: drivers and firmware not installed and not hidden by the person.
    public static let driverSearch = "IsInstalled=0 and Type='Driver' and IsHidden=0"  // not words: a WUA query

    /// The lowest battery charge a firmware install starts at (DECISIONS "T94": mains power and at least 30 %).
    public static let firmwareBatteryFloor = 30

    /// Why a firmware install may not start now; nil when it may. Unknown power is a refusal, never a guess.
    public enum FirmwareBlock: Equatable, Sendable {
        case onBattery, lowBattery(Int), powerUnknown
    }

    public static func firmwareBlock(pluggedIn: Bool?, battery: Int?, hasBattery: Bool?) -> FirmwareBlock? {
        guard let pluggedIn else { return .powerUnknown }
        if !pluggedIn { return .onBattery }
        if hasBattery == false { return nil }  // a desktop on mains: no battery to run down
        guard let battery else { return .powerUnknown }
        return battery < firmwareBatteryFloor ? .lowBattery(battery) : nil
    }

    /// Firmware first (it matters most and asks the most), then the newest driver; Windows' own order otherwise.
    public static func sorted(_ updates: [WinDriverUpdate]) -> [WinDriverUpdate] {
        updates.enumerated().sorted { a, b in
            if a.element.isFirmware != b.element.isFirmware { return a.element.isFirmware }
            let da = a.element.date ?? .distantPast, db = b.element.date ?? .distantPast
            return da != db ? da > db : a.offset < b.offset
        }.map(\.element)
    }

    /// A WUA UpdateID: 8-4-4-4-12 hex digits. The elevated copy installs only IDs of this shape, so its command line
    /// carries nothing else.
    public static func isUpdateID(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.count) == [8, 4, 4, 4, 12] else { return false }
        return parts.allSatisfy { $0.allSatisfy(\.isHexDigit) }
    }

    /// The elevated copy's flags: `--install-updates <id,id> --install-report <file> --report-id <id>`; the report's id
    /// ties the copy to the empty file the page made (ElevatedFiles).
    public static func installArguments(ids: [String], report: String, reportID: String) -> [String] {
        ["--install-updates", ids.joined(separator: ","), "--install-report", report, ElevatedFiles.reportIDFlag, reportID]  // not words: flags
    }

    /// The one file the elevated copy writes, in the page's `%LOCALAPPDATA%\Steinra`.
    public static let reportName = "update-install.txt"  // not words: a file's name

    /// The elevated copy's request read back from its command line; nil when any ID is not one, the list is empty, or
    /// the report path is not an absolute path to `reportName` - such a run installs nothing. The name is fixed so a
    /// prompt the owner approves never lets the copy overwrite another file as administrator.
    public static func installRequest(_ arguments: [String]) -> (ids: [String], report: String, reportID: String)? {
        func value(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        guard let list = value("--install-updates"), let report = value("--install-report"),
              let reportID = value(ElevatedFiles.reportIDFlag), ElevatedFiles.isFileID(reportID) else { return nil }
        let ids = list.split(separator: ",").map(String.init)
        guard !ids.isEmpty, ids.allSatisfy(isUpdateID) else { return nil }
        let absolute = report.count > 3 && report.dropFirst().hasPrefix(":\\") && report.first!.isLetter
        guard absolute, report.lowercased().hasSuffix("\\" + reportName), !report.contains("..") else { return nil }
        return (ids.map { $0.lowercased() }, report, reportID)
    }

    // MARK: - The elevated copy's report

    /// What the elevated copy writes for the page: one line per requested update, or one line for a step that failed
    /// before any update was tried (the search, the download).
    public enum Report: Equatable, Sendable {
        case outcomes([String: WinUpdateOutcome])
        case searchFailed(hresult: Int32?)
        case downloadFailed(hresult: Int32?)
    }

    public static func encode(_ report: Report) -> String {
        func hex(_ code: Int32?) -> String { code.map { String(UInt32(bitPattern: $0), radix: 16) } ?? "-" }
        switch report {
        case .searchFailed(let code): return "search-failed \(hex(code))\n"
        case .downloadFailed(let code): return "download-failed \(hex(code))\n"
        case .outcomes(let map):
            return map.keys.sorted().map { id in
                switch map[id]! {
                case .installed: "\(id) installed\n"
                case .needsRestart: "\(id) restart\n"
                case .needsTerms: "\(id) terms\n"
                case .notOffered: "\(id) not-offered\n"
                case .powerBlocked: "\(id) power\n"
                case .failed(let code): "\(id) failed \(hex(code))\n"
                }
            }.joined()
        }
    }

    /// The report read back; nil when the file is empty or any line is not one the copy writes (unknown, never a
    /// success).
    public static func decode(_ text: String) -> Report? {
        func code(_ word: Substring?) -> Int32?? {
            guard let word else { return nil }
            if word == "-" { return .some(nil) }
            guard let value = UInt32(word, radix: 16) else { return nil }
            return .some(Int32(bitPattern: value))
        }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.split(separator: " ") }
        guard let first = lines.first, !first.isEmpty else { return nil }
        if lines.count == 1, first.count == 2, first[0] == "search-failed" || first[0] == "download-failed" {
            guard let c = code(first[1]) else { return nil }
            return first[0] == "search-failed" ? .searchFailed(hresult: c) : .downloadFailed(hresult: c)
        }
        var map: [String: WinUpdateOutcome] = [:]
        for words in lines {
            guard words.count >= 2, isUpdateID(String(words[0])) else { return nil }
            let outcome: WinUpdateOutcome
            switch (words[1], words.count) {
            case ("installed", 2): outcome = .installed
            case ("restart", 2): outcome = .needsRestart
            case ("terms", 2): outcome = .needsTerms
            case ("not-offered", 2): outcome = .notOffered
            case ("power", 2): outcome = .powerBlocked
            case ("failed", 3):
                guard let c = code(words[2]), let value = c else { return nil }
                outcome = .failed(hresult: value)
            default: return nil
            }
            map[String(words[0])] = outcome
        }
        return .outcomes(map)
    }

    /// What one install on the page came to: the person said No to Windows' prompt, the update's own outcome, a
    /// search the elevated copy could not run, or unknown - no report, a garbled one, or one without this update -
    /// which the page never shows as a success.
    public enum Verdict: Equatable, Sendable {
        case cancelled
        case outcome(WinUpdateOutcome)
        case searchFailed(hresult: Int32?)
        case unknown
    }

    public static func verdict(for id: String, cancelled: Bool, report: Report?) -> Verdict {
        if cancelled { return .cancelled }
        switch report {
        case .outcomes(let map)?: return map[id].map { .outcome($0) } ?? .unknown
        case .searchFailed(let code)?: return .searchFailed(hresult: code)
        case .downloadFailed(let code)?: return code.map { .outcome(.failed(hresult: $0)) } ?? .unknown
        case nil: return .unknown
        }
    }

    /// WUA's per-update answer as an outcome: OperationResultCode 2 succeeded, 3 succeeded with errors (installed as
    /// far as the update goes), 4 failed, 5 aborted; anything else is a failure with its HRESULT.
    public static func outcome(resultCode: Int?, hresult: Int?, rebootRequired: Bool?) -> WinUpdateOutcome {
        switch resultCode {
        case 2, 3: rebootRequired == true ? .needsRestart : .installed
        default: .failed(hresult: Int32(truncatingIfNeeded: hresult ?? 0))
        }
    }
}
