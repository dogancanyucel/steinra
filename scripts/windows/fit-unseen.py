"""Which sentences the Windows text check never measured (T260, T261). "0 cuts" says nothing of a sentence no paint drew.

powershell -File scripts/windows/fit-check.ps1            runs this at its end, on the texts of its English copy
python -I scripts/windows/fit-unseen.py <texts> [--all]   by hand; --all: also what is left out below
Every key of the English catalogue that Windows' code names (Sources/PulseWin, and what it calls in Sources/PulseText) and
no measured text matches is told by how it is said:
  wraps    each line that says it wraps it: only a word longer than the room runs out, and the check measures every
           sentence word by word (its place "words")
  asked    in a question, a notice or a dialog's button: Windows draws and wraps them itself
  spoken   to a screen reader, drawn nowhere
  the Mac's   MAC and MAC_KEYS below: Windows never comes to say it, or only in the weekly report's file
  drawn    everything else: a page draws it in a state the check does not make. FitStates.swift wants that state.
Exit 0: nothing in "drawn". 3: something is. Anything else: it could not look (python itself ends 1).
"""
import collections
import functools
import io
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
ORDER = ["drawn", "wraps", "asked", "spoken", "the Mac's"]
NAME = re.compile(r"\.([a-z][A-Za-z0-9]+)\b")
CASE = re.compile(r"\bcase (?:let )?\.\w+")
FUNCTION = re.compile(r"\b(?:func|var)\s+(\w+)")
TYPE = re.compile(r"^(?:public |private |final )*(?:extension|enum|struct|class)\s+([\w.]+)")
PART = re.compile(r"\b(Drawn)\(box:")
WRAPS = re.compile(r"\.wrapped\(|\.state\(|statusCard\(|drawWrapped\(|drawUpdateLine\(|wrappedHeight\(|\bnote\(|(?:Message|News)\b[^=\n]* = |\bsay\w*\(")
SPOKEN = re.compile(r"Drawn\(box:|\blet (?:said|spoken|help|unseen)\b|\bspoken\.append|alsoSaid|: \(\.\w+(?:Down|Up), t\(")
ASKED = re.compile(r"\bconfirm\(|\baskFromPreview\(|\bask\(|[Tt]oast\w*\(|\bring\(|MessageBox|TaskDialog|SetOkButtonLabel|SetWindowTextW")
NEWS = re.compile(r"(?:Message|News)\b[^=\n]* = ")
WORDS = re.compile(r"-> String\??|: String\??\s*\{")

