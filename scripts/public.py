#!/usr/bin/env python3
"""The public copy of Steinra (T31): this private repository stays where the work happens, and a release copies the
public part into the public repository's clone, one commit per release (owner, 2026-11-18: "Export script").

    scripts/public.py scan [DIR | --work]    scan a tree (default: the files the export would copy, from HEAD;
                                             --work: the working tree's files the next commit would hold)
    scripts/public.py export DIR [--commit]  copy HEAD's public files into DIR (a git clone), scanned first;
                                             --commit makes one local commit there. Never pushes: a push is the
                                             owner's, once per push.
    scripts/public.py cask-set VERSION SHA256  writes a release's version and checksum into the Homebrew cask
                                             (release.sh runs it after a notarized .dmg is checked)
    scripts/public.py tap DIR                copies the cask into the tap's clone (DIR/Casks/steinra.rb) once it names
                                             CHANGELOG's version and the .dmg in dist/ has its checksum; never pushes
    scripts/public.py mcpb APP [OUT_DIR]     packs APP's steinra command into steinra-mcp-<version>.mcpb (the MCP
                                             registry's bundle; its name must hold "mcp"); prints "<sha256> <path>"
    scripts/public.py registry-set VERSION SHA256  writes the bundle's version, URL and checksum into server.json
    scripts/public.py selftest               plants each kind of leak in a throwaway tree and checks it is caught

Only committed files leave (`git archive HEAD`), so a file that is not committed yet can never be published by mistake.
The scan fails on: a private record file, a real home folder, an e-mail address, a key or token, and words in Turkish
outside the translation data (the owner writes Turkish; a quote of his left in a comment is his note, not code).
Comments that name a private record (DECISIONS, PLAN.md…) by date are allowed: they say nothing private, and
CONTRIBUTING.md tells a reader those files are the maintainer's own.
"""
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zipfile
import json

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CASK = os.path.join(REPO, "packaging", "homebrew", "steinra.rb")
UNSET_SHA = "0" * 64
MCP = os.path.join(REPO, "packaging", "mcp")
RELEASES = "https://github.com/dogancanyucel/steinra/releases/download"
# A public commit carries its author's e-mail. The global git config holds the owner's personal address, so the
# export commits as GitHub's private no-reply address for this account (user id 76875784, read from GitHub's public
# API on 2026-11-18), which still credits the commit to the account.
PUBLIC_AUTHOR = ("Dogancan Yucel", "76875784+dogancanyucel@users.noreply.github.com")
# Addresses made to be read by every user: the studio's support inbox, named on stonefoldstudio.com/steinra/ (the app and
# README name only GitHub: ThisApp's "Report a bug", owner 2026-11-20 "Sadece GitHub"). Any other address is a leak.
PUBLIC_ADDRESSES = {"support@stonefoldstudio.com"}

# The maintainer's records: kept in this repository only.
PRIVATE_FILES = {"AGENTS.md", "BUG_SCAN_REPORT.md", "CLAUDE.md", "DECISIONS.md", "LESSONS.md", "PLAN.md",
                 "SCAN_PLAN.md", "TASKS.md", "contextwindows.md", "MARKETING.md", "COMPRESS-LEDGER.md", "PORTS.md",
                 "AUDIT_ROADMAP.md", "SCAN_ROAD.md", ".scan-road.tsv",  # the scans' road names open holes (claude-kit, 2026-12-24)
                 "turn-watch.py"}  # watches this Mac's agents through the owner's own hooks
# The notes written for users, by path. A new .md or .txt, in any folder, is named here or in PRIVATE_FILES before an export
# takes it: T123's PORTS.md, on neither list, reached the 0.1.4 export (caught before the push, 2026-12-13).
PUBLIC_RECORDS = {"README.md", "CHANGELOG.md", "CONTRIBUTING.md", "docs/stop-agents-freezing-your-mac.md"}
# Whole files that are translation data: any letter of any language belongs there.
# The translation checker (strings.py) and this scan hold language rules as their data, so they are in the list too.
LANGUAGE_DATA = re.compile(r"^(Resources/Strings/.*\.json|scripts/macos-terms\.json|shared-vectors/app-languages\.json|"
                           r"Sources/PulseText/Language\.swift|scripts/strings\.py|scripts/public\.py)$")
# Turkish letters that are examples of a rule, not the owner's words: each is code or test data.
TURKISH_EXAMPLES = re.compile(r'Doğancan Yücel|"İ"|FİKİR|gönderdi\(n\)|uygulamasından|Çık|/Users/o/Doğa|'
                              r"a-zçğıöşüə|a-záéíóöőúüű|-ot/-et/-öt|Steinra-ն|ın\|un\|ün|Èdè|Français|Türkçe|"
                              # Windows' test data and examples (merged 2026-12-06): winget's German table, a
                              # non-ASCII package id, Turkish dotted and dotless I in Uninstall's search, a Turkish
                              # folder, a misread-encoding sample, and Windows' own Turkish button name.
                              r"Verfügbare Version|Aktualisierungen verfügbar|Größe Äpfel|Ünicode\.App|Sélectionné|"
                              r"İlaç|ILAÇ|ıntel|dotless ı|\"ı\"|dotted İ|Kullanıcılar|çalış|Ekranı aydınlat")
