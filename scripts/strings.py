#!/usr/bin/env python3
"""Steinra's sentence catalogs (Resources/Strings/<code>.json), one tool for every step (T20).

    python3 -I scripts/strings.py keys
        writes Sources/PulseText/StringKey.swift from en.json, the one source of the keys (CatalogTests fails while the
        two disagree, so a sentence added to en.json without running this cannot ship)
    python3 -I scripts/strings.py add <batch.json>
        appends new English sentences to en.json (and their translator notes to notes.json) and rewrites
        StringKey.swift; a batch is {"key": "sentence"} or {"key": ["sentence", "note for the translator"]}; a key
        already in en.json is refused, so a sentence is never silently replaced
    python3 -I scripts/strings.py check <code> [<file>]
        checks one translation (Resources/Strings/<code>.json, or <file> before it is moved there) the way every
        language is checked, so a slip caught once stays caught (Cairn's language.py, kept small):
        - every key of en.json once, none it lacks; no empty sentence, none that is its own key's name; no leading or
          trailing space English lacks
        - each {argument} kept, none added or renamed (a moved argument is fine)
        - British English (en-GB) and Tagalog (tl) hold only the sentences they write their own way: no key is missing,
          none is identical to the base it reads (English, Filipino), and every sentence naming something macOS names
          differently there ("Bin") is present
        - at most 12 % of the sentences identical to English (a sign of an untranslated file); the identical ones are
          listed so a real loan word ("CPU", "Spotlight") can be told from a forgotten sentence
        - no gender ending in brackets or after a slash ("gönderdi(n)", "listo/a"): a sentence about the owner is
          written so it needs none (Cairn 26c Czech, 2026-11-09)
        - Chinese and Japanese: full-width commas (，、) beside their own text, never an ASCII ","
        - French: a no-break space (U+00A0) before ":" and inside « », a narrow one (U+202F) before ";", "?" and "!"
        - a sentence that names macOS's own commands or settings (MACOS_NAMES) writes each as this Mac's macOS shows it
          in that language (`scripts/macos-terms.json`, read by macos_terms.py --refresh) — English's for a language
          macOS does not speak; Cairn translated 54 such names from memory and its users' Macs did not show them
        - Armenian, Basque, Bengali, Estonian, Finnish, Georgian, Hungarian, Kannada, Kazakh, Korean and Kyrgyz: no ending glued to a name argument ("{app}-ը" is "Steinra-ն" by sound) — a noun carries it
        - Hawaiian: no "ka"/"ke" straight before an argument (a noun goes between), and "ke", never "ka", before k, e, a, o
        - Hausa: "ku" for the user, never "ka"; a straight ' for the glottal stop; a noun before a name, never a pronoun after it
        - Sundanese: the polite register only (sareng, parantos, tiasa, waktos, upami, atanapi) — a plain word is refused
        - Uzbek: oʻ, gʻ and the tutuq in their own letters (U+02BB, U+02BC), never a typed apostrophe
        - Yiddish: a double vov or yud as its ligature (װ, ײ), never two plain letters
        - Hebrew and Yiddish: a sentence whose first strong letter is Latin (or a name argument) opens with U+200F
        - Turkish and Azerbaijani: no suffix glued to an argument ("{app}'dan", "{job}'i"): the ending follows the name's sound, which
          the sentence cannot see — a word that carries it is written instead ("{app} uygulamasından")
        exits 1 on a fault, 0 when the file may be offered
    python3 -I scripts/strings.py merge <batch.json>
        writes translations into the catalogs: a batch is {"<code>": {"key": "sentence"}}; a key English lacks is
        refused, and so is one the catalog already holds with another sentence (a translation is never silently
        replaced); new keys go after the catalog's own, in English's order; each language is checked as `check` does
        before it is written, and one that fails is not written at all
    python3 -I scripts/strings.py reword <batch.json>
        changes English sentences that are already translated: a batch is {"en": {"key": "new sentence"},
        "<code>": {"key": "sentence"}}; every full catalog gets each key's new sentence from the batch (a stale
        translation of the old English never stays), a partial one (en-GB, tl) keeps none it is not given; each
        language is checked against the new English, and when any fails nothing is written, en.json included
    python3 -I scripts/strings.py remove <key> [<key> ...]
        takes sentences out of every catalog and of notes.json and rewrites StringKey.swift; a key a source still names
        is refused
    python3 -I scripts/strings.py unused
        lists the keys no source names, and the files a sentence names that no source's code does (exit 1 when there are any)
    python3 -I scripts/strings.py check-all
        checks every offered catalog — run before each commit, since a rule tightened for one language can fault
        an older one (Armenian's comma, 2026-11-14)
    python3 -I scripts/strings.py bundle <app>
        puts the offered languages into a built Mac .app (scripts/bundle.sh, before signing): each catalog, without the
        sentences only Windows' sources name (`windows_only`), minified and
        packed (xz, `pack`), into Contents/Resources/Strings/<code>.json.xz; a <code>.lproj with the
        permission text macOS shows (InfoPlist.strings); and CFBundleLocalizations, which AppKit's own menus and
        macOS's per-app language follow
"""
import json, lzma, os, plistlib, re, shutil, sys, unicodedata

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STRINGS = os.path.join(ROOT, "Resources", "Strings")


def load(code):
    with open(os.path.join(STRINGS, code + ".json"), encoding="utf-8") as f:
        return json.load(f)


def keys():
    english = load("en")
    bad = [k for k in english if not re.fullmatch(r"[a-z][A-Za-z0-9]*", k)]
    if bad:
        sys.exit("keys: not a Swift name: " + ", ".join(bad))
    lines = ["// Generated by `python3 -I scripts/strings.py keys` from Resources/Strings/en.json — do not edit by hand.",
             "// en.json is the one source of the keys; CatalogTests fails while this file and it disagree.",
             "",
             "/// Every sentence the app shows, by its catalog key.",
             "public enum StringKey: String, CaseIterable, Sendable {"]
    lines += ["    case " + k for k in english]
    lines += ["}", ""]
    with open(os.path.join(ROOT, "Sources", "PulseText", "StringKey.swift"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines))
    print(f"keys: {len(english)} keys")


