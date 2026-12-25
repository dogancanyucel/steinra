#!/usr/bin/env python3
"""Which lines the source tests look for a change has taken away, told in a second and not at the end of the suite.

Some tests read the app's own sources (it has no test module) and hold a line of them word for word: `source.contains("let value = ...")`. A change that says the same
otherwise turns them red after a build and a whole run (T304, 2026-12-25: 3.6 minutes for one moved line). This holds every such string of Tests/ against the files
changed since a commit: one that stood in a changed file and stands in no source any more is named with its test; so is one a test wants absent (`!x.contains(`) that has come in.
A hint, not a verdict: a test may look in another file, or have been changed for it already.

Usage: python3 -I scripts/anchors.py [commit, else HEAD]   ·   python3 -I scripts/anchors.py --selftest
Exit 1 when it names any."""
import os
import re
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FOLDERS = ("Sources", "scripts", "packaging")
SHORTEST = 12  # "\n}\n", "Thread {": too common to say anything
# A string of Swift's, raw (#"..."#) or not, on one line. What holds \( ) is made as the test runs and is left out.
STRING = re.compile(r'#"(?P<raw>[^\n]*?)"#|(?<!#)"(?P<plain>(?:[^"\\\n]|\\.)*)"')
ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", '"': '"', "'": "'", "\\": "\\"}


def unescaped(text):
    """The string a plain Swift literal stands for; None when it holds a value."""
    if "\\(" in text:
        return None
    text = re.sub(r"\\u\{([0-9A-Fa-f]+)\}", lambda m: chr(int(m.group(1), 16)), text)
    return re.sub(r"\\(.)", lambda m: ESCAPES.get(m.group(1), m.group(0)), text)


def anchors(test):
    """(line number, the string, wanted absent) of each string a test may look for."""
    out = []
    for n, line in enumerate(test.splitlines(), 1):
        code = line.lstrip()
        if code.startswith("//"):
            continue
        for m in STRING.finditer(line):
            text = m.group("raw") if m.group("raw") is not None else unescaped(m.group("plain"))
            if text is None or len(text.strip()) < SHORTEST:
                continue
            before = line[:m.start()]
            call = re.search(r"(!?)\s*(?:try\s+)?[\w.()\[\]\"/ ]*contains\($", before)
            out.append((n, text, bool(call and call.group(1))))
    return out


def broken(old, new, everywhere, tests):
    """old, new: the changed files' texts, by path. everywhere: every source's text as it is now. tests: by path."""
    before, after = "\0".join(old.values()), "\0".join(new.values())
    out = []
    for path, text in sorted(tests.items()):
        for n, words, absent in anchors(text):
            if not absent and words in before and words not in after and not any(words in s for s in everywhere):
                out.append((path, n, "gone", words))
            elif absent and words in after and words not in before:
                out.append((path, n, "has come in", words))
    return out


def git(*args):
    return subprocess.run(["git", "-C", REPO, *args], capture_output=True, check=False).stdout.decode("utf-8", "replace")


def read(path):
    try:
        with open(os.path.join(REPO, path), encoding="utf-8", errors="replace", newline="") as f:
            return f.read().replace("\r\n", "\n")
    except OSError:
        return ""


def files(folder, ends):
    for at, _, names in os.walk(os.path.join(REPO, folder)):
        for name in names:
            if name.endswith(ends):
                yield os.path.relpath(os.path.join(at, name), REPO).replace("\\", "/")


def selftest():
    test = 'x\n// "a comment naming let gone = one"\n#expect(page.contains("let gone = one") && !page.contains("a new bad line"))\n#expect(a.contains("line one\\nline two") && b.contains(#"raw(\\.key) stays"#))\n#expect(c.contains("made \\(name) here"))\n'
    old = {"a.swift": "let gone = one\nline one\nline two\nraw(\\.key) stays\nmoved to another file\n"}
    cases = [
        ("nothing changed", old, old, [], []),
        ("a line gone", old, {"a.swift": old["a.swift"].replace("let gone = one", "let gone = 1")}, [], [("T.swift", 3, "gone", "let gone = one")]),
        ("moved to another source", old, {"a.swift": old["a.swift"].replace("let gone = one", "")}, ["let gone = one"], []),
        ("two lines torn apart", old, {"a.swift": old["a.swift"].replace("line one\n", "line one\n\n")}, [], [("T.swift", 4, "gone", "line one\nline two")]),
        ("what must be absent has come", old, {"a.swift": old["a.swift"] + "a new bad line"}, [], [("T.swift", 3, "has come in", "a new bad line")]),
        ("a raw string gone", old, {"a.swift": old["a.swift"].replace("raw(", "row(")}, [], [("T.swift", 4, "gone", "raw(\\.key) stays")]),
    ]
    bad = 0
    for name, before, after, others, want in cases:
        got = broken(before, after, list(after.values()) + others, {"T.swift": test})
        if got != want:
            bad += 1
            print(f"FAILED {name}: {got}")
    print(f"anchors selftest: {len(cases) - bad} of {len(cases)}")
    return 1 if bad else 0


def main(argv):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    if "--selftest" in argv:
        return selftest()
    base = argv[0] if argv else "HEAD"
    changed = [p for p in git("diff", "--name-only", base, "--", *FOLDERS).splitlines() if p]
    if not changed:
        print("anchors: no source changed")
        return 0
    old = {p: git("show", f"{base}:{p}").replace("\r\n", "\n") for p in changed}
    new = {p: read(p) for p in changed}
    everywhere = [read(p) for folder in FOLDERS for p in files(folder, (".swift", ".sh", ".ps1", ".py", ".rb", ".iss"))]
    found = broken(old, new, everywhere, {p: read(p) for p in files("Tests", ".swift")})
    for path, n, what, words in found:
        print(f"{path}:{n} looks for a line that {'is gone' if what == 'gone' else 'has come in'}: {words.strip()[:150]!r}")
    print(f"anchors: {len(found)} of the source tests' lines broken by {len(changed)} changed files")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
