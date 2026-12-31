#!/usr/bin/env python3
"""Dependency-free checks that sources/targets/schemes/resources/icons are complete. This is not a Swift compiler."""
import json,re,sys,plistlib,struct,xml.etree.ElementTree as ET
from pathlib import Path
native=Path(__file__).resolve().parents[1]; root=native.parent
p=native/'Ritm.xcodeproj'/'project.pbxproj'
text=p.read_text()
# Minimal parser for the generator's OpenStep grammar. Fails on malformed or unresolved graph references.
tokens=re.findall(r'"(?:[^"\\]|\\.)*"|\d+|[{}(),;=]',text.split('\n',1)[1]);i=0
def get(): global i; t=tokens[i];i+=1;return t
def parse():
 t=get()
 if t=='{':
  a={}
  while tokens[i]!='}':
   k=json.loads(get());assert get()=='=';a[k]=parse();assert get()==';'
  assert get()=='}';return a
 if t=='(':
  a=[]
  while tokens[i]!=')':a.append(parse());assert get()==','
  assert get()==')';return a
 return json.loads(t)
proj=parse();assert i==len(tokens)
objects=proj['objects'];meta=objects[proj['rootObject']];assert meta['isa']=='PBXProject';assert len(meta['targets'])==2
src={f.relative_to(native/'Shared').as_posix() for f in (native/'Shared').rglob('*.swift') if f.name not in {'WebShell.swift','LocalBridge.swift'}};required={'App.swift','RitmModel.swift','NativeDataController.swift','StateStore.swift','CloudSyncStore.swift','RitmSmokeTest.swift'}
assert required<=src,'Missing required Swift source: '+str(required-src)
for platform in ['macOS','iOS']:
 target_id=next(o for o in meta['targets'] if objects[o]['name']=='Ritm-'+platform)
 target=objects[target_id]
 scheme=ET.parse(native/'Ritm.xcodeproj'/'xcshareddata'/'xcschemes'/f'Ritm-{platform}.xcscheme')
 assert all(ref.get('BlueprintIdentifier')==target_id for ref in scheme.iter('BuildableReference'))
 files={}
 for phase in target['buildPhases']:
  item=objects[phase];files[item['isa']]={objects[objects[f]['fileRef']]['path'] for f in item['files']}
 assert files['PBXSourcesBuildPhase']==src
 resources=files['PBXResourcesBuildPhase']
 assert resources=={'PrivacyInfo.xcprivacy',f'Assets-{platform}.xcassets'}
 for config in objects[target['buildConfigurationList']]['buildConfigurations']:
  settings=objects[config]['buildSettings']
  assert settings['PRODUCT_NAME']=='Ritm'
  assert settings['SUPPORTED_PLATFORMS']==('macosx' if platform=='macOS' else 'iphoneos iphonesimulator')
  assert settings['SDKROOT']==('macosx' if platform=='macOS' else 'iphoneos')
  assert settings['ASSETCATALOG_COMPILER_APPICON_NAME']=='AppIcon'
  assert settings.get('MACOSX_DEPLOYMENT_TARGET' if platform=='macOS' else 'IPHONEOS_DEPLOYMENT_TARGET')==('13.0' if platform=='macOS' else '16.0')
 icons=native/'Resources'/f'Assets-{platform}.xcassets'/'AppIcon.appiconset'
 spec=json.loads((icons/'Contents.json').read_text())
 assert len(spec['images'])==(10 if platform=='macOS' else 1)
 for icon in spec['images']:
  png=(icons/icon['filename']).read_bytes();size=int(icon['size'].split('x')[0])*int(icon.get('scale','1x')[0])
  assert png[:8]==b'\x89PNG\r\n\x1a\n';assert struct.unpack('>II',png[16:24])==(size,size)
assert all('import WebKit' not in (native/'Shared'/f).read_text() for f in src), 'WebKit must not be linked by native app'
manifest=plistlib.loads((native/'Resources'/'PrivacyInfo.xcprivacy').read_bytes());assert manifest['NSPrivacyTracking']==False
ent=plistlib.loads((native/'Resources'/'macOS.entitlements').read_bytes());assert ent['com.apple.security.app-sandbox']==True
# Confirm links reached actual objects and no disconnected build phase/file reference.
for obj in objects.values():
 for field in ('fileRef','productReference','buildConfigurationList','mainGroup','productRefGroup'):
  if field in obj:assert obj[field] in objects,field
 for field in ('children','files','buildConfigurations','buildPhases','targets','dependencies'):
  for v in obj.get(field,[]):assert v in objects,field
print("Xcode project structurally validated: both native targets, shared sources, pure SwiftUI, schemes, icons, and privacy metadata.")
