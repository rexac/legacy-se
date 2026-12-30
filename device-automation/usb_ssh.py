"""Pass an already connected USB socket to the local OpenSSH client on macOS."""

from array import array
import asyncio
from contextlib import asynccontextmanager
import hashlib
from pathlib import Path
import shlex
import socket
import sys
from tempfile import TemporaryDirectory

from pymobiledevice3 import usbmux


def device_alias(udid):
    digest = hashlib.sha256(udid.replace("-", "").encode("ascii")).hexdigest()
    return f"legacy-se-{digest[:24]}"


def usb_options(udid):
    alias = device_alias(udid)
    command = shlex.join([sys.executable, "-B", str(Path(__file__).resolve()), alias])
    return [
        "-o", "ProxyUseFdpass=yes",
        "-o", "ProxyCommand=" + command.replace("%", "%%"),
        "-o", "HostKeyAlias=" + alias,
        "-o", "HostKeyAlgorithms=+ssh-rsa",
        "-o", "HashKnownHosts=yes",
        "-o", "StrictHostKeyChecking=accept-new",
        "-o", "ControlPath=none",
        "-o", "LogLevel=ERROR",
        "root@legacy-se-usb",
    ]


@asynccontextmanager
async def forward_loopback(device, control, port, *, local_port=None):
    destination = f"127.0.0.1:{local_port or port}"

    async def ssh(*arguments):
        proc = await asyncio.create_subprocess_exec("ssh", *arguments)
        if await proc.wait():
            raise RuntimeError("Could not configure the USB loopback connection.")

    with TemporaryDirectory(prefix="se-usb-", dir="/tmp") as scratch:
        channel = ["-S", str(control or Path(scratch) / "usb")]
        tunnel = ["-R", f"127.0.0.1:{port}:{destination}"]
        existing = ["-F", "/dev/null", *channel, "-o", "ProxyCommand=false"]
        if control:
            await ssh(*existing, "-O", "forward", *tunnel, "root@legacy-se-usb")
        else:
            await ssh("-fNM", *channel, "-o", "ExitOnForwardFailure=yes", "-o",
                      "NumberOfPasswordPrompts=1", *tunnel, *usb_options(device.udid))
        try:
            yield
        finally:
            cleanup = ["cancel", *tunnel] if control else ["exit"]
            await ssh(*existing, "-O", *cleanup, "root@legacy-se-usb")


async def pass_socket(alias):
    devices = await usbmux.select_devices_by_connection_type("USB")
    matches = [device for device in devices if device_alias(device.serial) == alias]
    if len(matches) != 1:
        sys.exit("The paired USB device changed before SSH connected.")

    with await matches[0].connect(22) as phone, socket.socket(fileno=1) as client:
        phone.setblocking(True)
        client.sendmsg([b"\0"], [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array("i", [phone.fileno()]))])


if __name__ == "__main__":
    try:
        asyncio.run(asyncio.wait_for(pass_socket(sys.argv[1]), timeout=10))
    except Exception as error:
        sys.exit(f"USB OpenSSH connection failed ({type(error).__name__}).")
