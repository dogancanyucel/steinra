#!/usr/bin/env bash
# Measures the app's own cost while it runs: CPU % = CPU time used ÷ wall time over the window, memory = phys_footprint
# (what Activity Monitor shows) sampled every 5 s, peak and last. Usage: scripts/budget.sh <seconds> [label]
# Budget (CLAUDE.md): < 1 % CPU, < 60 MB steady footprint, ceiling 100 MB.
set -euo pipefail
SECS="${1:-120}"; LABEL="${2:-}"
NAME="$(sed -n 's/.*static let name = "\(.*\)".*/\1/p' "$(dirname "$0")/../Sources/PulseCore/ThisApp.swift")"   # one source for the name
PIDS="$(pgrep -x "$NAME")" || { echo "budget: $NAME is not running"; exit 1; }
# More than one copy: which one is measured is a guess, and an alternated run then measured one build as both (T145b).
[ "$(echo "$PIDS" | wc -l)" -eq 1 ] || { echo "budget: $(echo "$PIDS" | wc -l | tr -d ' ') copies of $NAME run; quit all but one:"; ps -o pid=,command= -p "$(echo $PIDS | tr ' ' ',')" | cut -c1-120; exit 1; }
PID="$PIDS"; echo "budget: pid $PID $(ps -o command= -p "$PID" | cut -c1-100)"
cpu_s() { ps -o time= -p "$PID" | awk -F'[:.]' '{ if (NF==4) print $1*3600+$2*60+$3+$4/100; else print $1*60+$2+$3/100 }'; }
fp_mb() { footprint -p "$PID" 2>/dev/null | sed -nE 's/.*Footprint: ([0-9.]+) (KB|MB|GB).*/\1 \2/p' | head -1 | awk '{v=$1; if ($2=="KB") v/=1024; if ($2=="GB") v*=1024; print v}'; }
c0=$(cpu_s); t0=$(date +%s); peak=0; last=0
while [ $(( $(date +%s) - t0 )) -lt "$SECS" ]; do
  last=$(fp_mb); peak=$(awk -v a="$peak" -v b="$last" 'BEGIN{print (b>a)?b:a}'); sleep 5
done
c1=$(cpu_s); t1=$(date +%s)
awk -v c0="$c0" -v c1="$c1" -v w=$((t1-t0)) -v peak="$peak" -v last="$last" -v label="$LABEL" -v pid="$PID" \
  'BEGIN{printf "budget %s: pid %s, %d s, CPU %.2f %% (%.2f s CPU), footprint last %.1f MB, peak %.1f MB\n", label, pid, w, (c1-c0)/w*100, c1-c0, last, peak}'
