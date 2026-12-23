import Darwin
import Foundation
import PulseCore

// The maker's own terminal tool (T204), never in a release. `make`, `backup` and `restore` are the owner's: they need his password
// manager. `sign` makes macOS ask for his login password: Allow, never Always Allow, which would let this program sign unasked.
let usage = """
usage: swift run -q PulseUpdateKey make       makes the key, once for all versions, and has its copy saved and checked
       swift run -q PulseUpdateKey backup     puts the private half on the clipboard again for the password manager
       swift run -q PulseUpdateKey restore    puts the saved copy, taken from the clipboard, into a new Mac's keychain
       swift run -q PulseUpdateKey show       prints the public half; fails unless it is the one the app names
       swift run -q PulseUpdateKey sign <file> <mac|windows> <version>   writes <file>.sig
"""

func say(_ text: String) { print(text) }
func stop(_ text: String, _ code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data(("update key: " + text + "\n").utf8))
    exit(code)
}
func ask(_ text: String) {
    say("\n" + text)
    // Closed input answers nothing: without this the question would come round for ever.
    if readLine() == nil { SecretClipboard().clear(); stop("stopped; the key is in the keychain, its copy is not checked: run `backup`") }
}
/// The three steps that need the owner himself.
func onlyInTerminal() {
    guard isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 else { stop("this step is the owner's: run it in Terminal") }
}

/// Ctrl-C or a closed window must not leave the private half on the clipboard.
let watched: [any DispatchSourceSignal] = [SIGINT, SIGTERM, SIGHUP].map { number in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
    source.setEventHandler { SecretClipboard().clear(); exit(128 + number) }
    return source
}

let key = UpdateKey(), arguments = Array(CommandLine.arguments.dropFirst())
do {
    switch (arguments.first, arguments.count) {
    case ("make", 1):
        onlyInTerminal()
        let made = try key.make()
        say("The key is made and in your login keychain, as \"\(UpdateKey.label)\".")
        watched.forEach { $0.resume() }
        UpdateKey.saveCopy(of: made, ask: ask)
        say("\nDone: the saved copy is right and the clipboard is empty.\nIts public half, which the app will hold:\n\(made.publicKey.rawRepresentation.base64EncodedString())")
    case ("backup", 1):
        onlyInTerminal()
        let kept = try key.privateHalf()
        watched.forEach { $0.resume() }
        UpdateKey.saveCopy(of: kept, ask: ask)
        say("\nDone: the saved copy is right and the clipboard is empty.")
    case ("restore", 1):
        onlyInTerminal()
        let saved = try UpdateKey.key(SecretClipboard().text ?? "")
        guard saved.publicKey.rawRepresentation == NewVersion.makersKey else { throw UpdateKey.Trouble.notTheAppsKey }
        try key.store(saved)
        SecretClipboard().clear()
        say("The key is in this Mac's login keychain and the clipboard is empty.")
    case ("show", 1):
        guard let half = try key.publicHalf() else { throw UpdateKey.Trouble.notMade }
        say(half.base64EncodedString())
        guard half == NewVersion.makersKey else { throw UpdateKey.Trouble.notTheAppsKey }
    case ("sign", 4):
        guard let system = NewVersion.System(rawValue: arguments[2]), let version = NewVersion.Number(arguments[3]) else { stop(usage, 64) }
        say("macOS asks for your login password to sign \(arguments[1]) as \(ThisApp.name) \(version) for \(system.rawValue): press Allow, not Always Allow.")
        say("signed: \(try key.sign(URL(fileURLWithPath: arguments[1]), system: system, version: version).path)")
    default:
        stop(usage, 64)
    }
} catch { stop("\(error)") }
