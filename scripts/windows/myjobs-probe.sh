#!/usr/bin/env bash
# Starts one harmless command of each shape Windows My jobs must read right (T153-T158, 2026-12-18), all for ~45 s, so
# the page can be read while they run: `scripts/windows/uia-rows.ps1 -ProcessId <app pid>` after ~15 s (commands
# younger than 10 s are no rows). Run it from a Claude Code Bash tool (through bg-guard), so every row is that session's.
# Expected rows, all on the card of the chat that ran it (T229): feeder (render, python + ffmpeg's memory), wtping, PING (twice: under
# timeout and in a pipeline), napper, outer (T182: its `bash -c` worker and its own python child are inside it, no
# "worker" row); a third PING and a second napper, but no findstr row (T183: it reads a pipe); two perl
# (T189), no sleep and no tail (T306); one render, feeder (the 0.5 s ffmpeg calls are none). Light: sleeps, pings, a small
# ffmpeg null encode. Files go to a temporary folder, removed at the end.
# Usage: bash scripts/windows/myjobs-probe.sh
set -u
S="$(mktemp -d)"
trap 'rm -rf "$S"' EXIT
mkdir -p "$S/wt/.claude/worktrees/w"
cp -f /c/Windows/System32/PING.EXE "$S/wt/.claude/worktrees/w/wtping.exe"
printf 'import time; time.sleep(45)\n' > "$S/napper.py"
cat > "$S/feeder.py" <<'EOF'
import subprocess
# A script that drives ffmpeg: one render under a command (T157).
subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-re", "-f", "lavfi", "-i", "testsrc=size=640x360:rate=30",
                "-t", "45", "-f", "null", "-"])
EOF
printf 'import time; time.sleep(45)\n' > "$S/worker.py"
W="$(cygpath -m "$S")" B="$(cygpath -m "$BASH")"   # Windows paths for python; Git Bash by path, never WSL's bash.exe
cat > "$S/outer.py" <<EOF
import subprocess, sys
# T182: a command that starts another through a shell and one directly is one job.
a = subprocess.Popen(["$B", "-c", "python '$W/worker.py'"])
b = subprocess.Popen([sys.executable, "$W/worker.py"])
a.wait(); b.wait()
EOF
# T154 a project's .claude folder; T155 a wrapper; a pipeline; T156 a script's name; T157 a script's render; T158 short ffmpeg;
# T182 one job, one row.
python "$S/outer.py" &
"$S/wt/.claude/worktrees/w/wtping.exe" -n 45 127.0.0.1 > /dev/null &
timeout 50 ping -n 45 127.0.0.2 > /dev/null &
ping -n 45 127.0.0.3 | cat > /dev/null &
# T183: Windows filters fed by a pipe, from Git Bash and from cmd (Git Bash's own cat / tail / tee have no row either
# way: the bash a pipeline forks for them exits, so their parent is gone).
python "$S/napper.py" | findstr zz > /dev/null &
cmd //c "ping -n 45 127.0.0.4 | findstr zz" > /dev/null &
python "$S/napper.py" &
# T189: Git Bash's own programs, whose forked parent exits at once: its perl alone and under timeout are two perl rows.
# T306: what only waits is none, a sleep and a tail that follows a file.
/usr/bin/perl -e 'sleep 45' &
timeout 50 /usr/bin/perl -e 'sleep 45' &
: > "$S/log"
sleep 45 &
SP=$!
tail -f --pid=$SP "$S/log" > /dev/null &
python "$S/feeder.py" &
( for i in $(seq 1 40); do ffmpeg -hide_banner -loglevel error -f lavfi -i testsrc=size=64x64:rate=1 -t 0.5 -f null - ; sleep 1; done ) &
wait
echo "myjobs-probe: done"
