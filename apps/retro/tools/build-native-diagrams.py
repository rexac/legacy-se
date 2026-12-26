#!/usr/bin/env python3
"""Build pinned Merman sources into a native static library; never calls a render service."""
from pathlib import Path
import argparse,hashlib,json,os,shutil,subprocess
ROOT=Path(__file__).resolve().parents[1]
COMMIT='9b0e7dff67a0552e55a1b281bfe1de608b16feb5'
p=argparse.ArgumentParser();p.add_argument('--target',choices=['aarch64-apple-ios','aarch64-apple-ios-macabi'],default='aarch64-apple-ios');p.add_argument('--source',default='/tmp/native-merman-source');p.add_argument('--build',default='/tmp/native-diagrams-build');args=p.parse_args()
source=Path(args.source);build=Path(args.build);build.mkdir(parents=True,exist_ok=True)
if not source.exists():subprocess.run(['git','clone','https://github.com/Latias94/merman.git',str(source)],check=True)
revision=subprocess.check_output(['git','-C',str(source),'rev-parse','HEAD'],text=True).strip()
if revision!=COMMIT:raise SystemExit('Merman revision differs; use a dedicated checkout at '+COMMIT)
(build/'Cargo.toml').write_text((ROOT/'native-diagrams/Cargo.toml.in').read_text().replace('@MERMAN_SOURCE@',str(source)))
shutil.copy2(ROOT/'native-diagrams/lib.rs',build/'lib.rs')
lock=ROOT/'native-diagrams/Cargo.lock'
if lock.exists():shutil.copy2(lock,build/'Cargo.lock')
env=dict(os.environ);env.setdefault('CARGO_HOME','/tmp/native-rust-cargo');env.setdefault('RUSTUP_HOME','/tmp/native-rustup');env.setdefault('CARGO_BUILD_JOBS','4');env['DEVELOPER_DIR']='/Applications/Xcode.app/Contents/Developer'
if args.target=='aarch64-apple-ios':env['IPHONEOS_DEPLOYMENT_TARGET']='10.0';env['SDKROOT']=env['DEVELOPER_DIR']+'/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk'
else:env['SDKROOT']=env['DEVELOPER_DIR']+'/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk'
cargo=Path(env['CARGO_HOME'])/'bin/cargo';command=[str(cargo),'build','--manifest-path',str(build/'Cargo.toml'),'--target',args.target,'--release']
if lock.exists():command.append('--locked')
subprocess.run(command,env=env,check=True)
shutil.copy2(build/'Cargo.lock',lock)
platform='ios-arm64' if args.target=='aarch64-apple-ios' else 'mac-catalyst-arm64'
output=ROOT/'vendor/NativeDiagrams'/platform;output.mkdir(parents=True,exist_ok=True)
library=build/'target'/args.target/'release/libnative_codex_diagrams.a';shutil.copy2(library,output/library.name)
metadata=json.loads(subprocess.check_output([str(cargo),'metadata','--manifest-path',str(build/'Cargo.toml'),'--format-version','1','--filter-platform',args.target],env=env,text=True))
licenses=ROOT/'vendor/NativeDiagrams/licenses';licenses.mkdir(parents=True,exist_ok=True);inventory=[];notices=[]
for pkg in metadata['packages']:
 folder=Path(pkg['manifest_path']).parent;name=pkg['name']+'-'+pkg['version'];inventory.append({'name':pkg['name'],'version':pkg['version'],'license':pkg.get('license'),'repository':pkg.get('repository')})
 paths=[f for f in folder.iterdir() if f.is_file() and any(v in f.name.lower() for v in ['license','licence','copying','notice','copyright'])]
 if pkg.get('license_file'):paths.append(folder/pkg['license_file'])
 for asset in [folder/'assets/fonts',folder/'crates/merman-export/assets/fonts']:
  if asset.is_dir():paths.extend(f for f in asset.rglob('*') if f.is_file() and f.suffix not in ['.ttf','.otf'])
 for f in paths:
  if not f.is_file():continue
  relative=f.relative_to(folder) if f.is_relative_to(folder) else Path(f.name);notices.append(('\n\n===== '+name+'/'+str(relative)+' =====\n').encode()+f.read_bytes())
(licenses/'LICENSES.txt').write_bytes(b''.join(notices))
(licenses/'dependencies.json').write_text(json.dumps(inventory,ensure_ascii=False,indent=2)+'\n')
(output/'provenance.json').write_text(json.dumps({'repository':'https://github.com/Latias94/merman','commit':COMMIT,'target':args.target,'sha256':hashlib.sha256(library.read_bytes()).hexdigest(),'source':'native-diagrams/lib.rs','networkRendering':False},indent=2)+'\n')
print(output/library.name)
