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
for resource in ("index.html","app.js","style.css","logic.js","icon-192.png","icon-512.png","manifest.webmanifest"):
 bundle=resources/"web"/resource
 assert bundle.exists(),f"Missing bundled web/{resource}"
 assert bundle.read_bytes()==(root/"web"/resource).read_bytes(),f"Stale bundled web/{resource}"
for resource in ("NativeBridge.js","PrivacyInfo.xcprivacy"):
 assert (resources/resource).is_file(),f"Missing {resource}"
assert (resources/"Assets.car").exists() or (mac and any(resources.glob("*.icns"))),"App icon catalog not compiled"
print(f"Verified {platform}: arm64 device executable, app metadata, and bundled UI")
