#!/usr/bin/env bash
# Builds the public download dist/<name>-<version>.dmg: the app signed with Developer ID + hardened runtime + secure
# timestamp, notarized by Apple and stapled, inside a .dmg that is signed, notarized and stapled too (owner, 2026-11-14,
# T8: "direct, notarized"). Both are stapled so the first launch passes Gatekeeper with no network.
# Run outside the Claude Code sandbox (keychain; Apple's notary and timestamp services). This script talks to Apple;
# the app itself never does (NoNetworkTests).
# Needs, once, from the owner (TASKS T22): a "Developer ID Application" certificate in the keychain and
#   xcrun notarytool store-credentials steinra-notary   (Apple ID + an app-specific password + team ID)
#   swift run -q PulseUpdateKey make                    (the key installed copies take updates by, T204)
# Usage: scripts/release.sh             the real release, from a committed tree
#        scripts/release.sh --dry-run   the same steps signed with Apple Development and not notarized, to check the
#                                       .dmg before the certificate exists; its file says -unnotarized: never share it
# A real release also signs the .dmg for installed copies (<file>.sig, uploaded beside it: without it nobody is updated);
# macOS asks the owner for his password there. It also packs dist/steinra-mcp-<version>.mcpb, and writes the version and checksums into
# packaging/homebrew/steinra.rb and packaging/mcp/server.json (scripts/public.py cask-set, registry-set).
# Exit codes: 2 usage or dirty tree, 3 no signing identity, 4 notary profile missing, 5 Apple rejected, 6 check failed,
# 7 no update key, or the .dmg not signed with it.
set -euo pipefail
cd "$(dirname "$0")/.."
PROFILE="${NOTARY_PROFILE:-steinra-notary}"
case "${1:-}" in
  "") DRY=0 ;;
  --dry-run) DRY=1 ;;
  *) echo "usage: scripts/release.sh [--dry-run]"; exit 2 ;;
esac
say() { echo "release: $*"; }
fail() { local code=$1; shift; echo "release: $*" >&2; exit "$code"; }

# The name has one source, Sources/PulseCore/ThisApp.swift (the same line bundle.sh reads; ThisAppTests pins it).
NAME="$(sed -n 's/.*static let name = "\(.*\)".*/\1/p' Sources/PulseCore/ThisApp.swift)"
[ -n "$NAME" ] || fail 2 "no name in ThisApp.swift"

# A release is rebuilt from a commit: the build number is the commit count, so uncommitted code would ship under a
# number that names other code. Untracked files count too: SwiftPM compiles every file in Sources/, and
# `git diff HEAD` alone let a new, never-committed source file into the release (T39 section 11, 2026-11-20).
if [ "$DRY" = 0 ] && [ -n "$(git status --porcelain)" ]; then fail 2 "uncommitted or untracked files — commit or remove them first"; fi

# Every check that needs no build runs first, so a missing certificate or profile costs seconds, not a build.
if [ "$DRY" = 1 ]; then KIND="Apple Development"; else KIND="Developer ID Application"; fi
ID="$(security find-identity -v -p codesigning | awk -v k="$KIND" 'index($0, "\"" k ":") {print $2; exit}')"
if [ -z "$ID" ]; then
  [ "$DRY" = 0 ] && fail 3 "no \"$KIND\" certificate in the keychain — the owner creates it (TASKS T22: Xcode → Settings → Accounts → Manage Certificates → +)"
  fail 3 "no \"$KIND\" certificate in the keychain"
fi
if [ "$DRY" = 0 ]; then
  xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 \
    || fail 4 "notary profile \"$PROFILE\" missing or refused — the owner runs: xcrun notarytool store-credentials $PROFILE (TASKS T22)"
  swift run -q PulseUpdateKey show >/dev/null || fail 7 "installed copies could not take this version (scripts/update-key)"
fi
say "signing as $(security find-identity -v -p codesigning | awk -v id="$ID" '$2 == id {sub(/^[^"]*"/, ""); sub(/"$/, ""); print; exit}')"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/release.XXXXXX")"
MNT="$WORK/mnt"
cleanup() { [ -d "$MNT" ] && hdiutil detach -quiet "$MNT" 2>/dev/null || true; rm -rf "$WORK"; }
trap cleanup EXIT

