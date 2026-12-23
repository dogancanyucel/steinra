import Foundation
import PulseGateKit

// `steinra.exe` — the command agents on the Windows laptop use to reach Steinra's gate (T51 part 4), the Mac's
// `steinra` (Sources/PulseGate) with Windows' own process calls. It builds as steinra-gate.exe (Windows' file names
// ignore case, and Steinra.exe is the app) and install.ps1 copies it to `~\.local\bin\steinra.exe`, a folder Claude
// Code's installer already puts on PATH.

let usage = GateText.usage
let files = GateFiles()
var arguments = Array(CommandLine.arguments.dropFirst())
guard let verb = arguments.first else { GateOutput.error(usage); exit(64) }
arguments.removeFirst()

switch verb {
case "run":
    guard let options = RunOptions(arguments) else { GateOutput.error(usage); exit(64) }
    exit(WinGateRun(files: files, options: options).run())
case "status":
    let reply = GateText.statusReply(files.state(), json: arguments.contains("--json"))
    print(reply.text)
    exit(reply.code)
case "mcp":
    GateMCP(files: files, host: windowsMCPHost(files)).serve()
    exit(0)
case "-h", "--help", "help":
    print(usage)
    exit(0)
default:
    GateOutput.error(usage)
    exit(64)
}
