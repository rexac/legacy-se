#!/usr/bin/env python3
"""Exercise unmodified Alook via a loopback-only page forwarded over the paired USB session."""

import argparse
import asyncio
from contextlib import asynccontextmanager
from io import BytesIO
import logging
from pathlib import Path
import secrets
import sys
from tempfile import TemporaryDirectory

from PIL import Image

from device import APPS, ScreenshotService, launch_app, private_file, usb_device
from ui import RunnerNotReady, interact
from usb_ssh import usb_options

PORT = 18735
ADDRESS = f"127.0.0.1:{PORT}"
PAGE = b"""<!doctype html><meta name="viewport" content="width=device-width">
<title>SE Browser Check</title>
<style>body { margin:0; text-align:center }
button {-webkit-appearance:none;border:0;background:#127dad;color:white;font-size:26px;width:100%;height:100px}</style>
<button onclick="this.textContent='Tapped';report('tap')">Tap</button>
<h2 id="engine">Script pending</h2>
<script>
var engine = typeof BigInt === 'function' ? 'BigInt' : 'Legacy JS';
document.getElementById('engine').textContent=engine;
function report(action) {
 var image = new Image();
 image.src = '/SESSION/' + action + (engine === 'BigInt' ? '-modern' : '-legacy');
}
report('load');
</script>"""


@asynccontextmanager
async def fixture(device, control):
    session = secrets.token_hex(16)
    page = PAGE.replace(b"SESSION", session.encode("ascii"))
    events = asyncio.Queue()

    async def respond(reader, writer):
        try:
            async with asyncio.timeout(5):
                head = await reader.readuntil(b"\r\n\r\n")
                lines = head.split(b"\r\n")
                if b"host: " + ADDRESS.encode() not in [line.lower() for line in lines]:
                    return
                method, path, _ = lines[0].decode("ascii").split()
                if method != "GET":
                    return
                if path == "/":
                    writer.write(b"HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n"
                                 b"Cache-Control: no-store\r\nConnection: close\r\n"
                                 + f"Content-Length: {len(page)}\r\n\r\n".encode() + page)
                else:
                    for event in ("load-modern", "load-legacy", "tap-modern", "tap-legacy"):
                        if path == f"/{session}/{event}":
                            events.put_nowait(event)
                    writer.write(b"HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n")
                await writer.drain()
        except (OSError, TimeoutError, ValueError, asyncio.IncompleteReadError, asyncio.LimitOverrunError):
            pass
        finally:
            writer.close()

    async def ssh(*arguments):
        proc = await asyncio.create_subprocess_exec("ssh", *arguments)
        if await proc.wait():
            raise RuntimeError("Could not configure the USB loopback connection.")

    async with await asyncio.start_server(respond, "127.0.0.1", PORT):
        with TemporaryDirectory(prefix="alook-", dir="/tmp") as scratch:
            channel = ["-S", str(control or Path(scratch) / "usb")]
            tunnel = ["-R", f"{ADDRESS}:{ADDRESS}"]
            existing = ["-F", "/dev/null", *channel, "-o", "ProxyCommand=false"]
            if control:
                await ssh(*existing, "-O", "forward", *tunnel, "root@legacy-se-usb")
            else:
                await ssh("-fNM", *channel, "-o", "ExitOnForwardFailure=yes", "-o",
                          "NumberOfPasswordPrompts=1", *tunnel, *usb_options(device.udid))
            try:
                yield events
            finally:
                cleanup = ["cancel", *tunnel] if control else ["exit"]
                await ssh(*existing, "-O", *cleanup, "root@legacy-se-usb")


def test_button(data):
    # Alook can restore a background tab while its start page is still visible.
    with Image.open(BytesIO(data)) as image:
        if image.size != (640, 1136):
            return None
        pixels = image.convert("RGB")
        rows = []
        for y in range(50, 600, 10):
            if all(max(abs(a - b) for a, b in zip(pixels.getpixel((x, y)), (18, 125, 173))) < 15
                   for x in (50, 120, 520, 590)):
                rows.append(y)
        if len(rows) >= 12 and rows[-1] - rows[0] <= 220:
            return [0.5, (rows[0] + rows[-1]) / (2 * image.height)]
    return None


