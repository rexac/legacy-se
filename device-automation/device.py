#!/usr/bin/env python3
"""Operate the project test device over its existing USB pairing."""

import argparse
import asyncio
from contextlib import asynccontextmanager
import hashlib
import json
import logging
import os
from pathlib import Path
import re
import shlex
import sys
from uuid import uuid4

from pymobiledevice3 import lockdown, usbmux
from pymobiledevice3.dtx.exceptions import DTXProtocolError
from pymobiledevice3.exceptions import NotMountedError, PyMobileDevice3Exception
from pymobiledevice3.service_connection import ServiceConnection
from pymobiledevice3.services.afc import AfcService
from pymobiledevice3.services.crash_reports import CrashReportsManager
from pymobiledevice3.services.diagnostics import DiagnosticsService
from pymobiledevice3.services.dtfetchsymbols import DtFetchSymbols
from pymobiledevice3.services.dvt.instruments.dvt_provider import DvtProvider
from pymobiledevice3.services.dvt.instruments.process_control import ProcessControl
from pymobiledevice3.services.house_arrest import HouseArrestService
from pymobiledevice3.services.installation_proxy import InstallationProxyService
from pymobiledevice3.services.mobile_image_mounter import DeveloperDiskImageMounter
from pymobiledevice3.services.screenshot import ScreenshotService
from pymobiledevice3.services.syslog import SyslogService

from usb_ssh import usb_options


APPS = {
    "retro": "cc.rexe.Retro",
    "safari": "com.apple.mobilesafari",
    "alook": "com.ld.TakeBrowser",
    "browser": "com.rexac.legacy-se.browser",
    "yozora": "com.sqmrak.yozora",
    "filza": "com.tigisoftware.Filza",
    "zebra": "xyz.willy.Zebra",
    "settings": "com.apple.Preferences",
}


SAFARI_SERVICE_BUNDLE = "com.apple.SafariViewService"
CRASH_REPORT_APPS = {name: APPS[name] for name in ("retro", "alook", "browser", "safari", "yozora")}
CRASH_REPORT_APPS["safari-service"] = SAFARI_SERVICE_BUNDLE
CRASH_REPORT_MAX_BYTES = 2 * 1024 * 1024
PACKAGE_ID = "com.rexac.legacy-se.yozora"
DEVICE_MEDIA = "/var/mobile/Media"

DEVICE_CHECK = """\
set -eu
fail() { printf '%s\\n' "$1" >&2; exit 1; }
mode=$1
marker=$2
nonce=$3
package=$4
[ "$(cat "$marker")" = "$nonce" ] || fail 'SSH and USB are connected to different devices.'
[ "${EUID:-$(id -u)}" = 0 ] || fail 'Use the device administrator account.'
"""

