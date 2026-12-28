#!/usr/bin/env python3
"""Direct Clang/ld build; no xcodebuild, signing account or third-party packages."""
import argparse, hashlib, json, os, plistlib, re, shutil, subprocess, sys, zipfile
from pathlib import Path
MINIMUM_OS = '9.0'
TARGET = 'arm64-apple-ios' + MINIMUM_OS
ROOT=Path(__file__).resolve().parents[1]
parser=argparse.ArgumentParser()
parser.add_argument('--developer-dir',default=os.environ.get('DEVELOPER_DIR','/Applications/Xcode.app/Contents/Developer'))
parser.add_argument('--build-dir',default='/tmp/native-codex-direct-build')
parser.add_argument('--compile-only', action='store_true')
parser.add_argument('--output',default=str(ROOT/'dist'))
args=parser.parse_args()
developer=Path(args.developer_dir)
toolchain=developer/'Toolchains/XcodeDefault.xctoolchain/usr/bin'
sdk=developer/'Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk'
cc=toolchain/'clang';otool=toolchain/'otool';nm=toolchain/'nm'
for required in [cc,otool,nm,sdk,developer/'usr/bin/ibtool']:
 if not required.exists():parser.error('Missing Apple build tool/SDK: '+str(required))
build=Path(args.build_dir).resolve();out=Path(args.output).resolve()
build.mkdir(parents=True,exist_ok=True);out.mkdir(parents=True,exist_ok=True)
staging=build/'package';app=staging/'Payload/LegacyCodex.app'
if staging.exists():shutil.rmtree(staging)
app.mkdir(parents=True)
source=ROOT/'ios/LegacyCodex'
def run(command,**kwargs):return subprocess.run([str(x) for x in command],check=True,**kwargs)
objects=[]
compile_failures=[]
vendor=ROOT/'vendor/SocketRocket/SocketRocket'
math=ROOT/'vendor/iosMath/iosMath'
headers=sorted({str(p.parent) for p in vendor.rglob('*.h')}|{str(vendor.parent)}|{str(p.parent) for p in math.rglob('*.h')})
for name in ['main.m','LCCompatibility.m','LCLegacyClock.c','LCAppDelegate.m','LCViewController.m','LCIcon.m','LCRichText.m','LCForm.m','LCFolderPicker.m','LCThreadDrawer.m','LCMenu.m','LCState.m','LCTerminal.m','LCPreview.m','LCLogin.m','LCTextEditor.m','LCDiagram.m','LCGoalPanel.m','LCDirectoryView.m','LCDocumentImport.m','LCContextPanel.m','LCSettingsPanel.m','LCWallpaper.m','LCApprovalBanner.m','LCBranchSheet.m']+[str(p) for p in vendor.rglob('*.m')]+[str(p) for p in math.rglob('*.m')]:
 target=build/(Path(name).stem+'.o')
 command=[cc,'-target',TARGET,'-isysroot',sdk,'-I',source,'-fmodules','-fmodules-cache-path='+str(build/'ModuleCache'),'-Werror=unguarded-availability','-Wall','-Wextra','-Wno-unused-parameter','-Os','-c',source/name,'-o',target]+[flag for h in headers for flag in ['-I',h]]
 if name.endswith('.m'):command+=['-include','UIKit/UIKit.h','-fobjc-arc']
 try:
  run(command)
 except subprocess.CalledProcessError:
  compile_failures.append(str(name))
 else:
  objects.append(target)
if compile_failures:
 sys.exit('Could not compile: ' + ', '.join(compile_failures))
if args.compile_only:
 sys.exit(0)
executable=app/'LegacyCodex'
command=[cc,'-target',TARGET,'-isysroot',sdk,*objects,'-fobjc-arc']
for framework in ['UIKit','Foundation','QuartzCore','CFNetwork','Security','QuickLook','MobileCoreServices','CoreText','CoreGraphics','AVKit','AVFoundation','CoreImage']:command+=['-framework',framework]
diagrams=ROOT/'vendor/NativeDiagrams/ios-arm64/libnative_codex_diagrams.a'
assert diagrams.is_file(),'Build the native diagram dependency first: tools/build-native-diagrams.py'
provenance = json.loads(diagrams.with_name('provenance.json').read_text())
with diagrams.open('rb') as archive:
 assert hashlib.file_digest(archive, 'sha256').hexdigest() == provenance['sha256'], 'Renderer SHA-256 mismatch'
command += [diagrams,'-liconv','-lresolv','-Wl,-dead_strip']
command+=['-licucore','-Wl,-no_fixup_chains','-Wl,-no_adhoc_codesign','-o',executable]
run(command)
load=run([otool,'-l',executable],capture_output=True,text=True).stdout
assert re.search(rf'LC_VERSION_MIN_IPHONEOS\s+cmdsize \d+\s+version {re.escape(MINIMUM_OS)}\b',load),'Unexpected iOS deployment target'
assert 'LC_DYLD_CHAINED_FIXUPS' not in load,'Chained fixups are incompatible with iOS 9'
assert 'LC_DYLD_INFO_ONLY' in load,'Expected classic dyld bind/rebase format'
undefined=run([nm,'-u',executable],capture_output=True,text=True).stdout
(build/'load-commands.txt').write_text(load)
(build/'undefined-symbols.txt').write_text(undefined)
# These entry points are absent from the iOS 9.3.4 ARM64 system libraries.
unsupported = {'_clock_gettime', '_objc_alloc_init', '_objc_opt_class', '_objc_opt_new',
               '_objc_opt_isKindOfClass', '_objc_claimAutoreleasedReturnValue'}