async def exercise(device, args, events, observed):
    async def snapshot():
        async with ScreenshotService(device) as screen:
            return await screen.take_screenshot()

    if args.reload:
        # Only a callback from this run confirms that Alook restored the page.
        # The refresh button's position opens a scanner on the home screen.
        await asyncio.sleep(1)
    if not args.reload or events.empty() or not test_button(await snapshot()):
        # First-generation SE, portrait, Alook 17.7 home and iOS English keyboard.
        with Image.open(BytesIO(await snapshot())) as image:
            if image.size != (640, 1136) or image.convert("L").getpixel((15, 87)) < 210:
                raise RuntimeError("Expected the light Alook address bar on a portrait SE.")
        yield [0.32, 0.074]
        await asyncio.sleep(0.8)
        yield [0.06, 0.96]
        await asyncio.sleep(0.5)
        with Image.open(BytesIO(await snapshot())) as image:
            keyboard = image.convert("L")
            # The 1 key has a narrow vertical stem where the Q key is hollow.
            stem = keyboard.crop((33, 762, 37, 774))
            if (stem.getextrema()[1] > 150 or keyboard.getpixel((16, 743)) < 235
                    or not 180 <= keyboard.getpixel((63, 764)) <= 230):
                raise RuntimeError("Expected the English numeric keyboard.")
        for character in ADDRESS:
            if character == ".":
                yield [0.22, 0.865]
            elif character == ":":
                yield [0.25, 0.77]
            else:
                yield [((int(character) or 10) - 0.5) / 10, 0.675]
            await asyncio.sleep(0.15)
        while not events.empty():
            events.get_nowait()
        yield [0.91, 0.96]

    for action in ("load", "tap"):
        try:
            async with asyncio.timeout(15):
                event = await events.get()
                # Alook may restore the tab before the explicit refresh.
                while action == "tap" and event.startswith("load-"):
                    observed[0] = event
                    event = await events.get()
        except TimeoutError:
            print(f"No {action} callback from the Alook test page.")
            return
        print(event, flush=True)
        await asyncio.sleep(0.7)
        image = await snapshot()
        point = test_button(image)
        if not point:
            print("Alook test button is not in the foreground.")
            return
        observed.append(event)
        with private_file(args.directory / f"{action}.png") as output:
            output.write(image)
        if action == "load":
            yield point


async def run(args):
    args.directory.mkdir(mode=0o700)
    async with asyncio.timeout(120), usb_device() as device, fixture(device, args.ssh_control) as events:
        if args.restart:
            await launch_app(device, "alook", True)
        observed = []
        actions = exercise(device, args, events, observed)
        try:
            await interact(device, APPS["alook"], [], actions=actions)
        except RunnerNotReady:
            await interact(device, APPS["alook"], [], actions=actions)
    expected = "legacy" if args.system else "modern"
    if observed != [f"load-{expected}", f"tap-{expected}"]:
        raise RuntimeError(f"Expected {expected} on load and tap, received {observed}.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--ssh-control", type=Path, help="Use an existing OpenSSH control socket for the USB phone")
    parser.add_argument("--system", action="store_true", help="Expect the system engine")
    parser.add_argument("--reload", action="store_true", help="Wait for automatic restoration of the test tab")
    parser.add_argument("--restart", action="store_true", help="Relaunch after installing or removing a package")
    logging.disable(logging.CRITICAL)
    try:
        asyncio.run(run(parser.parse_args()))
    except TimeoutError:
        sys.exit("Alook: timed out running the USB test.")
    except (OSError, RuntimeError, ValueError) as error:
        sys.exit(f"Alook: {error}")
    except Exception as error:
        sys.exit(f"Alook: {type(error).__name__}")
