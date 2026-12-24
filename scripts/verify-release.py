#!/usr/bin/env python3
"""Checks a published release of the Mac app as a user gets it, without any of the app's own code: the update signature with
openssl, Gatekeeper with spctl, the app read from the mounted image.

    python3 -I scripts/verify-release.py 0.1.6            downloads that release's files from GitHub and checks them, and whether a user is
                                                          led to them: GitHub's list, the Homebrew tap, the public README
    python3 -I scripts/verify-release.py 0.1.6 --dist     the same over dist/, before anything is published

The checksums it holds the files to are the cask's and server.json's in packaging/, so both must name that version. Run it
outside a sandbox: hdiutil, spctl and the network. Exit codes: 0 all hold, 1 something does not, 2 usage.
"""
import base64
import hashlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
P256 = bytes.fromhex("3059301306072a8648ce3d020106082a8648ce3d030107034200") + b"\x04"  # what DER puts before the 64 bytes of a public key
wrong = 0


def say(ok, what):
    global wrong
    wrong += not ok
    print(("ok     " if ok else "WRONG  ") + what)


def run(*command):
    done = subprocess.run(command, capture_output=True)
    return done.returncode == 0, (done.stdout + done.stderr).decode("utf-8", "replace")


def fetch(address):
    with urllib.request.urlopen(address, timeout=30) as answer:
        return answer.read().decode("utf-8")


def text(*path):
    return open(os.path.join(ROOT, *path), encoding="utf-8").read()


def found(pattern, where):
    return re.search(pattern, where).group(1)


def der_signature(raw):
    """r and s, 32 bytes each, as the two DER integers openssl reads."""
    def integer(part):
        part = part.lstrip(b"\0") or b"\0"
        part = (b"\0" if part[0] & 0x80 else b"") + part
        return b"\x02" + bytes([len(part)]) + part
    body = integer(raw[:32]) + integer(raw[32:])
    return b"\x30" + bytes([len(body)]) + body


def check_files(folder, name, version, work):
    dmg, bundle = os.path.join(folder, f"{name}-{version}.dmg"), os.path.join(folder, f"steinra-mcp-{version}.mcpb")
    cask, entry = text("packaging", "homebrew", "steinra.rb"), json.loads(text("packaging", "mcp", "server.json"))
    content = open(dmg, "rb").read()
    digest = hashlib.sha256(content).hexdigest()
    say(found(r'version "([^"]+)"', cask) == version and found(r'sha256 "([^"]+)"', cask) == digest, f"the cask names this .dmg: {digest[:12]}, {len(content)} bytes")
    say(entry["version"] == version and entry["packages"][0]["fileSha256"] == hashlib.sha256(open(bundle, "rb").read()).hexdigest()
        and entry["packages"][0]["identifier"].endswith(f"/v{version}/{os.path.basename(bundle)}"), "server.json names this MCP bundle and its address")

    # What an installed copy asks for before it takes the file (NewVersion.Offer.statement).
    key = base64.b64decode(found(r'makersKey = Data\(base64Encoded: "([^"]+)"', text("Sources", "PulseCore", "NewVersion.swift")))
    signature = base64.b64decode(open(dmg + ".sig", "rb").read().strip())
    with open(os.path.join(work, "key.pem"), "wb") as f:
        f.write(b"-----BEGIN PUBLIC KEY-----\n" + base64.encodebytes(P256 + key) + b"-----END PUBLIC KEY-----\n")
    with open(os.path.join(work, "signature"), "wb") as f:
        f.write(der_signature(signature))
    for stated, holds in ((version, True), (version + ".1", False)):
        with open(os.path.join(work, "statement"), "w", encoding="utf-8") as f:
            f.write(f"{name} update\nmac\n{stated}\n{len(content)}\n{digest}\n")
        ok, _ = run("openssl", "dgst", "-sha256", "-verify", f"{work}/key.pem", "-signature", f"{work}/signature", f"{work}/statement")
        say(ok is holds, f"the maker's signature {'holds for' if holds else 'does not hold for another version,'} {stated}")
    return dmg, bundle