missing = sorted(unsupported & {line.split()[-1] for line in undefined.splitlines() if line.strip()})
if missing:
 sys.exit('Unexpected newer runtime imports: ' + ', '.join(missing))
with (source/'Info.plist').open('rb') as f:info=plistlib.load(f)
info.update({'CFBundleExecutable':'LegacyCodex','MinimumOSVersion':MINIMUM_OS,'CFBundleSupportedPlatforms':['iPhoneOS']})
info['CFBundleIcons']={'CFBundlePrimaryIcon':{'CFBundleIconFiles':['Icon-60'],'UIPrerenderedIcon':False}}
info['CFBundleIcons~ipad']={'CFBundlePrimaryIcon':{'CFBundleIconFiles':['Icon-76','Icon-83.5'],'UIPrerenderedIcon':False}}
with (app/'Info.plist').open('wb') as f:plistlib.dump(info,f,fmt=plistlib.FMT_BINARY)
shutil.copy2(ROOT/'vendor/SocketRocket/LICENSE',app/'SocketRocket-LICENSE.txt')
shutil.copy2(ROOT/'vendor/iosMath/LICENSE',app/'iosMath-LICENSE.txt')
license_dir=app/'NativeDiagrams-Licenses';license_dir.mkdir()
for name in ['LICENSES.txt','dependencies.json']:shutil.copyfile(ROOT/'vendor/NativeDiagrams/licenses'/name,license_dir/name)
fonts=app/'mathFonts.bundle';fonts.mkdir()
for font in (ROOT/'vendor/iosMath/fonts').iterdir():
 if font.suffix in ['.otf','.plist']:shutil.copy2(font,fonts/font.name)
with (fonts/'Info.plist').open('wb') as f:plistlib.dump({'CFBundleIdentifier':info['CFBundleIdentifier']+'.mathFonts' ,'CFBundlePackageType':'BNDL'},f)
shutil.copytree(source/'Settings.bundle',app/'Settings.bundle')
icons=source/'Resources/Assets.xcassets/AppIcon.appiconset'
for size,scale,pt in [(40,2,20),(60,3,20),(58,2,29),(87,3,29),(80,2,40),(120,3,40),(120,2,60),(180,3,60),(76,1,76),(152,2,76),(167,2,83.5)]:
 suffix='' if scale==1 else '@'+str(scale)+'x'
 shutil.copy2(icons/f'icon-{size}.png',app/f'Icon-{pt:g}{suffix}.png')
environment=dict(os.environ,DEVELOPER_DIR=str(developer))
run([developer/'usr/bin/ibtool','--compile',app/'LaunchScreen.storyboardc',source/'Resources/LaunchScreen.storyboard','--minimum-deployment-target',MINIMUM_OS,'--target-device','iphone','--target-device','ipad'],env=environment)
assert (app/'LaunchScreen.storyboardc/Info.plist').is_file(),'Launch screen compilation failed'
run(['/usr/bin/codesign','--force','--sign','-','--timestamp=none','--digest-algorithm=sha1,sha256','--entitlements',source/'Entitlements.plist',app],capture_output=True,text=True)
run(['/usr/bin/codesign','--verify','--deep','--strict',app],capture_output=True,text=True)
package_name="-".join(info["CFBundleDisplayName"].split())
ipa=out/f"{package_name}-{info['CFBundleShortVersionString']}-ios{MINIMUM_OS.split('.')[0]}-arm64-adhoc.ipa"
temporary=ipa.with_suffix('.ipa.tmp')
with zipfile.ZipFile(temporary,'w',zipfile.ZIP_DEFLATED,strict_timestamps=False) as archive:
 for file in sorted(staging.rglob('*')):
  if file.is_file():archive.write(file,file.relative_to(staging))
os.replace(temporary,ipa)
digest=hashlib.sha256(ipa.read_bytes()).hexdigest()
(ipa.with_suffix('.ipa.sha256')).write_text(digest+'  '+ipa.name+'\n')
settings=plistlib.loads((app/'Settings.bundle/Root.plist').read_bytes())
server_default=next(spec['DefaultValue'] for spec in settings['PreferenceSpecifiers'] if spec.get('Key')=='serverURL')
report={'bundleIdentifier':info['CFBundleIdentifier'],'displayName':info['CFBundleDisplayName'],'build':info['CFBundleVersion'],'appVersion':info['CFBundleShortVersionString'],'minimumOSVersion':MINIMUM_OS,'architecture':'arm64','signature':'ad-hoc; no Apple distribution or development provisioning profile','sdk':str(sdk.resolve().name),'keyboardGeometry':'UIKit keyboard end frame resizes native composer; no WebView','serverURL':server_default,'frontend':'Objective-C/UIKit native client; native Markdown, math, diagrams, context panels; full visual parity not yet verified','sha256':digest,'checks':{'compiled':True,'minOSLoadCommand':True,'noChainedFixups':True,'adHocSignatureVerified':True,'deviceInstallVerified':False,'minimumOSRuntimeVerified':False,'pixelParityOnDeviceVerified':False}}
(out/'build-report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
print(json.dumps({'ipa':str(ipa),'bytes':ipa.stat().st_size,'minimumOS':MINIMUM_OS,'architecture':'arm64','signature':'ad-hoc','sha256':digest},ensure_ascii=False))
