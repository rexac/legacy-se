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
from pymobiledevice3.services.notification_proxy import NotificationProxyService

from device import APPS, PACKAGE_ID, ScreenshotService, add_ssh_options, launch_app, private_file, usb_device
from tap import app_taps
from ui import check_display, interact
from yozora_preference import set_preference


async def update_preference(args):
    async with usb_device() as device:
        await set_preference(device, args, args.state == "on", args.key)
        if args.notify:
            async with asyncio.timeout(10), NotificationProxyService(device) as service:
                await service.notify_post(f"{PACKAGE_ID}/changed")
            print(f"Yozora {args.key} {args.state}. Sent the settings notification.")
            return
    print(f"Yozora {args.key} {args.state}. Reopen the host to load it.")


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


async def locate(device, path, target):
    async with ScreenshotService(device) as screen:
        data = await screen.take_screenshot()
    with private_file(path) as output:
        output.write(data)
    process = await asyncio.create_subprocess_exec(
        "osascript", "-l", "JavaScript", Path(__file__).with_suffix(".js"), path, target,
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


async def actions(device, path, enabled, key):
    # Settings can restore the detail page across launches.
    y, current, data = await locate(device, path, key)
    if current is None:
        opened_group = False
        for _ in range(8):
            y, _, data = await locate(device, path, "entry")
            if 170 <= y <= 1098:
                yield [0.28, y / 1136], data
                await asyncio.sleep(1)
                y, current, data = await locate(device, path, key)
                break
            if not opened_group:
                y, _, data = await locate(device, path, "group")
                if 170 <= y <= 1098:
                    yield [0.28, y / 1136], data
                    await asyncio.sleep(1)
                    opened_group = True
                    continue
            yield [0.5, 0.87, 0.5, 0.26], data
            await asyncio.sleep(2.4)
        else:
            raise RuntimeError("Yozora is missing from the Settings list.")
    if current is None:
        raise RuntimeError(f"Check the Yozora {key} switch layout.")
    if current != enabled:
        yield [559 / 640, y / 1136], data
        await asyncio.sleep(1)
        _, current, _ = await locate(device, path, key)
    if current != enabled:
        raise RuntimeError(f"Could not confirm the Yozora {key} switch.")
    print(f"Yozora {key}", "on" if current else "off")


async def run(enabled, key, transport=None):
    async with asyncio.timeout(120), usb_device() as device:
        await check_display(device)
        pid = await launch_app(device, "settings", True)
        with TemporaryDirectory() as scratch:
            steps = actions(device, Path(scratch) / "settings.png", enabled, key)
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
    parser.add_argument("--jit", dest="key", action="store_const", const="JIT", default="Enabled")
    parser.add_argument("--notify", action="store_true", help="Notify running apps after updating Enabled over SSH")
    parser.add_argument("--tap-helper", nargs=2, metavar=("BINARY", "SHA256"))
    add_ssh_options(parser, required=False)
    args = parser.parse_args()
    if args.notify and (args.key != "Enabled" or args.tap_helper or not (args.ssh_control or args.ssh_host or args.ssh_usb)):
        parser.error("Use --notify with the main switch and one SSH transport.")
    logging.disable(logging.CRITICAL)
    try:
        if args.tap_helper:
            if not args.ssh_control:
                parser.error("Use --ssh-control with --tap-helper.")
            asyncio.run(run(args.state == "on", args.key, args))
        elif args.ssh_control or args.ssh_host or args.ssh_usb:
            asyncio.run(update_preference(args))
        else:
            asyncio.run(run(args.state == "on", args.key))
    except (RuntimeError, OSError, ValueError) as error:
        sys.exit(f"Settings: {error}")
    except Exception as error:
        sys.exit(f"Settings: {type(error).__name__}")
