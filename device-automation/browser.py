#!/usr/bin/env python3
"""Exercise SE Browser on the paired iPhone and save named screenshots."""

import argparse
import asyncio
from io import BytesIO
import logging
from pathlib import Path
import plistlib
import re
import sys
from tempfile import TemporaryDirectory
from uuid import uuid4
from xml.parsers.expat import ExpatError

from PIL import Image

from device import (
    APPS, SAFARI_SERVICE_BUNDLE, DvtProvider, HouseArrestService, ProcessControl, ScreenshotService, add_ssh_options,
    display_power, launch_app, manage_deb, private_file, require_developer_image, usb_device,
)
from ui import check_display, interact
from tap import app_taps, capture_session, locate_control, snapshot
from https_check import certificate_check
from yozora_preference import set_preference


def check_window(data):
    # Compatibility mode still returns a full-sized screenshot, with black bars.
    with Image.open(BytesIO(data)) as image:
        if image.size != (640, 1136):
            raise RuntimeError("Expected the first-generation SE portrait screen.")
        if image.convert("L").getextrema()[1] < 18:
            raise RuntimeError("USB returned a black frame. Screen content could not be verified.")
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
        data = await snapshot(device)
        with private_file(directory / f"{name}.png") as output:
            output.write(data)
        print(name, flush=True)
        if name in {"wk", "ui"}:
            check_window(data)
        return directory / f"{name}.png"

    # Coordinates are relative to the full 320 x 568 pt window.
    if safari_only:
        for stage, point in (("closed", [0.077, 0.068]), ("returned", [0.22, 0.18])):
            # Leave room above the target for the device's bandwidth overlay.
            yield [0.89, 0.094]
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
    stores = await capture("stores", 10)
    if not system:
        script = Path(__file__).with_name("browser-results.js")
        process = await asyncio.create_subprocess_exec("osascript", "-l", "JavaScript", script, stores, "--stores")
        if await process.wait():
            raise RuntimeError("Check the Stores result before continuing to HTTPS.")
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


async def load_report(files, path):
    # The app can replace the file between AFC's size lookup and its read.
    for attempt in range(3):
        data = await files.get_file_contents(path)
        try:
            return plistlib.loads(data)
        except (plistlib.InvalidFileException, ExpatError):
            if attempt == 2:
                raise RuntimeError("Invalid SE Browser result file.") from None
            await asyncio.sleep(0.1)


async def read_report(device, processes, directory, name, run_id, pid, expected, previous=None, *, controls=None):
    bundle = APPS["browser"]
    path = "/Documents/SE-Result.plist"
    stage = "launch"
    check_prompt = getattr(controls, "tap_helper", None)
    try:
        async with asyncio.timeout(28), await HouseArrestService.create(device, bundle, documents_only=True) as files:
            while True:
                if await files.exists(path):
                    record = await load_report(files, path)
                    if not isinstance(record, dict):
                        raise RuntimeError("Unexpected SE Browser result format.")
                    if record.get("run") == run_id:
                        stage = record.get("stage")
                        status = record.get("status")
                        if record.get("pid") != pid or not isinstance(stage, str) or not re.fullmatch(
                            r"window|inactive|background|no-key-window|active|native|System|Yozora|"
                            r"runtime|jit-(?:active|idle|unavailable|off|reserved|errno-[0-9]{1,3})|before|after|disabled|enabled|"
                            r"bridge|login|safari(?:-modern|-legacy)?|https|tls-reject|tls-trusted|"
                            r"(?:wk|ui)-(?:login|return)|return-interrupted|loaded|input|copy|username|"
                            r"password|editing|loopback|post|stores|documents|(?:store|document)-[1-7]", stage
                        ):
                            raise RuntimeError("Unexpected SE Browser report.")
                        if status not in ("running", "passed"):
                            raise RuntimeError(f"SE Browser failed at {stage}.")
                        if check_prompt and stage in ("inactive", "no-key-window", "return-interrupted"):
                            # Allow the system alert to finish animating before matching its controls.
                            await asyncio.sleep(0.6)
                            reference = await snapshot(device)
                            done = await locate_control(reference, "storage")
                            if done:
                                async with app_taps(device, controls, "browser", pid) as tap:
                                    await tap(done, reference)
                                print("Dismissed the storage alert.", flush=True)
                            check_prompt = False
                        if status == "passed" and stage == expected:
                            current = await processes.process_identifier_for_bundle_identifier(bundle)
                            # iOS 9 can serialize a boxed Objective-C BOOL as an integer.
                            if record.get("active") != 1 or current != pid:
                                raise RuntimeError("SE Browser lost foreground state or changed processes.")
                            with private_file(directory / f"{name}.plist") as output:
                                fields = ("run", "pid", "active", "stage", "status")
                                plistlib.dump({key: record[key] for key in fields}, output)
                            return
                        if status == "passed" and stage != previous:
                            raise RuntimeError(f"Expected {expected}, got {stage}.")
                await asyncio.sleep(0.5)
    except TimeoutError:
        raise RuntimeError(f"Timed out waiting for {expected}, last stage {stage}.") from None


