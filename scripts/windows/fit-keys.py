"""Maps each translated text a `--fit-check` result lists to its catalogue key and the Windows lines that draw it (T185).

python -I scripts/windows/fit-keys.py <file>
A text built from a template ({count}, {app}) is matched by its fixed parts; one with no key is machine data or a
formatted value, printed as such.
"""
import collections
import json
import pathlib
import re
import sys

root = pathlib.Path(__file__).resolve().parents[2]
strings = root / "Resources" / "Strings"
sources = sorted((root / "Sources" / "PulseWin").glob("*.swift"))
source_text = {p.name: p.read_text(encoding="utf-8").splitlines() for p in sources}


def catalogue(language):
    path = strings / f"{language}.json"
    if not path.exists():
        return {}
    data = json.loads(path.read_text(encoding="utf-8"))
    out = {}
    for key, value in data.items():
        if isinstance(value, dict):
            value = value.get("value")
        if isinstance(value, str):
            out[key] = value
    return out


def matches(template, text):
    parts = re.split(r"\{[^}]*\}", template)
    pattern = ".*".join(re.escape(p) for p in parts)
    return re.fullmatch(pattern, text, re.IGNORECASE | re.DOTALL) is not None


def main():
    cuts = collections.defaultdict(list)
    for line in open(sys.argv[1], encoding="utf-8"):
        parts = line.rstrip("\n").split("\t")
        if len(parts) >= 5:
            cuts[parts[0]].append(parts)
    keys = collections.defaultdict(lambda: [0, 0, "", ""])  # lines, worst overrun, worst language, page
    loose = collections.Counter()
    for language, rows in cuts.items():
        table = catalogue(language)
        for row in rows:
            text, over = row[-1], int(row[2])
            found = [k for k, v in table.items() if v.upper() == text.upper()] or \
                    [k for k, v in table.items() if "{" in v and matches(v, text)]
            if not found:
                loose[(row[1], text if "\\" not in text else "<path>")] += 1
                continue
            for key in found:
                entry = keys[key]
                entry[0] += 1
                if over > entry[1]:
                    entry[1], entry[2], entry[3] = over, language, row[1]
    for key, (count, over, language, page) in sorted(keys.items(), key=lambda kv: -kv[1][0]):
        where = [f"{name}:{i + 1}" for name, lines in source_text.items()
                 for i, l in enumerate(lines) if f".{key})" in l or f".{key}," in l]
        print(f"{key}\t{count} lines\tworst {language} +{over} on {page}\t{' '.join(where[:4])}")
    print("-- no key:")
    for (page, text), n in loose.most_common(25):
        print(f"{page}\t{n}\t{text}")


main()
