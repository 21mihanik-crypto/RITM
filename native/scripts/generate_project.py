#!/usr/bin/env python3
"""Generate the checked-in, dependency-free Xcode project for both hosts and the macOS widget."""
from pathlib import Path
from hashlib import sha256
import json, xml.etree.ElementTree as ET
native=Path(__file__).resolve().parents[1]
project=native/'Ritm.xcodeproj';project.mkdir(exist_ok=True)
schemes=project/'xcshareddata'/'xcschemes';schemes.mkdir(parents=True,exist_ok=True)
objects={}
def oid(label): return sha256(label.encode()).hexdigest()[:24].upper()
def add(label,isa,**attrs):
 key=oid(label);objects[key]={'isa':isa,**attrs};return key
def ref(label,path,kind,**attrs): return add("file/"+label,"PBXFileReference",lastKnownFileType=kind,path=path,sourceTree="<group>",**attrs)
def files_of(ext): return sorted((native/'Shared').rglob('*'+ext),key=lambda p:p.as_posix())
source_paths=[f for f in files_of('.swift') if f.name not in {'WebShell.swift','LocalBridge.swift'}]
for path in source_paths:
 assert path.is_file()
sources=[ref(str(f.relative_to(native)),str(f.relative_to(native/'Shared')),"sourcecode.swift") for f in source_paths]
widget_files=[native/'Widget'/'RitmDailyWidget.swift']
widget_sources=[ref('Widget/'+f.name,f.name,'sourcecode.swift') for f in widget_files]
widget_group=add('group/Widget','PBXGroup',children=widget_sources,path='Widget',sourceTree='<group>')
snapshot_ref=oid('file/Shared/WidgetSnapshot.swift')
shared=add("group/Shared","PBXGroup",children=sources,path="Shared",sourceTree="<group>")
privacy=ref('privacy','PrivacyInfo.xcprivacy',"text.xml")
assets={os:ref("assets/"+os,"Assets-"+os+".xcassets","folder.assetcatalog") for os in ("iOS","macOS")}
mac_ent=ref('macOS-entitlements','macOS.entitlements','text.plist.entitlements')
widget_ent=ref('widget-entitlements','Widget.entitlements','text.plist.entitlements')
widget_info=ref('widget-info','Widget-Info.plist','text.plist.xml')
mac_info=ref('mac-info','macOS-Info.plist','text.plist.xml')
resgroup=add("group/resources","PBXGroup",children=[privacy,assets['iOS'],assets['macOS'],mac_ent,widget_ent,widget_info,mac_info],path="Resources",sourceTree="<group>")
products={os:add('product/'+os,'PBXFileReference',explicitFileType="wrapper.application",includeInIndex=0,path="Ritm.app",name=f"Ritm ({os}).app",sourceTree="BUILT_PRODUCTS_DIR") for os in ("iOS","macOS")}
widget_product=add('product/widget','PBXFileReference',explicitFileType='wrapper.app-extension',includeInIndex=0,path='RitmWidget.appex',sourceTree='BUILT_PRODUCTS_DIR')
products_group=add("group/products","PBXGroup",children=list(products.values())+[widget_product],name="Products",sourceTree="<group>")
root=add('group/root','PBXGroup',children=[shared,widget_group,resgroup,products_group],sourceTree='<group>')
common={"CLANG_ENABLE_MODULES":"YES","CLANG_ENABLE_OBJC_ARC":"YES","GCC_C_LANGUAGE_STANDARD":"gnu17","SWIFT_VERSION":"5.0","PRODUCT_NAME":"Ritm","MARKETING_VERSION":"1.0.1","CURRENT_PROJECT_VERSION":"2","GENERATE_INFOPLIST_FILE":"YES","INFOPLIST_KEY_CFBundleDisplayName":"Ритм","CODE_SIGN_STYLE":"Automatic","ASSETCATALOG_COMPILER_APPICON_NAME":"AppIcon","SWIFT_EMIT_LOC_STRINGS":"NO"}
def configlist(label,settings):
 cs=[]
 for mode in ['Debug','Release']:
  cfg={"DEBUG_INFORMATION_FORMAT":("dwarf" if mode=="Debug" else "dwarf-with-dsym"),"SWIFT_OPTIMIZATION_LEVEL":("-Onone" if mode=="Debug" else "-O"),"SWIFT_ACTIVE_COMPILATION_CONDITIONS":("DEBUG $(inherited)" if mode=="Debug" else "$(inherited)")}
  if mode=="Release":cfg["SWIFT_COMPILATION_MODE"]="wholemodule"
  cs.append(add("config/"+label+mode,"XCBuildConfiguration",buildSettings={**settings,**cfg},name=mode))
 return add("configlist/"+label,"XCConfigurationList",buildConfigurations=cs,defaultConfigurationIsVisible=0,defaultConfigurationName="Release")
