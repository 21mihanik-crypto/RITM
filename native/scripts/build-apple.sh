#!/bin/bash
set -Eeuo pipefail
cd "$(dirname "$0")/../.."
root="$PWD"
[[ $(uname -s) == Darwin ]] || { echo "Apple builds require macOS with Xcode (not Linux)." >&2; exit 2; }
command -v xcodebuild >/dev/null || { echo "Xcode unavailable." >&2; exit 2; }
mode="${1:-both}"
case "$mode" in macos|ios|both) ;; *) echo "Usage: $0 [both|macos|ios]" >&2; exit 2;; esac
mac_archs="${RITM_MAC_ARCHS:-arm64}"
case "$mac_archs" in
 arm64) mac_dmg=Ritm-macOS-arm64.dmg;;
 'arm64 x86_64') mac_dmg=Ritm-macOS-universal.dmg;;
 *) echo "Unsupported RITM_MAC_ARCHS: $mac_archs" >&2; exit 2;;
esac
export RITM_MAC_ARCHS="$mac_archs"
project="$root/native/Ritm.xcodeproj"
out="$root/native/dist"
mkdir -p "$out"
work="$(mktemp -d "${TMPDIR:-/tmp}/ritm-build.XXXXXX")"
mounted=""
cleanup() {
 if [[ -n "$mounted" ]]; then hdiutil detach "$mounted" -force >/dev/null 2>&1 || true; fi
 [[ -n "$work" && -d "$work" ]] && /bin/rm -rf -- "$work"
}
trap cleanup EXIT
python3 native/scripts/generate_project.py
python3 native/scripts/validate_project.py
xcodebuild -version
# xcodebuild output is in a fresh DerivedData directory; never mutate existing user files.
build_unsigned() {
 local scheme="$1" dest="$2" dd="$3" archs="$4"
 xcodebuild -project "$project" -scheme "$scheme" -configuration Release -destination "$dest" -derivedDataPath "$dd" ARCHS="$archs" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
}
if [[ "$mode" == macos || "$mode" == both ]]; then
 build_unsigned Ritm-macOS 'generic/platform=macOS' "$work/mac-dd" "$mac_archs"
 app="$work/mac-dd/Build/Products/Release/Ritm.app"
 python3 native/scripts/verify_bundle.py macOS "$app"
 # Ad hoc signature is required to run an Apple silicon executable. It is NOT notarization or Developer ID signing.
 widget="$app/Contents/PlugIns/RitmWidget.appex"
 # Sign nested code inside out. A host-only signature (or recursive --deep signing)
 # would leave the extension without its distinct, read-only sandbox privileges.
 codesign --force --sign - --entitlements "$root/native/Resources/Widget.entitlements" "$widget"
 codesign --force --sign - --entitlements "$root/native/Resources/macOS.entitlements" "$app"
 python3 native/scripts/verify-widget-signatures.py "$app"
 codesign --verify --deep --strict --verbose=2 "$app"
 if [[ "${GITHUB_ACTIONS:-false}" == true || "${RITM_ALLOW_DISPOSABLE_SMOKE:-false}" == true ]]; then
  bash qa/run-native-smoke.sh "$app"
  if [[ "${GITHUB_ACTIONS:-false}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]; then
   bash qa/widget-runtime.sh "$app"
  fi
 fi
 mkdir "$work/dmg-stage"
 ditto "$app" "$work/dmg-stage/Ritm.app"
 ln -s /Applications "$work/dmg-stage/Applications"
 target="$work/$mac_dmg"
 hdiutil create -volname Ritm -srcfolder "$work/dmg-stage" -ov -format UDZO -fs HFS+ "$target"
 hdiutil verify "$target"
 mount="$work/mount"; mkdir "$mount"
 hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$target" >/dev/null
 mounted="$mount"
 python3 native/scripts/verify_bundle.py macOS "$mount/Ritm.app"
 codesign --verify --deep --strict "$mount/Ritm.app"
 python3 native/scripts/verify-widget-signatures.py "$mount/Ritm.app"
 hdiutil detach "$mount" >/dev/null; mounted=""
 mv -f "$target" "$out/$mac_dmg"
fi
if [[ "$mode" == ios || "$mode" == both ]]; then
 build_unsigned Ritm-iOS 'generic/platform=iOS' "$work/ios-dd" arm64
 app="$work/ios-dd/Build/Products/Release-iphoneos/Ritm.app"
 python3 native/scripts/verify_bundle.py iOS "$app"
 [[ ! -f "$app/embedded.mobileprovision" ]] || { echo 'Unsigned build unexpectedly has a provisioning profile.' >&2; exit 1; }
 mkdir -p "$work/ios-stage/Payload"
 ditto "$app" "$work/ios-stage/Payload/Ritm.app"
 target="$work/Ritm-iOS-arm64-UNSIGNED.ipa"
 # Device executable, but intentionally not installable as-is.
 ditto -c -k --keepParent "$work/ios-stage/Payload" "$target"
 unzip -tqq "$target"
 mkdir "$work/ipa-verify"
 ditto -xk "$target" "$work/ipa-verify"
 python3 native/scripts/verify_bundle.py iOS "$work/ipa-verify/Payload/Ritm.app"
 mv -f "$target" "$out/Ritm-iOS-arm64-UNSIGNED.ipa"
fi
echo "Verified artifacts in $out"
ls -lh "$out"
