#!/usr/bin/env python3
"""Set the Yozora switch in iOS Settings on a paired portrait iPhone SE."""

import argparse
import asyncio
from io import BytesIO
import logging
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

from PIL import Image

from device import APPS, ScreenshotService, add_ssh_options, launch_app, private_file, usb_device
from tap import app_taps
from ui import check_display, interact
from yozora_preference import set_preference


async def update_preference(args):
    async with usb_device() as device:
        await set_preference(device, args, args.state == "on")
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
        return y, switch_state(image, y), data


async def actions(device, path, enabled):
    for _ in range(8):
        await asyncio.sleep(1.2)
        y, current, data = await locate(device, path)
        if current is not None:
            if current != enabled:
                yield [559 / 640, y / 1136], data
                await asyncio.sleep(1)
                _, current, _ = await locate(device, path)
            if current != enabled:
                raise RuntimeError("Could not confirm the Yozora switch.")
            print("Yozora on" if current else "Yozora off")
            return
        if y and 170 <= y <= 1098:
            raise RuntimeError("Check the Yozora switch layout.")
        yield [0.5, 0.87, 0.5, 0.26], data
    raise RuntimeError("Yozora is missing from the Settings list.")


async def run(enabled, transport=None):
    async with asyncio.timeout(120), usb_device() as device:
        await check_display(device)
        pid = await launch_app(device, "settings", True)
        with TemporaryDirectory() as scratch:
            steps = actions(device, Path(scratch) / "settings.png", enabled)
            if transport:
                # PreferenceLoader inserts rows while Settings is starting.
                await asyncio.sleep(2)
                async with app_taps(device, transport, "settings", pid) as tap:
                    async for point, reference in steps:
                        await tap(point, reference)
            else:
                points = (point async for point, _ in steps)
                await interact(device, APPS["settings"], [], actions=points)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("state", choices=["on", "off"])
    parser.add_argument("--tap-helper", nargs=2, metavar=("BINARY", "SHA256"))
    add_ssh_options(parser, required=False)
    args = parser.parse_args()
    logging.disable(logging.CRITICAL)
    try:
        if args.tap_helper:
            if not args.ssh_control:
                parser.error("Use --ssh-control with --tap-helper.")
            asyncio.run(run(args.state == "on", args))
        elif args.ssh_control or args.ssh_host or args.ssh_usb:
            asyncio.run(update_preference(args))
        else:
            asyncio.run(run(args.state == "on"))
    except (RuntimeError, OSError, ValueError) as error:
        sys.exit(f"Settings: {error}")
    except Exception as error:
        sys.exit(f"Settings: {type(error).__name__}")