def add(path):
    import collections
    with open(path, encoding="utf-8") as f:
        batch = json.load(f, object_pairs_hook=collections.OrderedDict)
    english = json.load(open(os.path.join(STRINGS, "en.json"), encoding="utf-8"), object_pairs_hook=collections.OrderedDict)
    notes = json.load(open(os.path.join(STRINGS, "notes.json"), encoding="utf-8"), object_pairs_hook=collections.OrderedDict)
    twice = [k for k in batch if k in english]
    if twice:
        sys.exit("add: already in en.json: " + ", ".join(twice))
    for key, value in batch.items():
        sentence, note = (value, None) if isinstance(value, str) else (value[0], value[1])
        english[key] = sentence
        if note:
            notes[key] = note
    for name, table in (("en.json", english), ("notes.json", notes)):
        with open(os.path.join(STRINGS, name), "w", encoding="utf-8", newline="\n") as f:
            f.write(json.dumps(table, ensure_ascii=False, indent=2) + "\n")
    print(f"add: {len(batch)} sentences")
    keys()


def sources():
    """The text of every Swift source but the generated list of keys."""
    for folder, _, files in os.walk(os.path.join(ROOT, "Sources")):
        for name in files:
            if name.endswith(".swift") and name != "StringKey.swift":
                with open(os.path.join(folder, name), encoding="utf-8") as f:
                    yield f.read()


def named():
    """The keys something shows: `.key` or "key" in a source, and what this file hands to macOS itself."""
    words = {"permissionSystemEvents", *SYSTEM_KEYS, *WIDGET_KEYS, *PHRASE_KEYS}
    for text in sources():
        words.update(re.findall(r"[.\"]([a-z][A-Za-z0-9]*)", text))
    return words


def unknown_files():
    """The files English names that no source's code does (a comment is no code): My jobs' sentence named each project's
    contextwindows.md for a version after what read it had gone (T295)."""
    code = "\n".join(re.sub(r"(?m)^\s*//.*$", "", text) for text in sources())
    return sorted({f"{file} in {key}" for key, sentence in load("en").items()
                   for file in re.findall(r"[\w-]+\.(?:sh|md|jsonl?|plist|log|txt)\b", sentence) if file not in code})


def remove(gone):
    unknown, used = [k for k in gone if k not in load("en")], sorted(set(gone) & named())
    if unknown:
        sys.exit("remove: not in en.json: " + ", ".join(unknown))
    if used:
        sys.exit("remove: a source still names: " + ", ".join(used))
    for name in sorted(os.listdir(STRINGS)):
        if name.endswith(".json"):
            table = load(name[:-5])
            if any(k in table for k in gone):
                with open(os.path.join(STRINGS, name), "w", encoding="utf-8", newline="\n") as f:
                    f.write(json.dumps({k: v for k, v in table.items() if k not in gone}, ensure_ascii=False, indent=2) + "\n")
    print(f"remove: {len(gone)} sentences")
    keys()


# The sentences that name macOS's own commands or settings, and those names (macos_terms.py reads them per language).
MACOS_NAMES = {
    "diskTitleTrash": ["Trash"],
    "diskMoveToTrash": ["Move to Trash"],
    "diskNoteTrashPrivate": ["Empty Trash"],
    "diskFactInTheTrash": ["Trash"],
    "diskRefusedLibrary": ["Library"],
    # T138's whole-SSD view: the privacy setting, Storage settings' System Data. The folders it opens come from Finder ({folders}).
    "ssdAccessOffTitle": ["Full Disk Access"],
    "ssdAccessOffBody": ["System Settings", "Privacy & Security", "Full Disk Access"],
    "ssdAccessOpen": ["Full Disk Access"],
    "ssdAccessOn": ["Full Disk Access"],
    "ssdNeedsAccess": ["Full Disk Access"],
    "ssdGroupApplications": ["Applications"],
    "ssdGroupLibrary": ["Library"],
    "ssdGroupSystemData": ["System Data"],
    "ssdNoteSystemData": ["System Data"],
    "forceQuitButton": ["Force Quit"],
    "forceQuitEllipsis": ["Force Quit"],
    "forceQuitBody": ["Force Quit"],
    "jobStopAsked": ["Force Quit"],
    "commonShowInFinder": ["Show in Finder"],
    "refusalAutomation": ["System Settings", "Privacy & Security", "Automation"],
    "notifyOffBody": ["System Settings", "Notifications"],
    "loginRemoveBody": ["System Settings", "Login Items & Extensions"],
    "settingsOpenAtLoginNote": ["System Settings", "Login Items & Extensions"],
    "settingsOpenAtLoginWaiting": ["System Settings", "Login Items & Extensions"],
    "settingsOpenAtLoginRefused": ["System Settings", "Login Items & Extensions"],
    "languageMenusNote": ["Edit", "Window", "Quit"],
    "notifyWaitingBody": ["Options", "Allow"],
    "batteryChargeLimit": ["Charge Limit"],
    "healthOpenDiskUtility": ["Disk Utility"],
    "healthBackupNone": ["Time Machine"],
    "healthBackupLast": ["Time Machine"],
    "healthBackupStale": ["Time Machine"],
    "healthBackupDateUnknown": ["Time Machine"],
    "healthUpdateTitle": ["Software Update"],
    "sidebarSettings": ["Settings"],
}


