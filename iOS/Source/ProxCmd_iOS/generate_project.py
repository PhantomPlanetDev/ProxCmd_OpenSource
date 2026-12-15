from pathlib import Path
import hashlib, plistlib, sys, re
sys.path.insert(0, str(Path(__file__).resolve().parent / "Native"))
from sources import source_list, includes
root=Path(__file__).resolve().parent
shared='''Commands/DeviceCommand.swift Models/ScanResult.swift Models/SavedCard.swift Models/BasicCardInfo.swift Models/HIDProxCardInfo.swift Models/IClassCardInfo.swift Models/T5577Snapshot.swift Models/DeviceProvenance.swift Models/DeviceOperationProfile.swift Models/DeviceProfile.swift Models/ConnectionEndpoint.swift Models/ConnectionStatus.swift Models/PortableFirmwareIdentity.swift Models/CardLibraryError.swift Models/ResearchSession.swift Models/CardComparison.swift Models/LibraryArtifact.swift Models/LibraryRecordDetails.swift Models/DeepCapture.swift Models/LogicalCredentialCandidate.swift Models/FormFactorCatalog.swift Parsing/ScanResultParser.swift Parsing/IClassInfoParser.swift Parsing/BasicCardInfoParser.swift Storage/CardLibraryStore.swift Storage/ResearchSessionStore.swift Storage/KeySecretStore.swift Services/CardComparisonService.swift BWM/BWMModel.swift BWM/BWMByteQueue.swift Commands/TerminalCommandPolicy.swift Commands/ReviewedTerminalCatalog.swift Commands/IcemanCommandMetadata.swift Models/PackagedClientIdentity.swift Storage/TerminalSnippetStore.swift Models/KeyDictionary.swift Models/KeyVaultEntry.swift Models/CuratedDictionary.swift Models/CommandOutputSensitivity.swift Parsing/KeyDictionaryParser.swift Storage/KeyVaultStore.swift Storage/KeyDictionaryStore.swift Services/KeyVault.swift Models/EmulationCompatibility.swift Models/EmulationState.swift Models/IClassImage.swift Commands/EmulationCommand.swift Models/ControlledWrite.swift Commands/ReadOnlyCapability.swift Services/CardWriteExecutor.swift Services/ControlledWriteService.swift Storage/ControlledWriteEvidenceStore.swift Storage/LibraryArtifactStore.swift Storage/DeepCaptureStore.swift ''' .split()
shared += 'Commands/SecurityCommand.swift Models/SecurityToolsContext.swift Models/SecurityCheckResult.swift Models/SecurityCheckRecord.swift Parsing/IClassKeyCheckParser.swift Storage/SecurityCheckHistoryStore.swift'.split()
shared += ['Parsing/IClassDumpParser.swift']
shared += 'Parsing/DeviceProfileParser.swift'.split()
def ident(s):return hashlib.sha1(s.encode()).hexdigest()[:24].upper()
def q(s):return '"'+str(s).replace('\\','\\\\').replace('"','\\"')+'"'
existing=root/'ProxCmdMobile.xcodeproj/project.pbxproj'
team='JKRCKC6QYU'
objects={}
def add(name,body): objects[ident(name)]=body;return ident(name)
sources=[(p.name, 'App/'+p.name) for p in sorted((root/'App').glob('*.swift'))]+[(Path(p).name,'../ProxCommand/'+p) for p in shared]
tests=[(p.name,'Tests/'+p.name) for p in sorted((root/'Tests').glob('*')) if p.suffix in ['.swift','.c']]
resources=[('TerminalCommandCatalog.json','../ProxCommand/Resources/TerminalCommandCatalog.json')]
resources += [('NativeCommandReview.json','Native/NativeCommandReview.json')]
resources += [('LICENSE.txt','Native/Upstream/LICENSE.txt')]
resources += [('Assets.xcassets','../ProxCommand/Assets.xcassets')]
runtime=[(name,'Native/Upstream/client/'+name) for name in ['resources','dictionaries','lualibs']]
refs=[]; appbuild=[];testbuild=[];resbuild=[]; nativebuild=[]; runtimebuild=[]; uibuild=[]
native=[(p.name,str(p.relative_to(root))) for p in source_list()]
for category,files,build in [('native',native,nativebuild),('source',sources,appbuild),('test',tests,testbuild),('resource',resources,resbuild),('runtime',runtime,runtimebuild),('uitest',[(p.name,'UITests/'+p.name) for p in sorted((root/'UITests').glob('*.swift'))],uibuild)]:
 for name,path in files:
  ty=('sourcecode.cpp.cpp' if path.endswith('.cpp') else 'sourcecode.c.objc' if path.endswith('.m') else 'sourcecode.c.c') if category=='native' or path.endswith('.c') else 'sourcecode.swift' if path.endswith('.swift') else 'folder.assetcatalog' if path.endswith('.xcassets') else 'folder' if category in ['resource','runtime'] and not Path(path).suffix else 'text.json'
  ref=add(path,f'{{isa=PBXFileReference; lastKnownFileType={ty}; name={q(name)}; path={q(path)}; sourceTree="<group>";}}');refs.append(ref)
  build.append(add('build'+path,f'{{isa=PBXBuildFile; fileRef={ref};}}'))
