#!/bin/bash
# Optional CI signing. No Apple ID login, enrollment, provisioning, or certificate creation.
# Suitable only for an existing team-issued development/ad hoc profile that includes the iPhone.
set -Eeuo pipefail
cd "$(dirname "$0")/../.."
root="$PWD"
[[ $(uname -s) == Darwin ]] || { echo 'A macOS Xcode runner is required.' >&2; exit 2; }
[[ "${GITHUB_ACTIONS:-}" == true ]] || { echo 'Use Xcode local Run/Archive to sign on personal Macs; this helper is for explicitly enabled ephemeral CI only.' >&2; exit 2; }
: "${APPLE_CERTIFICATE_P12_BASE64:?Missing certificate secret}" "${APPLE_CERTIFICATE_PASSWORD:?Missing certificate password secret}" "${APPLE_PROVISIONING_PROFILE_BASE64:?Missing development/ad hoc profile secret}" "${APPLE_IOS_BUNDLE_ID:?Missing matching iOS bundle identifier}"
[[ "$APPLE_IOS_BUNDLE_ID" =~ ^[A-Za-z0-9.-]+$ ]] || { echo "Invalid bundle identifier." >&2; exit 2; }
umask 077
work="$(mktemp -d "${TMPDIR:-/tmp}/ritm-sign.XXXXXX")"
keychain="$work/signing.keychain-db"
keychain_pass="$(openssl rand -hex 24)"
profiles=()
cleanup() {
 for path in "${profiles[@]+"${profiles[@]}"}"; do [[ -f "$path" ]] && /bin/rm -f -- "$path"; done
 [[ -f "$keychain" ]] && security delete-keychain "$keychain" >/dev/null 2>&1 || true
 [[ -n "$work" && -d "$work" ]] && /bin/rm -rf -- "$work"
}
trap cleanup EXIT
# Decode secrets to mode-0600 files without printing them.
python3 - "$work" <<'PY'
import os,base64,sys
from pathlib import Path
p=Path(sys.argv[1])
(p/'certificate.p12').write_bytes(base64.b64decode(os.environ['APPLE_CERTIFICATE_P12_BASE64'],validate=True))
(p/'profile.mobileprovision').write_bytes(base64.b64decode(os.environ['APPLE_PROVISIONING_PROFILE_BASE64'],validate=True))
PY
security cms -D -i "$work/profile.mobileprovision" -o "$work/profile.plist"
# Validate expiry, device list, team and matching identifier before asking Xcode to sign.
python3 - "$work" "$APPLE_IOS_BUNDLE_ID" <<'PY'
import plistlib,datetime,sys,fnmatch
from pathlib import Path
w=Path(sys.argv[1]); p=plistlib.loads((w/'profile.plist').read_bytes())
expires=p['ExpirationDate']
if expires.tzinfo is None:expires=expires.replace(tzinfo=datetime.timezone.utc)
assert expires>datetime.datetime.now(datetime.timezone.utc),"Expired profile"
assert p.get('ProvisionedDevices'),"Use a development/ad hoc profile with registered devices"
team=p['TeamIdentifier'][0];ent=p['Entitlements'];qualified=ent['application-identifier'];pattern=qualified.split('.',1)[1]
assert fnmatch.fnmatchcase(sys.argv[2],pattern),"Bundle ID does not match profile"
assert str(p['UUID']).isalnum() or all(c in '0123456789ABCDEFabcdef-' for c in str(p['UUID'])),"Invalid profile UUID"
for name,value in [('uuid',p['UUID']),('team',team),('name',p['Name'])]:(w/name).write_text(str(value))
PY
profile_uuid="$(cat "$work/uuid")"
team="$(cat "$work/team")"
profile_name="$(cat "$work/name")"
# Xcode 16+ uses Developer/Xcode/UserData. Legacy path included for older Xcode.
for dir in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" "$HOME/Library/MobileDevice/Provisioning Profiles"; do
 mkdir -p "$dir"
 path="$dir/$profile_uuid.mobileprovision"
 [[ ! -e "$path" ]] || { echo 'Profile already present on this runner; refusing to overwrite.' >&2; exit 1; }
 cp "$work/profile.mobileprovision" "$path"; profiles+=("$path")