# Languages whose case ending after a name follows the name's last sound (Armenian Steinra-ն, Basque Steinra-k / -ek, Bengali Steinra-র / -এর, Estonian's 14 and Finnish's 15 cases, Hungarian's vowel harmony -ot/-et/-öt, Kannada's case endings ಗೆ/ಅನ್ನು, Kazakh's -ты/-ті/-ға/-ге, Korean's 을/를 and 이/가 by the last syllable, Kyrgyz's -ты/-ту/-га/-го, Malayalam's -ന്/-ിന്/-ൽ/-ിൽ, Marathi's -ला/-ने/-चे glued to the noun, Mongolian's vowel harmony -ыг/-ийг/-д/-т, Nepali's -लाई/-को/-ले, Odia's -କୁ/-ର/-ରେ written onto the noun, Romanian's article joined to a foreign name by a hyphen, -ul/-ului/-ei by its gender and sound, Russian, where a Latin-script name stays undeclined and an ending (Steinra-у, Steinrы) is always wrong, Serbian, whose seven cases would glue -е/-у/-ом to the name (Steinra-е) — a noun carries the case instead, "апликација {app}", Sinhala, whose case endings -ට/-ගේ/-න් are written onto the noun — "{app} යෙදුමට", Somali, whose article -ka/-ta/-ga/-da follows the noun's gender and last sound — "barnaamijka {app}", Tamil, whose case endings -ஐ/-க்கு/-இல் are written onto the noun with a sandhi consonant — "{app} பயன்பாட்டுக்கு", Tatar, whose endings follow vowel harmony and the last sound (-ны/-не, -га/-гә/-ка/-кә) — "{app} кушымтасы", Telugu, whose endings -ను/-కు/-లో are written onto the noun and change with its last sound — "{app} యాప్‌కు", Ukrainian, which like Russian would glue a case ending to an undeclinable name — "програма {app}", Uyghur, whose endings follow vowel harmony and the last sound (-دا/-تا, -غا/-قا) — "{app} ئەپى", and Uzbek, whose dative follows the last sound (-ga/-ka/-qa) — "{app} ilovasiga"):
# a hyphen and a letter after a name argument is an ending the sentence cannot get right.
# Sundanese has two registers; Steinra speaks the polite one (lemes: tiasa, parantos, upami, waktos, atanapi, sareng),
# as the catalog's majority did, so the plain (loma) words are refused: 48 of them sat beside the polite ones in 628
# sentences (found by Cairn's check, 2026-11-21; Cairn MacOS/scripts/language.py SUNDANESE_PLAIN_WORD, same list).
SUNDANESE_PLAIN_WORD = re.compile(
    r"(?<![\w\u2019'-])(?:bisa|geus|jeung|lamun|mun|waktu|sanggeus|leuwih|atawa|kab\u00e9h|kabeh|kudu|po\u00e9|poe|terus)"
    r"(?![\w\u2019'-])", re.IGNORECASE)
# Hausa (Cairn's Hausa check, 26c, 2026-11-21; six slips fixed in 8af3b5e): Steinra speaks to the user as "ku", never the
# masculine singular "ka"; the glottal stop is a straight ' (ma'ajiyar), never ’; and a pronoun straight after a name
# argument guesses the name's gender ("{app} bai karanta"), so a noun comes first ("Manhajar {app} ba ta…", "Abin {label}…").
# Somali (Cairn's SOMALI_WRONG_WORD and SOMALI_GLUED, 26c Somali, 2026-11-22): Steinra speaks to one reader, so the
# plural "you" ("idinka", "kiinna") and a plural command at a sentence's start are refused; the north's "xidh" is the
# catalog's spelling (30 against the south's "xir" 5; "xirfad", a skill, is another word); the glottal stop is a straight
# '; and the article is a suffix chosen by the noun's gender and sound, so one glued to an argument ("{time}-dii")
# guesses a value the sentence cannot see — a noun before it carries the article ("muddadii u dambeysay ee {time}").
SOMALI_PLURAL_COMMANDS = ("doorta|kaydiya|tirtira|joojiya|fura|xidha|bilaaba|sameeya|isticmaala|riixa|qora|akhriya|"
                          "eega|beddela|hubiya|dira|raadiya|gala|dhiga|taabta|ogolaada|diida|sii wada|ka noqda|ku dara|"
                          "ka saara|soo celiya|tijaabiya|dhageysta|dhegeysta|weydiiya|keena|qaata|daara|damiya|dooriya")
SOMALI_WRONG_WORD = re.compile(
    r"(?:^|(?<=[.!?:…]\s)|(?<=\n)|(?<=fadlan\s)|(?<=Fadlan\s))(?:" + SOMALI_PLURAL_COMMANDS + r")(?![\w'-])"
    r"|(?<![\w'-])(?:idinka|idinku|idin|aydin|kiinn?a|tiinn?a|giinn?a|diinn?a)(?![\w'-])"
    r"|[^\W\d_]+[kgtd]iinna(?![\w'-])"
    r"|(?<![\w'-])xir(?!f)[^\W\d_]*|(?<![\w'-])fariis[^\W\d_]*"
    r"|(?<=[^\W\d_])[’ʼ`](?=[^\W\d_])", re.IGNORECASE)
SOMALI_GLUED = re.compile(r"\}[”’)]?-?[^\W\d_]")
HAUSA_SINGULAR_YOU = re.compile(r"(?<![\w'’])ka(?![\w'’])")
# Kurmanji: Steinra speaks to one reader as "tu"/"te"; the plural "hûn" slipped into four lines of one round (lf*, the leak
# notice) and was found by Cairn's check (2026-11-21). Only the pronoun is matched: a plural verb ending is also the
# third person ("dest pê dikin", they start), so the verbs are judged by eye.
KURDISH_PLURAL_YOU = re.compile(r"(?<!\w)hûn(?!\w)", re.IGNORECASE)
# Maori: "nō reira" (therefore) takes its macron; one line read "no reira", found by Cairn's Maori check (2026-11-21).
MAORI_NO_REIRA = re.compile(r"(?<!\w)no reira(?!\w)", re.IGNORECASE)
# Only a name that opens a sentence or a clause: after a noun ("manhajar {app} ta", "Aikin {job} ya") the pronoun agrees
# with the noun, and Steinra's catalog holds 17 such lines.
HAUSA_NAME_PRONOUN = re.compile(r"(?:^|[:.;—]\s+)\{\w+\} (?:ba zai|ba za ta|bai|ba ta|ya|yana|ta|tana)(?![\w'’])")
# Hawaiian's article is "ke" before a word that begins with k, e, a or o and "ka" before the rest (Cairn's
# HAWAIIAN_ARTICLE, 26c, 2026-11-21; 12 lines and 1 slip fixed in Steinra's catalog the same day). Before an argument
# the article guesses how the value is read ("7 lā" is ʻehiku, ka; "8 lā" is ewalu, ke), so a noun goes between
# ("i ka manawa {time}", "ka nui {size}"). Only "ka" before k, e, a, o is refused as a slip: "ke" is also the present
# tense ("ke hoʻomaka nei") and may stand before any verb.
# Sesotho has two spellings; Steinra writes South Africa's, the one Foundation's `st` dates and months use ("di", "ya",
# "tsh", "o"). 23 lines of one round (lf*, the leak notice, the widget and Shortcuts texts) slipped into Lesotho's ("li",
# "ea", "tš", "u", "'me", "-tsoe-") and were found by Cairn's check (T64, 2026-11-21; Cairn MacOS/Scripts/language.py
# SESOTHO_LESOTHO_SPELLING_WORDS and SesothoLesothoSpelling, same rules). Refused: "š", an apostrophe in or before a
# word, the words "u", "ea", "oa", "li", "joale", Lesotho's "kh" for "kg" (khetha), a word opening with the prefix "li-",
# and a consonant before "oa"/"oe" where South Africa writes "w" (sesebelisoa, kentsoe); a class prefix m, b or h before
# a vowel stem stands (moetsi, boemo, hoetsa), and so do English words a sentence may name (download, keyboard, Windows' Roaming folder).
SESOTHO_LESOTHO_WORDS = re.compile(
    r"[šŠ]|'|[^\W\d_][’ʼ`][^\W\d_]|(?:^|(?<=[\s(]))[’ʼ`](?=[^\W\d_])"
    r"|(?<![\w-])(?:u|ea|oa|li|joale|hajoale|joalo|joalokaha)(?![\w-])"
    r"|(?<![\w-])kh(?:eth|ona(?![\w-])|oel|utl|othal|athal)[\w-]*"
    r"|(?<![\w-])li(?!nux|brary|mit|nk|st|ve|ght|ne)(?=[^\W\d_]|-)[\w-]*", re.IGNORECASE)
