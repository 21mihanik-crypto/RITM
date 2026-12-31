#!/usr/bin/env python3
"""Validate real compiled bundle structure, architecture, platform, and copied resources."""
from pathlib import Path
import plistlib, sys, subprocess, re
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
arch=subprocess.check_output(["lipo","-archs",str(exe)],text=True).strip().split()
assert arch==["arm64"],f"Expected arm64 device binary; got {arch}"
build=subprocess.check_output(["xcrun","vtool","-show-build",str(exe)],text=True)
assert re.search(r"\bplatform\s+"+("MACOS" if mac else "IOS")+r"\b",build,re.I),"wrong platform or simulator build"
assert "IOSSIMULATOR" not in build.upper(),"simulator binary is not device binary"
resources=app/("Contents/Resources" if mac else ".")
assert (resources/"PrivacyInfo.xcprivacy").is_file(),"Missing privacy manifest"
assert not (resources/"web").exists() and not (resources/"NativeBridge.js").exists(),"Old embedded web UI unexpectedly present"
linked=subprocess.check_output(["otool","-L",str(exe)],text=True)
assert "WebKit.framework" not in linked,"Native executable still links WebKit"
assert data["CFBundleShortVersionString"]=="1.0.1","Wrong release app version"
assert (resources/"Assets.car").exists() or (mac and any(resources.glob("*.icns"))),"App icon catalog not compiled"
print(f"Verified {platform}: arm64 device executable, app metadata, and bundled UI")
