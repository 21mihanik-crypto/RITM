#!/bin/bash
# Run the compiled SwiftUI executable, not a simulated web page. Intended for an ephemeral Apple CI runner.
set -Eeuo pipefail
[[ $(uname -s) == Darwin ]] || { echo 'Runtime smoke requires macOS and SwiftUI.' >&2; exit 2; }
[[ ${GITHUB_ACTIONS:-false} == true || ${RITM_ALLOW_DISPOSABLE_SMOKE:-false} == true ]] || { echo 'Use a disposable runner; local opt-in requires RITM_ALLOW_DISPOSABLE_SMOKE=true.' >&2; exit 2; }
[[ $# -eq 1 ]] || { echo 'Usage: qa/run-native-smoke.sh /path/to/Ritm.app' >&2; exit 2; }
app="$1"
[[ -d "$app" && -f "$app/Contents/Info.plist" ]] || { echo 'Missing native app bundle.' >&2; exit 1; }
binaryName=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist")
appBinary="$app/Contents/MacOS/$binaryName"
[[ -x "$appBinary" ]] || { echo 'Missing executable in app bundle.' >&2; exit 1; }
work=$(mktemp -d "${TMPDIR:-/tmp}/ritm-runtime-qa.XXXXXX")
pid=''
cleanup() { if [[ -n "$pid" ]]; then kill "$pid" >/dev/null 2>&1 || true; fi; [[ -n "$work" && -d "$work" ]] && /bin/rm -rf -- "$work" ; }
trap cleanup EXIT
# The shipped program must explicitly recognize the test switch; never start a build without its isolated test branch.
strings "$appBinary" > "$work/strings"
grep -Fq -- '--ritm-smoke-test' "$work/strings" || { echo 'No explicit isolated smoke mode in compiled executable.' >&2; exit 1; }
grep -Fq 'RITM_NATIVE_SMOKE_OK' "$work/strings" || { echo 'Compiled app does not contain smoke completion marker.' >&2; exit 1; }
"$appBinary" --ritm-smoke-test > "$work/runtime.log" 2>&1 &
pid=$!
# macOS does not ship GNU timeout. Bound the wait using a local deadline and the specific child PID.
started=$SECONDS
while kill -0 "$pid" >/dev/null 2>&1; do
 if (( SECONDS-started >= 45 )); then
  echo 'Native app did not complete its real runtime smoke test in 45 seconds.' >&2
  cat "$work/runtime.log" >&2
  exit 1
 fi
 sleep 0.25
done
rc=0; wait "$pid" || rc=$?; pid=''
cat "$work/runtime.log"
[[ $rc -eq 0 ]] || { echo "Native smoke executable exited $rc." >&2; exit 1; }
grep -q '^RITM_NATIVE_SMOKE_OK' "$work/runtime.log" || { echo 'Native executable exited without confirmed UI and disposable habit actions.' >&2; exit 1; }
echo 'Verified exact compiled macOS app runtime, native UI and isolated journal smoke.'
