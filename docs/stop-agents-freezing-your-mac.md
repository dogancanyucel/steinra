# Stop AI agents and local models from freezing your Mac

You ask Claude Code to render a scene. In another window, Cursor starts a build. A local model is loaded for a third
job. Each one alone fits in memory; together they don't. macOS starts compressing memory, then swapping to disk, and
the whole Mac stutters or freezes — sometimes for minutes, sometimes until a restart.

No agent is doing anything wrong. Each one only sees its own work, so none of them knows that the GPU is already
busy or that memory is nearly gone. This page shows how to make them take turns with
[Steinra](../README.md), a free menu bar app.

## Why "free memory" is the wrong question

Activity Monitor's free memory is usually low on a healthy Mac, because macOS fills spare memory with cache. The
signal that matters is **memory pressure**: green is fine, yellow means macOS is compressing, red means it is
swapping and you will feel it. A heavy job should start only when its memory fits *and* pressure is normal, and a GPU
job should wait while another one already keeps the GPU busy.

## 1. Install Steinra

```bash
brew tap dogancanyucel/tap
brew trust --cask dogancanyucel/tap/steinra
brew install --cask dogancanyucel/tap/steinra
```

Recent Homebrew versions ask you to trust a tap that is not Homebrew's own (the second line); older ones have no
`brew trust` and skip it. Or download the .dmg from
[Releases](https://github.com/dogancanyucel/steinra/releases). Open it once. Its menu bar item shows used and free memory, CPU load and temperature, and turns red while memory
pressure is red.

## 2. Give your agents the gate

Claude Code:

```bash
claude mcp add --scope user steinra -- steinra mcp
```

For Claude Desktop, Cursor or another MCP client, add `"steinra": { "command": "steinra", "args": ["mcp"] }` under
`mcpServers` in its settings. The server's instructions already tell the agent to send heavy jobs through `run_job`.
To be sure, add one line to your project's `CLAUDE.md` (or the rules file your agent reads):

> Run every heavy job (renders, local AI models, builds, test suites) through Steinra's `run_job`, or as
> `steinra run --name <job> --ram <GB> [--gpu] -- <command>`.

## 3. Wrap heavy commands yourself

The same gate works from any terminal or script:

```bash
steinra run --name sdxl-batch --ram 12 --gpu -- python generate.py
steinra run --name release-build --ram 6 -- xcodebuild -scheme App archive
```

`steinra run` waits until there is room, then runs the command here, with the command's own output and exit code.
`steinra status` shows what is waiting and why ("memory", "GPU busy", "the processor is full").

Builds and test suites rarely need much memory, so it is the processor they fight over. While it is full, jobs without
`--gpu` run one after another; a job known to take under two minutes does not wait for a long one.

An agent can also set a job for later, such as a bake at night: `steinra run --at 03:00 …` (or `at` in `run_job`). It
runs once, at that time or later if the Mac is busy then. You get a notification that it was set, and My jobs lists it
with a Cancel button. Nothing asks you first; that is the point, and the notification is how you find out.

## 4. Watch and steer

**My jobs** in Steinra shows everything that is working, one card for each Claude Code chat: its renders and commands,
and its jobs waiting at the gate with their place in line. Once a job has run three times under one name, its row says
when it should end. You can pause, resume, stop, cancel a waiting job, or put jobs in a run order.

If memory pressure still turns red — a running job kept growing — Steinra eases off: the least needed job is slowed,
and paused if red lasts 30 seconds, one step at a time. The job you need most and Claude Code sessions are never
touched, and every step is undone once memory has been calm for 30 seconds. You can turn this off in Settings.

## What Steinra never does

It sends nothing it measures anywhere. By itself it goes online only for its own updates from GitHub, which you can turn
off in Settings; Homebrew goes online when you press a button on the Update apps page. It never closes or deletes anything without your click, never touches macOS's own
processes, and never asks for an administrator password on its own. The code is open: see the
[repository](https://github.com/dogancanyucel/steinra).
