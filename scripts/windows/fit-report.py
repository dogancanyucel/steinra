"""Summarises a `--fit-check` result (scripts/windows/fit-check.ps1, T185).

python -I scripts/windows/fit-report.py <file> [language ...]
Counts per page and per kind, then each distinct text (by page) with its language count and widest overrun; with
languages given, only their lines. A text holding a path (a backslash) or seen in English too is machine data, listed
apart: its cut is a name's, not a translation's.
"""
import collections
import sys


def main():
    path, wanted = sys.argv[1], set(sys.argv[2:])
    rows = []
    with open(path, encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\n").split("\t")
            if len(parts) < 5:
                print(line.strip())
                continue
            language, page, over, room, *rest = parts
            kind = rest[0] if len(rest) == 2 else "?"
            text = rest[-1]
            rows.append((language, page, int(over), int(room), kind, text))
    english = {r[5] for r in rows if r[0] == "en"}
    machine = [r for r in rows if "\\" in r[5] or r[5] in english]
    words = [r for r in rows if r not in machine]
    print("pages:", dict(collections.Counter(r[1] for r in words).most_common()))
    print("kinds:", dict(collections.Counter(r[4] for r in words).most_common()))
    print("machine data:", len(machine), dict(collections.Counter(r[1] for r in machine).most_common()))
    shown = [r for r in words if not wanted or r[0] in wanted]
    groups = collections.defaultdict(list)
    for r in shown:
        groups[(r[1], r[4], r[3])].append(r)
    for (page, kind, room), items in sorted(groups.items(), key=lambda g: (g[0][0], -len(g[1]))):
        worst = max(items, key=lambda r: r[2])
        print(f"{page}\t{kind}\troom {room}\t{len(items)} lines\tworst {worst[0]} +{worst[2]}: {worst[5]}")


main()
