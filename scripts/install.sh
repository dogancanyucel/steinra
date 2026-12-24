#!/usr/bin/env bash
# Puts dist/Steinra.app in place of the installed Steinra, at a moment when no job runs or waits at the gate, and opens it.
#   scripts/install.sh [arguments of the opened app]     e.g. scripts/install.sh --open jobs     (outside the sandbox)
#   scripts/install.sh --fits <new.app> <installed.app>  only the question below; exit 0 or 3
#
# A copy with another signature than the installed one's is refused (exit 3). macOS ties every permission given to Steinra - Full Disk
# Access, Desktop, Documents, Downloads - to the signature of the copy that had it. A copy of the same name signed otherwise, a
# release's Developer ID instead of this Mac's Apple Development, has none of them, and the owner is asked for each again while
# System Settings still shows them as given (T294; so it was on 2026-12-13, with Homebrew's 0.1.4). OTHER_SIGNATURE=1 installs it all
# the same: only on his word.
#
# Ends with INSTALLED <build>, or NOT INSTALLED and why. TRIES: how often it looks for a quiet gate, every 3 s (3400: three hours).
set -uo pipefail

# Whether macOS lets the new copy keep what the installed one was given: it must satisfy the installed one's designated requirement.
fits() {
  local wanted
  wanted="$(codesign -d -r- "$2" 2>/dev/null | sed -n 's/^\(# \)\{0,1\}designated => //p')"
  [ -n "$wanted" ] && codesign --verify -R="$wanted" "$1" 2>/dev/null
}
if [ "${1:-}" = --fits ]; then
  [ $# -eq 3 ] || { echo "usage: scripts/install.sh --fits <new.app> <installed.app>"; exit 2; }
  if fits "$2" "$3"; then echo "the same signature: the permissions stay"; exit 0; fi
  echo "another signature: macOS would ask for every permission again"; exit 3
fi

cd "$(dirname "$0")/.."
# RUN from the line's start: an agent's shell whose own command holds that path is not Steinra.
NEW=dist/Steinra.app; APP=/Applications/Steinra.app; RUN="^$APP/Contents/MacOS/Steinra"; NEXT=/Applications/.Steinra.next
[ -d "$NEW" ] && codesign --verify --strict --deep "$NEW" || { echo "NOT INSTALLED: $NEW is missing or not whole"; exit 1; }
BUILD="$(plutil -extract CFBundleVersion raw "$NEW/Contents/Info.plist")"
if [ -d "$APP" ] && [ "${OTHER_SIGNATURE:-0}" != 1 ] && ! fits "$NEW" "$APP"; then
  echo "NOT INSTALLED: $NEW is signed by $(codesign -dvv "$NEW" 2>&1 | sed -n 's/^Authority=//p' | head -1), the installed one by $(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -1): macOS would ask for every permission again"
  exit 3
fi

quiet() { [ "$("$HOME/.local/bin/steinra" status 2>/dev/null | grep -cE '^(running|waiting): 0$')" = 2 ] || ! pgrep -f "$RUN" > /dev/null; }
# Copied before the old one quits: the agents are without a gate for the swap alone.
rm -rf "$NEXT"; ditto "$NEW" "$NEXT" && codesign --verify --strict "$NEXT" || { rm -rf "$NEXT"; echo "NOT INSTALLED: no whole copy beside $APP"; exit 1; }
trap 'rm -rf "$NEXT"' EXIT
for _ in $(seq "${TRIES:-3400}"); do
  if quiet && sleep 4 && quiet; then
    pkill -TERM -f "$RUN"
    for _ in $(seq 60); do pgrep -f "$RUN" > /dev/null || break; sleep 0.25; done
    pgrep -f "$RUN" > /dev/null && { echo "NOT INSTALLED: it does not quit"; exit 1; }
    rm -rf "$APP" && mv "$NEXT" "$APP" && open "$APP" --args "$@" || { echo "NOT INSTALLED: see $APP"; exit 1; }
    for _ in $(seq 40); do pgrep -f "$RUN" > /dev/null && break; sleep 0.25; done
    sleep 3
    pgrep -f "$RUN" > /dev/null || { echo "NOT INSTALLED: build $BUILD does not stay open"; exit 1; }
    echo "INSTALLED $BUILD at $(date +%H:%M)"
    exit 0
  fi
  sleep 3
done
echo "NOT INSTALLED: jobs all the time"
exit 2