# notarize <file>: submits, waits, and on anything but Accepted prints Apple's log (it names the offending file).
notarize() {
  local file=$1 out sid status
  say "notarizing $(basename "$file") (usually 1–5 min)…"
  out="$(xcrun notarytool submit "$file" --keychain-profile "$PROFILE" --wait --output-format json)" \
    || fail 5 "notarytool submit failed: $out"
  sid="$(printf '%s' "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("id",""))')"
  status="$(printf '%s' "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("status",""))')"
  if [ "$status" != "Accepted" ]; then
    [ -n "$sid" ] && xcrun notarytool log "$sid" --keychain-profile "$PROFILE" >&2 || true
    fail 5 "Apple answered \"$status\" for $(basename "$file") (submission $sid)"
  fi
  say "accepted ($sid)"
}

# 1. The app: built and signed in one place (bundle.sh), here with this identity and a secure timestamp.
scripts/bundle.sh --sign "$ID"
APP="dist/$NAME.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
codesign --verify --strict --deep "$APP" || fail 6 "the app's signature does not verify"
SIG="$(codesign -dvv "$APP" 2>&1)"
grep -q 'flags=.*runtime' <<<"$SIG" || fail 6 "the app is not signed with the hardened runtime"
grep -q '^Timestamp=' <<<"$SIG" || fail 6 "the app's signature has no secure timestamp"
if [ "$DRY" = 0 ]; then
  ditto -c -k --keepParent "$APP" "$WORK/$NAME.zip"   # notarytool takes a zip, dmg or pkg, not a bare .app
  notarize "$WORK/$NAME.zip"
  xcrun stapler staple -q "$APP" && xcrun stapler validate -q "$APP" || fail 6 "stapling the app failed"
fi

# 2. The .dmg: the app beside an Applications link on a background with an arrow between them (T61), compressed,
# signed. Finder lays the window out and keeps it in the volume's .DS_Store, so the image is made writable, laid out
# by Finder, then compressed. The numbers match scripts/make-dmg-background.swift: a 600 × 400 window, 128 pt icons
# centred at (160, 190) and (440, 190). Finder needs this terminal's permission to be scripted (asked once by macOS:
# Privacy & Security › Automation); without it the release stops here rather than ship a window with no arrow.
if [ "$DRY" = 1 ]; then DMG="dist/$NAME-$VERSION-unnotarized.dmg"; else DMG="dist/$NAME-$VERSION.dmg"; fi
mkdir -p "$WORK/stage/.background"
ditto "$APP" "$WORK/stage/$NAME.app"
ln -s /Applications "$WORK/stage/Applications"
cp Resources/dmg-background.tiff "$WORK/stage/.background/background.tiff"
rm -f "$DMG"
hdiutil create -quiet -volname "$NAME" -srcfolder "$WORK/stage" -fs HFS+ -format UDRW -ov "$WORK/rw.dmg"
# Mounted where Finder can see it (no -nobrowse); a volume of the same name already mounted would take the path.
[ -e "/Volumes/$NAME" ] && fail 6 "/Volumes/$NAME is already mounted — eject it first"
hdiutil attach -quiet -readwrite -noverify -noautoopen "$WORK/rw.dmg"
LAYOUT_OK=1
osascript - "$NAME" <<'APPLESCRIPT' || LAYOUT_OK=0
on run argv
  set volName to item 1 of argv
  tell application "Finder"
    -- Finder learns of a disk a moment after hdiutil attached it: asked at once it said "no such disk" three times of three, 0.4 s later it knew it.
    repeat 150 times
      if exists disk volName then exit repeat
      delay 0.2
    end repeat
    tell disk volName
      open
      set current view of container window to icon view
      set toolbar visible of container window to false
      set statusbar visible of container window to false
      set the bounds of container window to {200, 120, 800, 548}
      set opts to the icon view options of container window
      set arrangement of opts to not arranged
      set icon size of opts to 128
      set text size of opts to 13
      set background picture of opts to file ".background:background.tiff"
      set position of item (volName & ".app") of container window to {160, 190}
      set position of item "Applications" of container window to {440, 190}
      update without registering applications
      delay 1
      close
    end tell
  end tell
