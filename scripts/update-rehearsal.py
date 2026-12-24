#!/usr/bin/env python3
"""A live rehearsal of a self-update (T204), beside the owner's Steinra and without touching it.

    python3 -I scripts/update-rehearsal.py [--full] [--keep] [--build] [--developer-id] [case ...]

It builds the working tree once as another app (its own identifier, data folder, signature key and release address), puts version 9.0.1 in a
folder of its own, offers it 9.0.2 from a server on 127.0.0.1, and looks at what stands in the folder afterwards:

    good      the new version is in place and runs, the old copy is gone
    dies      the new version ends at once: the old one is back, and the new one is not tried again
    crashes   the new version starts, writes that it is the new one, and is killed: the same
    hangs     the new version runs and does nothing: the same
    key       signed with another key: not taken
    changed   one byte of the file changed: not taken
    cut       the download breaks off: not taken
    older     only an older version is offered: nothing happens
    window    its window is open: the new version waits, and comes in place once Install now is pressed
    nospace   the disk does not hold a second copy: Install now leaves the old one whole and running, nothing beside it, and the page says why
    mute      its helper does not get to work: Install now leaves the old one open, and the page says that it could not be installed

Pictures of the page in the last three are kept (build/update-rehearsal/<name>-<lane>.png).

The cases run beside each other in lanes (LANES), about a minute after the build instead of three and a half: a lane is a copy of the build with a
name, a place, a data folder and an address of its own. They stand in the Mac's temporary folder: here, under the Desktop, macOS asked the owner
about each of them, and the helpers waited for his answers (2026-12-23).

Only constants change against the product (PATCHES; each must be found once, so a changed line stops the rehearsal instead of passing
it, and the suite asks `--check`, which looks at that alone): the waits before an install are 5 s, and without --full the new copy's trial is 15 s instead of 60. Run it outside the sandbox
(codesign, open), with nobody at the Mac: a Steinra more for each lane stands in the menu bar meanwhile, and `window`, `nospace` and `mute` come to the front.
--build only builds, for a run once he is away; --keep leaves the build for the next run.
--developer-id signs both versions as a release is signed, with the Developer ID certificate and Apple's secure timestamp (each copy asks its server), and the product's
own question who signed the file stays as it is; only the notarization, which Apple gives to real releases alone, is still not asked for.
Python: it only starts other programs and looks at files.
"""
import base64, hashlib, http.server, json, os, plistlib, shutil, signal, subprocess, sys, tempfile, threading, time

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORK = os.path.join(REPO, "build", "update-rehearsal")
SRC = os.path.join(WORK, "src")
PLACES = os.path.join(os.path.realpath(tempfile.gettempdir()), "steinra-update-rehearsal")
OLD, NEW = "9.0.1", "9.0.2"
# None takes longer than `hangs` alone.
LANES = [["hangs"], ["good", "key"], ["crashes", "cut", "older"], ["window", "changed"], ["dies", "nospace"], ["mute"]]
CASES = [case for lane in LANES for case in lane]
# What stands in the offered copy in place of Steinra, for the cases whose new version is broken.
WAITS = "#include <unistd.h>\nint main(void) { for (;;) pause(); }"
BROKEN = {"dies": "int main(void) { return 3; }", "hangs": WAITS}
PRESSED = ["window", "nospace", "mute"]


def run(*words, check=True, **more):
    r = subprocess.run(words, capture_output=True, text=True, **more)
    if check and r.returncode != 0:
        sys.exit(f"rehearsal: {words[0]} {' '.join(words[1:4])}… failed ({r.returncode})\n{(r.stdout + r.stderr)[-1500:]}")
    return r.stdout


def constant(path, name):
    text = open(os.path.join(REPO, path), encoding="utf-8").read()
    return text.split(f'static let {name} = "', 1)[1].split('"', 1)[0]


BUNDLE = constant("Sources/PulseCore/ThisApp.swift", "bundleID")
# The build's own name and address. Each lane's end in its number (`Lane.own`), so both stay as long as they are.
TEST, PORT = BUNDLE + ".updatetest0", 48210


