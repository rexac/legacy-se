#!/usr/bin/env python3
"""Compile and package Retro with the pinned Linux iOS toolchain."""
import argparse, hashlib, json, os, plistlib, re, shutil, subprocess, sys, zipfile
from pathlib import Path
MINIMUM_OS = '9.0'
TARGET = 'arm64-apple-ios' + MINIMUM_OS
ROOT=Path(__file__).resolve().parents[1]
parser=argparse.ArgumentParser()
parser.add_argument('--build-dir', required=True)
mode = parser.add_mutually_exclusive_group()
mode.add_argument('--compile-only', action='store_true')
mode.add_argument('--package-only', action='store_true')
parser.add_argument('--output', default=str(ROOT/'dist'))
args = parser.parse_args()
toolchain = Path(os.environ['IOS_BIN'])
sdk = Path(os.environ['IOS_SDK'])
cc = toolchain/'clang'
otool = toolchain/'otool'
nm = toolchain/'nm'
ldid = toolchain/'ldid'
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
# iosMath uses Apple framework modules. Build with the SDK's public headers
# directly so that Clang does not require Xcode's module cache or overlay.
math = build/'iosMath'
if not args.package_only:
    shutil.copytree(ROOT/'vendor/iosMath/iosMath', math, dirs_exist_ok=True)
    for header in math.rglob('*.h'):
        text = header.read_text()
        if '@import ' in text:
            header.write_text(re.sub(r'@import (\w+);', r'#import <\1/\1.h>', text))
headers = sorted({p.parent for p in vendor.rglob('*.h')} | {vendor.parent}
                 | {p.parent for p in math.rglob('*.h')})
sources = sorted(p for p in source.glob('*.[mc]') if p.name != 'LCPreviewAudit.m')
sources += sorted(vendor.rglob('*.m')) + sorted(math.rglob('*.m'))
sources.append(build/'os_version_check.c')
clang = [cc, '-target', TARGET, '-B', toolchain, '-isysroot', sdk, '-mlinker-version=253']
for path in sources:
    target = build/(path.stem + '.o')
    objects.append(target)
    if args.package_only:
        continue
    command = [*clang, '-I', source, '-Werror=unguarded-availability', '-Wall', '-Wextra',
               '-Wno-unused-parameter', '-Os', '-c', path, '-o', target]
    if path.suffix == '.m':
        command += ['-include', 'UIKit/UIKit.h', '-fobjc-arc']
        for header_dir in headers:
            command += ['-I', header_dir]
    if path.name == 'os_version_check.c':
        command += ['-fblocks', '-fvisibility=hidden', '-include', 'stdbool.h']
    try:
        run(command)
    except subprocess.CalledProcessError:
        compile_failures.append(str(path))
if compile_failures:
 sys.exit('Could not compile: ' + ', '.join(compile_failures))
if args.compile_only:
 sys.exit(0)
executable=app/'LegacyCodex'
command = [*clang, *objects, '-fobjc-arc', '-Wl,-sdk_version,16.5']
for framework in ['UIKit','Foundation','CoreFoundation','QuartzCore','CFNetwork','Security','QuickLook','MobileCoreServices','CoreText','CoreGraphics','AVKit','AVFoundation','CoreImage']:command+=['-framework',framework]
diagrams=ROOT/'vendor/NativeDiagrams/ios-arm64/libnative_codex_diagrams.a'
assert diagrams.is_file(),'Build the native diagram dependency first: tools/build-native-diagrams.py'
provenance = json.loads(diagrams.with_name('provenance.json').read_text())
with diagrams.open('rb') as archive:
 assert hashlib.file_digest(archive, 'sha256').hexdigest() == provenance['sha256'], 'Renderer SHA-256 mismatch'
command += [diagrams,'-liconv','-lresolv','-Wl,-dead_strip']
command += ['-licucore', '-o', executable]
run(command)
run([toolchain/'lipo', executable, '-verify_arch', 'arm64'])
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
# The launch screen is the compiled resource from Retro build 41.
resources = source/'Resources'
storyboard = resources/'LaunchScreen.storyboard'
if hashlib.sha256(storyboard.read_bytes()).hexdigest() != 'ef96e1c0ae56366e2381bc9256922e39ff7fb3a43574fca7dcfdb80b7aeef63d':
    sys.exit('Refresh LaunchScreen.storyboardc and its source digest together.')
launch = shutil.copytree(resources/'LaunchScreen.storyboardc', app/'LaunchScreen.storyboardc')
for resource in ('Info.plist', 'UIViewController-launch.nib', 'launch-view-view.nib'):
    if not (launch/resource).is_file():
        sys.exit('Missing launch screen resource: ' + resource)
shutil.copy2(build/'compiler-rt-LICENSE.txt', app)
entitlements = source/'Entitlements.plist'
run([ldid, '-Hsha1', '-Hsha256', '-S' + str(entitlements), app])
signed = run([ldid, '-e', executable], capture_output=True).stdout
if plistlib.loads(signed) != plistlib.loads(entitlements.read_bytes()):
    sys.exit('Unexpected Retro entitlements')
signature = run([ldid, '-h', executable], capture_output=True, text=True).stdout
for expected in ('Identifier=' + info['CFBundleIdentifier'], 'CandidateCDHash sha1=', 'CandidateCDHash sha256='):
    if expected not in signature:
        sys.exit('Missing signature field: ' + expected)
manifest = plistlib.loads((app/'_CodeSignature/CodeResources').read_bytes())
for name, entry in manifest['files2'].items():
    if 'hash2' in entry and hashlib.sha256((app/name).read_bytes()).digest() != entry['hash2']:
        sys.exit('Signed resource mismatch: ' + name)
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
