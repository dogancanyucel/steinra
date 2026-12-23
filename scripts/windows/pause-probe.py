"""T192 W5 probe: a job that starts a child every 0.3 s for its first 40 s, so Pause on its row, pressed in that time,
always meets children younger than the page's last read (My jobs reads every 1.5-2 s). Each child is Windows' ping
writing a line a second into its own file; after Pause, a child whose file still grows runs on while the row says
Paused. Light: ~130 pings of 4 MB each, all ended 60 s after they start. Files go to a temporary folder named on the
first line; `--count <folder>` prints how many children wrote in the last 1.5 s.

Usage: python scripts/windows/pause-probe.py  (run from a Claude Code Bash tool through bg-guard, so the row is that
       session's; press Pause between 15 and 40 s after the start)
       python scripts/windows/pause-probe.py --count <folder>
"""
import os
import subprocess
import sys
import tempfile
import time

if len(sys.argv) > 2 and sys.argv[1] == "--count":
    folder, now = sys.argv[2], time.time()
    names = [n for n in os.listdir(folder) if n.startswith("child-")]
    fresh = [n for n in names if now - os.path.getmtime(os.path.join(folder, n)) < 1.5]
    print(f"children {len(names)} writing {len(fresh)}: {' '.join(sorted(fresh))}")
    sys.exit(0)

folder = tempfile.mkdtemp(prefix="pause-probe-")
print(folder, flush=True)
children = []
start = time.time()
i = 0
while time.time() - start < 40:
    with open(os.path.join(folder, f"child-{i:03}"), "w") as out:
        children.append(subprocess.Popen(["ping", "-n", "60", "127.0.0.1"], stdout=out))
    i += 1
    time.sleep(0.3)
for c in children:
    c.wait()
