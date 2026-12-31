#!/usr/bin/env python3
"""Request display wake or send a screenshot-checked gesture over USB SSH."""

import argparse
import asyncio
from contextlib import asynccontextmanager, nullcontext
from contextvars import ContextVar
from io import BytesIO
import json
import logging
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from uuid import uuid4

from PIL import Image, ImageChops

from device import (
    APPS, AfcService, DEVICE_MEDIA, DvtProvider, ProcessControl, ScreenshotService, device_script, display_power,
    private_file, require_developer_image, usb_device, verify_artifact,
)


TAP = r"""
umask 077
scratch=$(mktemp -d /var/root/legacy-se-tap.XXXXXX)
trap 'rm -rf "$scratch"' EXIT
cp "$5" "$scratch/se-tap"
if command -v sha256sum >/dev/null; then
    actual=$(sha256sum < "$scratch/se-tap")
elif command -v shasum >/dev/null; then
    actual=$(shasum -a 256 < "$scratch/se-tap")
else
    actual=$(openssl dgst -sha256 < "$scratch/se-tap")
    actual=${actual##* }
fi
[ "${actual%% *}" = "$6" ] || fail 'Unexpected tap helper digest.'
chmod 700 "$scratch/se-tap"
shift 6
"$scratch/se-tap" "$@"
"""


def frame(data):
    with Image.open(BytesIO(data)) as image:
        if image.size != (640, 1136):
            raise RuntimeError("Expected a portrait SE screenshot.")
        result = image.convert("RGB")
    if result.crop((0, 60, 640, 1076)).convert("L").getextrema()[1] < 18:
        raise RuntimeError("Black USB frame.")
    return result


_capture = ContextVar("active_capture", default=(None, None))


@asynccontextmanager
async def capture_session(device):
    # Address entry needs two frames per key. Keep a single DeviceLink handshake
    # for this task and phone, including the frame checked just before a gesture.
    async with ScreenshotService(device) as screen:
        token = _capture.set((device, screen))
        try:
            yield
        finally:
            _capture.reset(token)


async def snapshot(device):
    if not all((await display_power(device)).values()):
        raise RuntimeError("The display is inactive.")
    active_device, screen = _capture.get()
    session = nullcontext(screen) if active_device is device else ScreenshotService(device)
    async with asyncio.timeout(5), session as active:
        data = await active.take_screenshot()
    frame(data)
    return data


class FrameChanged(RuntimeError):
    """The screen moved before the gesture was sent."""


def check_target(reference, current, x, y):
    if not (0 < x < 1 and 40 / 1136 < y < 1):
        raise ValueError("Choose a point inside the application.")
    left, top = int(640 * x), int(1136 * y)
    area = (max(0, left - 48), max(40, top - 36), min(640, left + 48), min(1136, top + 36))
    diff = ImageChops.difference(frame(reference), frame(current)).convert("L")
    for region in (diff.crop(area), diff.crop((0, 40, 640, 1136))):
        if sum(region.histogram()[24:]) > region.width * region.height * 0.01:
            raise FrameChanged("The displayed page changed. Capture a new reference before tapping.")


@asynccontextmanager
async def helper_session(device, args):
    await require_developer_image(device)
    path, digest = args.tap_helper
    binary = Path(path)
    verify_artifact(binary, digest)
    remote = f"/.legacy-se-tap-{uuid4().hex}"

    async def send(*arguments):
        async with asyncio.timeout(10):
            return await device_script(device, args, TAP, "tap", DEVICE_MEDIA + remote, digest, *arguments,
                                       capture=arguments == ("lock-state",))

    async with AfcService(device) as files:
        try:
            await files.set_file_contents(remote, binary.read_bytes())
            yield send
        finally:
            if await files.exists(remote):
                await files.rm_single(remote)


@asynccontextmanager
async def tap_session(device, args, check_app=None):
    async def tap(point, reference):
        if len(point) not in (2, 4):
            raise ValueError("Choose one tap or a start and end point.")
        current = await snapshot(device)
        for index in range(0, len(point), 2):
            check_target(reference, current, point[index], point[index + 1])
        if check_app:
            await check_app()
        await send(*map(str, point))

    async with helper_session(device, args) as send:
        yield tap


@asynccontextmanager
async def app_taps(device, args, app, pid=None):
    bundle = APPS[app]
    async with asyncio.timeout(12) as setup, DvtProvider(device) as dvt, ProcessControl(dvt) as processes:
        if pid is None:
            pid = await processes.process_identifier_for_bundle_identifier(bundle)
        if not pid:
            raise RuntimeError(f"Open {app} before starting the test.")
        setup.reschedule(None)

        async def check_app():
            async with asyncio.timeout(5):
                current = await processes.process_identifier_for_bundle_identifier(bundle)
            if current != pid:
                raise RuntimeError(f"{app} exited or restarted. Stopping the gesture sequence.")

        async with tap_session(device, args, check_app) as tap:
            yield tap
            await check_app()


