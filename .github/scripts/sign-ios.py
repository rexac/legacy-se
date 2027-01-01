#!/usr/bin/env python3
"""Ad hoc sign one iOS binary or bundle, then check its metadata and resources."""
import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('target', type=Path)
parser.add_argument('--entitlements', type=Path)
args = parser.parse_args()

# Sign nested code first. Keep its own identifiers and entitlements when sealing the app.
command = ['rcodesign', 'sign', '--digest', 'sha1', '--digest', 'sha256',
           '--timestamp-url', 'none', '--shallow']
if args.entitlements:
    command.extend(['--entitlements-xml-file', args.entitlements])
subprocess.run([*command, args.target], check=True)

ldid = Path(os.environ['IOS_BIN'])/'ldid'
binary = args.target
expected = ['(adhoc)', 'CandidateCDHash sha1=', 'CandidateCDHash sha256=']
if args.target.is_dir():
    info = plistlib.loads((args.target/'Info.plist').read_bytes())
    binary = args.target/info['CFBundleExecutable']
    expected.append('Identifier=' + info['CFBundleIdentifier'])
    manifest = plistlib.loads((args.target/'_CodeSignature/CodeResources').read_bytes())
    for name, entry in manifest['files2'].items():
        if 'hash2' in entry and hashlib.sha256((args.target/name).read_bytes()).digest() != entry['hash2']:
            raise SystemExit('Signed resource mismatch: ' + name)

signature = subprocess.check_output([ldid, '-h', binary], text=True)
for value in expected:
    if value not in signature:
        raise SystemExit(f'{binary.name}: missing signature field {value}')
if args.entitlements:
    signed = subprocess.check_output([ldid, '-e', binary])
    if plistlib.loads(signed) != plistlib.loads(args.entitlements.read_bytes()):
        raise SystemExit(f'{binary.name}: unexpected entitlements')