PACKAGE_MANAGER_SCRIPT = """\
command -v dpkg >/dev/null && command -v dpkg-query >/dev/null || fail 'The device needs dpkg.'

package_status() {
    inventory=$(dpkg-query -W -f='${Package}|${Status}\\n') || return
    printf '%s\\n' "$inventory" | while IFS='|' read -r name state; do
        if [ "$name" = "$package" ]; then printf '%s\\n' "$state"; fi
    done
}

if [ "$mode" = install ]; then
    artifact=$5
    digest=$6
    command -v dpkg-deb >/dev/null || fail 'The device needs dpkg-deb.'
    inventory=$(dpkg-query -W -f='${Status}|${Package},${Provides}\\n')
    for dep in mobilesubstrate preferenceloader; do
        printf '%s\\n' "$inventory" | grep -E " ok installed[|](.*, *)?$dep( |,|$)" >/dev/null \\
            || fail "Install $dep before installing Yozora."
    done
    umask 077
    scratch=$(mktemp -d /var/root/legacy-se-package.XXXXXX)
    trap 'rm -rf "$scratch"' EXIT
    staged=$scratch/package.deb
    cp "$artifact" "$staged"
    if command -v sha256sum >/dev/null; then
        actual=$(sha256sum < "$staged")
    elif command -v shasum >/dev/null; then
        actual=$(shasum -a 256 < "$staged")
    elif command -v openssl >/dev/null; then
        actual=$(openssl dgst -sha256 < "$staged")
        actual=${actual##* }
    else
        fail 'The device needs sha256sum, shasum or openssl.'
    fi
    [ "${actual%% *}" = "$digest" ] || fail 'The device package SHA-256 differs from the build.'
    [ "$(dpkg-deb -f "$staged" Package)" = "$package" ] || fail 'Unexpected package identifier.'
    version=$(dpkg-deb -f "$staged" Version)
    dpkg --install "$staged"
    [ "$(dpkg-query -W -f='${Status} ${Version}' "$package")" = "install ok installed $version" ] \\
        || fail 'The expected package version is not installed.'
else
    status=$(package_status)
    if [ -n "$status" ] && [ "$status" != 'purge ok not-installed' ]; then
        dpkg --purge "$package"
    fi
    status=$(package_status)
    [ -z "$status" ] || [ "$status" = 'purge ok not-installed' ] || fail 'The package remains in dpkg.'
fi

plugins=/Library/MobileSubstrate/DynamicLibraries
prefs=/Library/PreferenceLoader/Preferences
adapter="/Library/Application Support/LegacySE/Yozora/Adapter.dylib"
if [ "$mode" = install ]; then
    files=$(dpkg-query -L "$package")
    if printf '%s\\n' "$files" | grep -Fx "$adapter" >/dev/null; then
        [ -s "$adapter" ] || fail 'Missing installed adapter.'
    fi
elif [ -e "$adapter" ] || [ -L "$adapter" ]; then
    fail 'Adapter remains after removal.'
fi
for file in "$plugins/Yozora.dylib" "$plugins/Yozora.plist" "$prefs/Yozora.plist" \\
            "$prefs/Yozora.png" "$prefs/Yozora@2x.png" "$prefs/Yozora@3x.png" \\
            "/Library/Application Support/LegacySE/Yozora/LegacyEngine.dylib"; do
    if [ "$mode" = install ]; then
        [ -s "$file" ] || fail "Missing installed file: $file"
    elif [ -e "$file" ] || [ -L "$file" ]; then
        fail "File remains after removal: $file"
    fi
done
"""


def private_file(path):
    descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    return os.fdopen(descriptor, "wb")


def verify_artifact(path, expected_digest):
    if not re.fullmatch(r"[0-9a-f]{64}", expected_digest):
        raise ValueError("Enter the lowercase SHA-256 from the build manifest.")
    with path.open("rb") as stream:
        actual_digest = hashlib.file_digest(stream, "sha256").hexdigest()
    if actual_digest != expected_digest:
        raise ValueError(f"SHA-256 mismatch for {path.name}.")
    return actual_digest


async def app_info(device):
    async with InstallationProxyService(device) as installer:
        apps = await installer.get_apps(bundle_identifiers=list(APPS.values()))
    return {
        name: apps[bundle_id].get("CFBundleShortVersionString")
        for name, bundle_id in APPS.items()
        if bundle_id in apps
    }


def verify_deb(path, expected_digest):
    if path.name != "yozora.deb":
        raise ValueError("Select the Yozora adapter package yozora.deb.")
    return verify_artifact(path, expected_digest)


async def stage_deb(device, path, expected_digest):
    digest = verify_deb(path, expected_digest)
    destination = f"/legacy-se-{path.stem}-{digest[:12]}.deb"
    temporary = f"/.legacy-se-{uuid4().hex}.upload"
    async with AfcService(device) as afc:
        if not await afc.exists(destination):
            try:
                await afc.set_file_contents(temporary, path.read_bytes())
                copied = await afc.get_file_contents(temporary)
                if hashlib.sha256(copied).hexdigest() != digest:
                    raise ValueError("Transferred package SHA-256 mismatch.")
                if await afc.exists(destination):
                    raise RuntimeError("Another transfer created the destination.")
                await afc.rename(temporary, destination)
            finally:
                if await afc.exists(temporary):
                    await afc.rm_single(temporary)
        else:
            copied = await afc.get_file_contents(destination)
            if hashlib.sha256(copied).hexdigest() != digest:
                raise ValueError("A different file occupies the transfer destination.")

    return f"{DEVICE_MEDIA}{destination}"