done
security create-keychain -p "$keychain_pass" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$keychain_pass" "$keychain"
security import "$work/certificate.p12" -P "$APPLE_CERTIFICATE_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security -t cert -f pkcs12 -k "$keychain" >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_pass" "$keychain" >/dev/null
ids="$(security find-identity -v -p codesigning "$keychain" | awk '/^[[:space:]]*[0-9]+[)] [0-9A-F]{40}/ {print $2}')"
# BSD awk versions may not support interval regex in the previous match. Robust fallback.
if [[ -z "$ids" ]]; then ids="$(security find-identity -v -p codesigning "$keychain" | awk 'length($2)==40 && $2 !~ /[^A-F0-9]/ {print $2}')"; fi
[[ $(printf '%s\n' "$ids" | wc -l | tr -d ' ') == 1 && ${#ids} == 40 ]] || { echo 'Certificate must contain exactly one valid signing identity with private key.' >&2; exit 1; }
# Ephemeral Actions runner only. No automatic registration, no -allowProvisioningUpdates.
security list-keychains -d user -s "$keychain"
python3 native/scripts/generate_project.py
python3 native/scripts/validate_project.py
project="$root/native/Ritm.xcodeproj"
xcodebuild -project "$project" -scheme Ritm-iOS -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$work/dd" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGNING_REQUIRED=YES CODE_SIGNING_ALLOWED=YES CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="$team" PRODUCT_BUNDLE_IDENTIFIER="$APPLE_IOS_BUNDLE_ID" CODE_SIGN_IDENTITY="$ids" PROVISIONING_PROFILE_SPECIFIER="$profile_name" PROVISIONING_PROFILE="$profile_uuid" OTHER_CODE_SIGN_FLAGS="--keychain $keychain" build
app="$work/dd/Build/Products/Release-iphoneos/Ritm.app"
python3 native/scripts/verify_bundle.py iOS "$app"
[[ -f "$app/embedded.mobileprovision" ]] || { echo 'Missing embedded provisioning profile.' >&2; exit 1; }
cmp -s "$app/embedded.mobileprovision" "$work/profile.mobileprovision" || { echo 'Unexpected embedded provisioning profile.' >&2; exit 1; }
codesign --verify --deep --strict --verbose=2 "$app"
codesign --display --entitlements :- "$app" > "$work/signed-entitlements.plist" 2>/dev/null
python3 - "$work" "$APPLE_IOS_BUNDLE_ID" "$app" <<'PY2'
import plistlib,sys
from pathlib import Path
w,bundle,app=Path(sys.argv[1]),sys.argv[2],Path(sys.argv[3])
p=plistlib.loads((w/'profile.plist').read_bytes());signed=plistlib.loads((w/'signed-entitlements.plist').read_bytes())
prefix=p['Entitlements']['application-identifier'].split('.',1)[0]
assert signed['application-identifier']==prefix+'.'+bundle,"Signed application identifier mismatch"
assert signed['com.apple.developer.team-identifier']==p['TeamIdentifier'][0],"Signed team identifier mismatch"
assert plistlib.loads((app/'Info.plist').read_bytes())['CFBundleIdentifier']==bundle,"Bundle identifier mismatch"
PY2
mkdir -p "$work/stage/Payload" "$root/native/dist"
ditto "$app" "$work/stage/Payload/Ritm.app"
target="$work/Ritm-iOS-arm64-SIGNED-devices-only.ipa"
ditto -c -k --keepParent "$work/stage/Payload" "$target"
unzip -tqq "$target"
mkdir "$work/check"; ditto -xk "$target" "$work/check"
python3 native/scripts/verify_bundle.py iOS "$work/check/Payload/Ritm.app"
codesign --verify --deep --strict "$work/check/Payload/Ritm.app"
mv -f "$target" "$root/native/dist/Ritm-iOS-arm64-SIGNED-devices-only.ipa"
echo 'Signed IPA created for the devices in the supplied profile only.'
