#!/usr/bin/env python3
"""Run a single XCTest interaction over the paired USB connection."""

import argparse
from contextlib import asynccontextmanager
import asyncio
from io import BytesIO
import logging
from pathlib import Path
import plistlib
import sys
from zipfile import ZipFile

from PIL import Image

from pymobiledevice3.dtx import NSUUID
from pymobiledevice3.services.dvt.testmanaged.xcuitest import (
    ProxyIdeToDaemonService, ProxyIdeToDriverService, XCUITestListener, _TestManagerProvider,
)

from retro import select_phone

from device import (
    APPS, DvtProvider, HouseArrestService, InstallationProxyService, ProcessControl, ScreenshotService,
    create_using_usbmux, display_power, private_file, require_developer_image, usb_device, verify_artifact,
)


TEST_ID = "com.rexac.legacy-se.uitests"
RUNNER = TEST_ID + ".xctrunner"
SPRINGBOARD = "com.apple.springboard"


async def check_screen_content(device):
    # The iOS 9 status bar may still be visible over an otherwise black screen.
    async with asyncio.timeout(5), ScreenshotService(device) as screen:
        data = await screen.take_screenshot()
    with Image.open(BytesIO(data)) as image:
        top = image.height // 16
        content = image.crop((0, top, image.width, image.height - top)).convert("L")
        if sum(content.histogram()[18:]) < content.width * content.height * 0.001:
            raise RuntimeError("USB returned a black frame. Stopping the screenshot session.")


async def check_display(device):
    # Screenshots can still show the last rendered frame while the backlight is off.
    power = await display_power(device)
    if 0 in power.values():
        raise RuntimeError("Display power is off. Stopping before launch.")
    await require_developer_image(device)
    await check_screen_content(device)


class InteractionResult(XCUITestListener):
    def __init__(self):
        self.ready = asyncio.Event()
        self.started = asyncio.Event()
        self.done = asyncio.Event()
        self.passed = False
        self.failed = False
        self.prompt_device = None

    async def log_debug_message(self, message):
        # An open-URL sheet can keep the runner in front when XCTest presses Home.
        if self.prompt_device and "Hitting home button to enter background" in message:
            async with DvtProvider(self.prompt_device) as dvt, ProcessControl(dvt) as processes:
                await processes.launch(APPS["settings"], kill_existing=False)

    async def test_bundle_ready_with_protocol_version(self, protocol_version, minimum_version):
        self.ready.set()

    async def test_case_did_start(self, test_class, method):
        if test_class == "LegacyInteraction" and method == "testInteraction":
            self.started.set()

    async def did_fail_to_bootstrap(self, error):
        self.failed = True
        self.ready.set()
        self.started.set()
        self.done.set()
        print("XCTest failed to start.")

    async def initialization_for_ui_testing_did_fail(self, error):
        self.failed = True
        self.started.set()
        self.done.set()
        print("XCTest UI initialization failed.")

    async def test_case_did_fail(self, test_class, method, message, file, line):
        self.failed = True
        print(f"XCTest failure at line {int(line)}.")

    async def test_case_did_finish(self, result):
        self.passed = (result.test_class == "LegacyInteraction" and result.method == "testInteraction"
                       and result.status == "passed")


def runner_build(path, digest, minimum_os):
    verify_artifact(path, digest)
    app = "Payload/LegacySE-Runner.app/"
    with ZipFile(path) as ipa:
        builds = set()
        for directory, identifier in [(app, RUNNER), (app + "PlugIns/LegacySE.xctest/", TEST_ID)]:
            info = plistlib.loads(ipa.read(directory + "Info.plist"))
            if info["CFBundleIdentifier"] != identifier or info["MinimumOSVersion"] != minimum_os:
                raise ValueError("Unexpected iOS test bundle.")
            ipa.getinfo(directory + info["CFBundleExecutable"])
            builds.add(info["CFBundleVersion"])
        if len(builds) != 1:
            raise ValueError("Mismatched test bundle versions.")
        return builds.pop()


