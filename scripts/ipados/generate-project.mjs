import {readdirSync, writeFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import path from 'node:path';
// Windows/macOS 共用，无第三方构建依赖；生成结果必须提交。
const root = fileURLToPath(new URL('../../ios/', import.meta.url));
const objects = new Map();
let counter = 0;
const add = body => { const id = (++counter).toString(16).toUpperCase().padStart(24, '0'); objects.set(id, body); return id; };
const walk = dir => readdirSync(path.join(root, dir), {withFileTypes:true}).flatMap(e => e.isDirectory() ? walk(`${dir}/${e.name}`) : [`${dir}/${e.name}`]);
const files = paths => paths.sort().map(file => {
  const ref = add(`isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "${file}"; sourceTree = SOURCE_ROOT;`);
  return [ref, add(`isa = PBXBuildFile; fileRef = ${ref};`)];
});
const sources = files(['App','Canvas'].flatMap(walk).filter(p => p.endsWith('.swift')));
const tests = files(walk('UITests').filter(p => p.endsWith('.swift')));
const locales = ['en','zh-Hans'].map(locale => add(`isa = PBXFileReference; lastKnownFileType = text.plist.strings; name = "${locale}"; path = "Resources/${locale}.lproj/Localizable.strings"; sourceTree = SOURCE_ROOT;`));
const strings = add(`isa = PBXVariantGroup; children = (${locales.join(',')}); name = Localizable.strings; sourceTree = "<group>";`);
const resource = add(`isa = PBXBuildFile; fileRef = ${strings};`);
const product = add('isa = PBXFileReference; explicitFileType = wrapper.application; path = XNotes.app; sourceTree = BUILT_PRODUCTS_DIR;');
const testProduct = add('isa = PBXFileReference; explicitFileType = wrapper.cfbundle; path = XNotesUITests.xctest; sourceTree = BUILT_PRODUCTS_DIR;');
const group = add(`isa = PBXGroup; children = (${[...sources.map(s=>s[0]),...tests.map(s=>s[0]),strings,product,testProduct].join(',')}); sourceTree = "<group>";`);
const phase = (kind, refs) => add(`isa = PBX${kind}BuildPhase; buildActionMask = 2147483647; files = (${refs.join(',')}); runOnlyForDeploymentPostprocessing = 0;`);
const sourcePhase = phase('Sources',sources.map(s=>s[1]));
const resourcePhase = phase('Resources',[resource]);
const localPackage = add('isa = XCLocalSwiftPackageReference; relativePath = ".";');
const products = ['LocalStorage','PDFPlatform','NoteArchive','DocumentStore','LocalTransfer','InkRenderer','PencilInput'].map(name=>add(`isa = XCSwiftPackageProductDependency; package = ${localPackage}; productName = ${name};`));
const frameworkPhase = phase('Frameworks',products.map(id=>add(`isa = PBXBuildFile; productRef = ${id};`)));
const common = 'ALWAYS_SEARCH_USER_PATHS = NO; SDKROOT = iphoneos; IPHONEOS_DEPLOYMENT_TARGET = 15.6; TARGETED_DEVICE_FAMILY = 2; SWIFT_VERSION = 5.0; GENERATE_INFOPLIST_FILE = YES; CURRENT_PROJECT_VERSION = 1; MARKETING_VERSION = 0.1.0;';
const configs = extra => {
  const ids = ['Debug','Release'].map(name=>add(`isa = XCBuildConfiguration; name = ${name}; buildSettings = { ${common} ${extra} SWIFT_ACTIVE_COMPILATION_CONDITIONS = "${name==='Debug'?'DEBUG':''}"; SWIFT_OPTIMIZATION_LEVEL = "${name==='Debug'?'-Onone':'-O'}"; };`));
  return add(`isa = XCConfigurationList; buildConfigurations = (${ids.join(',')}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Debug;`);
};
const projectConfigs = configs('');
const appConfigs = configs('INFOPLIST_KEY_NSMicrophoneUsageDescription = "Record a lesson with your notes when you tap Record. 点按录音后记录课堂声音并与笔记关联。"; INFOPLIST_KEY_NSLocalNetworkUsageDescription = "Connect to a browser on your Wi-Fi to receive note files. 通过同一 Wi-Fi 的浏览器接收笔记文件。"; INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES; INFOPLIST_KEY_UILaunchScreen_Generation = YES; INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"; PRODUCT_BUNDLE_IDENTIFIER = com.xnotes.ipados.probe; PRODUCT_NAME = XNotes; "KOTLIN_TARGET[sdk=iphoneos*]" = iosArm64; "KOTLIN_TARGET[sdk=iphonesimulator*]" = iosSimulatorArm64; "KOTLIN_TARGET[sdk=iphonesimulator*][arch=x86_64]" = iosX64; FRAMEWORK_SEARCH_PATHS = "$(inherited) $(SRCROOT)/../tmp/shared-core-build/bin/$(KOTLIN_TARGET)/debugFramework"; OTHER_LDFLAGS = "$(inherited) -framework XNotesCore -lc++";');
const target = add(`isa = PBXNativeTarget; name = XNotes; productName = XNotes; productType = "com.apple.product-type.application"; productReference = ${product}; buildConfigurationList = ${appConfigs}; packageProductDependencies = (${products.join(',')}); buildPhases = (${sourcePhase},${resourcePhase},${frameworkPhase}); buildRules = (); dependencies = ();`);
const project = add('');
const proxy = add(`isa = PBXContainerItemProxy; containerPortal = ${project}; proxyType = 1; remoteGlobalIDString = ${target}; remoteInfo = XNotes;`);
const dependency = add(`isa = PBXTargetDependency; target = ${target}; targetProxy = ${proxy};`);
const testSources = phase('Sources',tests.map(s=>s[1]));
const testFrameworks = phase('Frameworks',[]);
const testConfigs = configs('PRODUCT_BUNDLE_IDENTIFIER = com.xnotes.ipados.uitests; PRODUCT_NAME = XNotesUITests; TEST_TARGET_NAME = XNotes;');
const testTarget = add(`isa = PBXNativeTarget; name = XNotesUITests; productName = XNotesUITests; productType = "com.apple.product-type.bundle.ui-testing"; productReference = ${testProduct}; buildConfigurationList = ${testConfigs}; buildPhases = (${testSources},${testFrameworks}); buildRules = (); dependencies = (${dependency});`);
objects.set(project,`isa = PBXProject; attributes = { LastUpgradeCheck = 2600; TargetAttributes = { ${testTarget} = { TestTargetID = ${target}; }; }; }; buildConfigurationList = ${projectConfigs}; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; knownRegions = (en, "zh-Hans"); mainGroup = ${group}; packageReferences = (${localPackage}); projectDirPath = ""; projectRoot = ""; targets = (${target},${testTarget});`);
const ref = (id,name,file)=>`<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="${id}" BuildableName="${file}" BlueprintName="${name}" ReferencedContainer="container:XNotes.xcodeproj"/>`;
const appRef = ref(target,'XNotes','XNotes.app');
const testRef = ref(testTarget,'XNotesUITests','XNotesUITests.xctest');
writeFileSync(path.join(root,'XNotes.xcodeproj/project.pbxproj'),'// !$*UTF8*$!\n{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n'+[...objects].map(([id,body])=>`${id} = { ${body} };`).join('\n')+`\n}; rootObject = ${project}; }\n`);
writeFileSync(path.join(root,'XNotes.xcodeproj/xcshareddata/xcschemes/XNotes.xcscheme'),`<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2600" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>
<BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">${appRef}</BuildActionEntry>
<BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">${testRef}</BuildActionEntry>
</BuildActionEntries></BuildAction>
<TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO" parallelizable="NO">${testRef}</TestableReference></Testables></TestAction>
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">${appRef}</BuildableProductRunnable></LaunchAction>
</Scheme>
`);
