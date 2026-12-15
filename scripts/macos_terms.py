#!/usr/bin/env python3
"""macOS's own names for what Steinra's sentences point at (T20), read from this Mac, in every language macOS speaks.

Why it exists: a sentence like "Allow it in System Settings › Privacy & Security › Automation" is only useful if each
name is the one the owner's Mac shows. Cairn translated sixteen languages with such names written from memory and 54
sentences named settings the learner's Mac does not show (Cairn macos_terms.py, 2026-11-10). The names are read from
the system's own tables, never typed.

    python3 -I scripts/macos_terms.py --refresh
        reads this Mac's tables and writes scripts/macos-terms.json (run after a macOS update; the file says which macOS)
    python3 -I scripts/macos_terms.py --show <code>
        prints one language's names for its translator — English's for a language macOS does not speak, since that is
        what its users' Macs show (a Mac set up in a language macOS lacks shows English)
"""
import glob
import json
import pathlib
import plistlib
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
TERMS = HERE / "macos-terms.json"
LANGUAGES = HERE.parent / "shared-vectors/app-languages.json"

# (English name, where it lives, the table key) — each read from one table so a word with two meanings elsewhere
# ("Options", "Quit") is the one Steinra means.
SOURCES = [
    ("System Settings", "/System/Applications/System Settings.app/Contents/Resources/InfoPlist.loctable", "CFBundleName"),
    ("Notifications", "/System/Library/ExtensionKit/Extensions/NotificationsSettings.appex/Contents/Resources/InfoPlist.loctable", "CFBundleDisplayName"),
    ("Privacy & Security", "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex/Contents/Resources/InfoPlist.loctable", "CFBundleDisplayName"),
    ("Automation", "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex/Contents/Resources/Localizable.loctable", "AUTOMATION"),
    ("Login Items & Extensions", "/System/Library/ExtensionKit/Extensions/LoginItems.appex/Contents/Resources/Localizable.loctable", "Login Items & Extensions"),
    ("Show in Finder", "/System/Library/ExtensionKit/Extensions/LoginItems.appex/Contents/Resources/Localizable.loctable", "Show in Finder"),
    ("Force Quit", "/System/Library/CoreServices/loginwindow.app/Contents/Resources/loginwindow.loctable", "FORCEQUIT_BUTTON"),
    # The menus SwiftUI draws for the app (languageMenusNote) and the buttons of macOS's notification request.
    ("Edit", "/System/Library/Frameworks/SwiftUI.framework/Resources/MainMenu.loctable", "Edit"),
    ("Window", "/System/Library/Frameworks/SwiftUI.framework/Resources/MainMenu.loctable", "Window"),
    # The app menu's Settings… item (T60): the sidebar's and the preview's gear name the same window as that item does.
    ("Settings", "/System/Library/Frameworks/SwiftUI.framework/Resources/MainMenu.loctable", "Settings…"),
    # Quit: AppKit's bare command first; SwiftUI's "Quit %@" wraps the name in some languages („%@“ beenden, %@を終了),
    # so it is read only where AppKit has no row (pt_BR) — the first source with a row wins.
    ("Quit", "/System/Library/Frameworks/AppKit.framework/Resources/Document.loctable", "Quit"),
    ("Quit", "/System/Library/Frameworks/SwiftUI.framework/Resources/MainMenu.loctable", "Quit %@"),
    ("Options", "/System/Library/CoreServices/NotificationCenter.app/Contents/Resources/Localizable.loctable", "Options"),
    ("Allow", "/System/Library/CoreServices/NotificationCenter.app/Contents/Resources/Localizable.loctable", "Allow"),
    # System Settings → Battery's own control (T32), read from Shortcuts' action names: the Battery pane's intents table
    # has it too, but its Polish row is the verb "Zmień limit" (change the limit), wrong in a status line (2026-11-18).
    ("Charge Limit", "/System/Library/PrivateFrameworks/ActionKit.framework/Resources/AppIntents.loctable", "Charge Limit"),
    # The health check's rows (T33): the app, the backup feature and the settings page as macOS names them.
    ("Disk Utility", "/System/Applications/Utilities/Disk Utility.app/Contents/Resources/InfoPlist.loctable", "CFBundleDisplayName"),
    ("Time Machine", "/System/Library/ExtensionKit/Extensions/TimeMachineSettings.appex/Contents/Resources/InfoPlist.loctable", "CFBundleDisplayName"),
    ("Software Update", "/System/Library/ExtensionKit/Extensions/SoftwareUpdateSettingsExtension.appex/Contents/Resources/InfoPlist.loctable", "CFBundleDisplayName"),
    # The whole-SSD view (T138): the privacy setting it asks for and Storage settings' name for what it splits.
    ("Full Disk Access", "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex/Contents/Resources/Localizable.loctable", "ALL_FILES"),
    ("System Data", "/System/Library/PrivateFrameworks/StorageManagement.framework/Resources/Localizable.loctable", "DISK_OTHER"),
]
# Finder keeps its commands in one compiled .strings per language. The Trash is Finder's own name for the place (N39):
# AppKit's "Trash" entry is a button and reads "Delete" in British English, where Finder shows "Bin" (2026-11-14).
FINDER = [("Trash", "N39"), ("Move to Trash", "N153"), ("Empty Trash", "N157")]
FINDER_TABLE = "/System/Library/CoreServices/Finder.app/Contents/Resources/{}.lproj/LocalizableMerged.strings"
# The home folder's own folders as Finder names them (T137: "Library" is "Biblioteca" in Spanish, "资源库" in Chinese);
# the translators of diskRefusedLibrary read these by hand, and one wrote Ukrainian's in another case (2026-12-15).
# T138's whole-SSD view names the folders Full Disk Access opens and the Applications folder.
FOLDERS = [("Library", "Library"), ("Applications", "Applications"), ("Desktop", "Desktop"), ("Documents", "Documents"),
           ("Downloads", "Downloads"), ("Pictures", "Pictures"), ("Movies", "Movies"), ("Music", "Music")]
