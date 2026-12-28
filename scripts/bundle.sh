#!/usr/bin/env bash
# Builds dist/<name>.app: release build, Info.plist, signed with the owner's Apple Development identity and the hardened
# runtime. The version is the top "## x.y.z" line of CHANGELOG.md (one source). Run outside the Claude Code sandbox
# (codesign reads the keychain). Usage: scripts/bundle.sh [--adhoc | --sign <identity hash>]
#   --adhoc  no keychain, for a quick local look
#   --sign   that identity with Apple's secure timestamp — scripts/release.sh passes the Developer ID here, because
#            notarization rejects a signature without a timestamp
set -euo pipefail
cd "$(dirname "$0")/.."
trap 'python3 -I "$PWD/scripts/swift-leftovers.py" || true' EXIT  # whatever its end
# The identity is settled before the build, so a missing certificate stops the run in a second, not after a minute.
TIMESTAMP="--timestamp=none"   # local builds: no round trip to Apple's timestamp server
case "${1:-}" in
  --adhoc) ID="-" ;;
  --sign) ID="${2:-}"; TIMESTAMP="--timestamp"; [ -n "$ID" ] || { echo "bundle: --sign needs an identity hash"; exit 2; } ;;
  "")
    # Two "Apple Development" certificates share one name on this Mac, so the name is ambiguous: sign by hash.
    ID="$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')"
    [ -n "$ID" ] || { echo "bundle: no Apple Development identity in the keychain"; exit 1; } ;;
  *) echo "usage: scripts/bundle.sh [--adhoc | --sign <identity hash>]"; exit 2 ;;
esac
VERSION="$(grep -m1 -E '^## [0-9]+\.[0-9]+\.[0-9]+' CHANGELOG.md | awk '{print $2}')"
[ -n "$VERSION" ] || { echo "bundle: no version line in CHANGELOG.md"; exit 1; }
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 0)"
# The name and bundle ID have one source, Sources/PulseCore/ThisApp.swift (owner, 2026-11-14: "Steinra"); the binary is
# copied under that name so Activity Monitor and the Dock show it, while the SwiftPM product keeps its code name.
NAME="$(sed -n 's/.*static let name = "\(.*\)".*/\1/p' Sources/PulseCore/ThisApp.swift)"
BUNDLE_ID="$(sed -n 's/.*static let bundleID = "\(.*\)".*/\1/p' Sources/PulseCore/ThisApp.swift)"
MAKER="$(sed -n 's/.*static let maker = "\(.*\)".*/\1/p' Sources/PulseCore/ThisApp.swift)"
[ -n "$NAME" ] && [ -n "$BUNDLE_ID" ] && [ -n "$MAKER" ] || { echo "bundle: no name, bundle ID or maker in ThisApp.swift"; exit 1; }

# A failed build stops here. The output used to be filtered through `grep … || true`, which swallowed the exit code:
# a compile error printed "Build failed" and the previous build's binary was bundled, signed and reported as made
# (T39 section 11, 2026-11-20) — and release.sh would have shipped it.
# `-Osize` (T72, 2026-11-22): the binaries 0.8 MB smaller, which keeps the bundle under its budget (15 MB since 2026-12-06, 12 MB since
# 2026-11-27); Steinra's own idle cost measured the same (0.33 % CPU vs 0.31 % with -O, 60 s each). The bin path is
# asked with the same flags.
# `-internalize-at-link` (T220, 2026-12-22): the linker may drop public functions nothing here calls - Windows' rules in the app, the disk's in `steinra` -
# which Swift marks as never to be dropped: 5.56 -> 4.82 MB and 3.05 -> 1.30 MB. No official flag: an Xcode that no longer knows it stops this script
# with "unknown argument"; take it out then. Not for the widget, whose entry is macOS's own.
RELEASE=(-c release --arch arm64 -Xswiftc -Osize)
SMALL=(-Xswiftc -Xfrontend -Xswiftc -internalize-at-link)
build() {
  local out product="$1"; shift
  if ! out="$(swift build "${RELEASE[@]}" "$@" --product "$product" 2>&1)"; then
    printf '%s\n' "$out" | grep -E "error" | grep -v "Caches/org.swift" | head -20
    echo "bundle: $product did not build — nothing bundled"; exit 1
  fi
  printf '%s\n' "$out" | grep -E "warning: " | grep -v "Caches/org.swift" || true
}
build PulseWidget
build Pulse "${SMALL[@]}"
build PulseGate "${SMALL[@]}"
BIN_DIR="$(swift build "${RELEASE[@]}" "${SMALL[@]}" --show-bin-path)"
BIN="$BIN_DIR/Pulse"
GATE="$BIN_DIR/PulseGate"
WIDGET="$BIN_DIR/PulseWidget"
[ -x "$BIN" ] || { echo "bundle: build failed, no $BIN"; exit 1; }
[ -x "$GATE" ] || { echo "bundle: build failed, no $GATE"; exit 1; }
[ -x "$WIDGET" ] || { echo "bundle: build failed, no $WIDGET"; exit 1; }

