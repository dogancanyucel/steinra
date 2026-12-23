import Foundation

/// What Windows' `steinra.exe` needs as plain text rules (T51 part 4), kept here so every platform's tests run them.
public enum WindowsCommandLine {
    /// One command line from arguments, quoted so the C runtime's parser (`CommandLineToArgvW`, every MSVC program's
    /// `main`) gives back exactly these arguments: Windows passes a program one string, not a list.
    public static func join(_ arguments: [String]) -> String {
        arguments.map(quote).joined(separator: " ")
    }

    /// The line for one of Git Bash's own programs (`isMSYS`): started by a Windows program it expands `*`, `?`, `{a,b}`, `~`
    /// and `@file` in any argument without quotes, drops a lone `'`, and inside quotes reads two backslashes as one -
    /// `steinra run -- bash x.sh "*.md"` ran on a file's name (T202, G4-5; 15 of 15 shapes came back whole in quotes
    /// with both characters escaped, Git 2 on the laptop, 2026-12-22). The program itself stays in Windows' form.
    public static func joinMSYS(_ arguments: [String]) -> String {
        (arguments.prefix(1).map(quote) + arguments.dropFirst().map(quoteMSYS)).joined(separator: " ")
    }

    /// By code unit, as `quote`: before a combining mark a quote is one Character with it, went out as it was, and ended the argument (T223, F2-6).
    static func quoteMSYS(_ argument: String) -> String {
        "\"" + argument.unicodeScalars.reduce(into: "") { out, c in out += c == "\\" || c == "\"" ? "\\" + String(c) : String(c) } + "\""
    }

    /// Whether `program` (looked up, or as written) is one of Git Bash's: its runtime lies beside it, or it is Git's
    /// `bin\bash.exe` / `bin\sh.exe`, which hand their line on to `usr\bin`'s as it is. Git's own git.exe is a Windows
    /// program.
    public static func isMSYS(_ program: String, exists: (String) -> Bool) -> Bool {
        let p = program.replacingOccurrences(of: "/", with: "\\")
        guard let cut = p.lastIndex(of: "\\") else { return false }
        let folder = String(p[..<cut]), name = p[p.index(after: cut)...].lowercased()
        if exists(folder + "\\msys-2.0.dll") { return true }
        return ["bash", "bash.exe", "sh", "sh.exe"].contains(name) && folder.lowercased().hasSuffix("\\bin")
            && exists(folder.dropLast(4) + "\\usr\\bin\\msys-2.0.dll")
    }

    /// The argument a batch file may not be given, or nil: Windows runs a `.bat` or `.cmd` through cmd.exe, which reads
    /// `&`, `|`, `<`, `>`, `^`, `%VAR%`, `!VAR!` and a quote the C runtime's rules escape (`\"`) as commands, even inside
    /// quotes - `steinra run -- gradlew.bat "a&calc"` ran calc (T202, G4-4; the class Rust and Node closed in 2024).
    /// Refused whole rather than escaped: cmd's own escaping differs by context, and a file or branch name holding one
    /// of these is rare.
    public static func batchRefusal(_ argv: [String]) -> String? {
        guard let first = argv.first?.lowercased(), first.hasSuffix(".bat") || first.hasSuffix(".cmd") else { return nil }
        // By code unit, as cmd reads: in Swift a lone line break is not in a string that ends in "\r\n" (one Character), nor is `&` before a
        // combining mark an `&` (T205).
        let bad: Set<Unicode.Scalar> = ["&", "|", "<", ">", "^", "%", "!", "\"", "\r", "\n"]
        return argv.dropFirst().first { $0.unicodeScalars.contains(where: bad.contains) }
    }

    /// The MSVC rules: no quotes unless needed; inside quotes, backslashes are literal except before a quote, where
    /// each is doubled, and the quote itself is escaped.
    public static func quote(_ argument: String) -> String {
        // By code unit: a quote before a combining mark is one Character, and went unquoted (T205).
        let special: Set<Unicode.Scalar> = [" ", "\t", "\n", "\u{0B}", "\""]
        if !argument.isEmpty, !argument.unicodeScalars.contains(where: special.contains) { return argument }
        var out = "\""
        var slashes = 0
        for c in argument.unicodeScalars {
            if c == "\\" {
                slashes += 1
            } else if c == "\"" {
                out += String(repeating: "\\", count: slashes * 2 + 1) + "\""
                slashes = 0
            } else {
                out += String(repeating: "\\", count: slashes) + String(Character(c))
                slashes = 0
            }
        }
        return out + String(repeating: "\\", count: slashes * 2) + "\""
    }