# What only the Mac says although both systems are built from the file, read on 2026-12-24 where each is made: a whole type, or one function of it. A new
# sentence of a page's stands in "drawn" until it is measured or written here.
MAC = {
    "DiskCategory": "Clean up disk's sections there; Windows has WinDiskCategory", "DiskNote": "WinDiskNote here", "DiskWarning": "a model of his Mac's",
    "OwnFolders.RefusedFolder": "WinDiskWords.notAdded here", "SSDGroup": "Whole SSD; Windows measures by WinDriveSection", "SSDRow": "as SSDGroup", "SSDPart": "as SSDGroup",
    "SSDWords.size": "as SSDGroup", "SSDWords.accessOff": "Full Disk Access", "RunningEntry": "Free up memory's list there; Windows has WinFreeUp.Row", "RunningEntry.Note": "as RunningEntry",
    "SafeServices": "macOS's own services", "Candidate": "as RunningEntry", "QuitOffers.News": "Windows' pages say it themselves", "LongJob": "render-run's status file, the Mac's jobs' alone",
    "LongJobs": "as LongJob", "WidgetWords": "the widgets", "WidgetStatus.Pressure": "the widgets", "PressureLevel": "the widgets", "UpdateAppsWords": "Homebrew's packages",
    "HealthWords.battery": "WinHealthWords here", "HealthWords.backup": "Time Machine", "HealthWords.updates": "WinHealthWords here", "HealthWords.login": "WinHealthWords here",
    "HealthWords.homebrew": "Homebrew", "HealthWords.support": "Homebrew", "HealthWords.appStore": "the App Store", "SlowCause": "Windows names a stuck crash reporter alone",
    "AlertKind": "the report's file", "WeeklyReport.markdown": "the report's file", "WeeklyReport.noAlertText": "the report's file", "WeeklyReport.usedChangeText": "the report's file",
}
# Single words of a type both systems have.
MAC_KEYS = {
    "alertLeakBodyPage": "a page of Safari's", "alertPressureBody": "macOS compresses", "alertDiskTitle": "alertDiskTitleWindows here", "alertDiskFillingMemory": "alertDiskFillingPageFile here", "alertTestBody": "--alert-selftest",
    "alertTestTitle": "--alert-selftest", "crashesPartWidget": "the widget", "warningHeat": "Windows tells no app of heat", "gateWaitHeat": "gateWaitHot here", "groupElectron": "WinGroups",
    "groupXcode": "Xcode", "ideaCloseCounter": "swap", "ideaCloseSwap": "swap", "ideaCachesWhat": "ideaCachesWhatWindows here", "ideaScanWhat": "ideaScanWhatWindows here",
    "cardSoC": "cardTemperature here", "groupKernelAndRoot": "RunningList's", "appWebContent": "Safari's", "languageMac": "languageWindows here", "loginDisabled": "launchd",
    "workPausedHolds": "Windows takes a paused job's memory from it: workPaused here",
    **dict.fromkeys(["diskLabelBrokenSimRuntime", "diskLabelEmptyArchiveDay", "diskLabelSimRuntime", "diskLabelSimulatorNoRuntime", "diskFactArchived", "diskFactBuilt", "diskFactDeviceRunsIt",
                     "diskFactNewestArchive", "diskFactNoDeviceRunsIt", "diskFactRuntimeGone"], "Xcode"),
    **dict.fromkeys(["diskLabelSnapshot", "diskLabelTrashEntries", "diskLabelHuggingFaceUnused", "diskFactEmptyFolder", "diskFactFinished", "diskFactInTheTrash", "diskFactNoModelUsesThem",
                     "diskFactProjectGone"], "no rule of Windows' scan makes it"),
}
# Words whose callers their names do not tell: a type's, a shared function's, or a page's own function's (`updNews`, `bgNews` and `diskMessage` take them).
WRAPPED = {"Refusal", "PlainError", "DiskProblem", "DiskFailure", "OwnFolderRefusal", "WinFreeUp.Note", "UpdateWords", "WinDiskWords.notAdded", "WinDiskWords.refusal", "installOutcome", "done"}
# What a notification says: Windows draws it (JobMessages.swift).
TOLD = {"JobMessage.words"}
READ_ALOUD = {"HealthWords.status", "CrashWords.unseen", "MenuLabel.spoken", "LabelItem.spoken", "name", "spoken", "swatchNames"}


def bare(source):
    """Swift line for line without its comments (a sentence naming a key is no use of it) and without what only the Mac compiles."""
    out, skips = [], []
    for line in source.splitlines():
        line = line.split("//")[0]
        head = line.strip()
        if head.startswith("#if"):
            skips.append("the Mac" if re.search(r"canImport\((?:PulseProbes|Darwin|AppKit|SwiftUI)\)|os\(macOS\)", head) else "Windows" if "os(Windows)" in head else "")
        elif head.startswith("#else") and skips:
            skips[-1] = {"the Mac": "Windows", "Windows": "the Mac", "": ""}[skips[-1]]
        elif head.startswith("#endif") and skips:
            skips.pop()
        out.append("" if "the Mac" in skips or head.startswith("#") else line)
    return out


def blocks(lines, head):
    """(name, first line, last line) of each block `head` begins, by its braces; the first may stand up to three lines below the head."""
    out = []
    for n, line in enumerate(lines):
        for m in head.finditer(line):
            depth, opened = 0, False
            for end in range(n, len(lines)):
                text = lines[end][m.start():] if end == n else lines[end]
                if not opened and (end > n + 3 or (end == n and "{" not in text and re.search(r"[:=]", text) and "func" not in line)):
                    break
                opened = opened or "{" in text
                depth += text.count("{") - text.count("}")
                if opened and depth <= 0:
                    out.append((m.group(1), n, end))
                    break
    return out


class Source:
    def __init__(self, path):
        self.lines = bare(path.read_text(encoding="utf-8"))
        self.functions, self.types = blocks(self.lines, FUNCTION), blocks(self.lines, TYPE)
        # What a drawn part tells a screen reader stands in its closure, over as many lines as it needs.
        self.aloud = {n for _, first, last in blocks(self.lines, PART) for n in range(first, last + 1)}

    @staticmethod
    def inside(spans, n):
        return min((s for s in spans if s[1] <= n <= s[2]), key=lambda s: s[2] - s[1], default=("", n, n))

    def body(self, span):
        return "\n".join(self.lines[span[1]:span[2] + 1])