async def check_removal(device, processes, directory, transport, report=False):
    bundle = APPS["browser"]
    cycle = getattr(transport, "cycle", False)
    if cycle and not report:
        raise ValueError("Live switch checks require application reports.")
    environment = {"SE_RESTORE": "cycle" if cycle else "1"}
    if report:
        environment["SE_REPORT"] = str(uuid4())
    async with asyncio.timeout(12):
        pid = await processes.launch(bundle, environment=environment, kill_existing=True)
    previous = None
    for stage in ("before", "after"):
        if report:
            run_id = environment["SE_REPORT"]
            await read_report(device, processes, directory, stage, run_id, pid, stage, previous, controls=transport)
            previous = stage
        else:
            await asyncio.sleep(5)
            async with asyncio.timeout(5):
                if await processes.process_identifier_for_bundle_identifier(bundle) != pid:
                    raise RuntimeError("SE Browser exited during the uninstall check.")
            await check_result(device, directory / f"{stage}.png", "uninstall", stage)
        if stage == "before":
            if cycle:
                try:
                    await set_preference(device, transport, False)
                    await read_report(device, processes, directory, "disabled", run_id, pid, "disabled", "before")
                finally:
                    await set_preference(device, transport, True)
                await read_report(device, processes, directory, "enabled", run_id, pid, "enabled", "disabled")
                previous = "enabled"
                print("WK and UI switched off and back on in the same process.", flush=True)
            await manage_deb(device, transport, "purge")
    print("WK and UI restored in the same SE Browser process.")


async def preflight(device, report):
    if not report:
        await check_display(device)
        return
    power = await display_power(device)
    if not all(power.values()):
        raise RuntimeError("SE Browser reports require an active display.")
    await require_developer_image(device)


async def current_report(device, processes):
    bundle = APPS["browser"]
    pid = await processes.process_identifier_for_bundle_identifier(bundle)
    if not pid:
        return
    path = "/Documents/SE-Result.plist"
    async with await HouseArrestService.create(device, bundle, documents_only=True) as files:
        if not await files.exists(path):
            return
        previous = await load_report(files, path)
    if isinstance(previous, dict) and previous.get("pid") == pid:
        return previous


async def check_previous_window(device, processes):
    previous = await current_report(device, processes)
    if previous and previous.get("stage") in ("window", "inactive", "background", "no-key-window"):
        raise RuntimeError("The previous SE Browser window is still inactive. Leaving its process running.")


async def stop_safari_service(processes):
    # The remote view can outlive SE Browser and retain the previous installation.
    bundle = SAFARI_SERVICE_BUNDLE
    pid = await processes.process_identifier_for_bundle_identifier(bundle)
    if not pid:
        return
    if pid <= 1 or await processes.process_identifier_for_bundle_identifier(bundle) != pid:
        raise RuntimeError("SafariViewService changed during the check.")
    # iOS 9 and 10 use killPid: for developer process control.
    await processes.service.kill_pid_(pid)
    while await processes.process_identifier_for_bundle_identifier(bundle) == pid:
        await asyncio.sleep(0.2)
    print("Stopped the previous SafariViewService.")


async def check_in_app(device, directory, check, transport, report=False, system=False):
    async with asyncio.timeout(12) as setup, DvtProvider(device) as dvt, ProcessControl(dvt) as processes:
        if report:
            await check_previous_window(device, processes)
        if check == "safari" and getattr(transport, "restart_service", False):
            await stop_safari_service(processes)
        setup.reschedule(None)
        if check == "uninstall":
            await check_removal(device, processes, directory, transport, report)
            return
        apis = ("UIKit",) if check == "native" else ("WK", "UI")
        if check in {"stores", "login", "safari", "https"}:
            apis = ("WK",)
        for index, api in enumerate(apis):
            if index:
                await preflight(device, report)
            environment = {f"SE_{check.upper()}": api}
            if check == "native" and getattr(transport, "jit_probe", False):
                environment["SE_JIT_PROBE"] = "1"
            if check == "page" and getattr(transport, "jit", None):
                environment["SE_JIT"] = "jit-" + transport.jit
                if transport.early_jit:
                    environment["SE_EARLY_JIT"] = "1"
            if report:
                environment["SE_REPORT"] = str(uuid4())
            async with asyncio.timeout(12):
                pid = await processes.launch(APPS["browser"], environment=environment, kill_existing=True)
            name = check if len(apis) == 1 else f"{api.lower()}-{check}"
            if report:
                expected = "jit-reserved" if "SE_JIT_PROBE" in environment else check
                if check == "page":
                    expected = "System" if system else "Yozora"
                    expected = environment.get("SE_JIT", expected)
                elif check == "safari":
                    expected = "safari-legacy" if system else "safari-modern"
                await read_report(device, processes, directory, name, environment["SE_REPORT"], pid, expected,
                                  controls=transport)
            else:
                await asyncio.sleep(10 if check in {"stores", "documents"} else 7)
                await check_result(device, directory / f"{name}.png", check, api.lower())
            if check != "https":
                labels = {"login": "Frame bridge, WK and UI login return", "safari": "Safari load and cookie"}
                print(labels.get(check, f"{api} {expected if report else check}"), "OK", flush=True)


