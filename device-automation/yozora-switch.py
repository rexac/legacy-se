#!/usr/bin/env python3
"""Set the Yozora switch in iOS Settings on a paired portrait iPhone SE."""

import argparse
import asyncio
from io import BytesIO
import logging
from pathlib import Path
import plistlib
import sys
from tempfile import TemporaryDirectory
from uuid import uuid4

from PIL import Image

from device import (
    APPS, DEVICE_MEDIA, AfcService, ScreenshotService, add_ssh_options, device_script,
    launch_app, private_file, usb_device,
)
from ui import check_display, interact


PREFERENCE_SCRIPT = """\
file="/var/mobile/Library/Preferences/$package.plist"
[ -f "$file" ] && [ ! -L "$file" ] || fail 'Set the Yozora switch once in Settings.'
if [ "$mode" = write ]; then
    umask 077
    temp=$(mktemp "$file.XXXXXX")
    trap 'rm -f "$temp"' EXIT
    cat "$6" > "$temp"
    chown mobile:mobile "$temp"
    chmod 600 "$temp"
    cmp -s "$5" "$file" || fail 'Settings changed during the check.'
    mv -f "$temp" "$file"
fi
cat "$file"
"""


async def set_preference(args):
    enabled = args.state == "on"
    async with asyncio.timeout(60), usb_device() as device:
        original = await device_script(device, args, PREFERENCE_SCRIPT, "read", capture=True)
        settings = plistlib.loads(original)
        if not isinstance(settings, dict) or "Enabled" not in settings:
            raise ValueError("Expected a Yozora switch preference.")
        if settings["Enabled"] != enabled:
            settings["Enabled"] = enabled
            updated = plistlib.dumps(settings, fmt=plistlib.FMT_BINARY)
            async with AfcService(device) as files:
                paths = []
                try:
                    for data in (original, updated):
                        path = f"/.legacy-se-{uuid4().hex}.plist"
                        paths.append(path)
                        await files.set_file_contents(path, data)
                        if await files.get_file_contents(path) != data:
                            raise RuntimeError("Preference transfer mismatch.")
                    result = await device_script(device, args, PREFERENCE_SCRIPT, "write",
                                                 *(DEVICE_MEDIA + path for path in paths), capture=True)
                    if result != updated:
                        raise RuntimeError("Preference readback mismatch.")
                finally:
                    for path in paths:
                        if await files.exists(path):
                            await files.rm_single(path)
    print(f"Yozora preference {args.state}. Reopen the host to load it.")


def switch_state(image, y):
    if image.size != (640, 1136) or not 170 <= y <= 1098:
        return None
    pixels = image.convert("RGB")
    left = pixels.getpixel((530, y))
    right = pixels.getpixel((586, y))
    if left[0] < 110 and left[1] > 180 and left[2] < 135 and min(right) > 235:
        return True
    if min(left + right) > 235 and all(145 < min(pixels.getpixel((x, y))) < 240 for x in (510, 607)):
        return False
    return None


async def locate(device, path):
    async with ScreenshotService(device) as screen:
        data = await screen.take_screenshot()
    with private_file(path) as output:
        output.write(data)
    process = await asyncio.create_subprocess_exec(
        "osascript", "-l", "JavaScript", Path(__file__).with_suffix(".js"), path,
        stdout=asyncio.subprocess.PIPE)
    output, _ = await process.communicate()
    path.unlink()
    if process.returncode:
        raise RuntimeError("Settings recognition failed.")
    y = int(output)
    with Image.open(BytesIO(data)) as image:
        if image.size != (640, 1136):
            raise RuntimeError("Expected a portrait SE.")
        return y, switch_state(image, y)


async def actions(device, path, enabled):
    for _ in range(8):
        await asyncio.sleep(1.2)
        y, current = await locate(device, path)
        if current is not None:
            if current != enabled:
                yield [559 / 640, y / 1136]
                await asyncio.sleep(1)
                _, current = await locate(device, path)
            if current != enabled:
                raise RuntimeError("Could not confirm the Yozora switch.")
            print("Yozora on" if current else "Yozora off")
            return
        if y and 170 <= y <= 1098:
            raise RuntimeError("Check the Yozora switch layout.")
        yield [0.5, 0.87, 0.5, 0.26]
    raise RuntimeError("Yozora is missing from the Settings list.")


async def run(enabled):
    async with asyncio.timeout(120), usb_device() as device:
        await check_display(device)
        await launch_app(device, "settings", True)
        with TemporaryDirectory() as scratch:
            steps = actions(device, Path(scratch) / "settings.png", enabled)
            await interact(device, APPS["settings"], [], actions=steps)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("state", choices=["on", "off"])
    add_ssh_options(parser, required=False)
    args = parser.parse_args()
    logging.disable(logging.CRITICAL)
    try:
        if args.ssh_control or args.ssh_host or args.ssh_usb:
            asyncio.run(set_preference(args))
        else:
            asyncio.run(run(args.state == "on"))
    except (RuntimeError, OSError, ValueError) as error:
        sys.exit(f"Settings: {error}")
    except Exception as error:
        sys.exit(f"Settings: {type(error).__name__}")
