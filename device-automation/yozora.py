#!/usr/bin/env python3
"""Inspect a Yozora candidate and optionally install its browser fixture over USB."""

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
    APPS, SAFARI_SERVICE_BUNDLE, InstallationProxyService, PyMobileDevice3Exception, usb_device, verify_artifact,
)


def candidate_files(directory, output):
    deb = directory / "yozora.deb"
    ipa = directory / "Browser.ipa"
    for file in (deb, ipa):
        manifest = (directory / (file.name + ".sha256")).read_text().split()
        if len(manifest) != 2 or manifest[1] != file.name:
            raise ValueError(f"Unexpected checksum manifest for {file.name}.")
        print(file.name, verify_artifact(file, manifest[0]))
    data = subprocess.check_output(["ar", "-p", deb, "data.tar.gz"])
    binaries = []
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as package:
        plugins = "Library/MobileSubstrate/DynamicLibraries"
        name = "Yozora" if f"./{plugins}/Yozora.plist" in package.getnames() else "LegacyYozora"
        paths = [f"{plugins}/{name}.dylib", "Library/Application Support/LegacySE/Yozora/LegacyEngine.dylib"]
        with package.extractfile(f"./{plugins}/{name}.plist") as member:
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
    with ZipFile(ipa) as package:
        info = plistlib.loads(package.read("Payload/Browser.app/Info.plist"))
        if info["CFBundleIdentifier"] != APPS["browser"] or info["MinimumOSVersion"] != "9.0":
            raise ValueError("Unexpected browser fixture.")
        browser = output / "Browser"
        browser.write_bytes(package.read("Payload/Browser.app/Browser"))
        binaries.append(browser)
    return binaries, ipa, info["CFBundleVersion"]


async def install_browser(ipa, expected):
    async with usb_device() as phone, InstallationProxyService(phone) as installer:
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
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as scratch:
        binaries, ipa, build = candidate_files(args.directory, Path(scratch))
        with args.cache.open("rb") as stream, mmap.mmap(stream.fileno(), 0, access=mmap.ACCESS_READ) as data:
            if audit(IOS10Cache(data), binaries):
                return 1
    if args.install_browser:
        asyncio.run(asyncio.wait_for(install_browser(ipa, build), timeout=120))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, RuntimeError, KeyError, tarfile.TarError, BadZipFile,
            subprocess.CalledProcessError, PyMobileDevice3Exception) as error:
        sys.exit(f"Yozora candidate: {error}")
