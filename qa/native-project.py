#!/usr/bin/env python3
"""Read-only checks of generated Xcode project metadata. Not a Swift compilation test."""
from pathlib import Path
import json, re, plistlib, xml.etree.ElementTree as ET, struct, subprocess, sys
root=Path(__file__).resolve().parents[1]; native=root/'native'; project=native/'Ritm.xcodeproj'; resources=native/'Resources'
# OpenStep property list decoder supporting this project's emitted quoted strings, bare words, comments, dicts, and arrays.
def decode(text):
    pattern=r'"(?:[^"\\]|\\.)*"|/\*.*?\*/|//[^\n]*|[{}();=,]|[^\s{}();=,]+'
    toks=[x for x in re.findall(pattern,text,flags=re.S) if not x.startswith(('//','/*'))]; pos=0
    def next_():
        nonlocal pos
        t=toks[pos];pos+=1;return t
    def get():
        tok=next_()
        if tok=='{':
            result={}
            while toks[pos]!='}':
                k=get(); assert next_()=='='; result[k]=get(); assert next_()==';'
            next_(); return result
        if tok=='(':
            result=[]
            while toks[pos]!=')':
                result.append(get());
                if toks[pos]==',':next_()
            next_();return result
        return json.loads(tok) if tok.startswith('"') else tok
    result=get();assert pos==len(toks),'trailing tokens';return result
raw_project=(project/'project.pbxproj').read_text(); expect_native='--expect-native-ui' in sys.argv or 'WebShell.swift' not in raw_project
pbx=decode(raw_project);objects=pbx['objects']; proj=objects[pbx['rootObject']];assert proj['isa']=='PBXProject'
parents={child:uid for uid,x in objects.items() if x['isa']=='PBXGroup' for child in x.get('children',[])}
def path_of(uid):
    obj=objects[uid];p=Path(obj.get('path','')); parent=parents.get(uid);return (path_of(parent) if parent else native)/p
platforms={'Ritm-iOS':'iOS','Ritm-macOS':'macOS'}
for targetID in proj['targets']:
    target=objects[targetID];name=target['name']
    if name=='RitmWidget':
        assert target['productType']=='com.apple.product-type.app-extension'
        continue
    platform=platforms.pop(name); doc=ET.parse(project/'xcshareddata'/'xcschemes'/(name+'.xcscheme'))
    refs=doc.findall('.//BuildableReference');assert len(refs)>=3 and all(r.get('BlueprintIdentifier')==targetID for r in refs)
    conf=objects[target['buildConfigurationList']]['buildConfigurations'];assert len(conf)>=2
    for c in conf:
        settings=objects[c]['buildSettings'];assert settings['SDKROOT']==('iphoneos' if platform=='iOS' else 'macosx');assert settings['GENERATE_INFOPLIST_FILE']=='YES';assert settings.get('CODE_SIGN_STYLE')=='Automatic';assert not settings.get('DEVELOPMENT_TEAM')
    phases={objects[p]['isa']:objects[p] for p in target['buildPhases']}
    sources=[path_of(objects[f]['fileRef']) for f in phases['PBXSourcesBuildPhase']['files']];assert sources and all(f.exists() for f in sources),(name,sources)
    assert any('@main' in f.read_text() for f in sources if f.suffix=='.swift'),(name,'missing application entry')
    files=[path_of(objects[f]['fileRef']) for f in phases['PBXResourcesBuildPhase']['files']];assert all(f.exists() for f in files),files
    if expect_native:
        combined='\n'.join(f.read_text() for f in sources if f.suffix=='.swift')
        assert 'import SwiftUI' in combined and '@main' in combined, (name,'missing native SwiftUI App')
        assert 'import WebKit' not in combined and 'WKWebView' not in combined and 'WebShell.swift' not in raw_project, (name,'WebKit remains in native target')
        assert not any(f.name=='NativeBridge.js' or f.resolve()==(root/'web').resolve() for f in files), (name,'legacy web resources included')
        assert '--ritm-smoke-test' in combined and 'RITM_NATIVE_SMOKE_OK' in combined,(name,'native runtime smoke hook missing')
    else: assert (root/'web').resolve() in [f.resolve() for f in files]
    assert resources/f'Assets-{platform}.xcassets' in files;assert resources/'PrivacyInfo.xcprivacy' in files
    print(name,len(sources),'sources,',len(files),'resources; scheme valid')