async def run(directory, system, safari_only=False, in_app=None, transport=None, report=False):
    directory.mkdir(mode=0o700)
    async with asyncio.timeout(240), usb_device() as device:
        await preflight(device, report)
        if in_app == "https":
            with TemporaryDirectory(dir=directory) as scratch:
                try:
                    async with certificate_check(device, transport.ssh_control):
                        await check_in_app(device, Path(scratch), in_app, transport, report, system)
                except ExceptionGroup as errors:
                    raise errors.exceptions[0] from None
                (Path(scratch) / "https.plist").rename(directory / "https.plist")
            print("WK and UI HTTPS load and certificate rejection OK.")
            return
        if in_app:
            await check_in_app(device, directory, in_app, transport, report, system)
            return
        pid = await launch_app(device, "browser", True)
        actions = browser_actions(device, directory, system, safari_only)
        if getattr(transport, "tap_helper", None):
            await asyncio.sleep(1.5)
            async with app_taps(device, transport, "browser", pid) as tap, capture_session(device):
                async for point in actions:
                    await tap(point, await snapshot(device))
        else:
            await interact(device, APPS["browser"], [], actions=actions)
    print(f"Review the page results in {directory}.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="New directory for screenshots")
    parser.add_argument("--system", action="store_true", help="Run the switch-off or uninstall sequence")
    parser.add_argument("--report", action="store_true", help="Collect application results over USB file sharing")
    parser.add_argument("--cycle", action="store_true", help="Check live switch off and on before uninstalling")
    parser.add_argument("--restart-service", action="store_true", help="Start SafariViewService fresh after installation")
    parser.add_argument("--jit", choices=["active", "off", "unavailable"], help="Check the JavaScriptCore mode after a script runs")
    parser.add_argument("--early-jit", action="store_true", help="Initialize the test engine before UIApplicationMain")
    parser.add_argument("--jit-probe", action="store_true", help="Check one native JIT page in a separate UIKit-only launch")
    parser.add_argument("--tap-helper", nargs=2, metavar=("BINARY", "SHA256"))
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--safari", action="store_true", help="Check Safari presentation, dismissal and sign-in return")
    for name, description in (("native", "UIKit window only"), ("page", "Engine attachment and JavaScript"),
                              ("editing", "Text and password edit menus"), ("post", "Binary POST and redirect"),
                              ("stores", "Private WK store isolation"),
                              ("login", "Check frame origins and return from WK and UI sign-in"),
                              ("https", "Check trusted HTTPS and rejection of a local self-signed certificate"),
                              ("documents", "Document encodings, reload and back/forward history"),
                              ("uninstall", "Remove Yozora and check both active views in SE Browser")):
        modes.add_argument(f"--{name}", dest="in_app", action="store_const", const=name, help=description)
    add_ssh_options(parser, required=False)
    options = parser.parse_args()
    if options.safari and options.report:
        options.in_app = "safari"
    if options.restart_service and options.in_app != "safari":
        parser.error("Use --restart-service with --safari --report.")
    if options.jit and (options.in_app != "page" or options.system or not options.report):
        parser.error("Use --jit with --page --report on the Yozora engine.")
    if options.early_jit and options.jit not in {"active", "unavailable"}:
        parser.error("Use --early-jit with --page --report and --jit active or unavailable.")
    if options.jit_probe and options.in_app != "native":
        parser.error("Use --jit-probe with --native --report.")
    if options.in_app == "https" and options.ssh_host:
        parser.error("Use --ssh-usb or --ssh-control for the loopback TLS endpoint.")
    if options.tap_helper:
        if not options.ssh_control or (options.in_app and not options.report):
            parser.error("Use --tap-helper with --ssh-control for page gestures or --report.")
    elif (options.in_app in {"uninstall", "https"}) != bool(options.ssh_control or options.ssh_usb or options.ssh_host):
        parser.error("Choose one SSH transport with --uninstall or --https.")
    if options.report and not options.in_app:
        parser.error("Select an application check with --report.")
    if options.in_app in {"native", "page", "login", "https"} and not options.report:
        parser.error(f"Use --report for --{options.in_app}.")
    if options.cycle and (not options.report or options.in_app != "uninstall"):
        parser.error("Use --cycle with --uninstall --report.")
    if options.in_app and options.in_app not in {"page", "safari"} and options.system:
        parser.error(f"Run --{options.in_app} on its own.")
    logging.disable(logging.CRITICAL)
    try:
        asyncio.run(run(options.directory, options.system, options.safari, options.in_app, options, options.report))
    except TimeoutError:
        sys.exit("SE Browser: USB interaction timed out. Check the last saved screenshot and SpringBoard.")
    except (OSError, RuntimeError, ValueError) as error:
        sys.exit(f"SE Browser: {error}")
    except Exception as error:
        sys.exit(f"SE Browser: {type(error).__name__}")
