"""Takes away what SwiftPM leaves in the temporary folder: a `TemporaryDirectory.XXXXXX` for each manifest it reads, five or six for every build and test run,
empty or with a `.keep-directory` alone; 5,225 of them on this Mac on 2026-12-28 (T344; the laptop's T345). They take no space, but whoever walks that folder pays
for them. Only what is an hour old goes, for a build beside this one keeps its own, and nothing that holds anything else is touched.
Usage: python3 -I scripts/swift-leftovers.py [folder]. Run at the end of test-suite.sh and bundle.sh; it says nothing and never fails them."""
import os, re, sys, time
folder = sys.argv[1] if len(sys.argv) > 1 else os.confstr(65537)  # _CS_DARWIN_USER_TEMP_DIR
for one in list(os.scandir(folder)):
    try:
        if not re.fullmatch(r"TemporaryDirectory\.\w{6}", one.name) or not one.is_dir(follow_symlinks=False): continue
        if time.time() - one.stat(follow_symlinks=False).st_mtime < 3600: continue
        inside = os.listdir(one.path)
        if inside not in ([], [".keep-directory"]): continue
        for keep in inside: os.remove(os.path.join(one.path, keep))
        os.rmdir(one.path)  # refused when something has come into it meanwhile
    except OSError: pass  # somebody holds it, or it is gone: the next run looks again