pconfig=configlist("project",{"CLANG_WARN_DOCUMENTATION_COMMENTS":"YES","SWIFT_VERSION":"5.0"})
targets={}
for os_name in ['macOS','iOS']:
 src_bf=[add(f"build/{os_name}/src/{s}","PBXBuildFile",fileRef=s) for s in sources]
 res_bf=[add(f"build/{os_name}/res/{f}","PBXBuildFile",fileRef=f) for f in [privacy,assets[os_name]]]
 phase_src=add("phase/source/"+os_name,"PBXSourcesBuildPhase",buildActionMask=2147483647,files=src_bf,runOnlyForDeploymentPostprocessing=0)
 phase_res=add("phase/resource/"+os_name,"PBXResourcesBuildPhase",buildActionMask=2147483647,files=res_bf,runOnlyForDeploymentPostprocessing=0)
 phase_fw=add("phase/framework/"+os_name,"PBXFrameworksBuildPhase",buildActionMask=2147483647,files=[],runOnlyForDeploymentPostprocessing=0)
 fields={"PRODUCT_BUNDLE_IDENTIFIER":"app.ritm.habits","SUPPORTED_PLATFORMS":"iphoneos iphonesimulator","SDKROOT":"iphoneos","IPHONEOS_DEPLOYMENT_TARGET":"16.0","TARGETED_DEVICE_FAMILY":"1,2","SUPPORTS_MACCATALYST":"NO","SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD":"NO","INFOPLIST_KEY_UILaunchScreen_Generation":"YES","INFOPLIST_KEY_UIApplicationSceneManifest_Generation":"YES","INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone":"UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight","INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad":"UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight","LD_RUNPATH_SEARCH_PATHS":"$(inherited) @executable_path/Frameworks"}
 if os_name=="macOS": fields={"PRODUCT_BUNDLE_IDENTIFIER":"app.ritm.habits","SUPPORTED_PLATFORMS":"macosx","SDKROOT":"macosx","MACOSX_DEPLOYMENT_TARGET":"13.0","INFOPLIST_KEY_LSApplicationCategoryType":"public.app-category.productivity","LD_RUNPATH_SEARCH_PATHS":"$(inherited) @executable_path/../Frameworks","CODE_SIGN_ENTITLEMENTS":"Resources/macOS.entitlements"}
 if os_name=='macOS':
  fields.update(MARKETING_VERSION='1.0.2',CURRENT_PROJECT_VERSION='3',INFOPLIST_FILE='Resources/macOS-Info.plist')
 config=configlist(os_name,{**common,**fields})
 tname="Ritm-"+os_name
 target=add('target/'+os_name,"PBXNativeTarget",buildConfigurationList=config,buildPhases=[phase_src,phase_fw,phase_res],buildRules=[],dependencies=[],name=tname,productName="Ritm",productReference=products[os_name],productType="com.apple.product-type.application")
 targets[os_name]=target
 scheme=ET.Element('Scheme',LastUpgradeVersion="1600",version="1.7")
 action=ET.SubElement(scheme,'BuildAction',parallelizeBuildables="YES",buildImplicitDependencies="YES")
 entry=ET.SubElement(ET.SubElement(action,'BuildActionEntries'),'BuildActionEntry',buildForTesting="YES",buildForRunning="YES",buildForProfiling="YES",buildForArchiving="YES",buildForAnalyzing="YES")
 def bref(parent): ET.SubElement(parent,'BuildableReference',BuildableIdentifier="primary",BlueprintIdentifier=target,BuildableName="Ritm.app",BlueprintName=tname,ReferencedContainer="container:Ritm.xcodeproj")
 bref(entry)
 ET.SubElement(scheme,'TestAction',buildConfiguration="Debug",selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB",selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB",shouldUseLaunchSchemeArgsEnv="YES")
 launch=ET.SubElement(scheme,'LaunchAction',buildConfiguration="Debug",selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB",selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB",launchStyle="0",useCustomWorkingDirectory="NO",ignoresPersistentStateOnLaunch="NO",debugDocumentVersioning="YES",debugServiceExtension="internal",allowLocationSimulation="YES")
 bref(ET.SubElement(launch,'BuildableProductRunnable',runnableDebuggingMode="0"))
 profile=ET.SubElement(scheme,'ProfileAction',buildConfiguration="Release",shouldUseLaunchSchemeArgsEnv="YES",savedToolIdentifier="",useCustomWorkingDirectory="NO",debugDocumentVersioning="YES")
 bref(ET.SubElement(profile,'BuildableProductRunnable',runnableDebuggingMode="0"))
 ET.SubElement(scheme,'AnalyzeAction',buildConfiguration="Debug"); ET.SubElement(scheme,'ArchiveAction',buildConfiguration="Release",revealArchiveInOrganizer="YES")
 ET.indent(scheme,space="   ")
 ET.ElementTree(scheme).write(schemes/(tname+'.xcscheme'),encoding="UTF-8",xml_declaration=True)