app=add('appref','{isa=PBXFileReference; explicitFileType=wrapper.application; path="ProxCmd_Community.app"; sourceTree=BUILT_PRODUCTS_DIR;}')
test=add('testref','{isa=PBXFileReference; explicitFileType=wrapper.cfbundle; path=ProxCmdMobileTests.xctest; sourceTree=BUILT_PRODUCTS_DIR;}')
uitestref=add('uitestref','{isa=PBXFileReference; explicitFileType=wrapper.cfbundle; path=ProxCmdMobileUITests.xctest; sourceTree=BUILT_PRODUCTS_DIR;}')
group=add('group','{isa=PBXGroup; children=('+','.join(refs+[app,test,uitestref])+'); sourceTree="<group>";}')
def phase(name,typ,files):return add(name,'{isa='+typ+'; buildActionMask=2147483647; files=('+','.join(files)+'); runOnlyForDeploymentPostprocessing=0;}')
runtimephase=add('runtimecopy','{isa=PBXCopyFilesBuildPhase; buildActionMask=2147483647; dstPath=Iceman; dstSubfolderSpec=7; files=('+','.join(runtimebuild)+'); runOnlyForDeploymentPostprocessing=0;}')
sp=phase('sources','PBXSourcesBuildPhase',appbuild);rp=phase('resources','PBXResourcesBuildPhase',resbuild);libref=add('nativeref','{isa=PBXFileReference; explicitFileType=archive.ar; path=libIcemanMobile.a; sourceTree=BUILT_PRODUCTS_DIR;}')
libbuild=add('nativelibbuild',f'{{isa=PBXBuildFile; fileRef={libref};}}')
fp=phase('framework','PBXFrameworksBuildPhase',[libbuild])
nsp=phase('nativeSources','PBXSourcesBuildPhase',nativebuild)
tsp=phase('tests','PBXSourcesBuildPhase',testbuild);tfp=phase('testframework','PBXFrameworksBuildPhase',[])
base={'IPHONEOS_DEPLOYMENT_TARGET':'27.0','SDKROOT':'iphoneos','SUPPORTED_PLATFORMS':'iphoneos iphonesimulator','SWIFT_VERSION':'6.0','SWIFT_STRICT_CONCURRENCY':'complete','TARGETED_DEVICE_FAMILY':'1,2','ENABLE_USER_SCRIPT_SANDBOXING':'YES','CLANG_ENABLE_MODULES':'YES','CODE_SIGN_STYLE':'Automatic','SWIFT_EMIT_LOC_STRINGS':'YES','ALWAYS_SEARCH_USER_PATHS':'NO'}
def configs(name,extra):
 ids=[]
 for kind in ['Debug','Release']:
  settings=base|extra|{'SWIFT_OPTIMIZATION_LEVEL':'-Onone' if kind=='Debug' else '-O','GCC_PREPROCESSOR_DEFINITIONS':extra.get('GCC_PREPROCESSOR_DEFINITIONS','')+(' DEBUG=1' if kind=='Debug' and name != 'native' else ''), 'ENABLE_TESTABILITY':'YES' if kind=='Debug' else 'NO','SWIFT_ACTIVE_COMPILATION_CONDITIONS':'DEBUG' if kind=='Debug' else ''}
  ids.append(add(name+kind,'{isa=XCBuildConfiguration; name='+kind+'; buildSettings={'+''.join(k+'='+q(v)+';' for k,v in settings.items())+'};}'))
 return add(name+'configs','{isa=XCConfigurationList; buildConfigurations=('+','.join(ids)+'); defaultConfigurationIsVisible=0; defaultConfigurationName=Release;}')