async def manage_runner(device, args):
    async with InstallationProxyService(device) as installer:
        if args.command == "install":
            build = runner_build(args.ipa, args.sha256, "9.0" if device.product_version.startswith("9.") else "10.0")
            await installer.install_from_local(args.ipa)
            apps = await installer.get_apps(bundle_identifiers=[RUNNER])
            if apps.get(RUNNER, {}).get("CFBundleVersion") != build:
                raise RuntimeError("Test runner version mismatch.")
            print(f"Installed UI test runner build {build}.")
        else:
            if RUNNER in await installer.get_apps(bundle_identifiers=[RUNNER]):
                await installer.uninstall(RUNNER)
            if RUNNER in await installer.get_apps(bundle_identifiers=[RUNNER]):
                raise RuntimeError("Test runner remains installed.")
            print("UI test runner removed.")


async def send_command(files, path, result, command):
    if result.failed or result.done.is_set():
        raise RuntimeError("XCTest ended before the next command.")
    await files.set_file_contents(path + ".upload", plistlib.dumps(command))
    await files.rename(path + ".upload", path)
    async with asyncio.timeout(30):
        while await files.exists(path):
            if result.failed or result.done.is_set():
                raise RuntimeError("XCTest stopped during the command.")
            await asyncio.sleep(0.2)


async def session_actions(device, directory):
    directory.mkdir(mode=0o700)
    reader = asyncio.StreamReader()
    transport, _ = await asyncio.get_running_loop().connect_read_pipe(
        lambda: asyncio.StreamReaderProtocol(reader), sys.stdin)
    try:
        index = 0
        while True:
            await asyncio.sleep(0.8)
            path = directory / f"{index:03}.png"
            async with ScreenshotService(device) as screen:
                image = await screen.take_screenshot()
            with private_file(path) as output:
                output.write(image)
            print(f"{path} — tap x y | hold x y | drag x y x y | check | done", flush=True)
            async with asyncio.timeout(150):
                fields = (await reader.readline()).decode().split()
            if not fields or fields == ["done"]:
                return
            if len(fields) - 1 != {"tap": 2, "hold": 2, "drag": 4, "check": 0}.get(fields[0]):
                raise ValueError("Invalid interaction.")
            yield gesture(fields[0], [coordinate(value) for value in fields[1:]])
            index += 1
    finally:
        transport.close()


def gesture(action, points):
    # The third value of a stationary press is its duration in seconds.
    return [*points, 0.8] if action == "hold" else points


async def execute(device, processes, main, target, session, version, result, points, actions):
    path = f"/Documents/{session}.plist"
    async with asyncio.timeout(20) as startup, ProxyIdeToDriverService(main) as driver:
        # iOS 10 backgrounds the runner with a Home event during UI initialization.
        # Launch the target once, after that event, so it keeps its state across taps.
        await asyncio.wait_for(result.ready.wait(), 8)
        if result.failed:
            raise RuntimeError("Test bundle unavailable.")
        await driver.remote_service.start_executing_test_plan(version)
        await result.started.wait()
        if result.failed:
            raise RuntimeError("XCTest initialization failed.")
        startup.reschedule(None)
        async with asyncio.timeout(25):
            if target == SPRINGBOARD:
                pid = await processes.process_identifier_for_bundle_identifier(target)
            else:
                pid = await processes.launch(target, kill_existing=False)
        await asyncio.sleep(1)
        async with await HouseArrestService.create(device, RUNNER, documents_only=True) as files:
            async def perform(offsets):
                if await processes.process_identifier_for_bundle_identifier(target) != pid:
                    raise RuntimeError("Test target exited.")
                await check_screen_content(device)
                await send_command(files, path, result, {"pid": int(pid), "target": target, "points": offsets})

            try:
                await perform(points)
                if actions is not None:
                    async for offsets in actions:
                        await perform(offsets)
                await send_command(files, path, result, {"target": target, "finish": True})
                await asyncio.wait_for(result.done.wait(), 15)
            finally:
                for pending in (path, path + ".upload"):
                    if await files.exists(pending):
                        await files.rm_single(pending)
        if result.failed or not result.passed:
            raise RuntimeError("XCTest did not confirm the interaction.")


