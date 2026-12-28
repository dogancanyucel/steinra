// Runs an update's swap as Steinra's own copy does, on a stand-in with a window class and a key of its own (T204).
// Started by scripts/windows/update-test.ps1: PulseUpdateTrial <update folder> <app folder> <from> <to> <bytes> <public key> <window class>
// or, against GitHub itself: PulseUpdateTrial fetch <version> <new file>, which downloads a released Setup under the app's own rules.
import Foundation
import PulseCore
import PulseWinProbes
import WinSDK

let given = Array(CommandLine.arguments.dropFirst())
if given.count == 3, given[0] == "fetch", let version = NewVersion.Number(given[1]) {
    let offer = NewVersion.Offer(version: version, system: .windows, bytes: NewVersion.maxFile), began = Date()
    let failure = WinUpdateFetch.save(offer.file, as: given[2], most: offer.bytes)
    print("fetch=\(failure.map { "\($0)" } ?? "saved") seconds=\(String(format: "%.1f", Date().timeIntervalSince(began))) metered=\(MeteredConnection.isInUse())")
    exit(failure == nil ? 0 : 1)
}
// PulseUpdateTrial check <installed version> <new file>: what a released copy of that version does up to the install, against GitHub itself and with the maker's key.
if given.count == 3, given[0] == "check" {
    guard case .success(let list) = WinUpdateFetch.data(ThisApp.releaseList, most: NewVersion.maxList) else { print("list=not read"); exit(1) }
    guard case .newer(let offer) = NewVersion.look(releases: list, system: .windows, installed: given[1]) else { print("offer=none"); exit(0) }
    guard case .success(let signature) = WinUpdateFetch.data(offer.signature, most: NewVersion.maxSignature) else { print("signature=not read"); exit(1) }
    if let failure = WinUpdateFetch.save(offer.file, as: given[2], most: offer.bytes) { print("file=\(failure)"); exit(1) }
    let holds = WinUpdateSignature.holds(offer, file: given[2], signature: signature)
    print("offer=\(offer.version) bytes=\(offer.bytes) signature=\(holds ? "holds" : "REFUSED")")
    exit(holds ? 0 : 1)
}
// PulseUpdateTrial pause <pid>: pauses a program as Steinra does and stands until it is killed, for the test that the pause ends with it (T278, `BoundPauseTests`).
if given.count == 2, given[0] == "pause", let pid = Int32(given[1]) {
    let paused = WorkProbe.pause([WorkProbe.key(pid)]).count
    FileHandle.standardOutput.write(Data("paused=\(paused)\n".utf8))
    Thread.sleep(forTimeInterval: 60)
    exit(0)
}
// PulseUpdateTrial hang <seconds> <exit code> [burn | <percent of a core>]: gives its exit code and stays, as a program does whose last thread hangs in its own exit (T341): what ExitProcess
// does first, and then nothing, or that much of a core: the notice of it takes a quarter of an hour (T343), and a whole core for that long heats what other jobs wait for.
if given.count >= 3, given[0] == "hang", let seconds = Double(given[1]), let code = Int32(given[2]) {
    typealias Terminate = @convention(c) (HANDLE?, LONG) -> LONG
    let call = "ntdll.dll".withCString(encodedAs: UTF16.self) { GetModuleHandleW($0) }.flatMap { GetProcAddress($0, "NtTerminateProcess") }
    guard let call else { exit(2) }
    let end = GetTickCount64() + ULONGLONG(seconds * 1000), busy = given.count > 3 ? min(100, max(0, Int(given[3]) ?? 100)) : 0
    let works = ULONGLONG(busy), rests = DWORD(100 - busy)
    // Without a process: every thread but this one ends, and the exit code stands.
    _ = unsafeBitCast(call, to: Terminate.self)(nil, code)
    while GetTickCount64() < end {
        let slice = GetTickCount64() + works
        while GetTickCount64() < slice {}
        if rests > 0 { Sleep(rests) }
    }
    TerminateProcess(GetCurrentProcess(), UINT(bitPattern: code))
}
guard given.count == 7, let bytes = Int(given[4]), let key = Data(base64Encoded: given[5]) else { print("usage"); exit(2) }
let swap = WinUpdateSwap(folder: given[0])
let plan = WinUpdate.Plan(from: given[2], to: given[3], bytes: bytes, app: given[1])
guard swap.write(plan), swap.plan() == plan, swap.keep(plan) == .whole else { print("not prepared"); exit(3) }
print("ready=\(plan.offer.map { swap.isReady($0, key: key) } ?? false)")
let outcome = swap.finish(plan, swap.hands(plan, key: key, strip: given[6], appears: 6000, minute: 4000, answersIn: 1000, closes: 8000, remembers: false))
swap.write(outcome)
print("outcome=\(swap.outcome()?.rawValue ?? "none")")
