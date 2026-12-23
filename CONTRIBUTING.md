# Contributing to Steinra

Thank you for helping. Bug reports, translations and pull requests are all welcome.

## How this repository works

This is the published copy of Steinra. Development happens in a private repository, and each release is copied here
as one commit, so the history here is one commit per release. A pull request is still the way to send a change: when
it is accepted, it is applied in the private repository, credited to you with a `Co-authored-by:` line, and it comes
back here with the next release. The pull request is then closed with a link to that release.

Some code comments name a decision by its date (for example "DECISIONS 2026-11-17" or "T30"). Those point to the
maintainer's own notes, which are not published; the comment itself says what was decided and why.

## Build and test

```bash
swift build
swift test
scripts/bundle.sh --adhoc   # dist/Steinra.app, signed ad hoc, for your own Mac
```

There is no CI, no linter and no formatter yet: read the warnings of `swift build`, and run the whole suite before
you send a change. A change of behaviour comes with its own test.

## Layout

| Folder | What lives there |
|---|---|
| `Sources/PulseCore` | Pure logic: parsers, rules, maths. No system calls, fully unit tested. |
| `Sources/PulseProbes` | Reads the system: Mach, sysctl, IOKit, libproc, files. |
| `Sources/PulseText` | Turns facts into sentences in the app's language. |
| `Sources/Pulse` | The SwiftUI app. |
| `Sources/PulseGate` | The `steinra` command and its MCP server. |
| `Sources/PulseWidget`, `Sources/PulseWidgetData` | The desktop widget and the one status file it reads. It reads that file from the maker's app group, so in a build signed ad hoc or by another team it only says to open Steinra. |
| `Resources/Strings` | One sentence catalog per language (`<code>.json`). |

"Pulse" is the code name, kept inside the code; everything a user sees says "Steinra"
(`Sources/PulseCore/ThisApp.swift`).

## Rules the code keeps

- **One door to the network.** Only `Sources/PulseProbes/UpdateFetch.swift` goes online, for Steinra's own updates;
  `NoNetworkTests` fails if any other source uses a networking API.
- **Nothing is closed or deleted without the user's click**, force quit asks twice, deleted files go to the Trash,
  macOS's own processes are never touched.
- **No words in the logic layers.** `PulseCore` and `PulseProbes` return facts; `PulseText` writes the words.
- **Unknown is not zero.** A value that could not be read is shown as unknown, never as 0 or as "fine".

## Add or fix a language

Steinra speaks 106 languages. Every sentence is in `Resources/Strings/en.json`, and `notes.json` explains to the
translator what each one means and where it is shown.

1. Edit `Resources/Strings/<code>.json` (the codes are listed in `Sources/PulseText/Language.swift`).
2. Check it:

   ```bash
   python3 -I scripts/strings.py check <code>
   ```

   The check finds missing or extra sentences, lost `{arguments}`, sentences left in English, and names of macOS
   settings written differently from how macOS shows them in your language (`scripts/macos-terms.json`).
3. Run `swift test`, then build the app and look at it in your language:

   ```bash
   scripts/bundle.sh --adhoc
   STEINRA_LANGUAGE=<code> dist/Steinra.app/Contents/MacOS/Steinra
   ```

   `STEINRA_LANGUAGE` shows a language without changing the setting (Settings → Language changes it). Only the
   built app has the catalogs: `bundle.sh` packs them into it, so `swift run` shows each sentence's key instead.

A language is offered only when every sentence is translated. If you are a native speaker, a review of an existing
language is as valuable as a new one: the translations were made carefully, but not yet by native speakers for
every language.

## Reporting a bug

Use **Report a bug** at the bottom of Steinra's sidebar: it opens this repository's bug report form with the version,
macOS and your Mac's chip already filled in (check them; nothing is sent until you submit). Or open a new issue here
yourself. Say what you did, what you expected and what happened, with your macOS version and Mac model. Steinra logs to the
unified log under the subsystem `com.dogancanyucel.steinra` (counts and sizes, never file paths or names):

```bash
/usr/bin/log show --predicate 'subsystem == "com.dogancanyucel.steinra"' --last 1h
```

## License

Steinra is under the GNU General Public License v3.0 only (see `LICENSE`). By sending a pull request you agree that
your change is published under the same license.