def main():
    catalogue = json.loads((ROOT / "Resources/Strings/en.json").read_text(encoding="utf-8"))
    catalogue = {k: v["value"] if isinstance(v, dict) else v for k, v in catalogue.items()}
    with open(sys.argv[1], encoding="utf-8") as f:
        rows = [line.rstrip("\n").split("\t") for line in f if line.startswith("en\t")]
    texts = {r[5] for r in rows if r[1] != "words"}
    if not texts or not any(r[1] == "words" for r in rows):
        raise SystemExit("no English text, or none word by word, in " + sys.argv[1])
    pages, words = ({p.name: Source(p) for p in sorted((ROOT / "Sources" / folder).glob("*.swift"))} for folder in ("PulseWin", "PulseText"))
    # Where each word of the pages' code stands: (file, line).
    at = collections.defaultdict(set)
    for file, page in pages.items():
        for n, line in enumerate(page.lines):
            for word in set(re.findall(r"\w+", line)):
                at[word].add((file, n))

    @functools.lru_cache(maxsize=None)
    def called(name):
        """How a page's own word function is said: as its callers say it."""
        hows = {stands(f, n, name) for f, n in at[name] if Source.inside(pages[f].functions, n)[0] != name}
        return next((o for o in ORDER if o in hows), "drawn")

    @functools.lru_cache(maxsize=None)
    def stands(file, n, asker=""):
        """How the words on line `n` of a page are said."""
        page = pages[file]
        span = Source.inside(page.functions, n)
        near, body = "\n".join(page.lines[max(0, n - 1):n + 2]), page.body(span)
        if n in page.aloud or span[0] in READ_ALOUD or SPOKEN.search(page.lines[n]) or any(w in near for w in READ_ALOUD if w.endswith("Names")):
            return "spoken"
        if WRAPS.search(near) or span[0] in WRAPPED:
            return "wraps"
        if ASKED.search(body):
            return "asked"
        if NEWS.search(body):
            return "wraps"
        return called(span[0]) if span[0] and span[0] != asker and WORDS.search(page.lines[span[1]]) else "drawn"

    uses, calls = collections.defaultdict(set), collections.defaultdict(set)
    for file, page in pages.items():
        for n, line in enumerate(page.lines):
            names = NAME.findall(CASE.sub("case", line))
            if not names or Source.inside(page.functions, n)[0] in ("isLook", "isOnlyRead", "id"):  # cases of the same name
                continue
            how = stands(file, n)
            for name in names:
                calls[name].add(how)
                if name in catalogue:
                    uses[name].add((how, file, str(n + 1)))
    # The shared words Windows' pages come to, by the name they are called with, and what those call in turn.
    shared = [(Source.inside(s.types, span[1])[0], span[0], file, set(NAME.findall(s.body(span))) | set(re.findall(r"\b([a-z]\w+)\(", s.body(span))))
              for file, s in words.items() for span in s.functions]
    makers = {name for _, name, _, _ in shared}
    grew = True
    while grew:
        grew = False
        for _, name, _, says in shared:
            for other in (says & makers) - set(catalogue) if name in calls else ():
                if calls[name] - calls[other]:
                    calls[other] |= calls[name]
                    grew = True
    for kind, name, file, says in shared:
        whose = {kind, kind + "." + name}
        for how in ["the Mac's"] if whose & set(MAC) else ["wraps"] if whose & WRAPPED else ["spoken"] if whose & READ_ALOUD else ["asked"] if whose & TOLD else calls.get(name, ()):
            for key in says & set(catalogue) if name in calls else ():
                uses[key].add((how, file, (kind + "." if kind else "") + name))

    # A caption is drawn in capitals, a template with its numbers and names in place, a list or a fact line joined to others.
    joined, whole = "\0".join(sorted(t.lower() for t in texts)), {piece for t in texts for piece in [t.lower(), *t.lower().split(" \u00b7 ")]}

    def is_measured(sentence):
        s = sentence.lower()
        parts = [re.escape(x) for x in re.split(r"\{[^}]*\}", s)]
        return s in whole or len(max(parts, key=len)) > 3 and re.search("[^\0]{1,400}?".join(parts), joined) is not None

    groups = collections.defaultdict(list)
    for key, places in uses.items():
        if not is_measured(catalogue[key]):
            how = "the Mac's" if key in MAC_KEYS else min((p[0] for p in places), key=ORDER.index)
            groups[how].append((*min(p for p in places if p[0] == how or key in MAC_KEYS)[1:], key))
    print(f"{len(uses)} sentences Windows' code names, {len(uses) - sum(map(len, groups.values()))} measured; not measured: " + ", ".join(f"{len(groups[o])} {o}" for o in ORDER))
    for how in ORDER if "--all" in sys.argv else ORDER[:1]:
        for file, place, key in sorted(groups[how]):
            print(f"  {how:<10} {file:<24} {place:<30} {key:<36} {catalogue[key][:100]}")
    return 3 if groups["drawn"] else 0


if __name__ == "__main__":
    sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8")
    sys.exit(main())
