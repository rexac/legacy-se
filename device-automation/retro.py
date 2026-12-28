#!/usr/bin/env python3
"""Verify Retro installation, startup and file sharing over paired USB."""

import argparse
import asyncio
from pathlib import Path
import plistlib
import sys
from uuid import uuid4
from zipfile import BadZipFile, ZipFile

from pymobiledevice3.exceptions import PyMobileDevice3Exception
from pymobiledevice3.services.dvt.instruments.device_info import DeviceInfo

from device import (
    APPS, DvtProvider, HouseArrestService, InstallationProxyService, ScreenshotService,
    create_using_usbmux, launch_app, private_file, usbmux, verify_artifact,
)


BUNDLE = APPS["retro"]


async def select_phone(ios_version):
    matches = []
    for device in await usbmux.select_devices_by_connection_type("USB"):
        try:
            async with await create_using_usbmux(
                serial=device.serial, connection_type="USB", pair_timeout=2
            ) as phone:
                if (phone.product_version == ios_version
                        and await phone.get_value(key="ProductType") == "iPhone8,4"):
                    matches.append(device.serial)
        except (OSError, PyMobileDevice3Exception, TimeoutError):
            continue
    if len(matches) != 1:
        raise RuntimeError(f"Connect one paired first-generation iPhone SE running iOS {ios_version}.")
    return matches[0]


async def check_file_sharing(phone):
    fixture = b"Retro file sharing check\n"
    path = f"/Documents/retro-usb-check-{uuid4().hex}.txt"
    async with await HouseArrestService.create(phone, BUNDLE, documents_only=True) as files:
        await files.set_file_contents(path, fixture)
        try:
            if await files.get_file_contents(path) != fixture:
                raise RuntimeError("Retro's shared Documents did not return the original bytes.")
        finally:
            await files.rm_single(path)


async def check(args):
    verify_artifact(args.ipa, args.sha256)
    with ZipFile(args.ipa) as package:
        info = plistlib.loads(package.read("Payload/LegacyCodex.app/Info.plist"))
    if info.get("CFBundleIdentifier") != BUNDLE or not info.get("UIFileSharingEnabled"):
        raise ValueError("Expected a Retro IPA with file sharing enabled.")
    build = info["CFBundleVersion"]
    serial = await select_phone(args.ios)
    async with await create_using_usbmux(serial=serial, connection_type="USB", pair_timeout=3) as phone:
        async with InstallationProxyService(phone) as installer:
            await installer.install_from_local(args.ipa)
            installed = await installer.get_apps(bundle_identifiers=[BUNDLE])
        if installed.get(BUNDLE, {}).get("CFBundleVersion") != build:
            raise RuntimeError("The installed Retro build differs from the IPA.")
        print(f"Installed Retro {build} on iPhone SE with iOS {args.ios}.", flush=True)
        pid = await launch_app(phone, "retro", restart=True)
        await asyncio.sleep(5)
        async with DvtProvider(phone) as dvt, DeviceInfo(dvt) as device_info:
            if not any(process.get("pid") == pid for process in await device_info.proclist()):
                raise RuntimeError("Retro exited during startup.")
        if args.screenshot:
            async with ScreenshotService(phone) as screen:
                image = await screen.take_screenshot()
            with private_file(args.screenshot) as output:
                output.write(image)
        print(f"Retro is running (PID {pid}).", flush=True)
        await check_file_sharing(phone)
        print("Retro file sharing write and read verified.", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("sha256")
    parser.add_argument("--ios", default="9.3.4", help="Exact iOS version of the connected iPhone SE")
    parser.add_argument("--screenshot", type=Path, help="Save the screen to a new file")
    try:
        asyncio.run(asyncio.wait_for(check(parser.parse_args()), timeout=120))
    except (OSError, PyMobileDevice3Exception, ValueError, KeyError, plistlib.InvalidFileException,
            BadZipFile, RuntimeError, TimeoutError) as error:
        sys.exit(f"Retro USB check: {error}")


if __name__ == "__main__":
    main()
