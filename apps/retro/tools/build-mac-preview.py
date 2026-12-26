#!/usr/bin/env python3
"""Build the same UIKit sources for local Mac Catalyst review. No production server auth."""
from pathlib import Path
import os,plistlib,shutil,subprocess
ROOT=Path(__file__).resolve().parents[1]
dev=Path('/Applications/Xcode.app/Contents/Developer')
sdk=dev/'Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk'
cc=dev/'Toolchains/XcodeDefault.xctoolchain/usr/bin/clang'
build=Path('/tmp/native-codex-mac-preview');app=build/'Native Codex Preview.app'
if app.exists():shutil.rmtree(app)
(app/'Contents/MacOS').mkdir(parents=True);resources=app/'Contents/Resources';resources.mkdir()
source=ROOT/'ios/LegacyCodex';socket=ROOT/'vendor/SocketRocket/SocketRocket';math=ROOT/'vendor/iosMath/iosMath'
headers=sorted({str(p.parent) for p in socket.rglob('*.h')}|{str(socket.parent)}|{str(p.parent) for p in math.rglob('*.h')})
objects=[]
for path in list(source.glob('*.m'))+list(socket.rglob('*.m'))+list(math.rglob('*.m')):
 obj=build/(path.stem+'.o')
 command=[str(cc),'-target','arm64-apple-ios15.0-macabi','-isysroot',str(sdk),'-F',str(sdk/'System/iOSSupport/System/Library/Frameworks'),'-isystem',str(sdk/'System/iOSSupport/usr/include'),'-L',str(sdk/'System/iOSSupport/usr/lib'),'-DNATIVE_CODEX_PREVIEW=1','-I',str(source),'-include','UIKit/UIKit.h','-fobjc-arc','-fmodules','-fmodules-cache-path='+str(build/'ModuleCache'),'-Os','-c',str(path),'-o',str(obj)]+[v for h in headers for v in ['-I',h]]
 subprocess.run(command,check=True);objects.append(str(obj))
command=[str(cc),'-target','arm64-apple-ios15.0-macabi','-isysroot',str(sdk),'-F',str(sdk/'System/iOSSupport/System/Library/Frameworks'),'-isystem',str(sdk/'System/iOSSupport/usr/include'),'-L',str(sdk/'System/iOSSupport/usr/lib'),*objects,str(ROOT/'vendor/NativeDiagrams/mac-catalyst-arm64/libnative_codex_diagrams.a'),'-licucore','-liconv','-lresolv','-Wl,-dead_strip','-o',str(app/'Contents/MacOS/LegacyCodex')]
for f in ['UIKit','Foundation','QuartzCore','CFNetwork','Security','QuickLook','MobileCoreServices','CoreText','CoreGraphics','AVKit','AVFoundation','CoreImage']:command+=['-framework',f]
subprocess.run(command,check=True)
info=plistlib.loads((source/'Info.plist').read_bytes());info.update({'CFBundleIdentifier':'local.one.NativeCodex.Preview','CFBundleName':'Native Codex Preview','CFBundleDisplayName':'Native Codex Preview','CFBundleExecutable':'LegacyCodex','CFBundleSupportedPlatforms':['MacOSX'],'LSMinimumSystemVersion':'12.0','UIDeviceFamily':[2],'NSHighResolutionCapable':True,'UIApplicationSceneManifest':{'UIApplicationSupportsMultipleScenes':False}})
for key in ['LSRequiresIPhoneOS','MinimumOSVersion','UIRequiredDeviceCapabilities','UILaunchStoryboardName']:info.pop(key,None)
(app/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
fonts=resources/'mathFonts.bundle';fonts.mkdir()
for f in (ROOT/'vendor/iosMath/fonts').iterdir():
 if f.suffix in ['.otf','.plist']:shutil.copy2(f,fonts/f.name)
(fonts/'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'local.one.NativeCodex.mathFonts','CFBundlePackageType':'BNDL'}))
subprocess.run(['/usr/bin/codesign','--force','--sign','-','--timestamp=none',str(app)],check=True)
print(app)