async def device_script(device, args, script, mode, *arguments, capture=False):
    if args.ssh_control:
        destination = ["-F", "/dev/null", "-S", str(args.ssh_control), "-o", "ProxyCommand=false",
                       "root@legacy-se-usb"]
    elif args.ssh_usb:
        destination = usb_options(device.udid)
    elif re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]*", args.ssh_host):
        destination = ["-o", "StrictHostKeyChecking=yes", args.ssh_host]
    else:
        raise ValueError("Use an SSH host alias from your OpenSSH configuration.")
    batch_mode = "no" if not args.ssh_control and args.ssh_usb and sys.stdin.isatty() else "yes"
    nonce = uuid4().hex
    marker = f"/.legacy-se-{uuid4().hex}.device"
    async with AfcService(device) as afc:
        await afc.set_file_contents(marker, nonce.encode("ascii"))
        try:
            remote = shlex.join(["/bin/sh", "-s", "--", mode, f"{DEVICE_MEDIA}{marker}", nonce,
                                 PACKAGE_ID, *arguments])
            process = await asyncio.create_subprocess_exec(
                "ssh", "-T", "-o", f"BatchMode={batch_mode}", "-o", "NumberOfPasswordPrompts=1",
                "-o", "ConnectTimeout=10",
                *destination, remote, stdin=asyncio.subprocess.PIPE,
                stdout=asyncio.subprocess.PIPE if capture else None,
            )
            try:
                async with asyncio.timeout(180):
                    output, _ = await process.communicate((DEVICE_CHECK + script).encode("ascii"))
            finally:
                if process.returncode is None:
                    process.kill()
                    await process.wait()
            if process.returncode:
                raise RuntimeError(f"Device command exited with status {process.returncode}.")
            return output
        finally:
            await afc.rm_single(marker)


async def manage_deb(device, args, mode, *artifact_args):
    await device_script(device, args, PACKAGE_MANAGER_SCRIPT, mode, *artifact_args)
    state = "installed" if mode == "install" else "removed"
    print(f"{PACKAGE_ID} {state}.")


async def install_deb(device, args):
    digest = verify_deb(args.deb, args.sha256)
    destination = f"/.legacy-se-{uuid4().hex}.deb"
    async with AfcService(device) as afc:
        try:
            await afc.set_file_contents(destination, args.deb.read_bytes())
            await manage_deb(device, args, "install", DEVICE_MEDIA + destination, digest)
        finally:
            if await afc.exists(destination):
                await afc.rm_single(destination)


async def watch_log(device, duration):
    try:
        async with SyslogService(device) as log, asyncio.timeout(duration):
            async for entry in log.watch():
                if not isinstance(entry, str):
                    continue
                if "LegacySE: " in entry:
                    reason = entry.partition("LegacySE: ")[2].strip()
                    if reason in {"preferences unavailable", "switch off", "switch on",
                                  "JIT host entitlement unavailable",
                                  "engine file unavailable", "engine load failed", "engine class unavailable",
                                  "profile directory unavailable", "site storage unavailable", "core creation failed",
                                  "using system navigation for request or configuration",
                                  "using system load context", "using system URL handler",
                                  "using system request body or method", "using system request headers",
                                  "using system request policy", "WK navigation policy requested",
                                  "WK navigation allowed in browser", "WK navigation allowed",
                                  "WK native action requested", "WK native action allowed", "WK native action declined",
                                  "using system transformed request",
                                  "Safari service active", "Safari test client",
                                  "using system Safari client", "Safari client unavailable",
                                  "WK navigation cancelled", "WK navigation unsupported decision",
                                  "WK response policy requested", "WK response allowed", "WK response declined",
                                  "WK provisional load", "WK document committed", "WK load finished",
                                  "WK load cancelled", "WK load failed",
                                  "WK redirect revoked", "WK stale action decision", "WK stop requested",
                                  "WK reload adapted", "WK reload native",
                                  "WK reloadFromOrigin adapted", "WK reloadFromOrigin native",
                                  "using system script preferences", "WK user scripts configured",
                                  "using system file access scope", "using system document loader",
                                  "using system private data store",
                                  "using system frame message handlers",
                                  "engine unavailable, using system navigation", "page attached"} or re.fullmatch(
                        r"JIT interpreter reservation error=[0-9]{1,3}|"
                        r"WK (?:(?:native|adapted) action type=-?[0-9]{1,3} main=[01] sameURL=[01] cache=[0-9]{1,2}"
                        r"|action frames source=[01] sourceMain=[01] target=[01] document=[01] headers=[0-9]{1,3}"
                        r"|action state url=[01] targetURL=[01] documentMatch=[01] title=[01] visible=[01]"
                        r"|policy read (?:URL|title|isLoading|canGoBack|canGoForward|estimatedProgress|evaluateJavaScript:completionHandler:)"
                        r"|action context sourceFrame=[01] targetOrigin=[01] historyItem=[01] historyURL=[01]"
                        r" historyInitialURL=[01] back=[01] forward=[01] loading=[01] complete=[01]"
                        r"|action request GET=[01] cookies=[01] body=[01] agent=[01] customAgent=[01] referer=[01] origin=[01]"
                        r" external=(?:-1|[01]) appLinks=(?:-1|[01]) userInitiated=(?:-1|[01])"
                        r"|action headers accept=[01] language=[01] cacheControl=[01] pragma=[01]"
                        r"|action reply main=[01] synchronous=[01]"
                        r"|action read (?:request|sourceFrame|targetFrame|_originalURL|navigationType|_isUserInitiated"
                        r"|_shouldOpenExternalURLs|_shouldOpenAppLinks|_canHandleRequest)"
                        r"|action transport encoding=[01] connection=[01] host=[01] fetchSite=[01] upgrade=[01]"
                        r"|host overrides load=[01] reload=[01]"
                        r"|original URL present=[01] request=[01] current=[01]"
                        r"|(?:system (?:action|reload) decision|redirect decision|native action declined policy)=-?[0-9]{1,3})", reason):
                        print(f"LegacySE: {reason}", flush=True)
    except TimeoutError:
        pass


