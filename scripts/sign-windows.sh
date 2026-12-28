#!/usr/bin/env bash
# Signs a published Windows Setup with the update key and puts the signature on its release: scripts/sign-windows.sh <version> <sha256 the laptop wrote> <bytes>
# Only on the owner's word and with him at the Mac: macOS asks his password (Allow, never Always Allow). Another file than the laptop named is not signed; what openssl does not find to hold is not published.
set -euo pipefail
cd "$(dirname "$0")/.."; v=${1:-}; want=${2:-}; bytes=${3:-}
[[ $v =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $want =~ ^[0-9a-f]{64}$ && $bytes =~ ^[0-9]+$ ]] || { echo "usage: scripts/sign-windows.sh <version> <sha256> <bytes>"; exit 2; }
repo=dogancanyucel/steinra; file="Steinra-$v-Setup.exe"; at="$PWD/build/sign-$v"; mkdir -p "$at/back"
[ -f "$at/$file" ] || gh release download "v$v" -R "$repo" -p "$file" -D "$at"
[ "$(shasum -a 256 "$at/$file" | cut -d' ' -f1)" = "$want" ] && [ "$(stat -f %z "$at/$file")" = "$bytes" ] || { echo "NOT SIGNED: another file than the laptop named, or a download cut off: look at $at/$file, delete it to fetch it again"; exit 1; }
swift build --product PulseUpdateKey 2>&1 | tail -1
.build/debug/PulseUpdateKey sign "$at/$file" windows "$v"
python3 -I scripts/verify-windows-signature.py "$at/$file" "$at/$file.sig" "$v"
gh release upload "v$v" "$at/$file.sig" -R "$repo"
gh release download "v$v" -R "$repo" -p "$file.sig" -D "$at/back" --clobber
cmp "$at/back/$file.sig" "$at/$file.sig" && echo "SIGNED AND PUBLISHED $v at $(date +%H:%M)"