def patches(public, full, released=False):
    here = f"http://127.0.0.1:{PORT}"
    releases = constant("Sources/PulseCore/ThisApp.swift", "releases")
    listing = constant("Sources/PulseCore/ThisApp.swift", "releaseList")
    out = [
        ("Sources/PulseCore/ThisApp.swift", f'let bundleID = "{BUNDLE}"', f'let bundleID = "{TEST}"'),
        ("Sources/PulseCore/ThisApp.swift", f'let releases = "{releases}"', f'let releases = "{here}/releases"'),
        ("Sources/PulseCore/ThisApp.swift", f'let releaseList = "{listing}"', f'let releaseList = "{here}/list"'),
        ("Sources/PulseWidgetData/WidgetStatus.swift", f".{BUNDLE}\"", f".{TEST}\""),
        ("Sources/PulseCore/NewVersion.swift", 'guard url.scheme?.lowercased() == "https",', f'if url.absoluteString.hasPrefix("{here}/") {{ return true }}\n        guard url.scheme?.lowercased() == "https",'),
        ("Sources/PulseProbes/UpdateInstall.swift", 'requirement("notarized")', 'requirement("anchor apple generic")'),
        ("Sources/PulseCore/SelfUpdate.swift", "static let quiet: TimeInterval = 60", "static let quiet: TimeInterval = 5"),
        ("Sources/PulseCore/SelfUpdate.swift", "static let afterStart: TimeInterval = 300", "static let afterStart: TimeInterval = 5"),
        # Nothing of the owner's is read or asked: no notification question, no render's folder on his Desktop, no other project of his.
        ("Sources/PulseCore/FirstRun.swift", "-> Bool { launch != .show }", "-> Bool { false }"),
        ("Sources/PulseProbes/JobsProbe.swift", 'NSHomeDirectory() + "/.claude/heavy"', '"/var/empty/none"'),
        ("Sources/PulseProbes/JobsProbe.swift", 'projectsRoot = NSHomeDirectory() + "/Desktop/Projects"', 'projectsRoot = "/var/empty/none"'),
    ]
    key = open(os.path.join(REPO, "Sources/PulseCore/NewVersion.swift"), encoding="utf-8").read().split('makersKey = Data(base64Encoded: "', 1)[1].split('"', 1)[0]
    out.append(("Sources/PulseCore/NewVersion.swift", f'makersKey = Data(base64Encoded: "{key}")', f'makersKey = Data(base64Encoded: "{public}")'))
    if not released:   # An Apple Development signature stands in for the released one.
        out += [("Sources/PulseProbes/UpdateInstall.swift", "1.2.840.113635.100.6.2.6]", "1.2.840.113635.100.6.2.1]"),
                ("Sources/PulseProbes/UpdateInstall.swift", " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists", "")]
    if not full:
        out += [("Sources/PulseCore/SelfUpdate.swift", "static let enough = 60", "static let enough = 15"),
                ("Sources/PulseCore/SelfUpdate.swift", "static let gone = 20", "static let gone = 8"),
                ("Sources/PulseCore/SelfUpdate.swift", "static let silence = 60", "static let silence = 24")]
    return out


# ---- the maker's key, by openssl: another program than the one that checks it

def make_key(name):
    path = os.path.join(WORK, name + ".pem")
    if not os.path.exists(path):
        run("/usr/bin/openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", path)
    der = subprocess.run(["/usr/bin/openssl", "ec", "-in", path, "-pubout", "-outform", "DER"], capture_output=True).stdout
    return path, base64.b64encode(der[-64:]).decode()


def sign(path, version, key):
    data = open(path, "rb").read()
    text = f"Steinra update\nmac\n{version}\n{len(data)}\n{hashlib.sha256(data).hexdigest()}\n".encode()
    der = subprocess.run(["/usr/bin/openssl", "dgst", "-sha256", "-sign", key], input=text, capture_output=True, check=True).stdout
    # SEQUENCE { INTEGER r, INTEGER s } -> 32 bytes each
    at, raw = 2, b""
    for _ in range(2):
        size = der[at + 1]
        raw += int.from_bytes(der[at + 2:at + 2 + size], "big").to_bytes(32, "big")
        at += 2 + size
    return base64.b64encode(raw) + b"\n"


# ---- the apps

def identity(released):
    kind = "Developer ID Application" if released else "Apple Development"
    for line in run("/usr/bin/security", "find-identity", "-v", "-p", "codesigning").splitlines():
        if f'"{kind}:' in line:
            return line.split()[1]
    sys.exit(f"rehearsal: no {kind} certificate in the keychain")