SESOTHO_CONSONANT_O_VOWEL = re.compile(r"[b-df-hj-np-tv-z]o[ae]", re.IGNORECASE)
SESOTHO_ENGLISH_WORDS = {"download", "downloads", "upload", "uploads", "load", "loaded", "board", "keyboard", "dashboard",
                         "road", "goal", "goals", "does", "shoe", "shoes", "coach", "boat", "coat", "float", "toast",
                         "poem", "soap", "roaming"}  # roaming: Windows' AppData\Roaming folder, named as Windows names it


def sesotho_lesotho_spelling(sentence):
    """The first Lesotho spelling in a sentence, or None."""
    found = SESOTHO_LESOTHO_WORDS.search(sentence)
    if found:
        return found.group(0)
    for word in re.findall(r"[^\W\d_]+", sentence):
        if word.lower() in SESOTHO_ENGLISH_WORDS:
            continue
        for hit in SESOTHO_CONSONANT_O_VOWEL.finditer(word):
            if not (hit.start() == 0 and word[0].lower() in "mbh"):
                return word
    return None


HAWAIIAN_ARTICLE_BEFORE_ARGUMENT = re.compile(r"(?<![\w\u02bb])[Kk][ae] \{\w+\}")
HAWAIIAN_KA_BEFORE_KEAO = re.compile(r"(?<![\w\u02bb])[Kk]a [keaoāēōKEAOĀĒŌ]")
GLUED_NAME_ENDING = {"hy": "[\u0531-\u0556\u0561-\u0587]", "eu": "[a-z]", "bn": "[\u0980-\u09ff]", "et": "[a-zõäöüšž]", "fi": "[a-zåäö]", "ka": "[\u10d0-\u10fa]", "hu": "[a-záéíóöőúüű]", "kn": "[\u0c80-\u0cff]", "kk": "[а-яёәғқңөұүһі]", "ko": "[\uac00-\ud7a3]", "ky": "[а-яёңөү]", "ml": "[\u0d00-\u0d7f]", "mr": "[\u0900-\u097f]", "mn": "[а-яёөү]", "ne": "[\u0900-\u097f]", "or": "[\u0b00-\u0b7f]", "ro": "[a-zăâîșț]", "ru": "[а-яё]", "sr": "[а-шђјљњћџ]", "si": "[\u0d80-\u0dff]", "so": "[a-z]", "ta": "[\u0b80-\u0bff]", "tt": "[а-яёәөүҗңһ]", "te": "[\u0c00-\u0c7f]", "uk": "[а-щьюяєіїґ]", "ug": "[\u0600-\u06ff]", "uz": "[a-z\u02bb\u02bc]"}


# The catalogs written right to left; LanguageListTests holds this set equal to Foundation's answer (Language.swift).
RIGHT_TO_LEFT = {"ar", "fa", "he", "sd", "ug", "ur", "yi"}


def macos_faults(code, own, partial=False):
    """A partial catalog (British English) may leave a sentence to English only where macOS names it the same way."""
    with open(os.path.join(ROOT, "scripts", "macos-terms.json"), encoding="utf-8") as f:
        terms = json.load(f)["terms"]
    names = terms.get(code) or terms["en"]
    # NFC on both sides: iOS writes Punjabi's "ਸ਼" as one letter (U+0A36), the catalog as ਸ + nukta, and the two are
    # the same text to every reader and to search (T62, 2026-11-22).
    norm = lambda t: unicodedata.normalize("NFC", t.replace("\u2019", "'").replace("\u00a0", " ").replace("\u202f", " "))
    system = "macOS"
    out = []
    for key, wanted in MACOS_NAMES.items():
        if partial and key not in own and all(names[n] == terms["en"][n] for n in wanted):
            continue
        sentence = norm(own.get(key, ""))
        for name in wanted:
            if norm(names[name]) not in sentence:
                out.append(f"{key}: names “{name}” as {system} does not — {system} says “{names[name]}”")
    return out