TURKISH_LETTER = re.compile(r"[çğıöşüÇĞÖŞÜİ]")
# Turkish typed without its letters (the owner's quick messages): two or more of these words inside one quote.
TURKISH_WORDS = re.compile(r"\b(ve|bir|olsun|gibi|icin|yap|dahil|sadece|degil|mudahale|uygulamalar\w*|islem\w*|"
                           r"calis\w*|kirmizi|gozuksun|baslat\w*|yonet\w*|tum|kapat\w*|cikmiyor|olmali|hepsi|neden|"
                           r"zaten|ama|sonra|kendi|edemiyorsun|burada|orada|sistem|kuyruk\w*|yetince|sirayla|gerek\w*|"
                           r"istiyorum|ekle|duzelt\w*|seviye\w*|olarak|agentleri|gorunecek|erisecek|bekletiliyor)\b")
# An AI tool's credit line (owner, 2026-11-20: "no Claude tag in the repo, keep the repo clean"): a co-author trailer
# naming the AI tool or its maker, or the tool's "Generated with" footer. The rule is written in split pieces so that
# this file, which is published too, passes its own scan. Mentions of Claude as a product Steinra works
# with (its sessions are jobs, Claude Desktop is never quit) are the app's subject, not a credit, and stay.
AI_CREDIT = re.compile(r"co-authored-by:[^\n]*(cl" r"aude|anthr" r"opic)|generated with \[?cl" r"aude code", re.IGNORECASE)
# Binary files the scan cannot read for words: only these kinds may leave. Any other binary — a .p12 certificate, a
# DER key, a keychain, a database — was skipped unread and would have been published (T39 section 11, 2026-11-20).
# .tiff: the .dmg window's background, drawn by scripts/make-dmg-background.swift (T61; checked 2026-11-21: its tags
# hold sizes and compression only — no host, user or software name). .ico: the Windows app's icon, PNG images drawn
# by scripts/make-icon.swift like the .icns (2026-11-27). .res: its compiled resource, made by
# scripts/windows/make-icon.ps1 (checked 2026-11-22: no user name, path, text chunk or software name).
BINARY_OK = {".icns", ".ico", ".png", ".tiff", ".res"}
# Either slash, single or escaped in source text: Windows writes `C:\Users\<name>` (2026-12-06: the laptop's tests held
# its real user name and a project's folder in that form, which a `/Users/` rule never saw). `...` is an ellipsis.
# Any case, `%2F`, Linux's /home/ and the form Claude Code names its project folders by (`-Users-<name>-Desktop`) too; a
# placeholder is a whole name, so a longer one that starts with "me" is caught (T192, 2026-12-20: each of these passed).
HOME = re.compile(r"(?:(?:[/\\]|%2F)+(?:Users(?:[/\\]|%2F)+|(?-i:home)/)"
                  r"(?!(?:o|x|y|me|you|Shared|Public|Default)(?![\w.-])|\.\.\.)|(?<!\w)-Users-(?!(?:o|x|y|me|you)(?!\w)))[A-Za-z0-9._-]+",
                  re.IGNORECASE)
EMAIL = re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b")
SECRET = re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY|\bgh[pousr]_[A-Za-z0-9]{20,}|\bgithub_pat_\w{20,}|"
                    r"\bsk-[A-Za-z0-9][\w-]{24,}|\bAKIA[0-9A-Z]{16}\b|(?i:aws_secret_access_k(?:ey))\W{1,5}[A-Za-z0-9/+]{30,}|\bxox[abeprs]-[\w-]{10,}|"
                    r"\bxapp-[\w-]{10,}|\bAIza[\w-]{30,}|\bglpat-[\w-]{16,}|\bnpm_[A-Za-z0-9]{30,}|\beyJ[\w-]{10,}\.eyJ[\w-]{10,}|"
                    r"\b[a-z]{4}-[a-z]{4}-[a-z]{4}-[a-z]{4}\b|"
                    # T202 (G4-13): fal.ai (the owner's 3D jobs use it), Hugging Face, Stripe live, Google OAuth.
                    r"\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}:[0-9a-f]{32}\b|\bhf_[A-Za-z0-9]{30,}|"
                    r"\b(?:sk|rk)_live_[A-Za-z0-9]{20,}|\bGOCSPX-[\w-]{20,}|\bya29\.[\w-]{20,}")


def addresses(text):
    """The e-mail addresses in `text` that are nobody's to publish."""
    # The no-reply address is made to be public (it hides the real one); so is the support inbox.
    # A Windows function in its DLL (`CreateHardLinkW@kernel32.dll`, Inno Setup's import form) is no address.
    return [a for a in EMAIL.findall(text) if not a.endswith("@users.noreply.github.com") and a not in PUBLIC_ADDRESSES
            and not a.lower().endswith(".dll")]


def private_words(text):
    """What no public text may hold, wherever it stands: a file's line, its name, a link's target, a commit's message."""
    found = [f"a real home folder {m.group(0)}" for m in [HOME.search(text)] if m]
    found += [f"an e-mail address {a}" for a in addresses(text)]
    if SECRET.search(text):
        found.append("something shaped like a key or token")
    return found


def png_texts(data):
    """A PNG's own text chunks (a title, an editor's or a screenshot's note)."""
    at, out = 8, []
    while data.startswith(b"\x89PNG") and at + 8 <= len(data):
        size = int.from_bytes(data[at:at + 4], "big")
        if data[at + 4:at + 8] in (b"tEXt", b"iTXt", b"eXIf"):
            out.append(data[at + 8:at + 8 + size].decode("latin-1"))
        at += size + 12
    return "\n".join(out)