async def locate_control(reference, control):
    with TemporaryDirectory() as folder:
        path = Path(folder) / "prompt.png"
        path.write_bytes(reference)
        script = Path(__file__).with_name("alook-open.js")
        process = await asyncio.create_subprocess_exec("osascript", "-l", "JavaScript", script, path, control,
                                                       stdout=asyncio.subprocess.PIPE)
        output, _ = await process.communicate()
        if process.returncode:
            raise RuntimeError(f"Could not locate the {control} control.")
        return json.loads(output)


async def wake(device, args):
    power = await display_power(device)
    if power["AppleARMBacklight"] == 0:
        async with helper_session(device, args) as send:
            await send("wake")
        await asyncio.sleep(1)
    await snapshot(device)
    print("Display active. Verified a portrait frame.")


async def unlock(device, args):
    major = device.product_version.split(".")[0]
    if major not in {"9", "10"}:
        raise RuntimeError("Unlock supports iOS 9 and 10.")
    if await device.get_value(key="PasswordProtected") is not False:
        raise RuntimeError("Unlock requires a paired device with no passcode.")
    async with helper_session(device, args) as send:
        state = (await send("lock-state")).strip()
        if args.check_unlock and state == b"open":
            if major == "10":
                raise RuntimeError("Start the iOS 10 unlock check with the screen locked.")
            await send("lock-test")
            await asyncio.sleep(2)
            state = (await send("lock-state")).strip()
        if args.check_unlock and state != b"locked":
            raise RuntimeError("SpringBoard did not confirm a locked screen.")
        if state == b"open":
            await wake(device, args)
            print("Already unlocked.")
            return
        if state != b"locked":
            raise RuntimeError("Unlock requires a device with no passcode.")
        print("Confirmed locked screen.", flush=True)
        # On iOS 10 the first Home press wakes a dark display.
        if major == "10" and (await display_power(device))["AppleARMBacklight"] == 0:
            await send("unlock")
            await asyncio.sleep(1.5)
            await snapshot(device)
        else:
            await wake(device, args)
        if (await send("lock-state")).strip() == b"locked":
            await send("unlock")
            await asyncio.sleep(1.5)
        if (await send("lock-state")).strip() != b"open":
            raise RuntimeError("The device remained locked after one gesture.")
        await snapshot(device)
        print(f"Unlocked iOS {device.product_version}.")


async def run(args):
    if args.unlock or args.check_unlock:
        async with usb_device() as device:
            await unlock(device, args)
        return
    if args.wake:
        async with usb_device() as device:
            await wake(device, args)
        return
    reference = args.reference.read_bytes()
    if args.result.exists():
        raise FileExistsError(args.result)
    async with usb_device() as device, tap_session(device, args) as tap:
        await tap(args.point + args.end, reference)
        await asyncio.sleep(0.8)
        data = await snapshot(device)
    with private_file(args.result) as output:
        output.write(data)
    print("Tap dispatched. Check the resulting screenshot.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check-unlock", action="store_true", help="Verify unlock from a locked screen (iOS 9 can lock automatically)")
    mode.add_argument("--unlock", action="store_true", help="Wake and unlock a passcode-free iOS 9 or 10 SE")
    mode.add_argument("--wake", action="store_true", help="Request display wake and check one frame")
    parser.add_argument("reference", type=Path, nargs="?")
    parser.add_argument("result", type=Path, nargs="?")
    parser.add_argument("point", type=float, nargs="*", help="Normalized x and y coordinates")
    parser.add_argument("--end", type=float, nargs=2, default=[], help="Scroll to this point before lifting")
    parser.add_argument("--tap-helper", required=True, nargs=2, metavar=("BINARY", "SHA256"))
    parser.add_argument("--ssh-control", required=True, type=Path)
    args = parser.parse_args()
    if args.wake or args.unlock or args.check_unlock:
        if args.reference or args.result or args.point or args.end:
            parser.error("Display commands run separately from gestures")
    elif not args.reference or not args.result or len(args.point) != 2:
        parser.error("provide a reference image, output path and two coordinates")
    logging.disable(logging.CRITICAL)
    try:
        asyncio.run(run(args))
    except TimeoutError:
        sys.exit("USB tap timed out. Check the current screen.")
    except (OSError, RuntimeError, ValueError) as error:
        sys.exit(f"USB tap: {error}")