assert not platforms
for platform in ['iOS','macOS']:
    icons=resources/f'Assets-{platform}.xcassets'/'AppIcon.appiconset'; images=json.loads((icons/'Contents.json').read_bytes())['images'];assert len(images)>=1
    for image in images:
        data=(icons/image['filename']).read_bytes();assert data[:8]==b'\x89PNG\r\n\x1a\n';w,h=struct.unpack('>II',data[16:24]);requested=int(float(image['size'].split('x')[0]))*int(image.get('scale','1x')[0]);assert (w,h)==(requested,requested)
        if platform=='iOS':
            assert data[25] in (0,2,3),('iOS icon alpha',data[25]);assert b'tRNS' not in data
        else: assert data[25] in (2,6),('macOS icon RGB/RGBA',data[25])
print('App icons valid, iOS opaque, correct dimensions.')
priv=plistlib.loads((resources/'PrivacyInfo.xcprivacy').read_bytes());ent=plistlib.loads((resources/'macOS.entitlements').read_bytes());assert priv['NSPrivacyTracking'] is False;assert ent['com.apple.security.app-sandbox'];assert ent['com.apple.security.files.user-selected.read-write'];print('Privacy manifest and sandbox entitlements valid.')
for sh in (native/'scripts').glob('*.sh'):subprocess.run(['bash','-n',str(sh)],check=True);print('shell syntax valid:',sh.name)
print('Metadata passed. Actual Swift compilation/signing/device installations remain to be checked on Apple hardware.')
if expect_native:
    native_code='\n'.join(f.read_text() for f in (native/'Shared').glob('*.swift') if f.name not in ('WebShell.swift','LocalBridge.swift'))
    assert 'import SwiftUI' in native_code and '--ritm-smoke-test' in native_code and 'RITM_NATIVE_SMOKE_OK' in native_code
    assert 'temporaryDirectory' in native_code, 'smoke should use disposable directory'
    sync_source=native_code
    assert not ('import WebKit' in native_code or 'WKWebView' in native_code)
    print('Native SwiftUI target + runtime smoke present; no WebKit rendering dependency.')
else:
    bridge=(native/'Shared'/'LocalBridge.swift').read_text();shell=(native/'Shared'/'WebShell.swift').read_text(); assert "atob('\\(encoded)')" in bridge or 'atob(\'" + encoded + "\')' in bridge, 'Swift base64 bootstrap must inject encoded storage'
    assert 'message.frameInfo.isMainFrame' in bridge and 'url.scheme == "ritm"' in bridge and 'url.host == "app"' in bridge
    assert 'forMainFrameOnly: true' in shell and 'setURLSchemeHandler' in shell and 'navigationAction.targetFrame?.isMainFrame == true' in shell
    print('Native bridge bootstrap and source restrictions present.')
    sync_source=bridge
assert ent.get('com.apple.security.files.bookmarks.app-scope') is True
assert '.withSecurityScope' in sync_source and '.minimalBookmark' in sync_source and 'startAccessingSecurityScopedResource()' in sync_source and 'stopAccessingSecurityScopedResource()' in sync_source
assert 'DispatchQueue.global(qos: .utility)' in sync_source or 'Task.detached' in sync_source or 'DispatchQueue(label:' in sync_source
cloud=(native/'Shared'/'CloudSyncStore.swift').read_text()
assert 'NSFileCoordinator' in cloud and 'Ritm-Sync-v1' in cloud
assert 'static let schema' in cloud and 'device-' in cloud
print('iCloud Drive native bookmark, coordinated provider access and per-device replicas present.')