    /// The program a shell would run for `name`: the first match along `path` (each folder in order, the name as given
    /// when it has a dot, then with each of `pathext`: `python3.11` is python3.11.exe, T205; last a script without an extension, when
    /// `isScript` says it starts with `#!`), as Git Bash and cmd look it up. Windows' own search
    /// (CreateProcess) looks in System32 first, where `bash.exe` is WSL's: `steinra run -- bash …` from Git Bash ran
    /// WSL's bash, which could not see `C:/...` paths (seen on the laptop, 2026-11-28). nil when nothing matches, or for
    /// a name with a folder in it (that one is used as written).
    public static func resolve(_ name: String, path: String, pathext: String, isScript: (String) -> Bool = { _ in false }, exists: (String) -> Bool) -> String? {
        guard !name.contains("\\"), !name.contains("/") else { return nil }
        let extensions = (name.contains(".") ? [""] : []) + pathext.split(separator: ";").map { String($0).lowercased() }.filter { !$0.isEmpty }
        for folder in path.split(separator: ";").map(String.init) where !folder.isEmpty {
            let base = folder.hasSuffix("\\") ? folder : folder + "\\"
            for ext in extensions where exists(base + name + ext) { return base + name + ext }
            if exists(base + name), isScript(base + name) { return base + name }
        }
        return nil
    }

    /// The arguments Windows must start so `argv` runs as in the agent's shell. `program` is `argv[0]` looked up along
    /// PATH (or as written), `bash` Git Bash's bash along PATH, `head` a file's first bytes (nil when unreadable).
    /// CreateProcess starts only Windows programs: a script, `steinra run -- ./batch.sh` as on the Mac, failed with
    /// "%1 is not a valid Win32 application", exit 127 (laptop, 2026-11-28). A file starting with `#!` goes to Git Bash,
    /// which reads its shebang as the agent's shell does; anything else is started as before.
    public static func launchLine(_ argv: [String], program: String, bash: String?, head: (String) -> [UInt8]?) -> [String] {
        guard let first = argv.first else { return argv }
        let windowsKinds: Set<String> = ["exe", "com", "bat", "cmd"]
        let dot = program.lastIndex(of: ".").map { program[program.index(after: $0)...].lowercased() }
        let isWindowsProgram = dot.map { windowsKinds.contains($0) && !$0.contains("\\") && !$0.contains("/") } ?? false
        var line = argv
        // A Windows program written with forward slashes, as Git Bash writes paths, goes over with backslashes: a batch
        // file runs through cmd.exe, which read `./gradlew.bat`'s `/` as a switch and ran nothing ("'.' is not
        // recognized", exit 1), and CreateProcess did not find `sub/tool.exe` (exit 127) (T126, 2026-12-12).
        line[0] = isWindowsProgram && program.contains("/") ? nativeFolder(program) ?? program.replacingOccurrences(of: "/", with: "\\") : program
        guard !isWindowsProgram, let bash, head(nativeFolder(program) ?? program)?.starts(with: [0x23, 0x21]) == true else {
            return line
        }
        // `exec "$0" "$@"`: bash runs the script by its shebang with the arguments untouched. A looked-up path is
        // handed over with forward slashes, which Git Bash reads; a path the agent wrote stays as written.
        let script = program == first ? first : program.replacingOccurrences(of: "\\", with: "/")
        return [bash, "-c", "exec \"$0\" \"$@\"", script] + argv.dropFirst()
    }

    /// A folder as Windows writes it: `C:\a`, `C:/a`, `\\server\share`, or Git Bash's `/c/a` (the form an agent in
    /// Claude Code's shell has at hand), turned into `C:\a`. nil for a relative path or another Unix path (`/tmp`, which
    /// Git Bash maps to a folder only it knows).
    public static func nativeFolder(_ path: String) -> String? {
        let p = path.replacingOccurrences(of: "/", with: "\\")
        let chars = Array(p)
        if chars.count >= 3, chars[0].isLetter, chars[0].isASCII, chars[1] == ":", chars[2] == "\\" { return p }
        if p.hasPrefix("\\\\"), p.count > 2 { return p }
        // `/c/Users/me` or `/c`: one drive letter between the first two slashes.
        if chars.count >= 2, chars[0] == "\\", chars[1].isLetter, chars[1].isASCII, chars.count == 2 || chars[2] == "\\" {
            return chars[1].uppercased() + ":\\" + String(chars.dropFirst(3))
        }
        return nil
    }
}