def build(public, full, released):
    """The working tree with the constants changed. A file is written only when it differs, so a second run builds little."""
    changed = {"CHANGELOG.md": f"## {OLD}\n" + open(os.path.join(REPO, "CHANGELOG.md"), encoding="utf-8").read()}
    for path, old, new in patches(public, full, released):
        text = changed.get(path) or open(os.path.join(REPO, path), encoding="utf-8").read()
        if text.count(old) != 1:
            sys.exit(f"rehearsal: {path} no longer holds once: {old}")
        changed[path] = text.replace(old, new)
    os.makedirs(SRC, exist_ok=True)
    run("/usr/bin/rsync", "-a", "--delete", *(f"--exclude=/{p}" for p in [".build", ".git", "build", "dist", "skill-paketleri", *changed]), REPO + "/", SRC + "/")
    for path, text in changed.items():
        file = os.path.join(SRC, path)
        if not os.path.exists(file) or open(file, encoding="utf-8").read() != text:
            open(file, "w", encoding="utf-8").write(text)
    print("rehearsal: building the throwaway Steinra…", flush=True)
    print("rehearsal:", run("/bin/bash", "scripts/bundle.sh", cwd=SRC).strip().splitlines()[-1], flush=True)


# ---- a lane: its server, its copies, its cases

class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.server.asked.append(self.path)
        body = self.server.answers.get(self.path)
        if body is None:
            self.send_error(404)
            return
        data, length = body if isinstance(body, tuple) else (body, len(body))
        self.send_response(200)
        self.send_header("Content-Length", str(length))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *_):
        pass


