#!/usr/bin/env python3
"""Inspect a Yozora candidate and optionally install it over USB."""

import argparse
import asyncio
import io
import mmap
from pathlib import Path
import plistlib
import subprocess
import sys
import tarfile
import tempfile
from zipfile import BadZipFile, ZipFile

from audit_system_imports import IOS10Cache, audit
from device import (
    APPS, SAFARI_SERVICE_BUNDLE, InstallationProxyService, PyMobileDevice3Exception,
    add_ssh_options, install_deb, usb_device, verify_artifact,
)


def candidate_files(directory, output, require_browser=False):
    deb = directory / "yozora.deb"
    ipa = directory / "Browser.ipa"
    digests = {}
    artifacts = [deb]
    if require_browser or ipa.exists() or (directory / "Browser.ipa.sha256").exists():
        artifacts.append(ipa)
    for file in artifacts:
        manifest = (directory / (file.name + ".sha256")).read_text().split()
        if len(manifest) != 2 or manifest[1] != file.name:
            raise ValueError(f"Unexpected checksum manifest for {file.name}.")
        digests[file] = verify_artifact(file, manifest[0])
        print(file.name, digests[file])
    data = subprocess.check_output(["ar", "-p", deb, "data.tar.gz"])
    binaries = []
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as package:
        plugins = "Library/MobileSubstrate/DynamicLibraries"
        paths = [f"{plugins}/Yozora.dylib", "Library/Application Support/LegacySE/Yozora/LegacyEngine.dylib"]
        adapter = "Library/Application Support/LegacySE/Yozora/Adapter.dylib"
        if "./" + adapter in package.getnames():
            paths.append(adapter)
        with package.extractfile(f"./{plugins}/Yozora.plist") as member:
            targets = plistlib.load(member)["Filter"]
        if targets == {"Bundles": ["com.apple.UIKit", SAFARI_SERVICE_BUNDLE]}:
            print("System scope: UIKit applications and Safari views.")
        elif set(targets) == {"Bundles"} and targets["Bundles"] and set(targets["Bundles"]) <= {
            APPS["browser"], APPS["alook"], SAFARI_SERVICE_BUNDLE,
        }:
            print("Test scope:", ", ".join(targets["Bundles"]))
        else:
            raise ValueError("Unrecognized Yozora host filter.")
        for path in paths:
            item = package.getmember("./" + path)
            if not item.isfile():
                raise ValueError(f"Expected a packaged binary at {path}.")
            binary = output / Path(path).name
            with package.extractfile(item) as member:
                binary.write_bytes(member.read())
            binaries.append(binary)
    if ipa not in digests:
        return binaries, None, None, digests[deb]
    with ZipFile(ipa) as package:
        info = plistlib.loads(package.read("Payload/Browser.app/Info.plist"))
        if info["CFBundleIdentifier"] != APPS["browser"] or info["MinimumOSVersion"] != "9.0":
            raise ValueError("Unexpected browser fixture.")
        browser = output / "Browser"
        browser.write_bytes(package.read("Payload/Browser.app/Browser"))
        binaries.append(browser)
        ui = "Payload/Browser.app/Frameworks/BrowserUI.dylib"
        if ui in package.namelist():
            library = output / "BrowserUI.dylib"
            library.write_bytes(package.read(ui))
            binaries.append(library)
    return binaries, ipa, info["CFBundleVersion"], digests[deb]


async def install_candidate(args, ipa, expected):
    async with usb_device() as phone:
        if args.install_deb:
            await install_deb(phone, args)
        if args.install_browser:
            async with asyncio.timeout(120), InstallationProxyService(phone) as installer:
                await installer.install_from_local(ipa)
                apps = await installer.get_apps(bundle_identifiers=[APPS["browser"]])
            if apps.get(APPS["browser"], {}).get("CFBundleVersion") != expected:
                raise RuntimeError("Installed browser version differs from the candidate.")
            print(f"Installed SE Browser {expected} on iOS {phone.product_version}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="Extracted yozora-arm64 artifact")
    parser.add_argument("cache", type=Path, help="dyld_shared_cache_arm64 from the target OS")
    parser.add_argument("--install-browser", action="store_true")
    parser.add_argument("--install-deb", action="store_true")
    add_ssh_options(parser, required=False)
    args = parser.parse_args()
    if args.install_deb != bool(args.ssh_control or args.ssh_host or args.ssh_usb):
        parser.error("Use --install-deb together with one SSH transport.")
    args.deb = args.directory / "yozora.deb"
    with tempfile.TemporaryDirectory() as scratch:
        binaries, ipa, build, args.sha256 = candidate_files(args.directory, Path(scratch), args.install_browser)
        with args.cache.open("rb") as stream, mmap.mmap(stream.fileno(), 0, access=mmap.ACCESS_READ) as data:
            if audit(IOS10Cache(data), binaries):
                return 1
    if args.install_deb or args.install_browser:
        asyncio.run(install_candidate(args, ipa, build))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, RuntimeError, KeyError, TimeoutError, tarfile.TarError, BadZipFile,
            subprocess.CalledProcessError, PyMobileDevice3Exception) as error:
        sys.exit(f"Yozora candidate: {error}")