def check_app(dmg, bundle, name, version, work):
    say("source=Notarized Developer ID" in run("spctl", "-a", "-t", "open", "--context", "context:primary-signature", "-vv", dmg)[1], "Gatekeeper takes the .dmg as notarized")
    mount = os.path.join(work, "mount")
    os.mkdir(mount)
    ok, said = run("hdiutil", "attach", "-quiet", "-readonly", "-nobrowse", "-mountpoint", mount, dmg)
    say(ok, "the image mounts " + said.strip())
    if not ok:
        return
    try:
        app = os.path.join(mount, name + ".app")
        info = plistlib.load(open(f"{app}/Contents/Info.plist", "rb"))
        say(info["CFBundleShortVersionString"] == version, f"it holds version {info['CFBundleShortVersionString']}, build {info['CFBundleVersion']}")
        say("source=Notarized Developer ID" in run("spctl", "-a", "-t", "exec", "-vv", app)[1], "Gatekeeper takes the app as notarized")
        say(run("xcrun", "stapler", "validate", "-q", app)[0] and run("xcrun", "stapler", "validate", "-q", dmg)[0], "Apple's ticket is stapled to both: a first start needs no network")
        for part in ("", "/Contents/Helpers/steinra", "/Contents/PlugIns/SteinraWidgets.appex"):
            detail = run("codesign", "-dvv", app + part)[1]
            say(run("codesign", "--verify", "--strict", app + part)[0] and "runtime" in detail and "\nTimestamp=" in detail, f"signature, hardened runtime and timestamp of {part or 'the app'}")
        say(os.readlink(f"{mount}/Applications") == "/Applications" and os.path.getsize(f"{mount}/.DS_Store") > 0, "Applications link and window layout")
        homes, control = 0, 0
        for folder, _, files in os.walk(app):
            for file in files:
                data = open(os.path.join(folder, file), "rb").read()
                homes, control = homes + len(re.findall(rb"/Users/(?!Shared/)[A-Za-z]", data)), control + data.count(name.encode())
        say(homes == 0 and control > 0, f"home folders of the maker in it: {homes} (its own name: {control})")
        with zipfile.ZipFile(bundle) as z:
            same = z.read("server/steinra") == open(f"{app}/Contents/Helpers/steinra", "rb").read()
            say(same and json.loads(z.read("manifest.json"))["version"] == version, "the MCP bundle holds this app's own command")
    finally:
        run("hdiutil", "detach", "-quiet", mount)


def check_ways(name, version):
    """What leads a user to it: the files alone all held for a release still marked as a trial, or with the tap left behind."""
    listed = [r for r in json.loads(fetch("https://api.github.com/repos/dogancanyucel/steinra/releases?per_page=10")) if r["tag_name"] == f"v{version}"]
    say(len(listed) == 1 and not listed[0]["draft"] and not listed[0]["prerelease"], "an installed copy is offered it: GitHub lists it, neither a draft nor a trial")
    say(fetch("https://raw.githubusercontent.com/dogancanyucel/homebrew-tap/main/Casks/steinra.rb") == text("packaging", "homebrew", "steinra.rb"), "the Homebrew tap holds this cask")
    say(f"/v{version}/{name}-{version}.dmg" in fetch("https://raw.githubusercontent.com/dogancanyucel/steinra/main/README.md"), "the public README downloads it")


def main(arguments):
    if arguments[1:] not in ([], ["--dist"]) or not re.fullmatch(r"\d+\.\d+\.\d+", (arguments or [""])[0]):
        print(__doc__, file=sys.stderr)
        return 2
    version, this = arguments[0], text("Sources", "PulseCore", "ThisApp.swift")
    name = found(r'static let name = "([^"]+)"', this)
    work = tempfile.mkdtemp(prefix="verify-release-")
    try:
        folder = os.path.join(ROOT, "dist")
        if arguments[1:] == []:
            folder = work
            for file in (f"{name}-{version}.dmg", f"{name}-{version}.dmg.sig", f"steinra-mcp-{version}.mcpb"):
                try:
                    urllib.request.urlretrieve(f"https://github.com/dogancanyucel/steinra/releases/download/v{version}/{file}", os.path.join(work, file))
                except OSError as error:
                    say(False, f"{file} could not be downloaded: {error}")
                    return 1
        dmg, bundle = check_files(folder, name, version, work)
        check_app(dmg, bundle, name, version, work)
        if folder == work:
            check_ways(name, version)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print("all hold" if wrong == 0 else f"{wrong} do not hold")
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