def check(code, path=None, quiet=False):
    english = load("en")
    with open(path or os.path.join(STRINGS, code + ".json"), encoding="utf-8") as f:
        own = json.load(f)
    faults = []
    partial = base(code) != code  # en-GB and tl hold only the sentences they write their own way
    leaned_on = load(base(code)) if partial else english
    missing = [] if partial else [k for k in english if k not in own]
    extra = [k for k in own if k not in english]
    if missing:
        faults.append(f"missing {len(missing)}: {missing[:8]}")
    if extra:
        faults.append(f"keys English lacks: {extra[:8]}")
    names = lambda s: sorted(re.findall(r"\{([a-zA-Z][a-zA-Z0-9]*)\}", s))
    same = []
    for key, sentence in own.items():
        if key not in english:
            continue
        en = english[key]
        if not isinstance(sentence, str) or not sentence.strip():
            faults.append(f"{key}: empty")
            continue
        # A batch that wrote the key for the sentence passed every rule below: Yiddish showed "laptopVisualNote" and 21
        # more raw keys from T82 4d (2026-11-29) until a translator saw them (T82 4g, 2026-12-05).
        if sentence == key:
            faults.append(f"{key}: the key's own name, not a sentence")
            continue
        if names(sentence) != names(en):
            faults.append(f"{key}: arguments {names(sentence)} — English has {names(en)}")
        if sentence != sentence.strip() and en == en.strip():
            faults.append(f"{key}: space at an end")
        if sentence == en:
            same.append(key)
        if partial and sentence == leaned_on.get(key):
            faults.append(f"{key}: identical to {base(code)} — leave it out, {code} reads {base(code)}'s")
        # The speaker's own polite particle is gendered in Khmer and Thai; "បាទ/ចាស" for "yes" slipped past the
        # Latin and Cyrillic endings above (Steinra T20 Khmer, 2026-11-14).
        if re.search(r"\w\((a|e|n|in|ın|un|ün|la|ka|na|ая|а)\)|\w/(a|e|o|la|ка|а)\b|បាទ\s*/\s*ចាស|ចាស\s*/\s*បាទ|ครับ\s*/\s*ค่ะ|ค่ะ\s*/\s*ครับ", sentence):
            faults.append(f"{key}: a gender ending — write the sentence so it needs none: {sentence}")
        if code in ("tr", "az") and re.search(r"\}['’-]?[a-zçğıöşüə]", sentence):
            faults.append(f"{key}: a suffix glued to an argument — write a word that carries it: {sentence}")
        if code in GLUED_NAME_ENDING and re.search(r"\{(app|job|label|tool|name|group|value)\}['’-]?" + GLUED_NAME_ENDING[code], sentence):
            faults.append(f"{key}: an ending glued to a name — it follows the name's last sound; write a noun that "
                          f"carries it (\"{{app}} հավելվածը\", \"{{app}} aplikazioak\"): {sentence}")
        # One word in two alphabets looks right and matches nothing: a Cyrillic "а" typed inside Somali "gadaasha"
        # (Steinra T20, 2026-11-17) — Latin, Greek and Cyrillic letters never share a word.
        for word in re.findall(r"\w+", sentence):
            scripts = {name for name, pattern in (("Latin", r"[A-Za-z\u00c0-\u024f]"), ("Greek", r"[\u0370-\u03ff]"), ("Cyrillic", r"[\u0400-\u04ff]")) if re.search(pattern, word)}
            if len(scripts) > 1:
                faults.append(f"{key}: \"{word}\" mixes {' and '.join(sorted(scripts))} letters")
        # Uzbek's oʻ and gʻ take U+02BB and its tutuq U+02BC (maʼlumot), as the picker's "Oʻzbekcha" does: a typed
        # ' or ’ looks the same and splits the word for search, sorting and VoiceOver (Steinra T20 Uzbek, 2026-11-17).
        if code == "su" and SUNDANESE_PLAIN_WORD.search(sentence):
            faults.append(f"{key}: a plain Sundanese word ({SUNDANESE_PLAIN_WORD.search(sentence).group(0)}) in the polite register")
        if code == "ku" and KURDISH_PLURAL_YOU.search(sentence):
            faults.append(f"{key}: the plural \"hûn\" — Steinra speaks to one reader as \"tu\"")
        if code == "st" and sesotho_lesotho_spelling(sentence):
            faults.append(f"{key}: Lesotho's spelling \"{sesotho_lesotho_spelling(sentence)}\" — Steinra writes South "
                          f"Africa's (di, ya, wa, o, tsh, -tswe-, mme)")
        if code == "so" and SOMALI_WRONG_WORD.search(sentence):
            faults.append(f"{key}: \"{SOMALI_WRONG_WORD.search(sentence).group(0)}\" — Steinra's Somali speaks to one reader, "
                          f"writes \"xidh\" (never the south's \"xir\") and a straight ' inside a word")
        # Albanian "në" (into, in) takes the accusative: the Recycle Bin is "Koshin e riciklimit" there, never the
        # title's "Koshi i riciklimit" pasted in (T179, 2026-12-20: three sentences, one shipped since T178).
        if code == "sq" and re.search(r"\bnë Koshi i\b", sentence):
            faults.append(f"{key}: \"në Koshi i riciklimit\" — after \"në\" write \"Koshin e riciklimit\"")
        if code == "so" and SOMALI_GLUED.search(sentence):
            faults.append(f"{key}: an article glued to an argument guesses its gender and sound — put a noun before it: {sentence}")
        # Taiwan writes the ellipsis as "⋯" (U+22EF): macOS 113 against 0 "…", iOS 3,835 against 7 (T66, 2026-11-22).
        if code == "zh-Hant" and "…" in sentence:
            faults.append(f"{key}: \"…\" — Traditional Chinese writes \"⋯\", as Taiwan's macOS and iOS do: {sentence}")
        # Shona quotes ” ” with ’ ’ inside, as Foundation does (`Locale("sn").quotationBeginDelimiter`); an opening “ or ‘,
        # « » or „ is a draft's English or French marks (Cairn's SHONA_QUOTES; Steinra T65, 2026-11-22: 4 lines).
        if code == "sn" and re.search(r'[“‘«»„"]', sentence):
            faults.append(f"{key}: a quote mark other than Foundation's ” ” (’ ’ inside) — Shona opens with ” too: {sentence}")
        if code == "mi" and MAORI_NO_REIRA.search(sentence):
            faults.append(f"{key}: \"no reira\" — Maori writes \"nō reira\"")
        if code == "ha" and HAUSA_SINGULAR_YOU.search(sentence):
            faults.append(f"{key}: the singular \"ka\" — Steinra speaks to the user as \"ku\"")
        if code == "ha" and "’" in sentence:
            faults.append(f"{key}: a curly ’ — Hausa writes the glottal stop with a straight '")
        if code == "ha" and HAUSA_NAME_PRONOUN.search(sentence):
            faults.append(f"{key}: a pronoun straight after a name guesses its gender — put a noun first (Manhajar {{app}}, Abin {{label}})")
        if code == "haw" and HAWAIIAN_ARTICLE_BEFORE_ARGUMENT.search(sentence):
            faults.append(f"{key}: \"{HAWAIIAN_ARTICLE_BEFORE_ARGUMENT.search(sentence).group(0)}\" guesses how the value begins — put a noun between (i ka manawa {{time}}, ka nui {{size}})")
        if code == "haw" and HAWAIIAN_KA_BEFORE_KEAO.search(sentence):
            faults.append(f"{key}: \"{HAWAIIAN_KA_BEFORE_KEAO.search(sentence).group(0)}…\" — the article is \"ke\" before k, e, a and o")
        if code == "uz" and re.search(r"[oOgG][`'‘’]|\w[`'‘’]\w", sentence):
            faults.append(f"{key}: an apostrophe for oʻ, gʻ or the tutuq — write U+02BB (oʻ, gʻ) or U+02BC (maʼlumot): {sentence}")
        # Yiddish writes a double vov and a double yud as one letter (װ U+05F0, ײ U+05F2, ױ U+05F1 for vov-yud);
        # two plain letters look nearly the same and match nothing in search ("ריי" for "רײ", Steinra T20 Yiddish,
        # 2026-11-17). A point between them (וּװ, ײִ) makes two sounds and is allowed.
        if code == "yi" and re.search("וו|יי", sentence):
            faults.append(f"{key}: two plain vovs or yuds — write the ligature װ or ײ: {sentence}")
        # A Hebrew-script sentence whose first strong letter is Latin (a name argument counts as Latin) starts with a
        # right-to-left mark, or the whole line lays out left to right and its punctuation lands on the wrong side;
        # Hebrew's 42 such sentences all carry it (measured 2026-11-17).
        if code in ("he", "yi") and re.search("[א-״]", sentence) and not sentence.startswith("‏"):
            for ch in re.sub(r"\{[a-zA-Z0-9]+\}", "A", sentence):
                kind = unicodedata.bidirectional(ch)
                if kind in ("R", "AL"):
                    break
                if kind == "L":
                    faults.append(f"{key}: starts with a Latin letter or a name — open it with U+200F: {sentence}")
                    break
        # Chinese and Japanese punctuate with full-width marks; an ASCII comma beside their text reads as a typo
        # ("增长到 {to},且", Steinra T43, 2026-11-20). A comma between two Latin words or numbers is left alone.
        if code in ("zh-Hans", "zh-Hant", "ja") and re.search(r"[\u3000-\u9fff\uff00-\uffef}],|,\s*[\u3000-\u9fff]", sentence):
            faults.append(f"{key}: an ASCII comma in Chinese or Japanese text — write ，(Chinese) or 、(Japanese): {sentence}")
        # Arrows (T39 screens, 2026-11-20). A menu path takes "›", which mirrors itself in right-to-left text; "→" does
        # not, so a Persian or Urdu path pointed against the reading. English's "→" is a range ("{from} → {to}"):
        # left to right it stays, right to left it is "←", the way the eye reads from the first value to the second.
        rtl_arrow, ltr_arrow = ("←", "→") if code in RIGHT_TO_LEFT else ("→", "←")
        if "→" not in en and re.search("[→←]", sentence):
            faults.append(f"{key}: an arrow English does not use — a menu path takes › (it mirrors itself): {sentence}")
        elif "→" in en and ltr_arrow in sentence:
            faults.append(f"{key}: a range arrow against the reading direction — write {rtl_arrow}: {sentence}")
        # A mark with no space at all before it ("Corbeille:") is the same fault as a plain space (T113, 2026-12-06:
        # the rule caught only the plain space; 0 of 1,106 sentences had either that day).
        if code == "fr":
            if re.search(r"[^\u00a0\u202f] [:]|[^\u202f] [;?!]|[^\s\u00a0\u202f][:;?!]|«[^\u00a0]|[^\u00a0]»", sentence):
                faults.append(f"{key}: French spacing — U+00A0 before ':' and inside « », U+202F before ; ? !")
    faults += macos_faults(code, own, partial)
    share = len(same) / max(len(english), 1)
    # A look at every language names only what is wrong: with each one's loan words it printed 60 KB (2026-12-22).
    if not quiet:
        print(f"check {code}: {len(own)} sentences, {len(same)} identical to English ({share:.0%}): {same[:40]}")
    if share > 0.12 and code != "en" and not partial:
        faults.append(f"{share:.0%} identical to English — over 12 %, likely untranslated")
    for f in faults:
        print("FAULT", code + ":", f)
    if faults:
        sys.exit(1)
    if not quiet:
        print(f"check {code}: OK")


