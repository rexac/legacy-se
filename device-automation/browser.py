#!/usr/bin/env python3
"""Exercise SE Browser on the paired iPhone and save named screenshots."""

import argparse
import asyncio
from io import BytesIO
import logging
from pathlib import Path
import sys

from PIL import Image

from device import (
    APPS, DvtProvider, ProcessControl, ScreenshotService, add_ssh_options, launch_app, manage_deb, private_file, usb_device,
)
from ui import check_display, interact


def check_window(data):
    # Compatibility mode still returns a full-sized screenshot, with black bars.
    with Image.open(BytesIO(data)) as image:
        if image.size != (640, 1136):
            raise RuntimeError("Expected the first-generation SE portrait screen.")
        for top in (0, 1120):
            band = image.crop((0, top, 480, top + 16)).convert("L")
            if sum(band.histogram()[:32]) > band.width * band.height // 2:
                raise RuntimeError("SE Browser does not fill the portrait screen.")


async def check_safari(path, stage, system):
    args = ["osascript", "-l", "JavaScript", Path(__file__).with_name("browser-results.js"),
            path, "--safari", stage]
    if system:
        args.append("--system")
    process = await asyncio.create_subprocess_exec(*args)
    if await process.wait():
        raise RuntimeError(f"Review the Safari {stage} screenshot.")


async def browser_actions(device, directory, system, safari_only=False):
    async def capture(name, delay=1):
        await asyncio.sleep(delay)
        async with ScreenshotService(device) as screen:
            data = await screen.take_screenshot()
        with private_file(directory / f"{name}.png") as output:
            output.write(data)
        print(name, flush=True)
        if name in {"wk", "ui"}:
            check_window(data)
        return directory / f"{name}.png"

    # Coordinates are relative to the full 320 x 568 pt window.
    if safari_only:
        for stage, point in (("closed", [0.077, 0.068]), ("returned", [0.22, 0.18])):
            yield [0.89, 0.078]
            path = await capture(f"safari-{stage}-page", 4)
            await check_safari(path, "page", system)
            yield point
            path = await capture(f"safari-{stage}", 3)
            await check_safari(path, stage, system)
        return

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
            yield test_button
            await capture(f"{tab}-post", 3)

    yield [0.5, 0.077]
    await capture("private", 2)
    yield test_button
    await capture("stores", 10)
    yield [0.68, 0.077]
    await capture("https", 5)


async def check_result(device, path, check, stage):
    async with asyncio.timeout(5), ScreenshotService(device) as screen:
        data = await screen.take_screenshot()
    check_window(data)
    with private_file(path) as output:
        output.write(data)
    script = Path(__file__).with_name("browser-results.js")
    process = await asyncio.create_subprocess_exec("osascript", "-l", "JavaScript", script, path, f"--{check}", stage)
    if await process.wait():
        raise RuntimeError(f"Review {path}.")


async def check_removal(device, processes, directory, transport):
    bundle = APPS["browser"]
    async with asyncio.timeout(12):
        pid = await processes.launch(bundle, environment={"SE_RESTORE": "1"}, kill_existing=True)
    for stage in ("before", "after"):
        await asyncio.sleep(5)
        async with asyncio.timeout(5):
            if await processes.process_identifier_for_bundle_identifier(bundle) != pid:
                raise RuntimeError("SE Browser exited during the uninstall check.")
        await check_result(device, directory / f"{stage}.png", "uninstall", stage)
        if stage == "before":
            await manage_deb(device, transport, "purge")
    print("WK and UI restored in the same SE Browser process.")


async def check_in_app(device, directory, check, transport):
    async with asyncio.timeout(12) as setup, DvtProvider(device) as dvt, ProcessControl(dvt) as processes:
        setup.reschedule(None)
        if check == "uninstall":
            await check_removal(device, processes, directory, transport)
            return
        apis = ("WK",) if check == "stores" else ("WK", "UI")
        for index, api in enumerate(apis):
            if index:
                await check_display(device)
            async with asyncio.timeout(12):
                await processes.launch(APPS["browser"], environment={f"SE_{check.upper()}": api}, kill_existing=True)
            await asyncio.sleep(10 if check in {"stores", "documents"} else 7)
            name = "stores" if check == "stores" else f"{api.lower()}-{check}"
            await check_result(device, directory / f"{name}.png", check, api.lower())
            print(f"{api} {check} OK", flush=True)


async def run(directory, system, safari_only=False, in_app=None, transport=None):
    directory.mkdir(mode=0o700)
    async with asyncio.timeout(240), usb_device() as device:
        await check_display(device)
        if in_app:
            await check_in_app(device, directory, in_app, transport)
            return
        await launch_app(device, "browser", True)
        actions = browser_actions(device, directory, system, safari_only)
        await interact(device, APPS["browser"], [], actions=actions)
    print(f"Review the page results in {directory}.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="New directory for screenshots")
    parser.add_argument("--system", action="store_true", help="Run the switch-off or uninstall sequence")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--safari", action="store_true", help="Check Safari presentation, dismissal and sign-in return")
    for name, description in (("editing", "Text and password edit menus"), ("post", "Binary POST and redirect"),
                              ("stores", "Private WK store isolation"),
                              ("documents", "Document encodings, reload and back/forward history"),
                              ("uninstall", "Remove Yozora and check both active views in SE Browser")):
        modes.add_argument(f"--{name}", dest="in_app", action="store_const", const=name, help=description)
    add_ssh_options(parser, required=False)
    options = parser.parse_args()
    if (options.in_app == "uninstall") != bool(options.ssh_control or options.ssh_usb or options.ssh_host):
        parser.error("Use --uninstall together with one SSH transport.")
    if options.in_app and options.system:
        parser.error(f"Run --{options.in_app} on its own.")
    logging.disable(logging.CRITICAL)
    try:
        asyncio.run(run(options.directory, options.system, options.safari, options.in_app, options))
    except TimeoutError:
        sys.exit("SE Browser: USB interaction timed out. Check the last saved screenshot and SpringBoard.")
    except (OSError, RuntimeError, ValueError) as error:
        sys.exit(f"SE Browser: {error}")
    except Exception as error:
        sys.exit(f"SE Browser: {type(error).__name__}")
