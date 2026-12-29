# Steinra

A monitor for Apple Silicon Macs (in the menu bar) and Windows 11 PCs (in a top bar) that keeps heavy jobs — renders,
local AI models, big builds started by you or by AI agents like Claude Code and Cursor — from freezing your computer.

Agents ask Steinra before they start a heavy job. Steinra starts each job in the order asked, when the memory and
the GPU have room, and eases off the least needed one when memory pressure turns red. What it measures never leaves
your computer: by itself it goes online for one thing, its own updates from GitHub (with a switch), and it
never closes or deletes anything without your click.

![My jobs on a Mac: an agent's render waits at the gate for memory while another agent's job runs](docs/images/steinra-myjobs-mac.png)

Free and open source (GPL-3.0). Made by Doğancan Yücel at Stonefold Studio. Web page:
[stonefoldstudio.com/steinra](https://stonefoldstudio.com/steinra/) · [dogancanyucel.com](https://dogancanyucel.com).

You may use, share and change Steinra. A changed copy you give to others must carry the same license and its source code.

## Install

Every version, with its notes: [Releases](https://github.com/dogancanyucel/steinra/releases).

### <img src="docs/images/os-macos.svg" alt="macOS" height="22"> Mac

Download [Steinra-0.1.12.dmg](https://github.com/dogancanyucel/steinra/releases/download/v0.1.12/Steinra-0.1.12.dmg), open it, and drag Steinra to
Applications. The app is signed with a Developer ID and notarized by Apple.

Or with [Homebrew](https://brew.sh):

```bash
brew tap dogancanyucel/tap
brew trust --cask dogancanyucel/tap/steinra
brew install --cask dogancanyucel/tap/steinra
```

Recent Homebrew versions load a cask from a tap that is not Homebrew's own only after you trust it, which is the
second line; older versions have no `brew trust` and do not need it. Steinra updates itself; `brew upgrade` can update it too.

Needs macOS 15 (Sequoia) or later on Apple Silicon.

**Updates.** From version 0.1.6 on, Steinra on the Mac updates itself: once a day it asks GitHub for a newer version,
downloads it, checks the maker's signature, and installs it when no job runs and no window of Steinra is open. The
version before it is kept until the new one has run for a minute, and comes back if it does not. Settings shows what was
found and has the switch. A copy kept in the Desktop, Documents or Downloads folder is only told about. A copy older than 0.1.6 needs one last download by hand. Steinra on Windows does the same from
version 0.1.8 on; an older copy needs one last download by hand.

### <img src="docs/images/os-windows.svg" alt="Windows 11" height="22"> Windows 11

Download [Steinra-0.1.11-Setup.exe](https://github.com/dogancanyucel/steinra/releases/download/v0.1.11/Steinra-0.1.11-Setup.exe) and run it.
It installs for your user only, with no administrator password, and puts the `steinra` command on your PATH. The
installer is not code-signed yet, so SmartScreen may say "Windows protected your PC": choose More info, then Run anyway.

Or from PowerShell:

```powershell
$url = (Invoke-RestMethod https://api.github.com/repos/dogancanyucel/steinra/releases/latest).assets.browser_download_url | Where-Object { $_ -like '*-Setup.exe' }
Invoke-WebRequest $url -OutFile "$env:TEMP\Steinra-Setup.exe"
Start-Process "$env:TEMP\Steinra-Setup.exe"
```

Needs a 64-bit Windows 11 PC.

## <img src="docs/images/os-macos.svg" alt="macOS" height="22"> What it does

- **Menu bar:** used and free memory, CPU load and the hottest chip temperature, in two small rows. The label turns
  red while memory pressure is red, the disk is almost full, or a job runs over its budget. A click opens a small
  preview.
- **My jobs:** what the Mac is working on right now, one card for each Claude Code chat: its renders, its commands, its
  jobs waiting their turn, and what they use in all. A job that has run once before says when it should end. Pause,
  Resume and Stop, a run order you can set, and one project you can put first.
- **The gate:** agents queue heavy jobs with `steinra run` or the MCP server (below).
- **Free up memory:** every app and helper, biggest first, with a Quit you confirm.
- **Clean up disk:** caches and build leftovers that can be rebuilt (Xcode, package managers, browsers), moved to
  the Trash after you tick them.
- **Health check:** free space, the disk's S.M.A.R.T. status, battery health, the last Time Machine backup, updates
  waiting, login items — each with a button to the place macOS fixes it.
- **History and a weekly report:** memory, CPU, swap and temperature over time, and numbered ideas to act on.
- **Background items, Open at login, Uninstall apps:** see what starts by itself, and remove an app with its pieces.
- **Update apps:** the apps and command-line tools Homebrew can update, each updated after your confirmation.
- **Gamer mode:** one press holds every agent's new heavy job while you play, and lists what you may pause or quit.
- **106 languages.**

## <img src="docs/images/os-windows.svg" alt="Windows 11" height="22"> On Windows 11

![My jobs on Windows 11, the same jobs as on the Mac](docs/images/steinra-myjobs-win.png)

The same Swift code runs on Windows. A thin bar at the top of the screen stands in for the menu bar (windows open
below it), and a click opens its panel. My jobs, the gate (`steinra run`, the MCP server), Free up memory, Clean up
disk, Gamer mode, Crashes and the history work as on the Mac; Update drivers & apps lists what Windows Update and
winget can update, each installed after your confirmation. On ASUS laptops Steinra also sets the performance and GPU
modes and the battery charge limit.

## The gate: let agents wait their turn

A heavy job asks first and starts only when there is room:

```bash
steinra run --name blender-shot-12 --ram 8 --gpu -- blender -b scene.blend -a
steinra status
```

`--ram` is the most memory the job takes in GB (default 4); `--gpu` means it keeps the GPU busy. The command's output
and exit code are its own. Exit code 75 means Steinra is not running.

While the processor is full, jobs without `--gpu` take turns: builds and test suites run one after another instead of
all at once. A job that has taken under two minutes in its last runs does not wait for a long one, and no job waits
longer than half an hour for the processor. The command also works from the sandbox Claude Code runs an agent's
commands in.

A job can also be set for later. It runs once, at that time or as soon after it as the GPU and RAM allow:

```bash
steinra run --name nightly-bake --ram 10 --gpu --at 03:00 -- blender -b scene.blend -a
```

`--at` takes `HH:MM` (the next such time), `YYYY-MM-DDTHH:MM` in local time, or ISO 8601 with a zone, up to 7 days
ahead. The command returns at once with the job's id and log file. Steinra sends a notification that the job was
set, and lists it in My jobs, where you can cancel it. The job survives quitting Steinra but not restarting the computer.
MCP's `run_job` takes the same time as `at`.

The Homebrew install puts `steinra` on your PATH. With the .dmg, link it yourself:

```bash
mkdir -p ~/.local/bin && ln -sf /Applications/Steinra.app/Contents/Helpers/steinra ~/.local/bin/steinra
```

### MCP server

`steinra mcp` is an MCP server (stdio) with four tools: `gpu_status`, `run_job`, `job_status` and `cancel_job`. Its
instructions tell the agent to run every heavy GPU or memory job through `run_job`.

Claude Code:

```bash
claude mcp add --scope user steinra -- steinra mcp
```

Claude Desktop, Cursor and other clients — add this to the client's MCP settings (use the full path if `steinra` is
not on the client's PATH):

```json
{
  "mcpServers": {
    "steinra": { "command": "steinra", "args": ["mcp"] }
  }
}
```

More: [Stop AI agents and local models from freezing your Mac](docs/stop-agents-freezing-your-mac.md).

## Privacy and safety

- **By itself it goes online for its own updates and nothing else.** Once a day it asks GitHub for the list of its
  releases and downloads a newer one. GitHub sees your internet address, as with any download. No version, language or
  identifier goes with the request, and Settings turns it off. A file is installed only with the signature of the maker's
  own key, which is not kept on GitHub. One source file on each system may use the network, and a test fails the build if
  any other reaches for it.
- When you press a button on the update pages, Homebrew (Update apps, on the Mac) or Windows Update and winget (Update
  drivers & apps, on Windows) go online. There is no account, no analytics and no crash reporter.
- What it records stays on your computer — on the Mac in `~/Library/Application Support/com.dogancanyucel.steinra/`,
  on Windows in your user's application data folder: per-minute history (35 days), alerts, disk scans, weekly
  reports, and for each job started with `steinra run` its name and folder, how long it took, how it ended and the most
  memory it held, on Windows the graphics card's own memory too.
- To put your jobs on the card of the right Claude Code chat, it reads the small file Claude Code keeps for each running
  chat (its name and whether it works) and the dates of the chats' transcripts, never what was said in them.
- **Nothing is closed or deleted without your click.** Force quit asks twice. Deleted files go to the Trash (the Recycle Bin on
  Windows). What cannot go there — a simulator, an Android emulator, a local snapshot, the Trash's own contents — is deleted
  for good, and only after a second question. On the Mac, macOS's own processes are never touched. Steinra never asks for an
  administrator password on its own.
- It is not App Sandboxed: a sandboxed app sees none of the other processes, so it could not show or manage them.

## Build from source

```bash
swift build
swift test
scripts/bundle.sh --adhoc   # dist/Steinra.app, signed ad hoc for your own Mac
```

On Windows, with the Swift toolchain installed: `scripts\windows\build.ps1`, then `scripts\windows\test.ps1`.

See [CONTRIBUTING.md](CONTRIBUTING.md) for the layout and how to add or fix a language.

## License

[GNU General Public License v3.0 only](LICENSE) (GPL-3.0-only) © 2026 Doğancan Yücel (Stonefold Studio) — [stonefoldstudio.com](https://stonefoldstudio.com) ·
[dogancanyucel.com](https://dogancanyucel.com).

You may use, share and change Steinra. A changed copy you give to others must carry the same license and its source
code.