APP="dist/$NAME.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$NAME"
strip "$APP/Contents/MacOS/$NAME"   # every name of its own: nothing links against it (budget: bundle < 15 MB)
# The `steinra` command agents reach the gate with (T27). In Helpers, not MacOS: "steinra" and "Steinra" are one name on
# a case-insensitive disk. ~/.local/bin/steinra links here.
mkdir -p "$APP/Contents/Helpers"
cp "$GATE" "$APP/Contents/Helpers/steinra"
strip "$APP/Contents/Helpers/steinra"
# A stripped binary's crash report gives places, not names; this build's debug symbols turn them back (CLAUDE.md "Seeing
# production"). Kept per build and never shipped: the newest five, 10 MB each; release.sh keeps a release's beside its .dmg.
BINDIR="$(dirname "$BIN")"; SYMBOLS="$PWD/dist/symbols/$VERSION-$BUILD.zip"
uuid() { dwarfdump --uuid "$1" 2>/dev/null | awk '{print $2; exit}'; }
names() { local id; id="$(uuid "$1")"; [ -n "$id" ] && [ "$id" = "$(uuid "$2")" ]; }   # these symbols are that binary's
rm -f "$SYMBOLS"
if names "$BINDIR/Pulse.dSYM" "$APP/Contents/MacOS/$NAME" && names "$BINDIR/PulseGate.dSYM" "$APP/Contents/Helpers/steinra"; then
  mkdir -p dist/symbols
  (cd "$BINDIR" && zip -qr "$SYMBOLS" Pulse.dSYM PulseGate.dSYM)
  ls -t dist/symbols/*.zip | tail -n +6 | while IFS= read -r old; do rm -f "$old"; done
else
  echo "bundle: no debug symbols of this build — a crash of it cannot be read"
fi
# The icon (owner 2026-11-27: glass, like macOS's): Resources/AppIcon.icon, written by scripts/make-icon.swift. actool
# turns it into Assets.car (macOS 26+ draws the glass from it; read through CFBundleIconName) and AppIcon.icns, plus
# flat pictures inside the .car for macOS 15–25 — 1.85 MB of the bundle, which the owner took with a 12 MB budget (15 MB since 2026-12-06).
# `--optimization space` takes 0.17 MB off. A failed compile stops the bundle: an app with no icon is not made.
if ! icon_out="$(xcrun actool Resources/AppIcon.icon --compile "$APP/Contents/Resources" --platform macosx \
    --minimum-deployment-target 15.0 --app-icon AppIcon --optimization space \
    --output-partial-info-plist "$APP/icon-info.plist" --output-format human-readable-text 2>&1)" \
    || ! [ -s "$APP/Contents/Resources/Assets.car" ] || ! [ -s "$APP/Contents/Resources/AppIcon.icns" ]; then
  printf '%s\n' "$icon_out" | grep -v "^/" | head -20
  echo "bundle: actool did not compile Resources/AppIcon.icon — nothing bundled"; exit 1
fi
rm -f "$APP/icon-info.plist"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHumanReadableCopyright</key><string>© 2026 $MAKER</string>
</dict></plist>
PLIST

# The desktop widget (T48): an extension the app carries in PlugIns. Its id must start with the app's.
APPEX="$APP/Contents/PlugIns/SteinraWidgets.appex"
mkdir -p "$APPEX/Contents/MacOS"
cp "$WIDGET" "$APPEX/Contents/MacOS/SteinraWidgets"
strip -x "$APPEX/Contents/MacOS/SteinraWidgets"
cat > "$APPEX/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID.widgets</string>
  <key>CFBundleName</key><string>SteinraWidgets</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleExecutable</key><string>SteinraWidgets</string>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSExtension</key><dict><key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string></dict>
</dict></plist>
PLIST
# Without Foundation's extension main the widget's process dies at launch and the gallery shows nothing (LESSONS
# 2026-11-21); Package.swift links it in. Checked here so a lost flag stops the build instead of an empty gallery.
nm -u "$APPEX/Contents/MacOS/SteinraWidgets" | grep -q "_NSExtensionMain" \
  || { echo "bundle: the widget is not linked with -e _NSExtensionMain — see Package.swift"; exit 1; }

# The Shortcuts actions (T48): Shortcuts reads them from Metadata.appintents, which Xcode makes after compiling and
# SwiftPM does not. Apple's own tool makes it from the constant values the compiler extracted (0.06 s on the probe).
OBJ=".build/out/Intermediates.noindex/Pulse.build/Release/Pulse-p.build/Objects-normal/arm64"
ls "$OBJ"/*.swiftconstvalues >/dev/null 2>&1 || { echo "bundle: no extracted constants in $OBJ — SwiftPM's layout changed?"; exit 1; }
CONSTS="build/bundle-constvalues.txt"; mkdir -p build
for f in "$OBJ"/*.swiftconstvalues; do echo "$PWD/$f"; done > "$CONSTS"
TOOLCHAIN="$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain"
"$TOOLCHAIN/usr/bin/appintentsmetadataprocessor" --quiet-warnings --output "$APP/Contents/Resources" \
  --toolchain-dir "$TOOLCHAIN" --module-name Pulse --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
  --xcode-version "$(xcodebuild -version | awk '/Build version/ {print $3}')" --platform-family macOS \
  --deployment-target 15.0 --target-triple arm64-apple-macos15.0 --source-file-list "$OBJ/Pulse.SwiftFileList" \
  --swift-const-vals-list "$CONSTS" >/dev/null 2>&1 \
  || { echo "bundle: appintentsmetadataprocessor failed"; exit 1; }
# Every action in Sources/Pulse/Intents.swift must be in the metadata, or Shortcuts does not list it.
python3 -I - "$APP/Contents/Resources/Metadata.appintents/extract.actionsdata" <<'PY' || exit 1
import json, sys
want = {"GetStatusIntent", "OpenPageIntent", "PauseAllIntent", "ResumeAllIntent"}
data = json.load(open(sys.argv[1]))
missing = want - set(data.get("actions", {}))
shortcuts = {s["actionIdentifier"] for s in data.get("autoShortcuts", [])}
if missing or shortcuts != want:
    sys.exit(f"bundle: Shortcuts metadata lacks {sorted(missing) or sorted(want - shortcuts)}")
PY

# The languages (T20): catalogs, each language's permission text and CFBundleLocalizations, from Resources/Strings.
# Without the catalogs every sentence would print its key, so a failure stops the build.
python3 -I scripts/strings.py bundle "$APP"

# The app group the app writes the widget's status into and the sandboxed widget reads (T48): one name, from
# WidgetStatus.appGroup. Team-prefixed, so it needs no provisioning profile; ad hoc, the widget only says "open Steinra".
GROUP="$(sed -n 's/.*static let appGroup = "\(.*\)".*/\1/p' Sources/PulseWidgetData/WidgetStatus.swift)"
case "$GROUP" in ?*.$BUNDLE_ID) ;; *) echo "bundle: the app group in WidgetStatus.swift does not end in $BUNDLE_ID"; exit 1 ;; esac
ENT="build/entitlements"; mkdir -p "$ENT"
entitlements() {  # $1 = file, $2 = "sandbox" for the widget
  { echo '<?xml version="1.0" encoding="UTF-8"?>'
    echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
    echo '<plist version="1.0"><dict>'
    [ "${2:-}" = sandbox ] && echo '  <key>com.apple.security.app-sandbox</key><true/>'
    echo "  <key>com.apple.security.application-groups</key><array><string>$GROUP</string></array>"
    echo '</dict></plist>'; } > "$1"
}
entitlements "$ENT/widget.entitlements" sandbox
entitlements "$ENT/app.entitlements"

# Nested code is signed before the app that seals it.
codesign --force --options runtime "$TIMESTAMP" --entitlements "$ENT/widget.entitlements" --sign "$ID" "$APPEX"
codesign --force --options runtime "$TIMESTAMP" --identifier "$BUNDLE_ID.steinra" --sign "$ID" "$APP/Contents/Helpers/steinra"
codesign --force --options runtime "$TIMESTAMP" --entitlements "$ENT/app.entitlements" --sign "$ID" "$APP"
codesign --verify --strict --deep "$APP"
SIGNER="$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
KB="$(du -sk "$APP" | awk '{print $1}')"; LIMIT=$((15 * 1024))
echo "bundle: $APP $VERSION ($BUILD) — $(awk -v k="$KB" 'BEGIN {printf "%.1f MB", k/1024}'), signed ${SIGNER:-ad-hoc}"
[ "$KB" -le "$LIMIT" ] || { echo "bundle: $((KB - LIMIT)) KB over its 15 MB budget (CLAUDE.md Budgets) — make it smaller before it is installed or released"; exit 1; }
