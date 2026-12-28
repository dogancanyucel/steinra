#!/usr/bin/env bash
# The whole suite in parts: one build, then the test bundles side by side, each with its own result file in build/, which
# count_junit.py counts together. A bundle whose results are missing or empty fails the run: a filter that matched nothing
# must not read as green. Usage: scripts/test-suite.sh [bundle …] (all without one).
set -uo pipefail
cd "$(dirname "$0")/.."
trap 'python3 -I "$PWD/scripts/swift-leftovers.py" || true' EXIT  # whatever its end
all=(PulseCoreTests PulseTextTests PulseProbesTests PulseGateKitTests PulseStoreTests)
bundles=("${@:-${all[@]}}")
mkdir -p build
rm -f build/tests*.xml build/suite-*.log
swift build --build-tests || exit 1
pids=()
for b in "${bundles[@]}"; do
  swift test --skip-build --ignore-lock --filter "^$b\\." --xunit-output "build/tests-$b.xml" > "build/suite-$b.log" 2>&1 &
  pids+=($!)
done
bad=0
for i in "${!bundles[@]}"; do
  b="${bundles[$i]}"
  if ! wait "${pids[$i]}"; then bad=1; echo "FAILED $b"; grep -E "✘|error:|Fatal|crash" "build/suite-$b.log" | head -40; fi
  f="build/tests-$b-swift-testing.xml"
  n=$(grep -c "<testcase" "$f" 2>/dev/null || true)
  if [ "${n:-0}" -eq 0 ]; then bad=1; echo "NO RESULTS $b ($f)"; else echo "$b: $n tests"; fi
done
exit $bad
