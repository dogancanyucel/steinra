// Runs an update's swap as Steinra's own copy does, on a stand-in with a window class and a key of its own (T204).
// Started by scripts/windows/update-test.ps1: PulseUpdateTrial <update folder> <app folder> <from> <to> <bytes> <public key> <window class>
// or, against GitHub itself: PulseUpdateTrial fetch <version> <new file>, which downloads a released Setup under the app's own rules.
import Foundation
import PulseCore
import PulseWinProbes

let given = Array(CommandLine.arguments.dropFirst())
if given.count == 3, given[0] == "fetch", let version = NewVersion.Number(given[1]) {
    let offer = NewVersion.Offer(version: version, system: .windows, bytes: NewVersion.maxFile), began = Date()
    let failure = WinUpdateFetch.save(offer.file, as: given[2], most: offer.bytes)
    print("fetch=\(failure.map { "\($0)" } ?? "saved") seconds=\(String(format: "%.1f", Date().timeIntervalSince(began))) metered=\(MeteredConnection.isInUse())")
    exit(failure == nil ? 0 : 1)
}
// PulseUpdateTrial pause <pid>: pauses a program as Steinra does and stands until it is killed, for the test that the pause ends with it (T278, `BoundPauseTests`).
if given.count == 2, given[0] == "pause", let pid = Int32(given[1]) {
    let paused = WorkProbe.pause([WorkProbe.key(pid)]).count
    FileHandle.standardOutput.write(Data("paused=\(paused)\n".utf8))
    Thread.sleep(forTimeInterval: 60)
    exit(0)
}
guard given.count == 7, let bytes = Int(given[4]), let key = Data(base64Encoded: given[5]) else { print("usage"); exit(2) }
let swap = WinUpdateSwap(folder: given[0])
let plan = WinUpdate.Plan(from: given[2], to: given[3], bytes: bytes, app: given[1])
guard swap.write(plan), swap.plan() == plan, swap.keep(plan) == .whole else { print("not prepared"); exit(3) }
print("ready=\(plan.offer.map { swap.isReady($0, key: key) } ?? false)")
let outcome = swap.finish(plan, swap.hands(plan, key: key, strip: given[6], appears: 6000, minute: 4000, answersIn: 1000, closes: 8000, remembers: false))
swap.write(outcome)
print("outcome=\(swap.outcome()?.rawValue ?? "none")")
