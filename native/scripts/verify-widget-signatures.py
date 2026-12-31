#!/usr/bin/env python3
"""Check privileges in both actual signed Mach-O signatures, not just source templates."""
from pathlib import Path
import plistlib, subprocess, sys
native = Path(__file__).resolve().parents[1]
app = Path(sys.argv[1])
for bundle, entitlement in [(app,'macOS.entitlements'), (app/'Contents/PlugIns/RitmWidget.appex','Widget.entitlements')]:
    subprocess.run(['codesign','--verify','--strict',str(bundle)], check=True)
    proc = subprocess.run(['codesign','-d','--entitlements','-','--xml',str(bundle)], capture_output=True, check=True)
    got = plistlib.loads(proc.stdout)
    expected = plistlib.loads((native/'Resources'/entitlement).read_bytes())
    if got != expected:
        raise SystemExit(f'Unexpected privileges in {bundle.name}: expected {expected}, got {got}')
print('Verified actual separate host/write and extension/read-only signatures.')
