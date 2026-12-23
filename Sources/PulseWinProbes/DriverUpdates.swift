// Drivers and firmware through Windows Update (T94 part 1, DECISIONS "T94"): the page's search on its button and the
// install the elevated copy of Steinra runs (`--install-updates`). Both go through Windows Update's own agent (WUA),
// reached by name as HealthReadings' local search is; the traffic is Windows Update's, never Steinra's own.
import Foundation
import PulseCore
import WinSDK

public enum DriverUpdates {
    public enum Search: Equatable, Sendable {
        case found([WinDriverUpdate], partly: Bool)
        /// WUA's HRESULT when it gave one (0x8024402C: no connection to Windows Update).
        case failed(hresult: Int32?)
    }

    /// The drivers and firmware Windows Update offers now, asked online (the button's whole point is the newest
    /// offer; ~8 s on the laptop, PLAN.md "T94"). Runs on a worker thread; COM is set up for it here.
    public static func search() -> Search {
        withCOM {
            guard let session = session() else { return .failed(hresult: nil) }
            var partly = false
            switch offered(session, partly: &partly) {
            case .failure(let failure): return .failed(hresult: failure.code)
            case .success(let updates):
                let count = updates.int("Count"), rows = (0..<(count ?? 0)).map { updates.item($0).flatMap(row) }
                return .found(WinUpdates.sorted(rows.compactMap { $0 }), partly: partly || count == nil || rows.contains { $0 == nil })
            }
        }
    }

    /// The elevated copy's install: searches again (an UpdateID is all the command line may carry), keeps only the
    /// requested ones, then downloads and installs them. Terms are never accepted for the person; firmware waits
    /// unless `firmwareBlock`, read once the search is back (the page's check may be minutes old), answers nil.
    public static func install(ids: [String], firmwareBlock: () -> WinUpdates.FirmwareBlock?) -> WinUpdates.Report {
        withCOM {
            guard let session = session() else { return .searchFailed(hresult: nil) }
            let updates: Automation
            var partly = false
            switch offered(session, partly: &partly) {
            case .failure(let failure): return .searchFailed(hresult: failure.code)
            case .success(let found): updates = found
            }
            guard let wanted = Automation("Microsoft.Update.UpdateColl") else { return .searchFailed(hresult: nil) }  // not words: a ProgID
            var outcomes: [String: WinUpdateOutcome] = [:]
            var picked: [String] = []
            let block = firmwareBlock()
            for index in 0..<(updates.int("Count") ?? 0) {
                guard let update = updates.item(index), let row = row(update), ids.contains(row.id), !picked.contains(row.id),
                      outcomes[row.id] == nil else { continue }
                if row.isFirmware && block != nil { outcomes[row.id] = .powerBlocked; continue }
                if update.bool("EulaAccepted") == false { outcomes[row.id] = .needsTerms; continue }
                guard wanted.perform("Add", object: update) else { outcomes[row.id] = .failed(hresult: wanted.lastError); continue }
                picked.append(row.id)
            }
            for id in ids where outcomes[id] == nil && !picked.contains(id) { outcomes[id] = .notOffered }
            guard !picked.isEmpty else { return .outcomes(outcomes) }

            // Download, then install only what downloaded; the per-update answers keep their place in `picked`.
            guard let downloader = session.call("CreateUpdateDownloader"), downloader.put("Updates", object: wanted) else {
                return .downloadFailed(hresult: session.lastError)
            }
            guard let downloaded = downloader.call("Download") else { return .downloadFailed(hresult: downloader.lastError) }
            guard let ready = Automation("Microsoft.Update.UpdateColl") else { return .downloadFailed(hresult: nil) }  // not words: a ProgID
            var installing: [String] = []
            for (index, id) in picked.enumerated() {
                let result = downloaded.call("GetUpdateResult", index)
                let code = result?.int("ResultCode")
                guard code == 2 || code == 3, let update = wanted.item(index), ready.perform("Add", object: update) else {
                    outcomes[id] = .failed(hresult: Int32(truncatingIfNeeded: result?.int("HResult") ?? Int(downloaded.lastError)))
                    continue
                }
                installing.append(id)
            }
            guard !installing.isEmpty else { return .outcomes(outcomes) }
            guard let installer = session.call("CreateUpdateInstaller"), installer.put("Updates", object: ready) else {
                for id in installing { outcomes[id] = .failed(hresult: session.lastError) }
                return .outcomes(outcomes)
            }
            guard let installed = installer.call("Install") else {
                for id in installing { outcomes[id] = .failed(hresult: installer.lastError) }
                return .outcomes(outcomes)
            }
            for (index, id) in installing.enumerated() {
                let result = installed.call("GetUpdateResult", index)
                outcomes[id] = WinUpdates.outcome(resultCode: result?.int("ResultCode"), hresult: result?.int("HResult"),
                                                  rebootRequired: result?.bool("RebootRequired"))
            }
            return .outcomes(outcomes)
        }
    }

    /// The power facts the firmware guard needs, read now. Unknown stays nil (ACLineStatus / BatteryFlag /
    /// BatteryLifePercent 255).
    public static func firmwareBlockNow() -> WinUpdates.FirmwareBlock? {
        var status = SYSTEM_POWER_STATUS()
        guard GetSystemPowerStatus(&status) else { return .powerUnknown }
        let pluggedIn: Bool? = switch status.ACLineStatus { case 1: true; case 0: false; default: nil }
        let hasBattery: Bool? = status.BatteryFlag == 255 ? nil : status.BatteryFlag & 128 == 0
        let battery: Int? = status.BatteryLifePercent == 255 ? nil : Int(status.BatteryLifePercent)
        return WinUpdates.firmwareBlock(pluggedIn: pluggedIn, battery: battery, hasBattery: hasBattery)
    }

    // MARK: - WUA

    private struct Failure: Error { var code: Int32? }

    /// A session named for Steinra, so Windows Update's own log says who asked.
    private static func session() -> Automation? {
        guard let session = Automation("Microsoft.Update.Session") else { return nil }  // not words: a ProgID
        _ = session.put("ClientApplicationID", text: ThisApp.name)
        return session
    }

    /// The offered drivers' collection, searched online (the searcher's default).
    /// - partly: set when Windows read some of them only.
    private static func offered(_ session: Automation, partly: inout Bool) -> Result<Automation, Failure> {
        guard let searcher = session.call("CreateUpdateSearcher") else { return .failure(Failure(code: session.lastError)) }
        guard let result = searcher.call("Search", WinUpdates.driverSearch) else { return .failure(Failure(code: searcher.lastError)) }
        // OperationResultCode: 2 succeeded, 3 succeeded with errors (some updates unread); others failed.
        guard let code = result.int("ResultCode"), code == 2 || code == 3, let updates = result.object("Updates") else {
            return .failure(Failure(code: nil))
        }
        partly = code == 3
        return .success(updates)
    }

    /// One offered update as a row; IWindowsDriverUpdate's fields are read by name on the same object.
    private static func row(_ update: Automation) -> WinDriverUpdate? {
        guard let id = update.object("Identity")?.string("UpdateID"), WinUpdates.isUpdateID(id),
              let title = update.string("Title") else { return nil }
        return WinDriverUpdate(id: id.lowercased(), title: title, driverClass: update.string("DriverClass"),
                               device: update.string("DriverModel"), date: update.date("DriverVerDate"),
                               bytes: update.wholeDecimal("MaxDownloadSize"))
    }
}
