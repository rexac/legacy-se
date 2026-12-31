"""Confirm the phone rejects an untrusted certificate on a USB-only test endpoint."""

import asyncio
from contextlib import asynccontextmanager
from pathlib import Path
import socket
import ssl
import subprocess
from tempfile import TemporaryDirectory

from usb_ssh import forward_loopback


PORT = 18736


def test_context():
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    with TemporaryDirectory() as scratch:
        certificate = Path(scratch) / "localhost.crt"
        key = Path(scratch) / "localhost.key"
        result = subprocess.run([
            "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
            "-subj", "/CN=127.0.0.1", "-addext", "subjectAltName=IP:127.0.0.1",
            "-keyout", key, "-out", certificate,
        ], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
        if result.returncode:
            raise RuntimeError("Could not create the loopback certificate with openssl req -addext.")
        context.load_cert_chain(certificate, key)
    return context


def check_rejection(context, client):
    client.settimeout(5)
    try:
        with context.wrap_socket(client, server_side=True) as channel:
            # Some clients finish the handshake, then close before HTTP. The
            # application must also report a TLS failure for each web view.
            if channel.recv(1):
                raise RuntimeError("The client sent data over an untrusted TLS connection.")
    except ssl.SSLError as error:
        if error.reason != "TLSV1_ALERT_UNKNOWN_CA":
            raise RuntimeError("The TLS handshake ended without a certificate rejection.") from None


async def observe_rejections(listener, context, count):
    for _ in range(count):
        client, _ = await asyncio.get_running_loop().sock_accept(listener)
        with client:
            await asyncio.to_thread(check_rejection, context, client)


@asynccontextmanager
async def certificate_check(device, control, count=2):
    context = await asyncio.to_thread(test_context)
    with socket.socket() as listener:
        listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        listener.bind(("127.0.0.1", 0))
        listener.listen(2)
        listener.setblocking(False)
        async with forward_loopback(device, control, PORT, local_port=listener.getsockname()[1]):
            observer = asyncio.create_task(observe_rejections(listener, context, count))
            try:
                yield
                async with asyncio.timeout(6):
                    await observer
            finally:
                observer.cancel()
                await asyncio.gather(observer, return_exceptions=True)