def scan(root):
    """Every leak in the tree at `root`, as `path:line: what` lines; an empty list means it may be published."""
    found = []
    for folder, dirs, names in os.walk(root):
        dirs[:] = [d for d in dirs if d != ".git"]
        for name in sorted(names + [d for d in dirs if os.path.islink(os.path.join(folder, d))]):
            path = os.path.join(folder, name)
            # Forward slashes on every system: LANGUAGE_DATA and the findings name paths the git way, and on Windows
            # relpath's backslashes made every catalog a "Turkish words" finding (2,461 on the laptop, 2026-11-21).
            rel = os.path.relpath(path, root).replace(os.sep, "/")
            # The name is published too, and a link publishes the path it points to (both passed until T192).
            found += [f"{rel}: its name holds {what}" for what in private_words(rel)]
            if os.path.islink(path):
                found.append(f"{rel}: a link to {os.readlink(path)} — copy the file instead")
                continue
            if name.lower() in {p.lower() for p in PRIVATE_FILES}:
                found.append(f"{rel}: a private record file")
                continue
            if name.lower().endswith((".md", ".txt")) and rel not in PUBLIC_RECORDS:
                found.append(f"{rel}: a note named in neither PUBLIC_RECORDS nor PRIVATE_FILES")
                continue
            try:
                text = open(path, encoding="utf-8").read()
            except (UnicodeDecodeError, OSError):
                if os.path.splitext(name)[1].lower() not in BINARY_OK:
                    found.append(f"{rel}: a binary file the scan cannot read — only {sorted(BINARY_OK)} may leave")
                    continue
                data = open(path, "rb").read()
                # An address only in a PNG's own texts: in compressed bytes one turns up by chance.
                held = [w for w in private_words(data.decode("latin-1")) if not w.startswith("an e-mail")]
                found += [f"{rel}: inside the image, {what}" for what in held + [f"an e-mail address {a}" for a in addresses(png_texts(data))]]
                continue
            for n, line in enumerate(text.split("\n"), 1):
                where = f"{rel}:{n}"
                found += [f"{where}: {what}" for what in private_words(line)]
                if AI_CREDIT.search(line):
                    found.append(f"{where}: an AI tool's credit line — {line.strip()[:90]}")
                if LANGUAGE_DATA.match(rel):
                    continue
                if TURKISH_LETTER.search(TURKISH_EXAMPLES.sub("", line)):
                    found.append(f"{where}: Turkish words — {line.strip()[:90]}")
                    continue
                # The whole line, not only closed quotes: a quote of his often runs over two comment lines.
                if len(set(TURKISH_WORDS.findall(line.lower()))) >= 2:
                    found.append(f"{where}: Turkish typed without its letters — {line.strip()[:90]}")
    readme, changelog = os.path.join(root, "README.md"), os.path.join(root, "CHANGELOG.md")
    if os.path.isfile(readme) and os.path.isfile(changelog):
        windows = windows_version(open(changelog, encoding="utf-8").read())
        cask = os.path.join(root, "packaging", "homebrew", "steinra.rb")
        mac = cask_field(open(cask, encoding="utf-8").read(), "version") if os.path.isfile(cask) else windows
        found += readme_downloads(open(readme, encoding="utf-8").read(), mac or windows, windows, app_name(root))
    return found


def readme_downloads(readme, mac, windows, name):
    """README's Mac and Windows links download each system's own file (owner, 2026-12-06: two links to the same
    Releases page; each system gets its own file). The Mac's .dmg is the cask's version (release.sh writes it), the
    Windows Setup the CHANGELOG's: a release may carry one system only (owner, 2026-12-12: 0.1.1 for Windows only). The
    names carry the version, so a release that bumps either without the README leaves links to old files: the scan,
    which the suite and every export run, says so."""
    want = [f"{RELEASES}/v{mac}/{name}-{mac}.dmg", f"{RELEASES}/v{windows}/{name}-{windows}-Setup.exe"]
    found = [f"README.md: no download link to {url}" for url in want if url not in readme]
    found += [f"README.md: a download link to another release's file {url}"
              for url in re.findall(re.escape(RELEASES) + r"/[^\s)\"'>]+", readme) if url not in want]
    return found


def head_tree(dest):
    """HEAD's public files, extracted into `dest` (committed content only)."""
    archive = subprocess.run(["git", "-C", REPO, "archive", "--format=tar", "HEAD"], check=True,
                             capture_output=True).stdout
    with tempfile.TemporaryFile() as f:
        f.write(archive)
        f.seek(0)
        with tarfile.open(fileobj=f) as tar:
            members = [m for m in tar.getmembers() if os.path.basename(m.name) not in PRIVATE_FILES]
            # The "data" filter where Python has it (3.12+, and back-ported); the Mac's own python3 is 3.9. The archive
            # is this repository's own `git archive`, so the filter is a second guard, not the only one.
            safe = {"filter": "data"} if hasattr(tarfile, "data_filter") else {}
            tar.extractall(dest, members=members, **safe)
    return dest


