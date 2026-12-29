#!/usr/bin/env python3
"""Exercise SE Browser on the paired iPhone and save named screenshots."""

import argparse
import asyncio
from io import BytesIO
import logging
from pathlib import Path
import sys

from PIL import Image

from device import APPS, ScreenshotService, launch_app, private_file, usb_device
from ui import RunnerNotReady, interact


def check_window(data):
    # Compatibility mode still returns a full-sized screenshot, with black bars.
    with Image.open(BytesIO(data)) as image:
        if image.size != (640, 1136):
            raise RuntimeError("Expected the first-generation SE portrait screen.")
        for top in (0, 1120):
            band = image.crop((0, top, 480, top + 16)).convert("L")
            if sum(band.histogram()[:32]) > band.width * band.height // 2:
                raise RuntimeError("SE Browser does not fill the portrait screen.")


async def browser_actions(device, directory, system):
    async def capture(name, delay=1):
        await asyncio.sleep(delay)
        async with ScreenshotService(device) as screen:
            data = await screen.take_screenshot()
        with private_file(directory / f"{name}.png") as output:
            output.write(data)
        print(name, flush=True)
        if name in {"wk", "ui"}:
            check_window(data)

    # Coordinates are relative to the full 320 x 568 pt window.
    test_button = [0.875, 0.14]
    for tab in ("wk", "ui"):
        if tab == "ui":
            yield [0.30, 0.077]
        await capture(tab, 2)
        yield [0.08, 0.30]
        if not system:
            # Choose Second, select Browser.txt, then return from the popup.
            for point in ([0.18, 0.46], [0.20, 0.45], [0.12, 0.533], [0.20, 0.29],
                          [0.90, 0.212], [0.15, 0.61], [0.11, 0.29]):
                await asyncio.sleep(0.8)
                yield point
        await capture(f"{tab}-interaction")
        for document in ("html", "data", "file"):
            yield test_button
            await capture(f"{tab}-{document}")
        if tab == "wk":
            yield test_button
            await capture("bridge", 2)
            yield test_button
            await capture("after-bridge")
        yield test_button
        await capture(f"{tab}-login", 2)
        if not system:
            yield [0.21, 0.39]
            await capture(f"{tab}-return", 2)

    yield [0.5, 0.077]
    await capture("private", 2)
    yield test_button
    await capture("stores", 6)
    yield [0.68, 0.077]
    await capture("https", 5)


async def run(directory, system):
    directory.mkdir(mode=0o700)
    async with asyncio.timeout(240), usb_device() as device:
        await launch_app(device, "browser", True)
        actions = browser_actions(device, directory, system)
        try:
            await interact(device, APPS["browser"], [], actions=actions)
        except RunnerNotReady:
            # The driver failed before it could consume the first action.
            await interact(device, APPS["browser"], [], actions=actions)
    print(f"Full screen confirmed. Review the page results in {directory}.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="New directory for screenshots")
    parser.add_argument("--system", action="store_true", help="Run the switch-off or uninstall sequence")
    options = parser.parse_args()
    logging.disable(logging.CRITICAL)
    try:
        asyncio.run(run(options.directory, options.system))
    except TimeoutError:
        sys.exit("SE Browser: USB interaction timed out. Check the last saved screenshot and SpringBoard.")
    except (OSError, RuntimeError, ValueError) as error:
        sys.exit(f"SE Browser: {error}")
    except Exception as error:
        sys.exit(f"SE Browser: {type(error).__name__}")
