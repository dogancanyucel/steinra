#!/usr/bin/env python3
"""Which lines the source tests look for a change has taken away, told in a second and not at the end of the suite.

Some tests read the app's own sources (it has no test module) and hold a line of them word for word: `source.contains("let value = ...")`. A change that says the same
otherwise turns them red after a build and a whole run (T304, 2026-12-25: 3.6 minutes for one moved line). This holds every such string of Tests/ against the files
changed since a commit: one that stood in a changed file and stands in no source any more is named with its test; so is one a test wants absent (`!x.contains(`) that has come in.
A hint, not a verdict: a test may look in another file, or have been changed for it already.
Held against each source as it is and with its comments out, as most of these tests read it, and a string joined from parts (`"..." + first + "\n"`) is held whole: a line put between two
others left both parts standing, and the check said 0 (T361, 2026-12-28).

Usage: python3 -I scripts/anchors.py [commit, else the last pushed one, else HEAD]   ·   python3 -I scripts/anchors.py --selftest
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


def value(m):
    return m.group("raw") if m.group("raw") is not None else unescaped(m.group("plain"))


def joined(line, m, names):
    """The string that begins at this literal with what is added to it on the line: other literals, and names that stand for one. What nobody knows ends it."""
    text, at = value(m), m.end()
    while text is not None:
        plus = re.compile(r"\s*\+\s*").match(line, at)
        if not plus:
            break
        part, name = STRING.match(line, plus.end()), re.compile(r"\w+(?![\w.(\[])").match(line, plus.end())
        more = value(part) if part else names.get(name.group(0)) if name else None
        if more is None:
            break
        text, at = text + more, (part or name).end()
    return text


def anchors(test):
    """(line number, the string, wanted absent) of each string a test may look for."""
    out, names = [], {}
    for n, line in enumerate(test.splitlines(), 1):
        code = line.lstrip()
        if code.startswith("//"):
            continue
        if re.search(r"\bfunc\b", code):
            names = {}
        for m in STRING.finditer(line):
            before = line[:m.start()]
            named = re.search(r"(\w+)\s*=\s*$", before)
            if named:
                names[named.group(1)] = joined(line, m, names) if not re.match(r"\s*\+", line[m.end():]) else None
            call = re.search(r"(!?)\s*(?:try\s+)?[\w.()\[\]\"/ ]*contains\($", before)
            for text in dict.fromkeys((value(m), joined(line, m, names))):
                if text is not None and len(text.strip()) >= SHORTEST:
                    out.append((n, text, bool(call and call.group(1))))
    return out


def bare(text):
    """A source as `MeasuringCopyTests.source` and its like hand it to a test: every line up to its comment."""
    return "\n".join(line.split("//")[0] for line in text.split("\n"))


def broken(old, new, everywhere, tests):
    """old, new: the changed files' texts, by path. everywhere: every source's text as it is now. tests: by path."""
    # A line without its comment stands in the source as well: only what goes over a line's end is looked for in the texts with their comments out.
    raw = ("\0".join(old.values()), "\0".join(new.values()), everywhere)
    whole = tuple("\0".join([text, *map(bare, texts.values())]) for text, texts in zip(raw, (old, new))) + ([*everywhere, *map(bare, everywhere)],)
    out = []
    for path, text in sorted(tests.items()):
        for n, words, absent in anchors(text):
            before, after, others = whole if "\n" in words else raw
            if not absent and words in before and words not in after and not any(words in s for s in others):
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
    test = 'x\n// "a comment naming let gone = one"\n#expect(page.contains("let gone = one") && !page.contains("a new bad line"))\n#expect(a.contains("line one\\nline two") && b.contains(#"raw(\\.key) stays"#))\n#expect(c.contains("made \\(name) here"))\nfunc b() {\n    let first = "lookNow(it)"\n#expect(main.contains("draw(window)\\n" + first + "\\n") && main.contains("draw(window)\\n" + other))\n#expect(main.contains("the first line \\n\\nand the next"))\n}\n'
    old = {"a.swift": "let gone = one\nline one\nline two\nraw(\\.key) stays\nmoved to another file\n"}
    cases = [
        ("nothing changed", old, old, [], []),
        ("a line gone", old, {"a.swift": old["a.swift"].replace("let gone = one", "let gone = 1")}, [], [("T.swift", 3, "gone", "let gone = one")]),
        ("moved to another source", old, {"a.swift": old["a.swift"].replace("let gone = one", "")}, ["let gone = one"], []),
        ("two lines torn apart", old, {"a.swift": old["a.swift"].replace("line one\n", "line one\n\n")}, [], [("T.swift", 4, "gone", "line one\nline two")]),
        ("what must be absent has come", old, {"a.swift": old["a.swift"] + "a new bad line"}, [], [("T.swift", 3, "has come in", "a new bad line")]),
        ("a line put before one the test joins by name", {"a.swift": "draw(window)\nlookNow(it)\n"}, {"a.swift": "draw(window)\nread(it)\nlookNow(it)\n"}, [],
         [("T.swift", 8, "gone", "draw(window)\nlookNow(it)\n")]),
        ("a line put between two with a comment between them", {"a.swift": "the first line // why\n// More of why.\nand the next\n"},
         {"a.swift": "the first line // why\nput(here)\n// More of why.\nand the next\n"}, [], [("T.swift", 9, "gone", "the first line \n\nand the next")]),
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
    base = argv[0] if argv else git("merge-base", "HEAD", "@{upstream}").strip() or "HEAD"  # what was pushed of this branch, not what the other machine has pushed since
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