end run
APPLESCRIPT
sync
hdiutil detach -quiet "/Volumes/$NAME" || { sleep 2; hdiutil detach -force -quiet "/Volumes/$NAME"; }
[ "$LAYOUT_OK" = 1 ] || fail 6 "Finder could not lay out the .dmg window; its answer stands above (-1743: allow this terminal to control Finder in System Settings › Privacy & Security › Automation, and run again)"
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG"
codesign --force --timestamp --sign "$ID" "$DMG"
if [ "$DRY" = 0 ]; then
  notarize "$DMG"
  xcrun stapler staple -q "$DMG" && xcrun stapler validate -q "$DMG" || fail 6 "stapling the .dmg failed"
fi

# 3. Checks on what a user downloads, not on what was built: the image verifies, mounts, holds the signed app and the
# link, and Gatekeeper accepts both as notarized.
hdiutil verify -quiet "$DMG" || fail 6 "hdiutil verify failed"
mkdir -p "$MNT"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$MNT" "$DMG"
[ -d "$MNT/$NAME.app" ] || fail 6 "the .dmg has no $NAME.app"
[ "$(readlink "$MNT/Applications")" = "/Applications" ] || fail 6 "the .dmg has no Applications link"
[ -f "$MNT/.background/background.tiff" ] && [ -f "$MNT/.DS_Store" ] || fail 6 "the .dmg has no background or no window layout"
codesign --verify --strict --deep "$MNT/$NAME.app" || fail 6 "the app inside the .dmg does not verify"
if [ "$DRY" = 0 ]; then
  spctl -a -t exec -vv "$MNT/$NAME.app" 2>&1 | grep -q 'source=Notarized Developer ID' \
    || fail 6 "Gatekeeper does not accept the app as notarized: $(spctl -a -t exec -vv "$MNT/$NAME.app" 2>&1)"
  spctl -a -t open --context context:primary-signature -vv "$DMG" 2>&1 | grep -q 'source=Notarized Developer ID' \
    || fail 6 "Gatekeeper does not accept the .dmg as notarized: $(spctl -a -t open --context context:primary-signature -vv "$DMG" 2>&1)"
else
  say "Gatekeeper on the app: $(spctl -a -t exec -vv "$MNT/$NAME.app" 2>&1 | head -1) (expected rejected: not notarized)"
fi
hdiutil detach -quiet "$MNT"
# Last, when nothing changes the file any more: the signature installed copies ask for.
if [ "$DRY" = 0 ]; then swift run -q PulseUpdateKey sign "$DMG" mac "$VERSION" || fail 7 "the .dmg is not signed for installed copies"; fi

# What names this release's functions in a crash report a user sends (bundle.sh keeps only the newest builds').
SYMBOLS="dist/symbols/$VERSION-$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist").zip"
[ -f "$SYMBOLS" ] || fail 6 "no debug symbols of this build ($SYMBOLS)"
cp "$SYMBOLS" "${DMG%.dmg}-symbols.zip"

SHA="$(shasum -a 256 "$DMG" | awk '{print $1}')"
say "$DMG — $(du -k "$DMG" | awk '{printf "%.1f MB", $1/1024}'), sha256 $SHA"
# 4. The MCP registry's bundle: the same signed `steinra` command, so the registry entry and the app are one release.
read -r MCPB_SHA MCPB < <(python3 -I scripts/public.py mcpb "$APP" dist) || fail 6 "could not pack the MCP bundle"
[[ "$MCPB_SHA" =~ ^[0-9a-f]{64}$ ]] && [ -f "$MCPB" ] || fail 6 "the MCP bundle's checksum or path was not read: $MCPB_SHA $MCPB"
if [ "$DRY" = 1 ]; then mv "$MCPB" "${MCPB%.mcpb}-unnotarized.mcpb"; MCPB="${MCPB%.mcpb}-unnotarized.mcpb"; fi
say "$MCPB — sha256 $MCPB_SHA"
# 5. The Homebrew cask and server.json name these files, so `brew upgrade` and the registry never lag a release.
if [ "$DRY" = 1 ]; then
  say "dry run: signed with Apple Development and NOT notarized — for checking only, never share it"
  say "dry run: the cask and server.json are left as they are (a real release writes $VERSION and the checksums)"
else
  python3 -I scripts/public.py cask-set "$VERSION" "$SHA" || fail 6 "could not write the Homebrew cask"
  python3 -I scripts/public.py registry-set "$VERSION" "$MCPB_SHA" || fail 6 "could not write server.json"
  say "next: commit packaging/; publishing (export, tap, GitHub release with $(basename "$DMG").sig beside the .dmg, registry) waits for the owner's word"
fi
exit 0