async def display_power(device):
    power = {}
    async with asyncio.timeout(5), DiagnosticsService(device) as diagnostics:
        for name in ("AppleARMBacklight", "AppleCLCD"):
            try:
                entry = await diagnostics.ioregistry(ioclass=name)
            except PyMobileDevice3Exception:
                entry = None
            state = (entry or {}).get("IOPowerManagement", {}).get("CurrentPowerState")
            power[name] = state if isinstance(state, int) else None
    return power


async def developer_image_present(device):
    async with asyncio.timeout(5), DeveloperDiskImageMounter(device) as mounter:
        try:
            await mounter.lookup_image("Developer")
        except NotMountedError:
            return False
        return True


async def require_developer_image(device):
    if not await developer_image_present(device):
        raise RuntimeError("Developer image is absent. Check device.py display before starting a new session.")


async def display_status(device):
    power = await display_power(device)
    mounted = await developer_image_present(device)
    print(json.dumps({"ios": device.product_version, "power": power, "developer_image": mounted}), flush=True)
    async with asyncio.timeout(10), CrashReportsManager(device) as reports:
        paths = await reports.ls()
        pattern = re.compile(r"/?ResetCounter[-_](\d{4}-\d{2}-\d{2}[-_]\d{6})[^/]*\.ips(?:\.synced)?$", re.I)
        resets = sorted((match[1], path) for path in paths if (match := pattern.fullmatch(path)))
        if resets:
            stamp, path = resets[-1]
            info = await reports.afc.stat(path)
            if info["st_ifmt"] == "S_IFREG" and 0 < info["st_size"] <= CRASH_REPORT_MAX_BYTES:
                data = await reports.afc.get_file_contents(path)
                fault = re.search(rb"(?im)^Boot faults:[ \t]*([^\r\n]*)", data)
                codes = fault[1].split() if fault else []
                causes = [label for code, label in ((b"wdog", "watchdog"), (b"btn_rst", "buttons")) if code in codes]
                print("Latest reset", stamp, ", ".join(causes) or "unknown")
    # Device report names and contents can contain personal identifiers.
    for category in ("ResetCounter", "panic", "SpringBoard", "backboardd", "JetsamEvent"):
        pattern = re.compile(rf"/?{category}[^0-9/]*(\d{{4}}-\d{{2}}-\d{{2}}[-_]\d{{6}})", re.I)
        stamps = sorted({match[1] for path in paths if (match := pattern.match(path))})
        if stamps:
            print(category, *stamps[-3:])


async def launch_app(device, app, restart, *, environment=None):
    await require_developer_image(device)
    async with DvtProvider(device) as dvt, ProcessControl(dvt) as processes:
        try:
            async with asyncio.timeout(25):
                return await processes.launch(APPS[app], kill_existing=restart, environment=environment)
        except TimeoutError:
            raise RuntimeError(f"Timed out waiting for SpringBoard to launch {app}.") from None
        except DTXProtocolError as error:
            # iOS 9 can wrap a SpringBoard refusal in an archived NSException.
            code = re.search(r"FBSOpenApplicationErrorDomain error (\d+)", str(error))
            reason = f"FBSOpenApplicationErrorDomain {code[1]}" if code else "unexpected DTX reply"
            raise RuntimeError(f"Could not launch {app} ({reason}).") from None