async def interact(device, target, points, directory=None, *, actions=None):
    await check_display(device)
    if directory is not None:
        actions = session_actions(device, directory)
    async with InstallationProxyService(device) as installer:
        apps = await installer.get_apps(bundle_identifiers=[RUNNER, target])
    target_path = apps.get(target, {}).get("Path")
    if target == SPRINGBOARD:
        target_path = "/System/Library/CoreServices/SpringBoard.app"
    if RUNNER not in apps or not target_path:
        raise RuntimeError("Install both the UI runner and the target first.")
    if apps[RUNNER].get("CFBundleVersion") not in {"6", "7", "8", "9", "10"}:
        raise RuntimeError("Install UI runner build 6 through 10 for this command protocol.")
    result = InteractionResult()
    if target == SPRINGBOARD:
        result.prompt_device = device
    sid = NSUUID.uuid4()
    environment = {
        "XCTestSessionIdentifier": str(sid).upper(),
        "LegacyTargetID": target,
        "LegacyTargetPath": target_path,
    }
    async with (DvtProvider(device) as instruments, ProcessControl(instruments) as processes,
                _TestManagerProvider(device) as control, _TestManagerProvider(device) as main):
        for provider in (control, main):
            provider.dtx.ctx.update(test_done_event=result.done, xcuitest_listener=result)
        async with ProxyIdeToDaemonService(control) as controller, ProxyIdeToDaemonService(main) as proxy:
            # The library starts IDE sessions automatically from iOS 11 onwards.
            daemon = proxy.service.remote_service
            version = await daemon._IDE_initiateSessionWithIdentifier_forClient_atPath_protocolVersion_(
                sid, "LegacySEDeviceTests", "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild", 36)
            if type(version) is not int or version <= 0:
                raise RuntimeError("XCTest session negotiation failed.")
            # A stalled SpringBoard launch must not consume the interactive session budget.
            async with asyncio.timeout(25):
                pid = await processes.launch(RUNNER, environment=environment, kill_existing=True)
            try:
                # Register control before the iOS 10 runner opens its reverse channel.
                service = controller.service.remote_service
                async with asyncio.timeout(15):
                    response = await service._IDE_initiateControlSessionForTestProcessID_protocolVersion_(pid, version)
                if not response:
                    raise RuntimeError("Device declined the XCTest control session.")
                print(f"Waiting for XCTest driver, protocol {version}.", flush=True)
                await execute(device, processes, main, target, environment["XCTestSessionIdentifier"],
                              version, result, points, actions)
            finally:
                async with asyncio.timeout(5):
                    if await processes.process_identifier_for_bundle_identifier(RUNNER) == pid:
                        # iOS 10 implements killPid: but lacks sendSignal:toPid:.
                        await processes.service.kill_pid_(pid)
                        while await processes.process_identifier_for_bundle_identifier(RUNNER) == pid:
                            await asyncio.sleep(0.2)


def coordinate(value):
    number = float(value)
    if not 0 <= number <= 1:
        raise argparse.ArgumentTypeError("Expected a coordinate between 0 and 1.")
    return number


@asynccontextmanager
async def target_device(ios_version):
    if ios_version is None:
        async with usb_device() as device:
            yield device
        return
    serial = await select_phone(ios_version)
    async with await create_using_usbmux(serial=serial, connection_type="USB", pair_timeout=3) as device:
        yield device


async def run(args):
    async with asyncio.timeout(1800 if args.command in {"session", "prompt"} else 90), target_device(args.ios) as device:
        if args.command in {"install", "uninstall"}:
            await manage_runner(device, args)
        else:
            target = SPRINGBOARD if args.command == "prompt" else APPS[args.app]
            points = gesture(args.command, args.points)
            await interact(device, target, points, args.directory)
            print(f"{args.app} {args.command} passed.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ios", choices=["9.3.4"], help="Select the iOS 9 device")
    commands = parser.add_subparsers(dest="command", required=True)
    install = commands.add_parser("install")
    install.add_argument("ipa", type=Path)
    install.add_argument("sha256")
    commands.add_parser("uninstall")
    prompt = commands.add_parser("prompt")
    prompt.add_argument("directory", type=Path)
    prompt.set_defaults(app="SpringBoard", points=[])
    for action, count in [("check", 0), ("tap", 2), ("hold", 2), ("drag", 4), ("session", 0)]:
        command = commands.add_parser(action)
        command.add_argument("app", choices=APPS)
        command.set_defaults(points=[], directory=None)
        if action == "session":
            command.add_argument("directory", type=Path)
        if count:
            command.add_argument("points", nargs=count, type=coordinate)
    args = parser.parse_args()
    logging.disable(logging.CRITICAL)
    try:
        asyncio.run(run(args))
    except (ValueError, RuntimeError) as error:
        sys.exit(str(error))
    except Exception as error:
        sys.exit(f"USB test failed ({type(error).__name__}).")


if __name__ == "__main__":
    main()