class Lane:
    over = False   # The rehearsal ends: no lane opens another Steinra.

    def __init__(self, number, cases, who, stamp, key, other, full):
        self.number, self.cases, self.who, self.stamp, self.key, self.other = number, cases, who, stamp, key, other
        self.trial, self.held = (60, 20, 60) if full else (15, 8, 24), 0
        self.test = TEST[:-1] + str(number)
        self.work = os.path.join(PLACES, f"lane{number}")
        self.place = os.path.join(self.work, "Applications")
        self.app = os.path.join(self.place, "Steinra.app")
        self.support = os.path.expanduser(f"~/Library/Application Support/{self.test}")
        self.beside = os.path.join(self.place, f".{self.test}.update")
        # /var is a link to /private/var: a program's path is written either way.
        self.path = self.place[len("/private"):] if self.place.startswith("/private/") else self.place
        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT + number), Handler)
        self.server.answers, self.server.asked = {}, []
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def go(self):
        try:
            self.prepare()
            for case in self.cases:
                self.held += self.play(case)
        except BaseException as trouble:   # `run` ends by SystemExit, which a thread would swallow.
            print(f"BROKEN lane {self.number}, {self.held} of {', '.join(self.cases)} held: {trouble}", flush=True)

    # -- its copies

    def own(self, data):
        """These bytes with the build's name and address made this lane's. Both are as long, so a program stays whole; it is signed afterwards."""
        return data.replace(TEST.encode(), self.test.encode()).replace(f"127.0.0.1:{PORT}".encode(), f"127.0.0.1:{PORT + self.number}".encode())

    def make(self, name, version, program=None, mute=False):
        """The build as this version of this lane's Steinra, with another program in it for the broken ones, signed as bundle.sh does."""
        app = os.path.join(self.work, name, "Steinra.app")
        inner = os.path.join(app, "Contents/PlugIns/SteinraWidgets.appex")
        main, helper = os.path.join(app, "Contents/MacOS/Steinra"), os.path.join(app, "Contents/Helpers/steinra")
        os.makedirs(os.path.dirname(app))
        run("/usr/bin/ditto", os.path.join(SRC, "dist/Steinra.app"), app)
        for path in [main, helper, os.path.join(inner, "Contents/MacOS/SteinraWidgets")]:
            with open(path, "r+b") as f:
                data = f.read()
                if TEST.encode() not in data:
                    sys.exit(f"{path} does not carry the build's name")
                f.seek(0)
                f.write(self.own(data))
        for info in [os.path.join(app, "Contents/Info.plist"), os.path.join(inner, "Contents/Info.plist")]:
            with open(info, "rb") as f:
                plist = plistlib.loads(self.own(f.read()))
            plist["CFBundleShortVersionString"] = version
            with open(info, "wb") as f:
                plistlib.dump(plist, f)
        for path, text in [(main, program), (helper, WAITS if mute else None)]:
            if text:
                run("/usr/bin/cc", "-x", "c", "-o", path, "-", input=text)
        flags = ["--force", "--options", "runtime", self.stamp, "--sign", self.who]
        run("/usr/bin/codesign", *flags, "--entitlements", self.entitlements("widget"), inner)
        run("/usr/bin/codesign", *flags, "--identifier", self.test + ".steinra", helper)
        run("/usr/bin/codesign", *flags, "--entitlements", self.entitlements("app"), app)
        return app

    def entitlements(self, name):
        path = os.path.join(self.work, name + ".entitlements")
        if not os.path.exists(path):
            with open(os.path.join(SRC, "build/entitlements", name + ".entitlements"), "rb") as f:
                text = self.own(f.read())
            with open(path, "wb") as f:
                f.write(text)
        return path

    def image(self, app, name):
        source, out = os.path.join(self.work, name + "-source"), os.path.join(self.work, name + ".dmg")
        run("/usr/bin/ditto", app, os.path.join(source, "Steinra.app"))
        run("/usr/bin/hdiutil", "makehybrid", "-quiet", "-hfs", "-o", out[:-4], source)
        return out

    def prepare(self):
        shutil.rmtree(self.work, ignore_errors=True)
        os.makedirs(self.work)
        self.old = self.make("old", OLD, mute="mute" in self.cases)
        self.files = {}
        for name in {case if case in BROKEN else "new" for case in self.cases}:
            self.files[name] = self.image(self.make(name, NEW, BROKEN.get(name)), name)
        for setting, value in [("conductor", "false"), ("firstRunShown", "true")]:
            run("/usr/bin/defaults", "write", self.test, setting, "-bool", value)

    def offer(self, version, name, key, length=None):
        file = f"Steinra-{version}.dmg"
        signature = sign(self.files[name], version, key)
        with open(self.files[name], "rb") as f:
            data = f.read()
        self.server.asked.clear()
        self.server.answers = {
            "/list": json.dumps([{"tag_name": "v" + version, "draft": False, "prerelease": False, "assets": [
                {"name": file, "size": len(data), "state": "uploaded"}, {"name": file + ".sig", "size": len(signature), "state": "uploaded"}]}]).encode(),
            f"/releases/download/v{version}/{file}": (data[:length], len(data)) if length else data,
            f"/releases/download/v{version}/{file}.sig": signature,
        }

    # -- what stands there

    def version_there(self):
        try:
            with open(os.path.join(self.app, "Contents/Info.plist"), "rb") as f:
                return plistlib.load(f)["CFBundleShortVersionString"]
        except OSError:
            return None

    def running(self):
        return [int(line.split(None, 1)[0]) for line in run("/bin/ps", "-axo", "pid=,comm=").splitlines()
                if line.split(None, 1)[1].endswith(os.path.join(self.path, "Steinra.app/Contents/MacOS/Steinra"))]

    def helpers(self):
        return subprocess.run(["/usr/bin/pgrep", "-f", os.path.join(self.path, ".*update-swap")], capture_output=True, text=True).stdout.split()

    def record(self):
        try:
            with open(os.path.join(self.support, "update.json"), encoding="utf-8") as f:
                return json.load(f)
        except (OSError, ValueError):
            return {}

    def close(self):
        for pid in self.running():
            os.kill(pid, signal.SIGTERM)
        for _ in range(100):
            if not self.running():
                return
            time.sleep(0.1)
        for pid in self.running():
            os.kill(pid, signal.SIGKILL)

    def fresh(self, small=False):
        self.close()
        # The helper of the case before may still be at work. KILL: what Steinra starts ignores TERM, as Steinra itself does (it closes by its own rule).
        subprocess.run(["/usr/bin/pkill", "-KILL", "-f", os.path.join(self.path, ".*update-swap")])
        self.free_place()
        for folder in (self.support, self.place):
            shutil.rmtree(folder, ignore_errors=True)
        os.makedirs(self.place)
        if small:
            # A disk of its own with room for one copy and a half.
            size = int(run("/usr/bin/du", "-sm", self.old).split()[0]) * 3 // 2
            disk = os.path.join(self.work, "small.dmg")
            run("/usr/bin/hdiutil", "create", "-quiet", "-ov", "-size", f"{size}m", "-fs", "HFS+J", "-volname", "rehearsal", disk)
            run("/usr/bin/hdiutil", "attach", "-quiet", "-nobrowse", "-noautoopen", "-mountpoint", self.place, disk)
        run("/usr/bin/ditto", self.old, self.app)

    def free_place(self):
        if os.path.ismount(self.place):
            subprocess.run(["/usr/bin/hdiutil", "detach", "-quiet", "-force", self.place])

    # -- its cases

    def clean(self):
        return not os.path.exists(self.beside) and not os.path.exists(os.path.join(self.support, "update"))

    def stays(self, news):
        return self.version_there() == OLD and len(self.running()) == 1 and not self.helpers() and self.record().get("news") == news and self.clean()

    def back(self):
        return self.stays({"wentBack": {"_0": NEW}}) and self.record().get("failed") == [NEW]

    def updated(self):
        return (self.version_there() == NEW and len(self.running()) == 1 and not self.helpers() and self.clean()
                and self.record().get("news") == {"updated": {"from": OLD, "to": NEW}})

    def again(self):
        return self.updated() and "--open settings" in run("/bin/ps", "-o", "args=", "-p", str(self.running()[0]), check=False)

    def kill_the_new_one(self):
        """Once it has said that Steinra was updated: from then on only the helper knows better."""
        for _ in range(300):
            if self.version_there() == NEW and "updated" in (self.record().get("news") or {}):
                break
            time.sleep(0.2)
        time.sleep(1)
        for pid in self.running():
            os.kill(pid, signal.SIGKILL)

    def refused(self, *words_wanted):
        """The page's own words for it; the file it has downloaded waits on."""
        words = run("/usr/bin/swift", os.path.join(REPO, "scripts/ax-rows.swift"), str(self.running()[0]), check=False) if self.running() else ""
        return (all(w in words for w in ("could not be installed this time", *words_wanted)) and "ready" in self.record()
                and self.version_there() == OLD and len(self.running()) == 1 and not self.helpers() and not os.path.exists(self.beside))

    def picture(self, name):
        for pid in self.running():
            windows = run("/usr/bin/swift", os.path.join(REPO, "scripts/shot.swift"), str(pid)).split("\n")
            for big in [w.split()[0] for w in windows if w and int(w.split()[1].split("x")[0]) > 600][:1]:
                run("/usr/sbin/screencapture", "-o", "-x", "-l", big, os.path.join(WORK, f"{name}-{self.number}.png"), check=False)

    def install_now(self):
        """With the window open nothing is installed by itself; the press does it, and the page comes back in the new version."""
        for _ in range(150):
            if self.record().get("ready"):
                break
            time.sleep(0.2)
        time.sleep(8)
        if self.version_there() != OLD or not self.running():
            print("BROKEN: installed with the window open")
            return
        if self.cases[0] == "window":
            self.picture("window")
        pid = str(self.running()[0])
        print("rehearsal:", run("/usr/bin/swift", os.path.join(REPO, "scripts/ax-press.swift"), pid, "--button", "Install now", check=False).strip().replace("\n", "; "), flush=True)

    def play(self, case):
        """Opens the old copy and waits until what the case wants holds; then whether it still does 3 s later."""
        ran, gone, silent = self.trial
        wanted, seconds, then = {
            "good": (self.updated, 60 + ran, None),
            "window": (self.again, 120 + ran, self.install_now),
            "nospace": (lambda: self.refused("the disk is full"), 90, self.install_now),
            "mute": (self.refused, 90, self.install_now),
            "dies": (self.back, 60 + gone, None),
            "crashes": (self.back, 90 + gone, self.kill_the_new_one),
            "hangs": (self.back, 60 + silent, None),
            "key": (lambda: self.stays({"refused": {"_0": NEW}}), 60, None),
            "changed": (lambda: self.stays({"refused": {"_0": NEW}}), 60, None),
            "cut": (lambda: self.stays({"noAnswer": {}}), 60, None),
            "older": (lambda: self.stays({"newest": {}}), 60, None),
        }[case]
        self.offer("9.0.0" if case == "older" else NEW, case if case in BROKEN else "new", self.other if case == "key" else self.key,
                   length=100_000 if case == "cut" else None)
        if case == "changed":
            path = f"/releases/download/v{NEW}/Steinra-{NEW}.dmg"
            data = bytearray(self.server.answers[path])
            data[len(data) // 2] ^= 1
            self.server.answers[path] = bytes(data)
        self.fresh(small=case == "nospace")
        if Lane.over:
            sys.exit("stopped")
        began, missing = time.time(), 0
        # In English, whatever language he chose: the button and the sentences are found by their words.
        run("/usr/bin/open", *([self.app, "--args", "-AppleLanguages", "(en)", "--open", "settings"] if case in PRESSED else ["-g", self.app]))
        if then:
            then()
        held = False
        while time.time() - began < seconds and not held:
            missing += self.version_there() is None
            held = wanted()
            time.sleep(0.2)
        took = time.time() - began
        if held:
            time.sleep(3)
            held = wanted()
        if case in ("nospace", "mute"):
            self.picture(case)
        good = held and missing == 0
        print(f"{'held  ' if good else 'BROKEN'} {case}: {took:.0f} s, {self.version_there()} in place, running {len(self.running())}, "
              f"{json.dumps(self.record().get('news'))}, asked {len(self.server.asked)}" + (f", {missing} looks without an app" if missing else ""), flush=True)
        return good

    def clear(self):
        """Nothing of this lane is left on the Mac."""
        self.close()
        subprocess.run(["/usr/bin/pkill", "-KILL", "-f", self.path + "/"])
        self.free_place()
        lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        for folder in os.listdir(self.work) if os.path.isdir(self.work) else []:
            app = os.path.join(self.work, folder, "Steinra.app")
            if os.path.isdir(app):
                subprocess.run(["/usr/bin/pluginkit", "-r", os.path.join(app, "Contents/PlugIns/SteinraWidgets.appex")], capture_output=True)
                subprocess.run([lsregister, "-u", app], capture_output=True)
        run("/usr/bin/defaults", "delete", self.test, check=False)
        shutil.rmtree(self.support, ignore_errors=True)
        shutil.rmtree(os.path.join(run("/usr/bin/getconf", "DARWIN_USER_CACHE_DIR").strip(), self.test), ignore_errors=True)
        # What macOS made for an app and a widget of that name; nothing else on the Mac carries it.
        library = os.path.expanduser("~/Library")
        for folder in ("Containers", "Group Containers", "Application Scripts", "Preferences"):
            for name in os.listdir(os.path.join(library, folder)):
                if self.test in name:
                    subprocess.run(["/bin/rm", "-rf", os.path.join(library, folder, name)], capture_output=True)
        shutil.rmtree(self.work, ignore_errors=True)


def beside(work):
    """All of these at once."""
    threads = [threading.Thread(target=w, daemon=True) for w in work]
    for t in threads:
        t.start()
    for t in threads:
        t.join()


def main():
    words = sys.argv[1:]
    full, keep, released = "--full" in words, "--keep" in words, "--developer-id" in words
    cases = [w for w in words if not w.startswith("--")] or CASES
    # An unknown word starts nothing: `--help` had begun a build.
    if set(cases) - set(CASES) or {w for w in words if w.startswith("--")} - {"--full", "--keep", "--build", "--developer-id"}:
        sys.exit(__doc__)
    os.makedirs(WORK, exist_ok=True)
    # A stopped rehearsal takes its Steinras along.
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    key, public = make_key("maker")
    other, _ = make_key("other")
    who = identity(released)
    build(public, full, released)
    if "--build" in words:
        return
    start, began = time.strftime("%Y-%m-%d %H:%M:%S"), time.time()
    stamp = "--timestamp" if released else "--timestamp=none"   # `released` as bundle.sh --sign does it
    wanted = [[c for c in lane if c in cases] for lane in LANES]
    lanes = [Lane(n, w, who, stamp, key, other, full) for n, w in enumerate(wanted) if w]
    try:
        beside([lane.go for lane in lanes])
        took = time.time() - began
    finally:
        Lane.over = True
        log = run("/usr/bin/log", "show", "--start", start, "--style", "compact", "--predicate", f'subsystem BEGINSWITH "{TEST[:-1]}" AND category == "updates"', check=False)
        with open(os.path.join(WORK, "log.txt"), "w", encoding="utf-8") as f:
            f.write(log)
        beside([lane.clear for lane in lanes])
        shutil.rmtree(PLACES, ignore_errors=True)
        if not keep:
            shutil.rmtree(SRC, ignore_errors=True)
    held = sum(lane.held for lane in lanes)
    print(f"rehearsal: {held} of {len(cases)} held in {took:.0f} s; its log: {os.path.relpath(os.path.join(WORK, 'log.txt'), REPO)}")
    sys.exit(0 if held == len(cases) else 1)


def check():
    """Whether every patch still finds its line, once: a changed line had stopped the rehearsal unseen for a day (T224)."""
    texts = {}
    for path, old, _ in patches("", False):
        texts[path] = texts.get(path) or open(os.path.join(REPO, path), encoding="utf-8").read()
        if texts[path].count(old) != 1:
            sys.exit(f"rehearsal: {texts[path].count(old)} lines for a patch of {path}: {old}")
    print("rehearsal: every patch has its line")


check() if sys.argv[1:] == ["--check"] else main()