def work_tree(dest):
    """The files the next commit would hold, copied from the working tree into `dest`: tracked ones plus new ones git
    does not ignore, minus the private records. The suite scans this (PublicCopyTests), so a leak is caught in the
    session that writes it, not on release day — T45's test paths and comment reached HEAD unseen (2026-11-21)."""
    listed = subprocess.run(["git", "-C", REPO, "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
                            check=True, capture_output=True).stdout.decode("utf-8").split("\0")
    for rel in filter(None, listed):
        src = os.path.join(REPO, rel)
        if os.path.basename(rel) in PRIVATE_FILES or not os.path.lexists(src) or (os.path.isdir(src) and not os.path.islink(src)):
            continue
        os.makedirs(os.path.dirname(os.path.join(dest, rel)), exist_ok=True)
        shutil.copyfile(src, os.path.join(dest, rel), follow_symlinks=False)  # a link stays one, for the scan to name
    return dest


def report(found):
    for line in found:
        print("  " + line)
    print(f"public: {len(found)} finding(s)" if found else "public: clean")
    return 1 if found else 0


def export_target_refusal(target):
    """Why `target` may not take an export, or None. The export deletes everything in it but `.git`: run on this private
    repository, or a folder inside or above it, it deleted the working tree, the records and dist/ (T202, G4-1); in a
    clone with uncommitted work it deleted that work; and a clone of another repository would get the commit."""
    if not os.path.isdir(os.path.join(target, ".git")):
        return f"{target} is not a git clone — clone the public repository there first (or git init)"
    here, there = os.path.realpath(REPO), os.path.realpath(target)
    if os.path.normcase(here) == os.path.normcase(there):
        return f"{target} is this private repository itself"
    for a, b in ((here, there), (there, here)):
        if os.path.normcase(a).startswith(os.path.normcase(b) + os.sep):
            return f"{target} is inside or above this private repository"
    origin = subprocess.run(["git", "-C", target, "remote", "get-url", "origin"], capture_output=True, text=True)
    public = RELEASES.split("/releases/")[0].split("://")[1].lower()  # github.com/<owner>/steinra
    if origin.returncode == 0 and not origin.stdout.strip().lower().removesuffix(".git").replace(":", "/").endswith(public):
        return f"{target}'s origin is {origin.stdout.strip()}, not the public repository"
    status = subprocess.run(["git", "-C", target, "status", "--porcelain"], capture_output=True, text=True)
    if status.returncode != 0 or status.stdout.strip():
        return f"{target} has uncommitted changes the export would delete"
    return None


def export(target, commit):
    refusal = export_target_refusal(target)
    if refusal:
        sys.exit("public: " + refusal + " — nothing copied")
    with tempfile.TemporaryDirectory() as tmp:
        tree = head_tree(os.path.join(tmp, "tree"))
        found = scan(tree)
        if found:
            report(found)
            sys.exit("public: nothing copied — fix the findings, commit, run again")
        # The target becomes exactly HEAD's public files: what was deleted here is deleted there.
        for name in os.listdir(target):
            if name != ".git":
                p = os.path.join(target, name)
                shutil.rmtree(p) if os.path.isdir(p) and not os.path.islink(p) else os.remove(p)
        shutil.copytree(tree, target, dirs_exist_ok=True, symlinks=True)
    head = subprocess.run(["git", "-C", REPO, "rev-parse", "--short", "HEAD"], capture_output=True, text=True).stdout.strip()
    version = changelog_version() or "?"
    subprocess.run(["git", "-C", target, "add", "-A"], check=True)
    changed = subprocess.run(["git", "-C", target, "status", "--short"], capture_output=True, text=True).stdout
    print(f"public: copied HEAD {head} (version {version}) into {target}; {len(changed.splitlines())} path(s) changed")
    if commit and changed:
        name, email = PUBLIC_AUTHOR
        identity = ["-c", f"user.name={name}", "-c", f"user.email={email}"]
        subprocess.run(["git", "-C", target, *identity, "commit", "-q", "-m", f"Steinra {version}"], check=True,
                       env={**os.environ, "GIT_AUTHOR_NAME": name, "GIT_AUTHOR_EMAIL": email,
                            "GIT_COMMITTER_NAME": name, "GIT_COMMITTER_EMAIL": email})
    # Every commit the clone holds, on every run: one made there by hand, with another address, would be pushed too.
    faults = history_faults(target)
    if faults:
        report(faults)
        sys.exit("public: the clone's history is not fit to be public — do not push it")
    if commit and changed:
        print("public: committed locally — not pushed")
    return 0


def history_faults(target):
    """What the clone's commits would publish beside their files: who wrote them, and their messages."""
    log = subprocess.run(["git", "-C", target, "log", "--all", "--format=%h%x00%an%x00%ae%x00%cn%x00%ce%x00%B%x01"],
                         capture_output=True, text=True).stdout
    found = []
    for entry in filter(str.strip, log.split("\x01")):
        sha, author, author_mail, committer, committer_mail, message = entry.strip("\n").split("\x00")
        # The studio's account commits there too, with its own no-reply address. GitHub's own stands as committer of a change made on its site.
        found += [f"{sha}: by an address that is not a no-reply one" for mail in {author_mail, committer_mail}
                  if not mail.endswith("@users.noreply.github.com") and mail != "noreply" "@github.com"]
        found += [f"{sha}: its message holds {what}" for what in private_words(message)]
        words = f"{author}\n{committer}\n{message}"
        if AI_CREDIT.search(words) or re.search(r"anthr" r"opic|\bcl" r"aude\b", words, re.IGNORECASE):
            found.append(f"{sha}: an AI tool's credit or name")
    return found


def app_name(root=REPO):
    """The product's name from its one source, Sources/PulseCore/ThisApp.swift (the line bundle.sh and release.sh read;
    ThisAppTests pins its shape). The .dmg is named after it, so a typed "Steinra" here would miss a rename."""
    text = open(os.path.join(root, "Sources", "PulseCore", "ThisApp.swift"), encoding="utf-8").read()
    return re.search(r'static let name = "([^"]+)"', text).group(1)


def changelog_version(root=REPO):
    """The app's version: the top "## x.y.z" line of CHANGELOG.md, the one source bundle.sh reads too."""
    return next((l.split()[1] for l in open(os.path.join(root, "CHANGELOG.md"), encoding="utf-8")
                 if re.match(r"^## \d+\.\d+\.\d+", l)), None)


def windows_version(changelog):
    """The newest CHANGELOG version that shipped a Windows Setup: the top "## x.y.z" whose section does not open with
    "Mac only" (owner, 2026-12-13: 0.1.4 for the Mac only, after 0.1.1-0.1.3 for Windows only); the Mac's .dmg version
    is the cask's."""
    lines = changelog.split("\n")
    for i, line in enumerate(lines):
        if re.match(r"^## \d+\.\d+\.\d+", line) and not (i + 1 < len(lines) and lines[i + 1].startswith("Mac only")):
            return line.split()[1]
    return None


def cask_with(text, version, sha):
    """The cask's text with this release's version and .dmg checksum; refuses anything but one line of each."""
    if not re.fullmatch(r"\d+\.\d+\.\d+", version) or not re.fullmatch(r"[0-9a-f]{64}", sha) or sha == UNSET_SHA:
        raise ValueError(f"not a version and a sha256: {version!r} {sha!r}")
    text, versions = re.subn(r'^(  version )"[^"]*"$', rf'\g<1>"{version}"', text, flags=re.M)
    text, shas = re.subn(r'^(  sha256 )"[^"]*"$', rf'\g<1>"{sha}"', text, flags=re.M)
    if (versions, shas) != (1, 1):
        raise ValueError("the cask needs exactly one version line and one sha256 line")
    return text


def cask_set(path, version, sha):
    """Writes the release's numbers into the cask file. The text is read and checked before the file is opened for
    writing: `open(path, "w").write(cask_with(open(path).read(), ...))` truncated the cask first and then read it
    empty, so the first real release (2026-12-06) emptied the cask and stopped at exit 6."""
    text = cask_with(open(path, encoding="utf-8").read(), version, sha)
    # LF on every system: a Windows write would turn the cask's line ends into CRLF.
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def cask_field(text, field):
    m = re.search(rf'^  {field} "([^"]*)"$', text, flags=re.M)
    return m.group(1) if m else None


def tap(target):
    """Copies the cask into the tap's clone, only when it describes the release that is in dist/."""
    if not os.path.isdir(os.path.join(target, ".git")):
        sys.exit(f"public: {target} is not a git clone of the tap repository")
    text = open(CASK, encoding="utf-8").read()
    version, sha = cask_field(text, "version"), cask_field(text, "sha256")
    if version != changelog_version():
        sys.exit(f"public: the cask says {version}, CHANGELOG says {changelog_version()} — run release.sh first")
    name = app_name()
    dmg = os.path.join(REPO, "dist", f"{name}-{version}.dmg")
    if sha == UNSET_SHA or not os.path.exists(dmg):
        sys.exit(f"public: no released .dmg for {version} (dist/{name}-{version}.dmg) — run release.sh first")
    actual = hashlib.sha256(open(dmg, "rb").read()).hexdigest()
    if actual != sha:
        sys.exit(f"public: the cask's sha256 is not dist/{name}-{version}.dmg's ({actual}) — run release.sh again")
    os.makedirs(os.path.join(target, "Casks"), exist_ok=True)
    shutil.copyfile(CASK, os.path.join(target, "Casks", "steinra.rb"))
    print(f"public: Casks/steinra.rb {version} copied into {target} — not committed, not pushed")
    return 0


def mcpb(app, out_dir, version):
    """The MCP bundle: the manifest at this version and the app's own `steinra` command, one copy of one build, so the
    bundle and the app it talks to (through the gate's files) are always the same release. Returns its path."""
    command = os.path.join(app, "Contents", "Helpers", "steinra")
    if not os.access(command, os.X_OK):
        raise ValueError(f"no steinra command in {app}")
    manifest = json.load(open(os.path.join(MCP, "manifest.json"), encoding="utf-8"))
    manifest["version"] = version
    path = os.path.join(out_dir, f"steinra-mcp-{version}.mcpb")
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("manifest.json", json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")
        info = zipfile.ZipInfo("server/steinra", date_time=(2026, 1, 1, 0, 0, 0))
        info.external_attr = 0o100755 << 16  # a regular file the client may run
        info.compress_type = zipfile.ZIP_DEFLATED
        z.writestr(info, open(command, "rb").read())
    return path


def registry_with(entry, version, sha):
    """server.json for this release: its version, the bundle's release URL and the bundle's checksum."""
    if not re.fullmatch(r"\d+\.\d+\.\d+", version) or not re.fullmatch(r"[0-9a-f]{64}", sha) or sha == UNSET_SHA:
        raise ValueError(f"not a version and a sha256: {version!r} {sha!r}")
    packages = [p for p in entry.get("packages", []) if p.get("registryType") == "mcpb"]
    if len(packages) != 1:
        raise ValueError("server.json needs exactly one mcpb package")
    entry["version"] = version
    packages[0]["identifier"] = f"{RELEASES}/v{version}/steinra-mcp-{version}.mcpb"
    packages[0]["fileSha256"] = sha
    return entry


def selftest():
    """Each kind of leak is caught, and a clean tree passes: the scan's own red check."""
    # Built from pieces, so this file itself never holds a leak the export would refuse.
    plants = {
        "DECISIONS.md": "x",
        "NOTES.md": "a new record nobody named",
        "Sources/A.swift": 'let p = "/Users/' + 'alice/Desktop"',
        "Sources/B.swift": "// write to someone" + "@example.com or 1+me@users.noreply.github.com",
        "Sources/C.swift": "// (owner, 2026-11-12: \"önce sadece öneri göster\")",
        "Sources/D.swift": "// (owner: \"gpu ve ram var ama neden baslamiyor\")",
        "Sources/E.swift": "/// (owner: \"var olan islemlere mudahale\n/// edemiyorsun\"). Every row has Stop",
        "scripts/e.sh": "TOKEN=ghp" + "_abcdefghijklmnopqrstuvwxyz123456",
        "Sources/F.swift": "// Co-Authored-By: " + "Cl" + "aude Opus",
        "Sources/G.yml": "Generated with " + "[Claude Code](https://claude.com/claude-code)",
        "signing/dev.p12": b"\x30\x82\x0a\xff\xfe\x00 a certificate's DER bytes",
        # T192 (2026-12-20): each of these passed, and most rules could be taken out with eleven plants still caught.
        "docs/tasks.md": "x", "docs/sub/notes.txt": "x", "skill-notes/feedback.md": "x",
        "docs/to alice" + "@example.com.swift": "x",
    }
    home = {"win": "C:\\Users\\" + "alice\\x", "lower": "c:\\users\\" + "alice", "dashes": "~/.claude/projects/-Users" + "-alice-Desktop",
            "url": "file:%2F%2F%2FUsers" + "%2Falice", "linux": "/home" + "/alice/x", "longer": "/Users/" + "me.smith/x"}
    tokens = {"pem": "-----BEGIN " + "EC PRIVATE KEY", "gho": "gho" + "_" + "a1" * 12, "ghs": "ghs" + "_" + "a1" * 12, "pat": "github" + "_pat_" + "a1" * 12,
              "ant": "sk" + "-ant-" + "a1" * 12, "proj": "sk" + "-proj-" + "a1" * 12, "openai": "sk" + "-" + "a1" * 18, "aws": "AKIA" + "A1" * 8,
              "awssecret": "aws_secret_access" + "_key = " + "a1" * 20, "slack": "xoxb" + "-" + "a1" * 8, "slackapp": "xapp" + "-" + "a1" * 8,
              "google": "AIza" + "a1" * 17, "gitlab": "glpat" + "-" + "a1" * 10, "npm": "npm" + "_" + "a1" * 18,
              "jwt": "eyJ" + "a1" * 8 + ".eyJ" + "a1" * 8, "apple": "-".join(["abcd", "efgh", "ijkl", "mnop"]),
              "fal": "0f1e2d3c-4b5a-6978-8a9b-0c1d2e3f4a5b" + ":" + "ab" * 16, "hf": "hf" + "_" + "a1B2" * 9,
              "stripe": "sk" + "_live_" + "a1B2" * 6, "stripe-rk": "rk" + "_live_" + "a1B2" * 6,
              "google-oauth": "GOCSPX" + "-" + "a1B2" * 6, "google-token": "ya29" + "." + "a1B2" * 6}
    plants.update({f"Sources/home-{k}.swift": f"// {v}" for k, v in home.items()})
    plants.update({f"Sources/token-{k}.swift": f"// {v} " for k, v in tokens.items()})
    plants.update({f"signing/x{kind}": b"\xff\xfe\x00\x01" for kind in (".key", ".der", ".cer", ".pem", ".sqlite", ".pdf", ".zip", ".jpg", "")})
    note = ("Author\0alice" + "@example.com").encode()
    plants["docs/note.png"] = b"\x89PNG\r\n\x1a\n" + len(note).to_bytes(4, "big") + b"tEXt" + note + b"\xff\xfe\x00\x00"
    plants["docs/path.png"] = b"\x89PNG\r\n\x1a\n\xff\xfe /Users/" + b"alice/Desktop "
    clean = {
        "Sources/Ok.swift": '// Turkish "İ", never "I"; /Users/o/Desktop and /Users/Shared are placeholders\n'
                            'let maker = "Stonefold Studio — Doğancan Yücel"\n// "at most once per hour"\n'
                            '// Claude Desktop is never quit; a patch is credited with a `Co-authored-by:` line',
        "Resources/Strings/tr.json": '{"quit": "Çıkış"}',
        "Sources/Help.swift": 'let address = "support' + '@stonefoldstudio.com"',
        "Resources/AppIcon.icns": b"icns\x00\x00\xff\xfe",
        "Resources/AppIcon.ico": b"\x00\x00\x01\x00\x08\x00\xff\xfe",
    }
    failures = []
    with tempfile.TemporaryDirectory() as tmp:
        def put(path, content):
            os.makedirs(os.path.dirname(path), exist_ok=True)
            if isinstance(content, bytes):
                open(path, "wb").write(content)
            else:
                open(path, "w", encoding="utf-8", newline="\n").write(content)
        for rel, text in clean.items():
            put(os.path.join(tmp, rel), text)
        if scan(tmp):
            failures.append(f"a clean tree was flagged: {scan(tmp)}")
        for rel, text in plants.items():
            path = os.path.join(tmp, rel)
            put(path, text)
            if not any(f.startswith(rel) for f in scan(tmp)):
                failures.append(f"missed: {rel}")
            os.remove(path)
        # A link publishes its target's path: one to a file, a broken one and one to a folder.
        for rel, target in {"docs/l.png": "/Users/" + "alice/secret", "docs/folder": tmp, "docs/ok.swift": "x.swift"}.items():
            path = os.path.join(tmp, rel)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            try:
                os.symlink(target, path)
            except OSError as refused:
                # Windows makes links only with Developer Mode or the right privilege (WinError 1314), and its git checks
                # links out as plain files anyway; the Mac's suite plants them.
                print(f"public selftest: the link {rel} not planted, this system refuses links ({refused.winerror if hasattr(refused, 'winerror') else refused.errno})")
                continue
            if not any(f.startswith(rel) for f in scan(tmp)):
                failures.append(f"missed: the link {rel}")
            os.remove(path)
    # The clone's history: a commit made there by hand, below a right one, and a message that names a home folder.
    with tempfile.TemporaryDirectory() as tmp:
        def commit(mail, message):
            subprocess.run(["git", "-C", tmp, "-c", "user.name=x", "-c", f"user.email={mail}", "commit", "-q", "--allow-empty", "-m", message],
                           check=True, env={k: v for k, v in os.environ.items() if not k.startswith("GIT_")})
        subprocess.run(["git", "init", "-q", tmp], check=True)
        commit(PUBLIC_AUTHOR[1], "Steinra 1.0.0")
        if history_faults(tmp):
            failures.append(f"a clean history was flagged: {history_faults(tmp)}")
        commit("alice" + "@example.com", "a typo")
        commit(PUBLIC_AUTHOR[1], "from /Users/" + "alice/x")
        commit(PUBLIC_AUTHOR[1], "Steinra 1.0.1")
        if len(history_faults(tmp)) != 2:
            failures.append(f"history: two faults planted, found {history_faults(tmp)}")
    # The export's target (T202, G4-1): never this repository or a folder inside or above it, never a clone of another
    # repository, never one with uncommitted work; a fresh clean clone of the public one takes it. Only asked, never run:
    # the export itself deletes.
    if not export_target_refusal(REPO) or not export_target_refusal(os.path.dirname(REPO)):
        failures.append("export: this private repository, or the folder above it, was taken as a target")
    with tempfile.TemporaryDirectory() as tmp:
        quiet = {"check": True, "capture_output": True, "env": {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}}
        subprocess.run(["git", "init", "-q", tmp], **quiet)
        if export_target_refusal(tmp):
            failures.append(f"export: a fresh clean clone was refused: {export_target_refusal(tmp)}")
        subprocess.run(["git", "-C", tmp, "remote", "add", "origin", "https://github.com/dogancanyucel/steinra.git"], **quiet)
        if export_target_refusal(tmp):
            failures.append(f"export: the public repository's clone was refused: {export_target_refusal(tmp)}")
        open(os.path.join(tmp, "draft.txt"), "w").write("uncommitted")
        if not export_target_refusal(tmp):
            failures.append("export: a clone with uncommitted work was taken; the export deletes it")
        os.remove(os.path.join(tmp, "draft.txt"))
        for other in ["https://github.com/dogancanyucel/Macos-Optimization.git", "git" + "@github.com:dogancanyucel/steinra-fork.git"]:
            subprocess.run(["git", "-C", tmp, "remote", "set-url", "origin", other], **quiet)
            if not export_target_refusal(tmp):
                failures.append(f"export: a clone of {other} was taken")
    # This file is published too, so it must pass its own scan: the first AI-credit rule held its own words in one
    # piece and made every export refuse itself (2026-11-20).
    with tempfile.TemporaryDirectory() as tmp:
        os.makedirs(os.path.join(tmp, "scripts"))
        shutil.copy(os.path.abspath(__file__), os.path.join(tmp, "scripts", "public.py"))
        if scan(tmp):
            failures.append(f"public.py fails its own scan: {scan(tmp)}")
    # README's download links: each system's own file passes; an old version's file, or a missing one, is named.
    ok = f"[a]({RELEASES}/v9.8.7/App-9.8.7.dmg) [b]({RELEASES}/v9.8.7/App-9.8.7-Setup.exe)"
    if readme_downloads(ok, "9.8.7", "9.8.7", "App"):
        failures.append(f"README downloads: a right README was flagged: {readme_downloads(ok, '9.8.7', '9.8.7', 'App')}")
    if len(readme_downloads(ok.replace("9.8.7", "9.8.6"), "9.8.7", "9.8.7", "App")) != 4:
        failures.append("README downloads: links to the previous release were not all named")
    if len(readme_downloads(ok.split(" ")[0], "9.8.7", "9.8.7", "App")) != 1:
        failures.append("README downloads: a missing Setup.exe link was not named")
    # A Windows-only release: the Mac link stays on the cask's older .dmg, the Windows link moves on.
    split = f"[a]({RELEASES}/v9.8.6/App-9.8.6.dmg) [b]({RELEASES}/v9.8.7/App-9.8.7-Setup.exe)"
    if readme_downloads(split, "9.8.6", "9.8.7", "App"):
        failures.append(f"README downloads: a one-system release was flagged: {readme_downloads(split, '9.8.6', '9.8.7', 'App')}")
    if len(readme_downloads(split, "9.8.7", "9.8.7", "App")) != 2:
        failures.append("README downloads: a Mac link behind the cask's version was not named")
    # A Mac-only release on top: the Windows Setup stays on the newest version that is not Mac only.
    log = "# C\n## 9.8.8 - d\nMac only; Windows stays on 9.8.7.\n- x\n## 9.8.7 - d\nWindows only.\n- y\n"
    if windows_version(log) != "9.8.7" or windows_version(log.replace("Mac only;", "Both;")) != "9.8.8":
        failures.append(f"windows_version: a Mac-only top release was not skipped: {windows_version(log)}")
    # The cask: a release's numbers land on their lines; a bad checksum or a second version line is refused.
    cask = open(CASK, encoding="utf-8").read()
    good = cask_with(cask, "9.8.7", "ab" * 32)
    if cask_field(good, "version") != "9.8.7" or cask_field(good, "sha256") != "ab" * 32 or "#{version}" not in good:
        failures.append("cask-set did not write the version and checksum")
    for bad in [("9.8", "ab" * 32), ("9.8.7", "xyz"), ("9.8.7", UNSET_SHA)]:
        try:
            cask_with(cask, *bad)
            failures.append(f"cask-set accepted {bad}")
        except ValueError:
            pass
    try:
        cask_with(cask + '\n  version "1.0.0"', "9.8.7", "ab" * 32)
        failures.append("cask-set accepted a cask with two version lines")
    except ValueError:
        pass
    # The command's own path, on a copy: the numbers land in the file, and a refused call leaves it as it was.
    with tempfile.TemporaryDirectory() as tmp:
        copy = os.path.join(tmp, "steinra.rb")
        shutil.copyfile(CASK, copy)
        cask_set(copy, "9.8.7", "cd" * 32)
        written = open(copy, encoding="utf-8").read()
        if cask_field(written, "version") != "9.8.7" or cask_field(written, "sha256") != "cd" * 32:
            failures.append(f"cask-set left the file without the release's numbers ({len(written)} bytes)")
        try:
            cask_set(copy, "9.8", "cd" * 32)
        except ValueError:
            pass
        if open(copy, encoding="utf-8").read() != written:
            failures.append("a refused cask-set changed the file")
    # The MCP bundle: the manifest at the release's version, the command runnable, nothing else inside.
    with tempfile.TemporaryDirectory() as tmp:
        helpers = os.path.join(tmp, "Steinra.app", "Contents", "Helpers")
        os.makedirs(helpers)
        open(os.path.join(helpers, "steinra"), "wb").write(b"#!/bin/sh\n")
        os.chmod(os.path.join(helpers, "steinra"), 0o755)
        with zipfile.ZipFile(mcpb(os.path.join(tmp, "Steinra.app"), tmp, "9.8.7")) as z:
            names = sorted(z.namelist())
            version = json.loads(z.read("manifest.json")).get("version")
            mode = z.getinfo("server/steinra").external_attr >> 16 if "server/steinra" in names else 0
        if names != ["manifest.json", "server/steinra"] or version != "9.8.7" or not mode & 0o100:
            failures.append(f"mcpb: {names}, version {version}, mode {oct(mode)}")
    entry = registry_with(json.load(open(os.path.join(MCP, "server.json"), encoding="utf-8")), "9.8.7", "cd" * 32)
    if (entry["version"], entry["packages"][0]["fileSha256"]) != ("9.8.7", "cd" * 32) or \
            not entry["packages"][0]["identifier"].endswith("/v9.8.7/steinra-mcp-9.8.7.mcpb"):
        failures.append("registry-set did not write the version, URL and checksum")
    try:
        registry_with({"packages": []}, "9.8.7", "cd" * 32)
        failures.append("registry-set accepted a server.json with no mcpb package")
    except ValueError:
        pass
    for f in failures:
        print("  " + f)
    print(f"public selftest: {len(plants)} leaks planted, {len(plants) - len([f for f in failures if f.startswith('missed')])} caught; "
          f"clean tree {'flagged' if any(f.startswith('a clean') for f in failures) else 'passed'}")
    return 1 if failures else 0


if __name__ == "__main__":
    args = sys.argv[1:]
    if args[:1] == ["scan"]:
        if args[1:] == ["--work"]:
            with tempfile.TemporaryDirectory() as tmp:
                sys.exit(report(scan(work_tree(os.path.join(tmp, "tree")))))
        if len(args) > 1:
            sys.exit(report(scan(args[1])))
        with tempfile.TemporaryDirectory() as tmp:
            sys.exit(report(scan(head_tree(os.path.join(tmp, "tree")))))
    if args[:1] == ["export"] and len(args) >= 2:
        sys.exit(export(os.path.abspath(args[1]), "--commit" in args))
    if args[:1] == ["cask-set"] and len(args) == 3:
        try:
            cask_set(CASK, args[1], args[2])
        except ValueError as e:
            sys.exit(f"public: {e}")
        print(f"public: cask set to {args[1]}")
        sys.exit(0)
    if args[:1] == ["tap"] and len(args) == 2:
        sys.exit(tap(os.path.abspath(args[1])))
    if args[:1] == ["mcpb"] and len(args) in (2, 3):
        app = os.path.abspath(args[1])
        out = os.path.abspath(args[2]) if len(args) == 3 else os.path.join(REPO, "dist")
        try:
            path = mcpb(app, out, changelog_version())
        except ValueError as e:
            sys.exit(f"public: {e}")
        # The checksum first: the path may hold spaces (this repository's folder does), and `read sha path` keeps them.
        print(f"{hashlib.sha256(open(path, 'rb').read()).hexdigest()} {path}")
        sys.exit(0)
    if args[:1] == ["registry-set"] and len(args) == 3:
        server = os.path.join(MCP, "server.json")
        try:
            entry = registry_with(json.load(open(server, encoding="utf-8")), args[1], args[2])
        except ValueError as e:
            sys.exit(f"public: {e}")
        open(server, "w", encoding="utf-8", newline="\n").write(json.dumps(entry, indent=2, ensure_ascii=False) + "\n")
        print(f"public: server.json set to {args[1]}")
        sys.exit(0)
    if args == ["selftest"]:
        sys.exit(selftest())
    sys.exit(__doc__)
