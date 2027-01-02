#!/usr/bin/env python3
"""Exercise unmodified Alook using a USB loopback or private LAN page."""

import argparse
import asyncio
from contextlib import AsyncExitStack, asynccontextmanager, suppress
from io import BytesIO
from ipaddress import IPv4Address, IPv4Network
import json
import logging
from pathlib import Path
import re
import secrets
import sys
from uuid import UUID, uuid4

from PIL import Image, ImageChops, ImageStat

from browser import check_previous_window, current_report, preflight
from device import APPS, DvtProvider, ProcessControl, SyslogService, device_script, launch_app, private_file, usb_device
import https_check
from tap import FrameChanged, app_taps, capture_session, locate_control, snapshot
from ui import check_display, interact
from usb_ssh import device_alias, forward_loopback
from yozora_preference import notify_change, set_preference

PORT = 18735
ADDRESS = f"127.0.0.1:{PORT}"
GO = [0.91, 0.96]
MOBILE_AGENT = (b"Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 "
                b"(KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1")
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
 if (engine === 'BigInt' && navigator.userAgent !== EXPECTED_AGENT) action = 'unexpected-agent';
 image.src = '/SESSION/' + action + (engine === 'BigInt' ? '-modern' : '-legacy');
}
report('load');
</script>"""

NAVIGATE = b"""<script>
requestAnimationFrame(function() {
 var ready = new XMLHttpRequest();
 ready.open('GET', '/SESSION/ready');
 ready.onload = function() {
  if (ready.status === 204) location.assign('/SESSION/next');
 };
 ready.send();
});
</script>"""


async def lan_endpoints(device, args):
    interface, port = args.lan
    process = await asyncio.create_subprocess_exec(
        "/usr/sbin/ipconfig", "getifaddr", interface, stdout=asyncio.subprocess.PIPE)
    local, _ = await process.communicate()
    remote = await device_script(device, args, "ipconfig getifaddr en0\n", "read", capture=True)
    try:
        mac = IPv4Address(local.decode("ascii").strip())
        phone = IPv4Address(remote.decode("ascii").strip())
    except ValueError:
        raise RuntimeError("Check the Mac interface and the phone's Wi-Fi connection.") from None
    networks = [IPv4Network(block) for block in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")]
    if mac == phone or not any(mac in network and phone in network for network in networks):
        raise RuntimeError("Use separate phone and Mac addresses on the same private network.")
    return str(mac), int(port), str(phone)


@asynccontextmanager
async def fixture(device, control, run_id=None, expected_agent=MOBILE_AGENT, navigate=False, redirect=False,
                  https_target=None, lan=None, loopback_port=PORT, extra_html=b"", history_link=False):
    host, port, peer = lan or ("127.0.0.1", 0, None)
    address = f"{host}:{port if lan else loopback_port}"
    session = secrets.token_hex(16)
    page = (PAGE + NAVIGATE if run_id else PAGE).replace(b"SESSION", session.encode("ascii"))
    page += extra_html
    if navigate:
        page = page.replace(b"report('tap')", b"location.assign('/" + session.encode("ascii") + b"/next')")
    destination = PAGE.replace(b"report('load')", b"report('navigated')").replace(b"SESSION", session.encode("ascii"))
    if history_link:
        link = (b'<a href="/' + session.encode("ascii") + b'/next" '
                b'onclick="if(this.visited){report(\'tap\');return false}this.visited=true">')
        page = page.replace(b'<button onclick="this.textContent=\'Tapped\';report(\'tap\')">', link + b'<button>')
        page = page.replace(b'</button>', b'</button></a>')
        destination = destination.replace(b"report('tap')", b"report('resumed')")
    start = f"/{run_id}" if run_id else "/"
    if redirect:
        start = f"/{session}/index.html"
    events = asyncio.Queue()
    document_requests = []

    async def respond(reader, writer):
        try:
            if peer and writer.get_extra_info("peername")[0] != peer:
                return
            async with asyncio.timeout(5):
                head = await reader.readuntil(b"\r\n\r\n")
                lines = head.split(b"\r\n")
                if b"host: " + address.encode() not in [line.lower() for line in lines]:
                    return
                method, path, _ = lines[0].decode("ascii").split()
                if method != "GET":
                    return
                if (redirect or https_target) and path == "/":
                    document_requests.append(path)
                    location = https_target or start.encode("ascii")
                    writer.write(b"HTTP/1.1 302 Found\r\nReferrer-Policy: no-referrer\r\nLocation: " + location +
                                 b"\r\nContent-Length: 0\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n")
                    await writer.drain()
                    return
                agent = next((line.partition(b":")[2].strip() for line in lines
                              if line.lower().startswith(b"user-agent:")), b"")
                if path == start or ((run_id or navigate or history_link) and path == f"/{session}/next"):
                    document_requests.append(path)
                    content = page if path == start else destination
                    # A modern result needs matching document, script and image request agents.
                    expected = expected_agent.decode("ascii") if agent == expected_agent else None
                    js_agent = json.dumps(expected).replace("<", "\\u003c").encode("ascii")
                    content = content.replace(b"EXPECTED_AGENT", js_agent)
                    writer.write(b"HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n"
                                 b"Cache-Control: no-store\r\nConnection: close\r\n"
                                 + f"Content-Length: {len(content)}\r\n\r\n".encode() + content)
                else:
                    for event in ("load-modern", "load-legacy", "tap-modern", "tap-legacy", "unexpected-agent-modern",
                                  "navigated-modern", "navigated-legacy", "resumed-modern"):
                        if path == f"/{session}/{event}":
                            mismatch = event.endswith("-modern") and agent != expected_agent
                            events.put_nowait("unexpected-agent-modern" if mismatch else event)
                    writer.write(b"HTTP/1.1 204 No Content\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n")
                await writer.drain()
        except (OSError, TimeoutError, ValueError, asyncio.IncompleteReadError, asyncio.LimitOverrunError):
            pass
        finally:
            writer.close()

    async with await asyncio.start_server(respond, host, port) as server:
        if lan:
            yield events, document_requests
            return
        local_port = server.sockets[0].getsockname()[1]
        async with forward_loopback(device, control, loopback_port, local_port=local_port):
            yield events, document_requests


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


def address_bar(data):
    with Image.open(BytesIO(data)) as source:
        if source.size != (640, 1136):
            return False
        image = source.convert("L")
        return (image.getpixel((15, 87)) >= 210 and image.getpixel((35, 1093)) >= 230
                and image.getpixel((320, 1076)) < 135 and image.getpixel((576, 1075)) < 135)


def address_keyboard(data):
    with Image.open(BytesIO(data)) as image:
        if image.size != (640, 1136):
            return None
        keyboard = image.convert("L")
        if keyboard.getpixel((16, 743)) < 235 or not 180 <= keyboard.getpixel((63, 764)) <= 230:
            return None
        # The 1 key has a narrow vertical stem where the Q key is hollow.
        low, high = keyboard.crop((33, 762, 37, 774)).getextrema()
        if high <= 150:
            return "numbers"
        if low >= 235:
            return "letters"
    return None


async def type_address(device, events, document_requests, address=ADDRESS):
    await asyncio.sleep(0.8)
    if address_keyboard(await snapshot(device)) != "letters":
        raise RuntimeError("Expected the English address keyboard.")
    yield [0.06, 0.96]
    await asyncio.sleep(0.5)
    if address_keyboard(await snapshot(device)) != "numbers":
        raise RuntimeError("Expected the English numeric keyboard.")
    for character in address:
        if character == ".":
            yield [0.22, 0.865]
        elif character == ":":
            yield [0.25, 0.77]
        else:
            yield [((int(character) or 10) - 0.5) / 10, 0.675]
        # Wait for the key popover and address suggestions to settle.
        await asyncio.sleep(1.1)
    while not events.empty():
        events.get_nowait()
    # Discard requests from the browser restoring the previous tab at startup.
    document_requests.clear()


async def exercise(device, args, events, observed, document_requests):
    if args.reload:
        # Only a callback from this run confirms that Alook restored the page.
        # The refresh button's position opens a scanner on the home screen.
        await asyncio.sleep(1)
    if not args.reload or events.empty() or not test_button(await snapshot(device)):
        # First-generation SE, portrait, Alook 17.7 home and iOS English keyboard.
        try:
            async with asyncio.timeout(8):
                while not address_bar(await snapshot(device)):
                    await asyncio.sleep(0.35)
        except TimeoutError:
            raise RuntimeError("Expected the light Alook address bar on a portrait SE.") from None
        yield [0.32, 0.074]
        address = f"{args.lan[0]}:{args.lan[1]}" if args.lan else ADDRESS
        async for point in type_address(device, events, document_requests, address):
            yield point
        if args.https_target:
            return
        yield GO

    for action in ("load", "navigated" if args.navigate else "tap"):
        try:
            async with asyncio.timeout(15):
                event = await events.get()
                # Alook may restore the tab before the explicit refresh.
                while action != "load" and event.startswith("load-"):
                    observed[0] = event
                    event = await events.get()
        except TimeoutError:
            print(f"No {action} callback from the Alook test page.")
            return
        print(event, flush=True)
        await asyncio.sleep(0.7)
        image = await snapshot(device)
        point = test_button(image)
        if not point:
            print("Alook test button is not in the foreground.")
            return
        observed.append(event)
        with private_file(args.directory / f"{action}.png") as output:
            output.write(image)
        if action == "load":
            yield point


async def confirm_open(device, args, run_id):
    async with asyncio.timeout(12), DvtProvider(device) as dvt, ProcessControl(dvt) as processes:
        report = await current_report(device, processes)
        if not report or (report.get("run"), report.get("stage"), report.get("status")) != (run_id, "alook", "running"):
            raise RuntimeError("SE Browser has no matching Alook request.")
    reference = await snapshot(device)
    point = await locate_control(reference, "open")
    if point:
        async with app_taps(device, args, "browser", report["pid"]) as tap:
            await tap(point, reference)
        print("Confirmed Open for Alook.", flush=True)


async def open_refresh(device, tap, reference):
    await tap((0.5, 0.962), reference)
    await asyncio.sleep(0.6)
    menu = await snapshot(device)
    refresh = await locate_control(menu, "refresh")
    if not refresh:
        raise RuntimeError("Alook's Refresh control was not visible.")
    return refresh, menu


async def navigation_events(lines, pid, tap, point, reference, stages):
    pending = list(stages)
    terminal = ("WK native action declined", "WK redirect decision=0", "WK load failed",
                "WK load cancelled", "WK document committed", "WK load finished")
    await tap(point, reference)
    try:
        async with asyncio.timeout(25):
            async for line in lines:
                if not isinstance(line, str):
                    continue
                prefix, _, message = line.partition("LegacySE: ")
                if f"[{pid}]" not in prefix:
                    continue
                label = message.strip()
                if label == pending[0]:
                    pending.pop(0)
                    if not pending:
                        break
                elif len(pending) < len(stages) and label.startswith(terminal):
                    raise RuntimeError(f"Unexpected navigation while waiting for {pending[0]}.")
    except TimeoutError:
        pass
    if pending:
        raise RuntimeError(f"Missing Alook navigation event: {pending[0]}")


async def https_navigation(device, lines, pid, tap, point, reference, stages):
    await navigation_events(lines, pid, tap, point, reference,
                            [*stages, "WK response allowed", "WK document committed", "WK load finished"])
    await asyncio.sleep(0.8)
    frame = await snapshot(device)
    if not await locate_control(frame, "example"):
        raise RuntimeError("Expected the Example Domain heading and body in Alook.")
    return frame


async def check_playback(lines, pid, directory):
    # Ignore the restored tab until the new document has committed.
    committed = False
    positions = []
    player = None
    async with asyncio.timeout(75):
        async for line in lines:
            if not isinstance(line, str) or f"[{pid}]" not in line:
                continue
            if line.rstrip().endswith("LegacySE: WK document committed"):
                committed = True
                positions.clear()
                continue
            if not committed:
                continue
            match = re.search(r"SEMedia: (\d+) state (\d) (\d) (\d+\.\d+) ", line)
            if not match:
                continue
            media_id, playing, buffering, seconds = match.groups()
            if playing != "1" or buffering != "0":
                if player == media_id:
                    positions.clear()
                continue
            position = float(seconds)
            if player != media_id or (positions and not 0 < position - positions[-1] <= 5):
                positions.clear()
            player = media_id
            positions.append(position)
            if len(positions) >= 16 and position - positions[0] >= 30:
                with private_file(directory / "playback.json") as output:
                    output.write(json.dumps({"positions": positions}).encode("ascii") + b"\n")
                print("Alook played continuously for at least 30 seconds.")
                return
    raise RuntimeError("Media log ended before playback advanced for 30 seconds.")


async def restored_playback(device, directory):
    await check_display(device)
    async with SyslogService(device) as log:
        pid = await launch_app(device, "alook", True, environment={"SE_MEDIA_TRACE": "1"})
        await check_playback(log.watch(), pid, directory)


async def check_https(device, args, pid, tap, document_requests):
    reference = await snapshot(device)
    if address_keyboard(reference) != "numbers":
        raise RuntimeError("The address keyboard changed.")
    async with SyslogService(device) as log:
        lines = log.watch()
        if args.youtube:
            await tap(GO, reference)
            await check_playback(lines, pid, args.directory)
            return
        if args.reject_certificate:
            async with https_check.certificate_check(device, args.ssh_control, count=1):
                await navigation_events(lines, pid, tap, GO, reference, ["WK redirect decision=1", "WK load failed"])
            if document_requests != ["/"]:
                raise RuntimeError("Expected one Alook redirect request.")
            with private_file(args.directory / "tls.json") as output:
                result = {"redirectRequests": 1, "redirectAllowed": True, "untrustedCertificateRejected": True}
                output.write(json.dumps(result, indent=2).encode("ascii") + b"\n")
            print("Alook followed the redirect and rejected the untrusted certificate.")
            return
        frame = await https_navigation(device, lines, pid, tap, GO, reference, ["WK redirect decision=1"])
        if document_requests != ["/"]:
            raise RuntimeError("Expected one Alook redirect request.")
        if args.menu_refresh:
            point, menu = await open_refresh(device, tap, frame)
            await https_navigation(device, lines, pid, tap, point, menu, ["WK reloadFromOrigin adapted", "WK native action allowed"])
            if document_requests != ["/"]:
                raise RuntimeError("Refresh returned to the redirect entry.")
    with private_file(args.directory / "https.json") as output:
        result = {"redirectRequests": 1, "httpsDocument": True, "menuRefresh": args.menu_refresh}
        output.write(json.dumps(result, indent=2).encode("ascii") + b"\n")
    print("Alook HTTPS redirect and document OK." + (" Menu refresh OK." if args.menu_refresh else ""))


async def refresh_menu(device, args, tap, events, document_requests, expected):
    reference = await snapshot(device)
    if not test_button(reference):
        raise RuntimeError("The Alook test page is not in the foreground.")
    refresh, menu = await open_refresh(device, tap, reference)
    if not document_requests:
        raise RuntimeError("Missing the document request for the current Alook page.")
    target = document_requests[-1]
    if args.navigate and not target.endswith("/next"):
        raise RuntimeError("Expected the second Alook document before refreshing.")
    count = len(document_requests)
    while not events.empty():
        events.get_nowait()
    await tap(refresh, menu)
    try:
        event = await asyncio.wait_for(events.get(), 15)
    except TimeoutError:
        event = None
    requests = document_requests[count:].count(target)
    result = {"documentRequests": requests, "callback": event}
    with private_file(args.directory / "refresh.json") as output:
        output.write(json.dumps(result, indent=2).encode("utf-8") + b"\n")
    action = "navigated" if args.navigate else "load"
    if event != f"{action}-{expected}" or not requests:
        raise RuntimeError(f"Alook menu refresh returned {requests} document requests and callback {event!r}.")
    print(f"Alook menu refresh OK ({expected}).")


async def open_scheme(device, args):
    await preflight(device, True)
    run_id = str(uuid4())
    if args.scheme == "resume":
        async with asyncio.timeout(12), DvtProvider(device) as dvt, ProcessControl(dvt) as processes:
            report = await current_report(device, processes)
            if not report or report.get("stage") != "alook" or report.get("status") != "running":
                raise RuntimeError("No pending Alook request in SE Browser.")
            run_id = str(UUID(str(report.get("run"))))
    engine = "legacy" if args.system else "modern"
    expected = {f"load-{engine}", f"navigated-{engine}"}
    async with fixture(device, args.ssh_control, run_id, args.expected_agent) as (events, _):
        if args.scheme != "resume":
            async with asyncio.timeout(20), DvtProvider(device) as dvt, ProcessControl(dvt) as processes:
                await check_previous_window(device, processes)
                environment = {"SE_REPORT": run_id, "SE_ALOOK": args.scheme}
                await processes.launch(APPS["browser"], environment=environment, kill_existing=True)
        if args.tap_helper:
            await asyncio.sleep(2)
            if events.empty():
                await confirm_open(device, args, run_id)
        else:
            print("Waiting for Alook. Choose Open if iOS asks to open the browser.", flush=True)
        received = set()
        try:
            async with asyncio.timeout(20 if args.tap_helper else 120):
                while received != expected:
                    event = await events.get()
                    if event not in expected:
                        raise RuntimeError(f"Expected {engine}, received {event}.")
                    received.add(event)
        except TimeoutError:
            raise RuntimeError(f"Missing Alook events: {sorted(expected - received)}. "
                               "Use --scheme resume if the Open prompt is still visible.") from None
        async with asyncio.timeout(12), DvtProvider(device) as dvt, ProcessControl(dvt) as processes:
            pid = await processes.process_identifier_for_bundle_identifier(APPS["alook"])
            if not pid:
                raise RuntimeError("Alook exited before the result check.")
            with private_file(args.directory / "navigation.txt") as output:
                output.write(("\n".join(sorted(received)) + "\n").encode("ascii"))
            print(f"Alook load and navigation OK ({engine}).")


def motion_page(label, color, offset):
    style = f"<style>body{{background:{color};font:13px/22px Helvetica}}</style>"
    row = f"<div>{label} 1234567890 ABC abc iOS Retina</div>"
    # The first tap establishes state that a second execution cannot reproduce.
    probe = f"""<style>button{{position:fixed;left:0;top:0}}</style>
    <script>
    let marked = false;
    document.querySelector('button').onclick = function() {{
        if (!marked) {{
            marked = true;
            window.scrollTo(0, {offset});
            this.textContent = 'Marked';
        }} else if (Math.abs(window.scrollY - {offset}) <= 1) {{
            report('tap');
        }}
    }};
    </script>"""
    return (style + row * 420 + probe).encode("ascii")


async def capture_drag(device, tap, points):
    frame = await snapshot(device)
    if not test_button(frame):
        raise RuntimeError("Alook history test page disappeared.")
    frames = [frame]
    async with asyncio.TaskGroup() as tasks:
        tasks.create_task(tap(points, frame))
        await asyncio.sleep(0.29)
        for _ in range(12):
            frames.append(await snapshot(device))
    await asyncio.sleep(1.2)
    frames.append(await snapshot(device))
    return frames


def check_transition(frames, direction, *, switched=False, destination=1):
    # Count the mint and yellow page backgrounds along a horizontal scanline.
    samples = []
    for data in frames:
        with Image.open(BytesIO(data)) as image:
            rgb = image.convert("RGB")
            row = [rgb.getpixel((x, 490)) for x in range(0, 640, 4)]
            samples.append((sum(g > r + 20 for r, g, b in row), sum(r > b + 30 for r, g, b in row)))
    if switched:
        # Detaching a tab evicts its destination snapshot. The outgoing
        # document should still slide partially offscreen before navigation.
        outgoing = 1 - destination
        if not any(5 <= sample[outgoing] <= 145 for sample in samples[1:-1]):
            raise RuntimeError(f"No motion after switching tabs during {direction}.")
    elif not any(min(sample) >= 5 for sample in samples):
        raise RuntimeError(f"No overlapping pages during {direction}.")
    if samples[-1][destination] < 100:
        raise RuntimeError(f"Unexpected page after {direction}.")


def check_scroll(frames):
    # Five identical 44-pixel lines keep the same edge energy at every scroll offset.
    contrast = []
    before = None
    moved = False
    for data in frames:
        with Image.open(BytesIO(data)) as image:
            area = image.crop((60, 800, 580, 1020)).convert("L")
            edges = ImageChops.difference(area, ImageChops.offset(area, 1, 0))
            contrast.append(ImageStat.Stat(edges).rms[0])
            if before is None:
                before = area
            elif ImageStat.Stat(ImageChops.difference(before, area)).rms[0] > 10:
                moved = True
    if not moved or min(contrast) < contrast[0] * 0.85:
        raise RuntimeError("The page did not scroll or text lost contrast during scrolling.")
    return contrast


def check_tab_grid(frame, *, second):
    # Portrait Alook 17.7 places the first two cards in the bottom row.
    with Image.open(BytesIO(frame)) as image:
        rgb = image.convert("RGB")
        for x, y in [(100, 670), (240, 670)]:
            if max(abs(a - b) for a, b in zip(rgb.getpixel((x, y)), (18, 125, 173))) > 18:
                raise RuntimeError("Expected the test page in the first Alook card.")
        for point in [(150, 330), (470, 330), (320, 800)]:
            if max(rgb.getpixel(point)) > 110:
                raise RuntimeError("Expected a single row of Alook cards.")
        if second:
            if min(rgb.getpixel((495, 915))) < 200 or min(rgb.getpixel((595, 608))) > 160:
                raise RuntimeError("Expected the new home card and its close button.")
        elif max(rgb.getpixel((495, 915))) > 110:
            raise RuntimeError("Start the tab test with one Alook window.")


async def cycle_tabs(device, tap):
    async def press(point, frame):
        await tap(point, frame)
        await asyncio.sleep(1)
        return await snapshot(device)

    frame = await snapshot(device)
    if not test_button(frame):
        raise RuntimeError("Expected the Alook test page.")
    grid = await press([0.70, 0.96], frame)
    check_tab_grid(grid, second=False)
    home = await press([0.50, 0.96], grid)
    if not address_bar(home) or test_button(home):
        raise RuntimeError("Alook did not open a new tab.")
    grid = await press([0.70, 0.96], home)
    check_tab_grid(grid, second=True)
    original = await press([0.26, 0.65], grid)
    if not test_button(original):
        raise RuntimeError("Alook did not restore the original tab.")
    grid = await press([0.70, 0.96], original)
    check_tab_grid(grid, second=True)
    grid = await press([0.93, 0.535], grid)
    check_tab_grid(grid, second=False)
    if not test_button(await press([0.26, 0.65], grid)):
        raise RuntimeError("Alook lost the original page after closing the new tab.")


async def check_history(device, args):
    # Separate ports give each history entry its own callback queue.
    depth = args.history_depth
    pages = []
    async with asyncio.timeout((150 if args.tabs else 90) * depth), AsyncExitStack() as stack:
        for index in range(depth):
            port = PORT + 2 * index
            color = "#fff0c7" if index % 2 else "#c5f6ef"
            html = motion_page(f"PAGE {index + 1}", color, 637 + 884 * index)
            pages.append(await stack.enter_async_context(
                fixture(device, args.ssh_control, loopback_port=port, extra_html=html)))
        await check_display(device)
        pid = await launch_app(device, "alook", True)
        await asyncio.sleep(5)
        callbacks = []
        async with app_taps(device, args, "alook", pid) as tap, capture_session(device):
            for index, (events, requests) in enumerate(pages):
                frame = await snapshot(device)
                if not address_bar(frame) and not test_button(frame):
                    done = await locate_control(frame, "storage")
                    if done:
                        await tap(done, frame)
                        await asyncio.sleep(0.6)
                        frame = await snapshot(device)
                if not (address_bar(frame) or test_button(frame)):
                    raise RuntimeError("Expected the Alook address bar or test page.")
                await tap([0.32, 0.074], frame)
                async for point in type_address(device, events, requests, f"127.0.0.1:{PORT + 2 * index}"):
                    await tap(point, await snapshot(device))
                await tap(GO, await snapshot(device))
                if await asyncio.wait_for(events.get(), 10) != "load-modern":
                    raise RuntimeError("Expected a Yozora test page.")
                print(f"Loaded history document {index + 1}.", flush=True)
                await asyncio.sleep(2)
                frame = await snapshot(device)
                button = test_button(frame)
                if not button:
                    raise RuntimeError("History marker missing.")
                await tap(button, frame)
                await asyncio.sleep(0.8)

            check_transition(await capture_drag(device, tap, [0.18, 0.55, 0.33, 0.55]), "cancel",
                             destination=(depth - 1) % 2)
            backward = [(0.18, 0.82, "back", i) for i in reversed(range(depth - 1))]
            forward = [(0.82, 0.18, "forward", i) for i in range(1, depth)]
            for start, end, direction, index in (backward + forward) * 2:
                target = pages[index]
                if any(not events.empty() for events, _ in pages):
                    raise RuntimeError("Unexpected page callback before swipe.")
                if args.tabs:
                    await cycle_tabs(device, tap)
                    print(f"Tab cycle before {direction} OK.", flush=True)
                frames = await capture_drag(device, tap, [start, 0.55, end, 0.55])
                check_transition(frames, direction, switched=args.tabs or depth > 2, destination=index % 2)
                if not target[0].empty() or target[1] != ["/"]:
                    raise RuntimeError(f"Document {index + 1} loaded again on {direction}.")
                button = test_button(frames[-1])
                if not button:
                    raise RuntimeError(f"History marker missing after {direction}.")
                await tap(button, frames[-1])
                event = await asyncio.wait_for(target[0].get(), 5)
                if event != "tap-modern":
                    raise RuntimeError(f"Unexpected {direction} callback: {event}")
                print(f"{direction} to document {index + 1} OK.", flush=True)
                callbacks.append([direction, event])
            contrast = check_scroll(await capture_drag(device, tap, [0.52, 0.78, 0.52, 0.23]))
            with private_file(args.directory / "contrast.json") as output:
                output.write(json.dumps(contrast).encode("ascii") + b"\n")
        with private_file(args.directory / "events.json") as output:
            output.write(json.dumps(callbacks, indent=2).encode("ascii") + b"\n")
        print(f"Alook on iOS {device.product_version}: two back/forward cycles across {depth} pages OK.")


async def check_address(device, args, pid=None):
    expected = "legacy" if args.system else "modern"
    action = "navigated" if args.navigate else "tap"
    expected_events = [f"load-{expected}", f"{action}-{expected}"]
    async with asyncio.timeout(120), fixture(
        device, args.ssh_control, expected_agent=args.expected_agent, navigate=args.navigate, redirect=args.redirect,
        https_target=args.https_target, lan=args.lan
    ) as (events, document_requests):
        if pid is None and (args.restart or args.compare):
            await check_display(device)
            environment = {"SE_MEDIA_TRACE": "1"} if args.youtube else None
            pid = await launch_app(device, "alook", args.restart, environment=environment)
            # Alook can present a temporary address bar while restoring the last tab.
            await asyncio.sleep(4)
        observed = []
        actions = exercise(device, args, events, observed, document_requests)
        if args.tap_helper:
            async with app_taps(device, args, "alook", pid) as tap, capture_session(device):
                reference = await snapshot(device)
                if not address_bar(reference) and not test_button(reference):
                    done = await locate_control(reference, "storage")
                    if done:
                        await tap(done, reference)
                        await asyncio.sleep(0.6)
                async for point in actions:
                    reference = await snapshot(device)
                    if observed and test_button(reference) != point:
                        raise RuntimeError("The Alook test button moved.")
                    if not observed and point[1] < 0.65 and not address_bar(reference):
                        raise RuntimeError("The Alook address bar moved.")
                    if not observed and point[1] >= 0.65:
                        keyboard = "letters" if point == [0.06, 0.96] else "numbers"
                        if address_keyboard(reference) != keyboard:
                            raise RuntimeError("The address keyboard changed.")
                    try:
                        await tap(point, reference)
                    except FrameChanged:
                        # Address suggestions may arrive after the keyboard has settled.
                        if observed or point[1] < 0.65:
                            raise
                        await asyncio.sleep(0.8)
                        reference = await snapshot(device)
                        if address_keyboard(reference) != keyboard:
                            raise
                        await tap(point, reference)
                if args.https_target:
                    await check_https(device, args, pid, tap, document_requests)
                    return pid
                with private_file(args.directory / "events.json") as output:
                    result = {"callbacks": observed, "documentRequests": len(document_requests)}
                    if args.lan:
                        result["transport"] = "lan"
                    if args.redirect:
                        result["redirectRequests"] = document_requests.count("/")
                        result["destinationRequests"] = len(document_requests) - result["redirectRequests"]
                    output.write(json.dumps(result, indent=2).encode("ascii") + b"\n")
                if args.redirect and (not result["redirectRequests"] or not result["destinationRequests"]):
                    raise RuntimeError("Alook did not complete the HTTP 302 redirect.")
                if args.menu_refresh and observed == expected_events:
                    await refresh_menu(device, args, tap, events, document_requests, expected)
        else:
            await interact(device, APPS["alook"], [], actions=actions)
    if observed != expected_events:
        raise RuntimeError(f"Expected {expected_events}, received {observed}.")
    return pid


def switch_checkpoint(device, args):
    return args.directory / (device_alias(device.udid) + ".switch")


async def restore_switch(device, args):
    checkpoint = switch_checkpoint(device, args)
    key = "Enabled"
    if checkpoint.with_suffix(".jit").is_file():
        checkpoint = checkpoint.with_suffix(".jit")
        key = "JIT"
    if not checkpoint.is_file():
        raise RuntimeError("No pending switch restoration for this device in the selected directory.")
    value = checkpoint.read_bytes()
    if value not in (b"on", b"off"):
        raise RuntimeError("Invalid switch checkpoint.")
    await set_preference(device, args, value == b"on", key=key)
    await notify_change(device)
    checkpoint.unlink()
    print("Restored the original Yozora switch.")


async def check_jit_fallback(device, args):
    # Subscribe before launch. The entitlement check may run before launch_app returns.
    rejected = set()

    async def collect(log):
        async for line in log.watch():
            if not isinstance(line, str):
                continue
            prefix, _, reason = line.partition("LegacySE: ")
            if reason.strip() == "JIT host entitlement unavailable":
                match = re.search(r"\[(\d+)\]", prefix)
                if match:
                    rejected.add(int(match[1]))

    checkpoint = switch_checkpoint(device, args).with_suffix(".jit")
    try:
        await set_preference(device, args, True, key="JIT", checkpoint=checkpoint)
        async with SyslogService(device) as log:
            watcher = asyncio.create_task(collect(log))
            try:
                pid = await check_address(device, args)
            finally:
                watcher.cancel()
                with suppress(asyncio.CancelledError):
                    await watcher
        if pid not in rejected:
            raise RuntimeError("Alook did not report a missing JIT entitlement. Execution mode unconfirmed.")
        with private_file(args.directory / "jit.json") as output:
            result = {"ios": device.product_version, "pid": pid, "jitRequested": True,
                      "mode": "interpreter", "reason": "JIT host entitlement unavailable"}
            output.write(json.dumps(result, indent=2).encode("ascii") + b"\n")
        print("Alook used the Yozora interpreter with JIT requested.")
    finally:
        if checkpoint.exists():
            await restore_switch(device, args)


async def compare_engines(device, args):
    system = argparse.Namespace(**vars(args))
    system.directory = args.directory / "system"
    system.system = True
    system.directory.mkdir(mode=0o700)
    checkpoint = switch_checkpoint(device, args)
    try:
        await set_preference(device, args, False, checkpoint=checkpoint)
        if not system.restart:
            await notify_change(device)
        pid = await check_address(device, system)
        if not pid:
            raise RuntimeError("Missing Alook process after the system check.")
        await set_preference(device, args, True)
        await notify_change(device)
        await asyncio.sleep(2)
        await check_address(device, args, pid)
        print("Both engines passed in the same Alook process.")
    finally:
        if checkpoint.exists():
            try:
                await restore_switch(device, args)
            except Exception:
                print("Reconnect this phone and run --restore-switch with the same result directory.", file=sys.stderr)
                raise


async def run(args):
    if not args.restore_switch:
        args.directory.mkdir(mode=0o700)
    async with usb_device() as device:
        if args.lan:
            args.lan = await lan_endpoints(device, args)
        if args.restore_video:
            await restored_playback(device, args.directory)
        elif args.history:
            await check_history(device, args)
        elif args.restore_switch:
            await restore_switch(device, args)
        elif args.scheme:
            async with asyncio.timeout(180):
                await open_scheme(device, args)
        elif args.compare:
            await compare_engines(device, args)
        elif args.jit_fallback:
            await check_jit_fallback(device, args)
        else:
            await check_address(device, args)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--ssh-control", type=Path, help="Use an existing OpenSSH control socket for the USB phone")
    parser.add_argument("--lan", nargs=2, metavar=("INTERFACE", "PORT"), help="Serve HTTP on a private Mac interface")
    parser.add_argument("--system", action="store_true", help="Expect the system engine")
    parser.add_argument("--user-agent", help="Expected explicit Alook User-Agent for the Yozora engine")
    parser.add_argument("--reload", action="store_true", help="Wait for automatic restoration of the test tab")
    navigation = parser.add_mutually_exclusive_group()
    parser.add_argument("--tabs", action="store_true", help="Cycle Alook tabs before each history swipe")
    parser.add_argument("--history-depth", type=int, choices=range(2, 8), default=2,
                        help="Number of documents in the Alook history test")
    navigation.add_argument("--history", action="store_true", help="Swipe back and forward twice in Alook")
    navigation.add_argument("--youtube", metavar="VIDEO_ID", help="Check 30 seconds of continuous playback")
    navigation.add_argument("--restore-video", action="store_true", help="Cold start and check the restored video tab")
    navigation.add_argument("--navigate", action="store_true", help="Tap through to a second document before refreshing")
    navigation.add_argument("--redirect", action="store_true", help="Follow an HTTP 302 before tapping the test page")
    navigation.add_argument("--https-redirect", action="store_true", help="Verify an explicit redirect to https://example.org/")
    navigation.add_argument("--reject-certificate", action="store_true", help="Verify rejection of an untrusted USB TLS endpoint")
    parser.add_argument("--menu-refresh", action="store_true",
                        help="Verify a document request and callback after refreshing from Alook's menu")
    parser.add_argument("--restart", action="store_true", help="Relaunch after installing or removing a package")
    parser.add_argument("--jit-fallback", action="store_true", help="Check interpreter fallback in Alook without dynamic signing")
    parser.add_argument("--compare", action="store_true", help="Start with system WebKit, then enable Yozora in the same process")
    navigation.add_argument("--restore-switch", action="store_true", help="Restore the switch after an interrupted comparison")
    parser.add_argument("--scheme", choices=("url", "host", "resume"), help="Open or resume the Alook page check")
    parser.add_argument("--tap-helper", nargs=2, metavar=("BINARY", "SHA256"), help="Tap through USB SSH")
    options = parser.parse_args()
    if options.restore_video and (not options.restart or options.lan or options.system or options.reload
                                  or options.compare or options.jit_fallback or options.scheme or options.menu_refresh
                                  or options.user_agent or options.tap_helper):
        parser.error("Use --restore-video with --restart on a saved video tab.")
    if options.lan:
        interface, port = options.lan
        if (not interface.startswith("en") or not interface[2:].isdecimal()
                or not port.isdecimal() or len(port) > 5 or not 1024 <= int(port) <= 65535):
            parser.error("Use --lan with a Mac interface such as en0 and a port from 1024 to 65535.")
        if (not options.tap_helper or options.scheme or options.reload or options.restore_switch
                or options.https_redirect or options.reject_certificate or options.youtube is not None):
            parser.error("Use --lan with --tap-helper and an HTTP address-bar check.")
    if options.restore_switch and (not options.ssh_control or options.compare or options.scheme or options.tap_helper
                                   or options.restart or options.reload or options.system or options.user_agent):
        parser.error("Use --restore-switch with the interrupted comparison directory and --ssh-control.")
    if options.user_agent is not None and (options.system or not options.user_agent
                                          or not options.user_agent.isascii() or not options.user_agent.isprintable()):
        parser.error("--user-agent requires a printable ASCII value and the Yozora engine.")
    options.expected_agent = MOBILE_AGENT if options.user_agent is None else options.user_agent.encode("ascii")
    if options.tap_helper and not options.ssh_control:
        parser.error("Use --tap-helper with --ssh-control.")
    if options.jit_fallback and (not options.restart or not options.tap_helper or options.compare or options.scheme
                                 or options.restore_switch or options.system or options.reload or options.https_redirect
                                 or options.reject_certificate):
        parser.error("Use --jit-fallback with --restart, --tap-helper and a fresh HTTP page.")
    if options.compare and (not options.tap_helper or options.system or options.scheme or options.reload):
        parser.error("Use --compare with --tap-helper and a fresh address-bar check.")
    if options.navigate and not options.menu_refresh:
        parser.error("Use --navigate with --menu-refresh.")
    if options.history_depth != 2 and (not options.history or options.tabs):
        parser.error("Use --history-depth with --history in a single tab.")
    if options.tabs and not options.history:
        parser.error("Use --tabs with --history.")
    if options.history and (not options.tap_helper or not options.restart or options.lan or options.scheme
                            or options.compare or options.jit_fallback or options.menu_refresh or options.reload
                            or options.system or options.user_agent):
        parser.error("Use --history with --restart, --tap-helper and the default Yozora User-Agent.")
    options.https_target = None
    if options.youtube is not None:
        if (not re.fullmatch(r"[A-Za-z0-9_-]{11}", options.youtube)
                or options.menu_refresh or options.compare or options.jit_fallback):
            parser.error("Use --youtube with an 11-character video ID and a fresh playback check.")
        options.https_target = f"https://m.youtube.com/watch?v={options.youtube}".encode("ascii")
    if options.https_redirect:
        options.https_target = b"https://example.org/"
    if options.reject_certificate:
        if options.menu_refresh:
            parser.error("--reject-certificate ends at the TLS handshake.")
        options.https_target = f"https://127.0.0.1:{https_check.PORT}/".encode("ascii")
    if options.https_target and (not options.restart or not options.tap_helper or options.system or options.reload
                                 or options.scheme or options.user_agent):
        parser.error("HTTPS checks require --restart, --tap-helper and the default Yozora User-Agent.")
    if options.redirect and (not options.tap_helper or options.scheme or options.reload):
        parser.error("Use --redirect with --tap-helper and a fresh address-bar load.")
    if options.menu_refresh and (not options.tap_helper or options.scheme):
        parser.error("Use --menu-refresh with --tap-helper and the address-bar test.")
    if options.scheme and (options.reload or options.restart):
        parser.error("Use --scheme for a running or newly opened host with the selected plugin version.")
    logging.disable(logging.CRITICAL)
    try:
        asyncio.run(run(options))
    except TimeoutError:
        sys.exit("Alook: timed out running the USB test.")
    except (OSError, RuntimeError, ValueError) as error:
        sys.exit(f"Alook: {error}")
    except Exception as error:
        sys.exit(f"Alook: {type(error).__name__}")
