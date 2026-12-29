"""Pass an already connected USB socket to the local OpenSSH client on macOS."""

from array import array
import asyncio
import hashlib
from pathlib import Path
import shlex
import socket
import sys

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


async def pass_socket(alias):
    devices = await usbmux.select_devices_by_connection_type("USB")
    if len(devices) != 1 or device_alias(devices[0].serial) != alias:
        sys.exit("The paired USB device changed before SSH connected.")

    with await devices[0].connect(22) as phone, socket.socket(fileno=1) as client:
        phone.setblocking(True)
        client.sendmsg([b"\0"], [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array("i", [phone.fileno()]))])


if __name__ == "__main__":
    try:
        asyncio.run(asyncio.wait_for(pass_socket(sys.argv[1]), timeout=10))
    except Exception as error:
        sys.exit(f"USB OpenSSH connection failed ({type(error).__name__}).")
