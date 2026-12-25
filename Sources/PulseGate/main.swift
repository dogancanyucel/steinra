import Darwin
import Foundation
import PulseCore
import PulseProbes

// `steinra` — the command agents use to reach Steinra's gate (T27, owner 2026-11-16). Its output is for agents and
// terminals and is English like every developer tool's (NoStrayWordsTests lists this folder's files as not shown on
// the owner's screen). Copied into the app as Contents/Helpers/steinra; ~/.local/bin/steinra links to it. The protocol,
// the texts and the MCP server are shared with Windows' `steinra.exe` (PulseGateKit, T51 part 4); this target keeps the
// Mac's own half: posix_spawn, signals, `open -g`.

let usage = GateText.usage
let files = GateFiles()
var arguments = Array(CommandLine.arguments.dropFirst())
guard let verb = arguments.first else { GateOutput.error(usage); exit(64) }
arguments.removeFirst()

/// The Mac's half of the MCP server.
let mcpHost = GateMCPHost(
    ensureRunning: { Steinra.ensureRunning($0) }, me: Bundle.main.executablePath,
    shell: { ["/bin/zsh", "-lc", $0] },
    isFolder: { folder in
        var isDir: ObjCBool = false
        return folder.hasPrefix("/") && FileManager.default.fileExists(atPath: folder, isDirectory: &isDir) && isDir.boolValue
    },
    detach: { argv, id, folder, files in GateDetach.start(argv, id: id, folder: folder, files: files) },
    // The job's own `steinra run` passes SIGTERM on to the job, or leaves the line if it still waits.
    stop: { !ProcessControl.stopGateClients([$0.client]).isEmpty },
    // cancel_job takes a request whose client is gone out of the line, also while Steinra is closed (the laptop's
    // 4bcff9ea, ported T123).
    alive: ProcessProbe.alive,
    // A run that has not asked yet has no process to name: it reads this file while it waits and before it starts anything (T207).
    stopEarly: { (try? files.askToStop($0)) != nil },
    end: { GateOrphan.end($0, files: files) },
    physical: ProcessInfo.processInfo.physicalMemory)

switch verb {
case "run":
    guard var options = RunOptions(arguments) else { GateOutput.error(usage); exit(64) }
    // T131: a wrapped heavy-run waits for its own learnt figure; the line here is drawn on the same one.
    if let call = HeavyRunAsk.needCall(options.command, folder: FileManager.default.currentDirectoryPath),
       let gb = HeavyRunAsk.printedGB(Subprocess.run(call.tool, call.args, timeout: 10).stdout),
       let raised = HeavyRunAsk.raised(ram: options.ramGB, heavyRun: gb, physical: ProcessInfo.processInfo.physicalMemory),
       raised != options.ramGB {
        let was = options.ramGB.map { String(format: "--ram %g", $0) } ?? "no --ram"
        Steinra.say(String(format: "asks %g GB (%@ given): what heavy-run waits for, from `heavy-run.sh need`", raised, was))
        options.ramGB = raised
    }
    exit(GateRun(files: files, options: options).run())
case "status":
    let reply = GateText.statusReply(files.state(), json: arguments.contains("--json"))
    print(reply.text)
    exit(reply.code)
case "mcp":
    GateMCP(files: files, host: mcpHost).serve()
    exit(0)
case "keep-up":
    exit(KeepUp.run(arguments))
case "update-swap":
    exit(UpdateSwap.run(arguments))
case "-h", "--help", "help":
    print(usage)
    exit(0)
default:
    GateOutput.error(usage)
    exit(64)
}