async def stage_retro_fixture(device, path):
    if not path.is_file() or not 0 < path.stat().st_size <= 1024 * 1024:
        raise ValueError("Select a fixture file of at most 1 MiB.")
    with path.open("rb") as source:
        fixture = source.read(1024 * 1024 + 1)
    if not 0 < len(fixture) <= 1024 * 1024:
        raise ValueError("The fixture changed size while reading.")

    name = f"Retro-Upload-Check-{uuid4().hex[:12]}{path.suffix}"
    destination = f"/Documents/{name}"
    async with await HouseArrestService.create(device, APPS["retro"], documents_only=True) as afc:
        if not await afc.isdir("/Documents") or await afc.exists(destination):
            raise RuntimeError("Retro's shared folder is unavailable or the test name already exists.")
        try:
            await afc.set_file_contents(destination, fixture)
            if await afc.get_file_contents(destination) != fixture:
                raise RuntimeError("Retro's fixture did not match after transfer.")
        except BaseException:
            if await afc.exists(destination):
                await afc.rm_single(destination)
            raise
    print(f"Retro can select {name}.")


async def save_crash_reports(device, directory, app, minutes):
    bundle_id = CRASH_REPORT_APPS[app]
    async with InstallationProxyService(device) as installer:
        apps = await installer.get_apps(bundle_identifiers=[bundle_id])
    executable = apps.get(bundle_id, {}).get("CFBundleExecutable")
    if not executable:
        if app != "safari-service":
            raise RuntimeError(f"The installation inventory did not provide the executable for {app}.")
        executable = "SafariViewService"
    pattern = re.compile(rf"/?{re.escape(executable)}[-_][^/]+\.(ips|crash)(?:\.synced)?")
    now = await device.get_value(key="TimeIntervalSince1970")
    if not isinstance(now, (int, float)) or now <= 0:
        raise RuntimeError("The device did not provide its current time.")

    candidates = []
    async with asyncio.timeout(30), CrashReportsManager(device) as reports:
        await reports.flush()
        for path in await reports.ls():
            match = pattern.fullmatch(path)
            if match is None:
                continue
            info = await reports.afc.stat(path)
            if info["st_ifmt"] != "S_IFREG" or not 0 < info["st_size"] <= CRASH_REPORT_MAX_BYTES:
                continue
            modified = info["st_mtime"].timestamp()
            if now - minutes * 60 <= modified <= now + 30:
                candidates.append((modified, path, match[1], info["st_size"]))

        directory.mkdir(mode=0o700)
        for index, (_, path, extension, size) in enumerate(sorted(candidates, reverse=True)[:5], start=1):
            data = await reports.afc.get_file_contents(path)
            if len(data) != size:
                raise RuntimeError(f"A crash report changed while reading it. Partial results are in {directory}.")
            with private_file(directory / f"{app}-{index}.{extension}") as output:
                output.write(data)
    print(f"Saved {min(len(candidates), 5)} crash reports in {directory}.")


async def fetch_arm64_cache(device, path):
    symbols = DtFetchSymbols(device)
    files = await symbols.list_files()
    cache = next((i for i, name in enumerate(files) if name.endswith("/dyld_shared_cache_arm64")), None)
    if cache is None:
        raise RuntimeError("The developer service did not offer an ARM64 shared cache.")
    with private_file(path) as output:
        try:
            await symbols.get_file(cache, output)
        except BaseException:
            path.unlink()
            raise


class TestPhone(lockdown.PlistUsbmuxLockdownClient):
    async def get_value(self, domain=None, key=None):
        if domain is not None or key is not None:
            return await super().get_value(domain, key)
        # iOS 9 can stop answering the all-properties request during UI tests.
        values = {}
        for field in ("ProductVersion", "ProductType", "DeviceClass", "UniqueDeviceID",
                      "UniqueChipID", "BuildVersion", "DevicePublicKey"):
            values[field] = await super().get_value(key=field)
        self.all_values = values
        return values


async def create_using_usbmux(*, serial, connection_type, pair_timeout, label="LegacySE-device-test"):
    async with await usbmux.create_mux() as mux:
        if not isinstance(mux, usbmux.PlistMuxConnection):
            return await lockdown.create_using_usbmux(serial=serial, connection_type=connection_type,
                                                      pair_timeout=pair_timeout, label=label)
        buid = await mux.get_buid()
    service = await ServiceConnection.create_using_usbmux(serial, lockdown.SERVICE_PORT,
                                                          connection_type=connection_type)
    try:
        return await TestPhone.create(service, identifier=serial, system_buid=buid, label=label,
                                      pair_timeout=pair_timeout)
    except BaseException:
        await service.close()
        raise