FOLDER_TABLE = "/System/Library/CoreServices/SystemFolderLocalizations/{}.lproj/SystemFolderLocalizations.strings"
# Steinra's code where the system's table key differs.
TABLE_KEYS = {"pt": ["pt_BR", "pt"], "nb": ["no", "nb"], "zh-Hans": ["zh_CN", "zh-Hans"], "zh-Hant": ["zh_TW", "zh-Hant"],
              "en-GB": ["en_GB"], "es": ["es"], "fil": [], "tl": []}


def normal(text):
    # "Quit %@" is the menu item with the app's name; a sentence names the command alone ("Çık: %@" → "Çık").
    # A menu item's ellipsis goes too: "…", and "⋯" (U+22EF), which Traditional Chinese writes ("設定⋯", T60).
    text = text.replace("%@", "").replace("\u200e", "").replace("\u200f", "")
    return (text.replace(" ", " ").replace(" ", " ").replace("­", "").rstrip("…⋯").strip()).rstrip(":").strip()


def refresh():
    codes = [entry["code"] for entry in json.loads(LANGUAGES.read_text(encoding="utf-8"))["languages"]]
    tables = {}
    for name, path, key in SOURCES:
        table = plistlib.load(open(path, "rb"))
        for language, entries in table.items():
            if isinstance(entries, dict) and isinstance(entries.get(key), str):
                tables.setdefault(language, {}).setdefault(name, normal(entries[key]))
    for table_path, entries in ((FINDER_TABLE, FINDER), (FOLDER_TABLE, FOLDERS)):
        for folder in glob.glob(table_path.format("*")):
            language = pathlib.Path(folder).parent.name.removesuffix(".lproj")
            try:
                strings = plistlib.load(open(folder, "rb"))
            except Exception:  # a table that is not a property list holds none of the names
                continue
            for name, key in entries:
                if isinstance(strings.get(key), str):
                    tables.setdefault(language, {})[name] = normal(strings[key])
    names = list(dict.fromkeys([n for n, _, _ in SOURCES] + [n for n, _ in FINDER] + [n for n, _ in FOLDERS]))
    terms = {}
    for code in codes:
        # Each name from the first key that has it: tables file one language under different keys (Shortcuts' ActionKit
        # keeps Brazilian Portuguese as "pt", AppKit as "pt_BR"), and asking one key for every name dropped Portuguese
        # whole when Charge Limit came from ActionKit (2026-11-18).
        own = {}
        for n in names:
            key = next((k for k in TABLE_KEYS.get(code, [code]) if n in tables.get(k, {})), None)
            if key is not None:
                own[n] = tables[key][n]
        if len(own) == len(names):
            terms[code] = own
    version = subprocess.run(["sw_vers", "-productVersion"], capture_output=True, text=True).stdout.strip()
    document = {"about": f"macOS's own names Steinra's sentences point at, read by macos_terms.py --refresh from macOS "
                         f"{version}. A language macOS does not speak is absent: its users' Macs show English.",
                "terms": terms}
    TERMS.write_text(json.dumps(document, ensure_ascii=False, indent=1, sort_keys=True) + "\n", encoding="utf-8")
    print(f"{TERMS}: {len(terms)} languages: {' '.join(sorted(terms))}")


def show(code):
    terms = json.loads(TERMS.read_text(encoding="utf-8"))["terms"]
    own = terms.get(code)
    if own is None:
        print(f"macOS does not speak {code}: its users' Macs show these names in English — write them in English:")
    for name, text in (own or terms["en"]).items():
        print(f"{name}: {text}")


if __name__ == "__main__":
    if sys.argv[1:] == ["--refresh"]:
        refresh()
    elif len(sys.argv) == 3 and sys.argv[1] == "--show":
        show(sys.argv[2])
    else:
        sys.exit(__doc__)
