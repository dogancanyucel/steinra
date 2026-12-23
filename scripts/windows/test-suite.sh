#!/usr/bin/env bash
# Windows' whole suite, as scripts/windows/test.ps1 runs it. The proof-gate hook knows a script as a test run only by `bash` and "test" in
# its name (as on the Mac, 2026-12-22): a run started as `powershell … test.ps1` was never seen, however green.
# Usage: ~/.claude/hooks/quiet-run.sh "bash scripts/windows/test-suite.sh"
cd "$(dirname "$0")/../.." || exit 1
exec powershell -NoProfile -ExecutionPolicy Bypass -File scripts/windows/test.ps1 "$@"