# Explicit target dependency and PlugIns embed phase keep the extension inside the Mac host only.
wb=[add('build/widget/src/'+s,'PBXBuildFile',fileRef=s) for s in [snapshot_ref,*widget_sources]]
wp=add('phase/widget/src','PBXSourcesBuildPhase',buildActionMask=2147483647,files=wb,runOnlyForDeploymentPostprocessing=0)
wf=add('phase/widget/fw','PBXFrameworksBuildPhase',buildActionMask=2147483647,files=[],runOnlyForDeploymentPostprocessing=0)
wr=add('phase/widget/resources','PBXResourcesBuildPhase',buildActionMask=2147483647,files=[add('build/widget/privacy','PBXBuildFile',fileRef=privacy)],runOnlyForDeploymentPostprocessing=0)
wc=configlist('widget',{
 'CLANG_ENABLE_MODULES':'YES','SWIFT_VERSION':'5.0','PRODUCT_NAME':'RitmWidget',
 'PRODUCT_BUNDLE_IDENTIFIER':'app.ritm.habits.widget','MARKETING_VERSION':'1.0.2','CURRENT_PROJECT_VERSION':'3',
 'SUPPORTED_PLATFORMS':'macosx','SDKROOT':'macosx','MACOSX_DEPLOYMENT_TARGET':'13.0',
 'GENERATE_INFOPLIST_FILE':'NO','INFOPLIST_FILE':'Resources/Widget-Info.plist','SKIP_INSTALL':'YES',
 'APPLICATION_EXTENSION_API_ONLY':'YES','CODE_SIGN_STYLE':'Automatic','CODE_SIGN_ENTITLEMENTS':'Resources/Widget.entitlements',
 'LD_RUNPATH_SEARCH_PATHS':'$(inherited) @executable_path/../Frameworks @executable_path/../../../../Frameworks',
})
wt=add('target/widget','PBXNativeTarget',buildConfigurationList=wc,buildPhases=[wp,wf,wr],buildRules=[],dependencies=[],name='RitmWidget',productName='RitmWidget',productReference=widget_product,productType='com.apple.product-type.app-extension')
proxy=add('proxy/widget','PBXContainerItemProxy',containerPortal=oid('project'),proxyType=1,remoteGlobalIDString=wt,remoteInfo='RitmWidget')
dep=add('dependency/widget','PBXTargetDependency',target=wt,targetProxy=proxy)
embed_file=add('embed/widget','PBXBuildFile',fileRef=widget_product,settings={'ATTRIBUTES':['RemoveHeadersOnCopy']})
embed_phase=add('phase/embedwidget','PBXCopyFilesBuildPhase',buildActionMask=2147483647,dstPath='',dstSubfolderSpec=13,files=[embed_file],name='Embed Widget Extension',runOnlyForDeploymentPostprocessing=0)
objects[targets['macOS']]['dependencies'].append(dep)
objects[targets['macOS']]['buildPhases'].append(embed_phase)
targets['widget']=wt
project_id=add('project','PBXProject',attributes={"BuildIndependentTargetsInParallel":"YES","LastSwiftUpdateCheck":"1600","LastUpgradeCheck":"1600","TargetAttributes":{v:{"CreatedOnToolsVersion":"16.0","ProvisioningStyle":"Automatic"} for v in targets.values()}},buildConfigurationList=pconfig,compatibilityVersion="Xcode 14.0",developmentRegion="ru",hasScannedForEncodings=0,knownRegions=["ru","en","Base"],mainGroup=root, productRefGroup=products_group,projectDirPath="",projectRoot="",targets=list(targets.values()))
def render(value, depth=0):
 indent='\t'*depth
 if isinstance(value,dict): return "{\n"+''.join(f"{indent}\t{json.dumps(k,ensure_ascii=False)} = {render(v,depth+1)};\n" for k,v in value.items())+indent+"}"
 if isinstance(value,list): return "(\n"+''.join(f"{indent}\t{render(v,depth+1)},\n" for v in value)+indent+")"
 if isinstance(value,int): return str(value)
 return json.dumps(value,ensure_ascii=False)
tree={"archiveVersion":1,"classes":{},"objectVersion":56,"objects":objects,"rootObject":project_id}
(project/'project.pbxproj').write_text('// !$*UTF8*$!\n'+render(tree)+'\n',encoding='utf-8')
print(f"Generated {project.name}: {len(sources)} Swift sources, no embedded web engine, two hosts and one embedded macOS widget.")