def merge(path):
    """Each language is checked on a copy before its catalog is written: a batch that fails a language's check writes
    nothing for it, so its next corrected run is not refused as "already translated otherwise" (the first yi batch was
    written, then failed, and the bad sentences locked out the fix, 2026-11-28)."""
    import collections, tempfile
    with open(path, encoding="utf-8") as f:
        batch = json.load(f)
    english = load("en")
    merged = {}
    for code, sentences in batch.items():
        if code == "en" or not os.path.exists(os.path.join(STRINGS, code + ".json")):
            sys.exit(f"merge: no catalog for {code}")
        own = collections.OrderedDict(load(code))
        unknown = [k for k in sentences if k not in english]
        clash = [k for k in sentences if k in own and own[k] != sentences[k]]
        if unknown or clash:
            sys.exit(f"merge {code}: " + (f"keys English lacks: {', '.join(unknown)} " if unknown else "")
                     + (f"already translated otherwise: {', '.join(clash)}" if clash else ""))
        for k in english:
            if k in sentences:
                own[k] = sentences[k]
        merged[code] = json.dumps(own, ensure_ascii=False, indent=2) + "\n"
    failed = []
    for code, text in merged.items():
        with tempfile.TemporaryDirectory() as folder:
            trial = os.path.join(folder, code + ".json")
            with open(trial, "w", encoding="utf-8", newline="\n") as f:
                f.write(text)
            try:
                check(code, trial, quiet=True)
            except SystemExit as stop:
                if stop.code:
                    failed.append(code)
                    continue
        with open(os.path.join(STRINGS, code + ".json"), "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
    written = len(merged) - len(failed)
    print(f"merge: {written} languages written" + (f", check FAILED, not written: {' '.join(failed)}" if failed else ", all checked OK"))
    sys.exit(1 if failed else 0)


def reword(path):
    """merge refuses a sentence a catalog already holds, so a changed English sentence needs its own step: without it
    the old translations stayed beside the new English (T113, 2026-12-06: "In use: 1 files" reworded in 103 languages).
    check() reads en.json from the folder, so the new English is written first and put back when any language fails."""
    import collections, tempfile
    with open(path, encoding="utf-8") as f:
        batch = json.load(f)
    new = batch.pop("en", None)
    if not new:
        sys.exit("reword: the batch has no \"en\" sentences")
    old_text = open(os.path.join(STRINGS, "en.json"), encoding="utf-8").read()
    english = json.loads(old_text, object_pairs_hook=collections.OrderedDict)
    unknown = [k for k in new if k not in english]
    if unknown:
        sys.exit("reword: not in en.json (add new keys with add): " + ", ".join(unknown))
    written, faults = {}, []
    for code in offered()[1:]:
        own = collections.OrderedDict(load(code))
        given = batch.get(code, {})
        stray = [k for k in given if k not in new]
        if stray:
            faults.append(f"{code}: keys not reworded: {', '.join(stray)}")
            continue
        partial = base(code) != code
        for k in new:
            if k in given:
                own[k] = given[k]
            elif partial:
                own.pop(k, None)
            else:
                faults.append(f"{code}: no new sentence for {k}")
        written[code] = json.dumps(own, ensure_ascii=False, indent=2) + "\n"
    unasked = [c for c in batch if c not in written]
    if unasked:
        faults.append("no catalog for " + " ".join(unasked))
    if faults:
        sys.exit("reword: nothing written\n" + "\n".join(faults))
    for k, sentence in new.items():
        english[k] = sentence
    en_path = os.path.join(STRINGS, "en.json")
    with open(en_path, "w", encoding="utf-8", newline="\n") as f:
        f.write(json.dumps(english, ensure_ascii=False, indent=2) + "\n")
    failed = []
    for code, text in written.items():
        with tempfile.TemporaryDirectory() as folder:
            trial = os.path.join(folder, code + ".json")
            with open(trial, "w", encoding="utf-8", newline="\n") as f:
                f.write(text)
            try:
                check(code, trial, quiet=True)
            except SystemExit as stop:
                if stop.code:
                    failed.append(code)
    if failed:
        with open(en_path, "w", encoding="utf-8", newline="") as f:
            f.write(old_text)
        sys.exit(f"reword: check FAILED, nothing written: {' '.join(failed)}")
    for code, text in written.items():
        with open(os.path.join(STRINGS, code + ".json"), "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
    print(f"reword: {len(new)} sentences, {len(written)} languages written, all checked OK")


def base(code):
    """A partial catalog reads its base's sentences where it writes nothing its own way (Language.base): British English
    reads English's, Tagalog reads Filipino's (written Tagalog is Filipino; DECISIONS 2026-11-17)."""
    return {"en-GB": "en", "tl": "fil"}.get(code, code)


def offered():
    """The offered languages are the catalog files (CatalogTests holds files == Language.offered), English first."""
    codes = sorted(n[:-5] for n in os.listdir(STRINGS) if n.endswith(".json") and n != "notes.json")
    return ["en"] + [c for c in codes if c != "en"]


def words_of(targets):
    """Every word of the Swift files in the targets (folders of Sources) that `targets` says yes to, but StringKey's own list."""
    words = set()
    for folder, _, files in os.walk(os.path.join(ROOT, "Sources")):
        if targets(os.path.relpath(folder, os.path.join(ROOT, "Sources")).split(os.sep)[0]):
            for name in files:
                if name.endswith(".swift") and name != "StringKey.swift":
                    with open(os.path.join(folder, name), encoding="utf-8") as f:
                        words.update(re.findall(r"\w+", f.read()))
    return words


# The targets Package.swift builds on the Mac alone.
MACS_OWN = {"Pulse", "PulseGate", "PulseProbes", "PulseWidget"}


def windows(out):
    """The catalogs Windows' Setup carries, without the sentences its app cannot ask for: named in no source that is built on Windows, a comment's word counts as a name. The Mac's own pages,
    widgets and Siri phrases in 106 languages took the Setup past its 22 MB (T275, 2026-12-25)."""
    asked = words_of(lambda target: target not in MACS_OWN)
    keys = [k for k in load("en") if k in asked]
    os.makedirs(out, exist_ok=True)
    for code in offered():
        own = load(code)
        with open(os.path.join(out, code + ".json"), "w", encoding="utf-8", newline="\n") as f:
            json.dump({k: own[k] for k in keys if k in own}, f, ensure_ascii=False, separators=(",", ":"))
    print(f"windows: {len(offered())} languages, {len(keys)} of {len(load('en'))} sentences")


def windows_only():
    """The keys named in Windows' own sources (folders *Win, *WinProbes) and nowhere else in Sources: the Mac app never
    asks for them, and they were 0.5 MB of its 15 MB (T149, 2026-12-19). A word anywhere else, a comment too, keeps its key; so
    does a key no source names, since the widget's and Siri's sentences are written into the app by this script."""
    ours, rest = words_of(lambda target: "Win" in target), words_of(lambda target: "Win" not in target)
    return {k for k in load("en") if k in ours and k not in rest}


def bundle(app):
    resources = os.path.join(app, "Contents", "Resources")
    if not os.path.isdir(resources):
        sys.exit(f"bundle: no {resources}")
    out = os.path.join(resources, "Strings")
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(out)
    english = load("en")
    codes = offered()
    unused = windows_only()
    plugins = os.path.join(app, "Contents", "PlugIns")
    extensions = [os.path.join(plugins, n) for n in sorted(os.listdir(plugins)) if n.endswith(".appex")] \
        if os.path.isdir(plugins) else []
    for code in codes:
        own = load(code)
        with open(os.path.join(out, code + ".json.xz"), "wb") as f:
            f.write(pack(json.dumps({k: v for k, v in own.items() if k not in unused}, ensure_ascii=False,
                                    separators=(",", ":")).encode("utf-8")))
        # A partial catalog (en-GB, tl) reads its base's sentence where it writes none its own way, as `Strings.text` does:
        # Tagalog's widget, Siri phrases and permission text were English though Filipino's are written (2026-12-20).
        own = {**load(base(code)), **own}
        text = own.get("permissionSystemEvents") or english["permissionSystemEvents"]
        text = text.replace("{app}", app_name(app)).replace("\\", "\\\\").replace('"', '\\"')
        lproj = os.path.join(resources, code + ".lproj")
        shutil.rmtree(lproj, ignore_errors=True)
        os.makedirs(lproj)
        with open(os.path.join(lproj, "InfoPlist.strings"), "w", encoding="utf-8", newline="\n") as f:
            f.write(f'"NSAppleEventsUsageDescription" = "{text}";\n')
        system_tables(lproj, own, english, app_name(app), phrases=True)
        for appex in extensions:
            ext_lproj = os.path.join(appex, "Contents", "Resources", code + ".lproj")
            shutil.rmtree(ext_lproj, ignore_errors=True)
            os.makedirs(ext_lproj)
            system_tables(ext_lproj, own, english, app_name(app), phrases=False)
    info = os.path.join(app, "Contents", "Info.plist")
    with open(info, "rb") as f:
        plist = plistlib.load(f)
    plist["CFBundleLocalizations"] = codes
    plist["CFBundleDevelopmentRegion"] = "en"
    plist["NSAppleEventsUsageDescription"] = english["permissionSystemEvents"].replace("{app}", app_name(app))
    with open(info, "wb") as f:
        plistlib.dump(plist, f)
    for appex in extensions:
        ext_info = os.path.join(appex, "Contents", "Info.plist")
        with open(ext_info, "rb") as f:
            ext = plistlib.load(f)
        ext["CFBundleLocalizations"] = codes
        ext["CFBundleDevelopmentRegion"] = "en"
        with open(ext_info, "wb") as f:
            plistlib.dump(ext, f)
    size = sum(os.path.getsize(os.path.join(out, n)) for n in os.listdir(out))
    print(f"strings: {len(codes)} languages, {len(english)} sentences, {size / 1024:.0f} KB packed")


# T48: the sentences macOS itself shows for Steinra — Shortcuts' action names, the widget gallery's names — are looked up
# by key in a bundle's Localizable.strings, in the Mac's language (not Steinra's own choice). The Siri and Spotlight
# phrases are looked up in AppShortcuts.strings by their English text, with ${applicationName} where the app's name goes.
SYSTEM_KEYS = ("intentStatusTitle", "intentStatusDescription", "intentOpenTitle", "intentOpenDescription", "intentPageType",
               "intentPauseTitle", "intentPauseDescription", "intentResumeTitle", "intentResumeDescription",
               "sectionOverview", "sectionJobs", "sectionHealth", "sectionDisk")
WIDGET_KEYS = ("widgetNoData", "cardMemory", "widgetSmallDescription", "widgetMediumName", "widgetMediumDescription")
PHRASE_KEYS = ("phraseStatus", "phrasePause", "phraseResume", "phraseOpen")


def strings_line(key, value):
    escape = lambda v: v.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escape(key)}" = "{escape(value)}";\n'


def system_tables(lproj, own, english, name, phrases):
    """Writes Localizable.strings (and, for the app, AppShortcuts.strings) into one language's .lproj. A partial
    catalog (en-GB, tl) comes merged over its base's; a missing sentence falls back to English."""
    keys = (SYSTEM_KEYS + PHRASE_KEYS) if phrases else WIDGET_KEYS
    text = lambda k: (own.get(k) or english[k]).replace("{app}", name)
    with open(os.path.join(lproj, "Localizable.strings"), "w", encoding="utf-8", newline="\n") as f:
        f.writelines(strings_line(k, text(k)) for k in keys)
    if phrases:
        spoken = lambda k: (own.get(k) or english[k]).replace("{app}", "${applicationName}")
        with open(os.path.join(lproj, "AppShortcuts.strings"), "w", encoding="utf-8", newline="\n") as f:
            f.writelines(strings_line(english[k].replace("{app}", "${applicationName}"), spoken(k)) for k in PHRASE_KEYS)


def pack(data):
    """A catalog as the app reads it: xz (LZMA2), which Apple's `NSData.decompressed(using: .lzma)` takes (T141).
    The 106 catalogs are 2,550 KB as xz against 2,942 KB as raw DEFLATE (T38's format), measured 2026-12-15 when the
    bundle sat 12 KiB under its 15 MB budget; preset 6 packs as small as 9-extreme. Unpacking Turkish takes 0.82 ms
    instead of 0.33 ms, once, when Strings.read first shows a language."""
    return lzma.compress(data, format=lzma.FORMAT_XZ, preset=6)


def app_name(app):
    with open(os.path.join(app, "Contents", "Info.plist"), "rb") as f:
        return plistlib.load(f)["CFBundleName"]


if __name__ == "__main__":
    if sys.argv[1:] == ["keys"]:
        keys()
    elif len(sys.argv) == 3 and sys.argv[1] == "merge":
        merge(sys.argv[2])
    elif len(sys.argv) == 3 and sys.argv[1] == "add":
        add(sys.argv[2])
    elif len(sys.argv) == 3 and sys.argv[1] == "reword":
        reword(sys.argv[2])
    elif len(sys.argv) > 2 and sys.argv[1] == "remove":
        remove(sys.argv[2:])
    elif sys.argv[1:] == ["unused"]:
        words = named()
        idle = [k for k in load("en") if k not in words] + unknown_files()
        print(f"unused: {len(idle)}" + (": " + ", ".join(idle) if idle else ""))
        sys.exit(1 if idle else 0)
    elif sys.argv[1:] == ["check-all"]:
        # Every catalog, not only the new one: a rule tightened for one language can fault an older one.
        failed = []
        for code in offered()[1:]:
            try:
                check(code, quiet=True)
            except SystemExit as stop:
                if stop.code:
                    failed.append(code)
        print(f"check-all: {len(offered()) - 1 - len(failed)} OK" + (f", FAILED: {' '.join(failed)}" if failed else ""))
        sys.exit(1 if failed else 0)
    elif len(sys.argv) in (3, 4) and sys.argv[1] == "check":
        check(sys.argv[2], sys.argv[3] if len(sys.argv) == 4 else None)
    elif len(sys.argv) == 3 and sys.argv[1] == "bundle":
        bundle(sys.argv[2])
    elif len(sys.argv) == 3 and sys.argv[1] == "windows":
        windows(sys.argv[2])
    else:
        sys.exit(__doc__)