async def connected_usb_devices():
    connected = await usbmux.select_devices_by_connection_type("USB")
    target = os.environ.get("LEGACY_SE_UDID")
    if target:
        connected = [device for device in connected if device.serial.casefold() == target.casefold()]
        if not connected:
            raise RuntimeError("The device selected by LEGACY_SE_UDID is absent from USB.")
    return connected


@asynccontextmanager
async def usb_device():
    connected = await connected_usb_devices()
    if len(connected) != 1:
        raise RuntimeError("Connect a USB test device or set LEGACY_SE_UDID to select one.")

    async with await create_using_usbmux(serial=connected[0].serial, connection_type="USB",
                                         label="LegacySE-device-test", pair_timeout=0) as device:
        product = await device.get_value(key="ProductType")
        version = device.product_version
        if product != "iPhone8,4" or version.split(".")[0] not in {"9", "10"}:
            raise RuntimeError(f"Expected a first-generation iPhone SE with iOS 9 or 10, found {product} on {version}.")

        yield device


async def run(args):
    async with usb_device() as device:
        if args.command == "info":
            product = await device.get_value(key="ProductType")
            version = device.product_version
            print(json.dumps({"product": product, "ios": version, "apps": await app_info(device)}, indent=2))
        elif args.command == "display":
            await display_status(device)
        elif args.command == "launch":
            pid = await launch_app(device, args.app, restart=args.restart)
            print(f"{args.app} launched with PID {pid}.")
        elif args.command == "screenshot":
            async with ScreenshotService(device) as screen:
                image = await screen.take_screenshot()
            with private_file(args.output) as output:
                output.write(image)
        elif args.command == "stage-retro-fixture":
            await stage_retro_fixture(device, args.file)
        elif args.command == "stage-deb":
            print(await stage_deb(device, args.deb, args.sha256))
        elif args.command == "install-deb":
            await install_deb(device, args)
        elif args.command == "uninstall-deb":
            await manage_deb(device, args, "purge")
        elif args.command == "logs":
            await watch_log(device, args.seconds)
        elif args.command == "crash-reports":
            await save_crash_reports(device, args.output, args.app, args.minutes)
        elif args.command == "fetch-arm64-cache":
            await fetch_arm64_cache(device, args.output)


def add_ssh_options(parser, *, required=True):
    transport = parser.add_mutually_exclusive_group(required=required)
    transport.add_argument("--ssh-control", type=Path, help="OpenSSH control socket for this phone")
    transport.add_argument("--ssh-host", help="Configured OpenSSH host alias")
    transport.add_argument("--ssh-usb", action="store_true", help="Use the paired phone's USB port 22")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("info")
    commands.add_parser("display", help="Read display power and recent system report times")
    launch = commands.add_parser("launch")
    launch.add_argument("app", choices=APPS)
    launch.add_argument("--restart", action="store_true")
    screen = commands.add_parser("screenshot")
    screen.add_argument("output", type=Path)
    retro_fixture = commands.add_parser("stage-retro-fixture")
    retro_fixture.add_argument("file", type=Path)
    deb = commands.add_parser("stage-deb")
    deb.add_argument("deb", type=Path)
    deb.add_argument("sha256")
    install = commands.add_parser("install-deb")
    install.add_argument("deb", type=Path)
    install.add_argument("sha256")
    uninstall = commands.add_parser("uninstall-deb")
    for command in (install, uninstall):
        add_ssh_options(command)
    logs = commands.add_parser("logs")
    logs.add_argument("--seconds", type=int, default=30, choices=range(1, 301), metavar="1–300")
    crashes = commands.add_parser("crash-reports")
    crashes.add_argument("app", choices=CRASH_REPORT_APPS)
    crashes.add_argument("output", type=Path)
    crashes.add_argument("--minutes", type=int, default=15, choices=range(1, 121), metavar="1–120")
    cache = commands.add_parser("fetch-arm64-cache")
    cache.add_argument("output", type=Path)

    args = parser.parse_args()
    logging.getLogger("pymobiledevice3.dtx").setLevel(logging.CRITICAL)
    try:
        asyncio.run(run(args))
    except TimeoutError:
        sys.exit("Device test: the device service timed out.")
    except (KeyError, OSError, RuntimeError, ValueError, PyMobileDevice3Exception) as error:
        sys.exit(f"Device test: {error}")


if __name__ == "__main__":
    main()
