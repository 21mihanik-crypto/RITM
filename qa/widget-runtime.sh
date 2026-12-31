#!/bin/bash
set -Eeuo pipefail
# Test on a clean hosted runner, never on an owner's personal Mac/journal.
[[ "${GITHUB_ACTIONS:-false}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted && "${RUNNER_OS:-}" == macOS ]] || { echo 'Requires an ephemeral GitHub-hosted Mac runner.' >&2; exit 2; }
app="${1:?Pass the built Ritm.app}"
# LaunchServices reports canonical paths (/private/var rather than /var).
app="$(cd "$app" && pwd -P)"
plugin="$app/Contents/PlugIns/RitmWidget.appex"
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d "${RUNNER_TEMP:?}/ritm-widget-ci.XXXXXX")"
# Abandon a non-fresh runner before examining/writing a snapshot.
snapshot="$HOME/Library/Application Support/RitmWidgetSnapshot"
[[ ! -e "$snapshot" && ! -L "$snapshot" ]] || { echo 'Refusing to replace an existing snapshot.' >&2; exit 1; }
cd "$root"
swiftc native/Shared/WidgetSnapshot.swift qa/WidgetSandboxProbe.swift -o "$work/Probe"
for who in writer reader; do
  if [[ "$who" == writer ]]; then ent=macOS; else ent=Widget; fi
  bundle="$work/$who.app"
  mkdir -p "$bundle/Contents/MacOS"
  cp "$work/Probe" "$bundle/Contents/MacOS/Probe"
  /usr/bin/python3 - "$bundle/Contents/Info.plist" "$who" <<'PY'
import plistlib, sys
with open(sys.argv[1], 'wb') as f:
    plistlib.dump(dict(CFBundleIdentifier='app.ritm.qa.snapshot.'+sys.argv[2],
        CFBundleExecutable='Probe',CFBundlePackageType='APPL',CFBundleName='Probe',
        CFBundleVersion='1',CFBundleShortVersionString='1.0',CFBundleInfoDictionaryVersion='6.0'),f)
PY
  codesign --force --sign - --entitlements "native/Resources/$ent.entitlements" "$bundle"
  "$bundle/Contents/MacOS/Probe" "$who"
done
[[ "$(stat -f %OLp "$snapshot")" == 700 && "$(stat -f %OLp "$snapshot/today-v1.json")" == 600 ]]
lsreg=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$lsreg" -f "$app"
# Ask the native extension registry to discover this exact built .appex; a ZIP/plist check is not sufficient.
pluginkit -a "$plugin"
for i in $(seq 1 12); do
  if pluginkit -m -A -D -v -i app.ritm.habits.widget | awk -F '\t' -v expected="$plugin" '$NF == expected { found=1 } END { exit !found }'; then
    echo 'RITM_WIDGET_REGISTRATION_OK; WidgetKit timeline drawing in desktop gallery not automated.'
    exit 0
  fi
  sleep 1
done
echo 'Widget is not registered from tested path.' >&2
pluginkit -m -A -D -v -i app.ritm.habits.widget || :
exit 1
