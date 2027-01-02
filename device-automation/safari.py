#!/usr/bin/env python3
"""Check MobileSafari directly using the portrait SE address bar."""

import argparse
import asyncio
import json
from pathlib import Path
import secrets
import sys

from alook import GO, address_keyboard, fixture, restore_switch, switch_checkpoint, test_button, type_address
from device import launch_app, private_file, usb_device
from tap import app_taps, capture_session, snapshot
from yozora_preference import notify_change, set_preference


async def cycle(device, args, tap, events, callbacks):
    checkpoint = switch_checkpoint(device, args)
    try:
        if not await set_preference(device, args, False, checkpoint=checkpoint):
            raise RuntimeError("Enable Yozora before the Safari cycle.")
        await notify_change(device)
        callbacks.append(await asyncio.wait_for(events.get(), 15))
        if callbacks[-1] != "load-legacy":
            raise RuntimeError(f"Unexpected Safari switch-off load: {callbacks[-1]}")
    finally:
        if checkpoint.is_file():
            await restore_switch(device, args)
    await asyncio.sleep(2)
    frame = await snapshot(device)
    if not test_button(frame):
        raise RuntimeError("The restored Safari test page is missing.")
    await tap([0.93, 0.073], frame)
    callbacks.append(await asyncio.wait_for(events.get(), 15))
    if callbacks[-1] != "load-modern":
        raise RuntimeError(f"Unexpected Safari reload: {callbacks[-1]}")
    await asyncio.sleep(1.5)
    frame = await snapshot(device)
    point = test_button(frame)
    if not point:
        raise RuntimeError("The refreshed Safari test button is missing.")
    await tap(point, frame)
    callbacks.append(await asyncio.wait_for(events.get(), 10))
    if callbacks[-1] != "tap-modern":
        raise RuntimeError(f"Unexpected tap after Safari reload: {callbacks[-1]}")


async def check(args):
    args.directory.mkdir(mode=0o700)
    async with asyncio.timeout(120), usb_device() as device:
        pid = await launch_app(device, "safari", args.restart)
        await asyncio.sleep(5)
        # Keep restored tabs and address-bar suggestions off this run's endpoint.
        port = 20000 + secrets.randbelow(20000)
        address = f"127.0.0.1:{port}"
        async with (
            fixture(device, args.ssh_control, loopback_port=port, history_link=args.history) as (events, requests),
            app_taps(device, args, "safari", pid) as tap,
            capture_session(device),
        ):
            await tap([0.5, 0.073], await snapshot(device))
            async for point in type_address(device, events, requests, address):
                frame = await snapshot(device)
                if address_keyboard(frame) != ("letters" if point == [0.06, 0.96] else "numbers"):
                    raise RuntimeError("Safari address keyboard changed.")
                await tap(point, frame)
            frame = await snapshot(device)
            if address_keyboard(frame) != "numbers":
                raise RuntimeError("Expected the Safari numeric keyboard.")
            await tap(GO, frame)
            engine = "legacy" if args.system else "modern"
            callbacks = [await asyncio.wait_for(events.get(), 15)]
            if callbacks[0] != f"load-{engine}" or not requests:
                raise RuntimeError(f"Unexpected Safari load: {callbacks[0]}")
            await asyncio.sleep(1.2)
            frame = await snapshot(device)
            point = test_button(frame)
            if not point:
                raise RuntimeError("The Safari test button is not visible.")
            await tap(point, frame)
            callbacks.append(await asyncio.wait_for(events.get(), 10))
            action = "navigated" if args.history else "tap"
            if callbacks[1] != f"{action}-{engine}":
                raise RuntimeError(f"Unexpected Safari tap: {callbacks[1]}")
            if args.history:
                # The SE portrait toolbar places Back and Forward at 22 and 91 pt.
                for x, expected in [(0.07, "tap-modern"), (0.28, "resumed-modern")] * 2:
                    await asyncio.sleep(1.5)
                    frame = await snapshot(device)
                    if not test_button(frame):
                        raise RuntimeError("Safari history test page disappeared.")
                    await tap([x, 0.96], frame)
                    await asyncio.sleep(1.5)
                    frame = await snapshot(device)
                    point = test_button(frame)
                    if not point or len(requests) != 2 or not events.empty():
                        raise RuntimeError("Safari lost or reloaded a history document.")
                    await tap(point, frame)
                    callbacks.append(await asyncio.wait_for(events.get(), 10))
                    if callbacks[-1] != expected:
                        raise RuntimeError(f"Expected {expected}, got {callbacks[-1]}")
            if args.cycle:
                await cycle(device, args, tap, events, callbacks)
            with private_file(args.directory / "events.json") as output:
                result = {"callbacks": callbacks, "documentRequests": len(requests)}
                output.write(json.dumps(result, indent=2).encode("ascii") + b"\n")
            print(f"MobileSafari on iOS {device.product_version}: {', '.join(callbacks)} OK.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--ssh-control", type=Path, required=True)
    parser.add_argument("--tap-helper", nargs=2, metavar=("BINARY", "SHA256"), required=True)
    parser.add_argument("--restart", action="store_true")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--system", action="store_true")
    mode.add_argument("--cycle", action="store_true")
    mode.add_argument("--history", action="store_true")
    try:
        asyncio.run(check(parser.parse_args()))
    except TimeoutError:
        sys.exit("MobileSafari timed out.")
    except (OSError, RuntimeError, ValueError) as error:
        sys.exit(f"MobileSafari: {error}")
