#!/usr/bin/env python3
"""Validate real compiled bundle structure, architecture, platform, and copied resources."""
from pathlib import Path
import plistlib, sys, subprocess, re, os
if len(sys.argv)!=3 or sys.argv[1] not in ('macOS','iOS'): raise SystemExit("Usage: verify_bundle.py macOS|iOS /path/to/Ritm.app")
platform, app=sys.argv[1],Path(sys.argv[2])
root=Path(__file__).resolve().parents[2]
mac=platform=="macOS"
info=app/("Contents/Info.plist" if mac else "Info.plist")
data=plistlib.loads(info.read_bytes())
assert data["CFBundlePackageType"]=="APPL","not an application"
assert data["CFBundleExecutable"]=="Ritm","wrong executable"
assert data["CFBundleIdentifier"],"missing bundle identifier"
assert data["CFBundleShortVersionString"] and data["CFBundleVersion"],"missing app version"
exe=app/("Contents/MacOS/Ritm" if mac else "Ritm")
assert exe.is_file(),"missing executable"
expected_archs=os.environ.get("RITM_MAC_ARCHS","arm64").split() if mac else ["arm64"]
assert expected_archs in (["arm64"], ["arm64", "x86_64"]), "Unsupported architecture configuration"
def verify_macho(binary, framework=None):
    arch=subprocess.check_output(["lipo","-archs",str(binary)],text=True).split()
    assert sorted(arch)==sorted(expected_archs),f"Expected {expected_archs}; got {arch}"
    for cpu in expected_archs:
        build=subprocess.check_output(["xcrun","vtool","-arch",cpu,"-show-build",str(binary)],text=True)
        assert re.search(r"\bplatform\s+"+("MACOS" if mac else "IOS")+r"\b",build,re.I),"wrong platform or simulator build"
        assert "IOSSIMULATOR" not in build.upper(),"simulator binary is not device binary"
        linked=subprocess.check_output(["otool","-arch",cpu,"-L",str(binary)],text=True)
        assert "WebKit.framework" not in linked,"Native executable still links WebKit"
        if framework: assert framework in linked, f"Missing {framework} on {cpu}"
verify_macho(exe)
resources=app/("Contents/Resources" if mac else ".")
assert (resources/"PrivacyInfo.xcprivacy").is_file(),"Missing privacy manifest"
assert not (resources/"web").exists() and not (resources/"NativeBridge.js").exists(),"Old embedded web UI unexpectedly present"
assert data["CFBundleShortVersionString"]==("1.0.2" if mac else "1.0.1"),"Wrong release app version"
assert (resources/"Assets.car").exists() or (mac and any(resources.glob("*.icns"))),"App icon catalog not compiled"
print(f"Verified {platform}: {'+'.join(expected_archs)} device executable, app metadata, and bundled UI")

if mac:
 widget=app/'Contents'/'PlugIns'/'RitmWidget.appex'
 assert set((app/'Contents'/'PlugIns').iterdir())=={widget}, 'unexpected embedded content'
 manifest=plistlib.loads((widget/'Contents'/'Info.plist').read_bytes())
 assert manifest['CFBundleIdentifier']==data['CFBundleIdentifier']+'.widget'
 assert manifest['CFBundlePackageType']=='XPC!' and manifest['CFBundleExecutable']=='RitmWidget'
 for key in ('CFBundleShortVersionString','CFBundleVersion'):
  assert manifest[key]==data[key], f'host/extension {key} mismatch'
 assert manifest['NSExtension']['NSExtensionPointIdentifier']=='com.apple.widgetkit-extension'
 assert any('ritm' in item['CFBundleURLSchemes'] for item in data['CFBundleURLTypes'])
 wx=widget/'Contents'/'MacOS'/'RitmWidget'
 verify_macho(wx, "WidgetKit.framework")
 assert (widget/'Contents'/'Resources'/'PrivacyInfo.xcprivacy').is_file()
 assert not list(app.rglob('*.provisionprofile')) and not list(app.rglob('*.mobileprovision'))
 print(f"Verified nested macOS WidgetKit extension: identifier, extension point, {'+'.join(expected_archs)} CPU, version and deep link.")