headerpaths=' '.join('\"$(SRCROOT)/'+str(p.relative_to(root))+'\"' for p in includes())
nc=configs('native',{'PRODUCT_NAME':'IcemanMobile','CLANG_ENABLE_MODULES':'NO','HEADER_SEARCH_PATHS':headerpaths,'GCC_PREPROCESSOR_DEFINITIONS':'LIBPM3 DEFAULT_PM5 HAVE_SNPRINTF NOSIMD_BUILD ID48_NO_STDIO LUA_COMPAT_ALL HAVE_STDINT_H','GCC_C_LANGUAGE_STANDARD':'gnu11','CLANG_WARN_DOCUMENTATION_COMMENTS':'NO'})
ac=configs('app',{'PRODUCT_BUNDLE_IDENTIFIER':'dev.singhsoftware.proxcmd.community.mobile','PRODUCT_NAME':'ProxCmd_Community','INFOPLIST_FILE':'Info.plist','ASSETCATALOG_COMPILER_APPICON_NAME':'AppIcon','GENERATE_INFOPLIST_FILE':'NO','SWIFT_OBJC_BRIDGING_HEADER':'Native/NativeClient.h','OTHER_LDFLAGS':'-lc++ -lbz2 -lz','DEVELOPMENT_TEAM':team})
tc=configs('test',{'PRODUCT_BUNDLE_IDENTIFIER':'dev.singhsoftware.proxcmd.community.mobile.tests','PRODUCT_NAME':'ProxCmdMobileTests','GENERATE_INFOPLIST_FILE':'YES','TEST_HOST':'$(BUILT_PRODUCTS_DIR)/ProxCmd_Community.app/ProxCmd_Community','BUNDLE_LOADER':'$(TEST_HOST)','SWIFT_OBJC_BRIDGING_HEADER':'Tests/NativeFixtures.h','HEADER_SEARCH_PATHS':headerpaths,'DEVELOPMENT_TEAM':team})
uc=configs('uitest',{'PRODUCT_BUNDLE_IDENTIFIER':'dev.singhsoftware.proxcmd.community.mobile.uitests','PRODUCT_NAME':'ProxCmdMobileUITests','GENERATE_INFOPLIST_FILE':'YES','TEST_TARGET_NAME':'ProxCmd_','DEVELOPMENT_TEAM':team})
usp=phase('uitests','PBXSourcesBuildPhase',uibuild); ufp=phase('uiframework','PBXFrameworksBuildPhase',[])
ut=ident('uitestTarget')
pc=configs('project',{})
at=ident('appTarget');tt=ident('testTarget');nt=ident('nativeTarget');proj=ident('project')
ndep=add('nativeDependency',f'{{isa=PBXTargetDependency; target={nt};}}')
objects[nt]=f'{{isa=PBXNativeTarget; buildConfigurationList={nc}; buildPhases=({nsp}); buildRules=(); dependencies=(); name=IcemanMobile; productReference={libref}; productType="com.apple.product-type.library.static";}}'
proxy=add('proxy',f'{{isa=PBXContainerItemProxy; containerPortal={proj}; proxyType=1; remoteGlobalIDString={at}; remoteInfo="ProxCmd_";}}')
dep=add('dependency',f'{{isa=PBXTargetDependency; target={at}; targetProxy={proxy};}}')
objects[at]=f'{{isa=PBXNativeTarget; buildConfigurationList={ac}; buildPhases=({sp},{fp},{rp},{runtimephase}); buildRules=(); dependencies=({ndep}); name="ProxCmd_"; productName="ProxCmd_"; productReference={app}; productType="com.apple.product-type.application";}}'
objects[tt]=f'{{isa=PBXNativeTarget; buildConfigurationList={tc}; buildPhases=({tsp},{tfp}); buildRules=(); dependencies=({dep}); name=ProxCmdMobileTests; productReference={test}; productType="com.apple.product-type.bundle.unit-test";}}'
objects[ut]=f'{{isa=PBXNativeTarget; buildConfigurationList={uc}; buildPhases=({usp},{ufp}); buildRules=(); dependencies=({dep}); name=ProxCmdMobileUITests; productReference={uitestref}; productType="com.apple.product-type.bundle.ui-testing";}}'
objects[proj]=f'{{isa=PBXProject; attributes={{LastUpgradeCheck=2720;}}; buildConfigurationList={pc}; compatibilityVersion="Xcode 16.0"; developmentRegion=en; knownRegions=(en,Base); mainGroup={group}; projectDirPath=""; projectRoot=""; targets=({at},{tt},{nt},{ut});}}'
project=root/'ProxCmdMobile.xcodeproj';project.mkdir(exist_ok=True)
(project/'project.pbxproj').write_text('// !$*UTF8*$!\n{archiveVersion=1;classes={};objectVersion=60;objects={\n'+ '\n'.join(k+'='+v+';' for k,v in objects.items())+'\n};rootObject='+proj+';}\n')
scheme=project/'xcshareddata/xcschemes';scheme.mkdir(parents=True,exist_ok=True)
(scheme/'ProxCmdMobile.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?><Scheme LastUpgradeVersion="2720" version="1.3"><BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{at}" BuildableName="ProxCmd_Community.app" BlueprintName="ProxCmd_" ReferencedContainer="container:ProxCmdMobile.xcodeproj"/></BuildActionEntry></BuildActionEntries></BuildAction><TestAction buildConfiguration="Debug" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{tt}" BuildableName="ProxCmdMobileTests.xctest" BlueprintName="ProxCmdMobileTests" ReferencedContainer="container:ProxCmdMobile.xcodeproj"/></TestableReference><TestableReference skipped="NO"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ut}" BuildableName="ProxCmdMobileUITests.xctest" BlueprintName="ProxCmdMobileUITests" ReferencedContainer="container:ProxCmdMobile.xcodeproj"/></TestableReference></Testables></TestAction><LaunchAction buildConfiguration="Debug" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{at}" BuildableName="ProxCmd_Community.app" BlueprintName="ProxCmd_" ReferencedContainer="container:ProxCmdMobile.xcodeproj"/></BuildableProductRunnable></LaunchAction><ProfileAction buildConfiguration="Release"/><AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/></Scheme>''')
plist={'CFBundleInfoDictionaryVersion':'6.0','CFBundleDevelopmentRegion':'en','CFBundleDisplayName':'ProxCmd_ OS','CFBundleName':'ProxCmd_ OS','CFBundleIdentifier':'$(PRODUCT_BUNDLE_IDENTIFIER)','CFBundleExecutable':'$(EXECUTABLE_NAME)','CFBundlePackageType':'APPL','CFBundleShortVersionString':'1.1','CFBundleVersion':'1','LSRequiresIPhoneOS':True,'UIApplicationSceneManifest':{'UIApplicationSupportsMultipleScenes':True},'UILaunchScreen':{},'UIStatusBarHidden':True,'UISupportedInterfaceOrientations':['UIInterfaceOrientationPortrait','UIInterfaceOrientationLandscapeLeft','UIInterfaceOrientationLandscapeRight'],'UISupportedInterfaceOrientations~ipad':['UIInterfaceOrientationPortrait','UIInterfaceOrientationPortraitUpsideDown','UIInterfaceOrientationLandscapeLeft','UIInterfaceOrientationLandscapeRight'],'NSBluetoothAlwaysUsageDescription':'Find and connect to your Proxmark5 wireless module when you choose Search.','NSLocalNetworkUsageDescription':'Connect to the Proxmark5 wireless module endpoint you enter on your local network.'}
(root/'Info.plist').write_bytes(plistlib.dumps(plist))
print('Referenced shared files:',len(shared))
