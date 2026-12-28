#!/usr/bin/env python3
"""Compare required imports with an iOS 9 or 10 ARM64 dyld cache."""

import argparse
from functools import cache
import mmap
from pathlib import Path
import re
import struct
import subprocess
import sys


DYLIB_COMMAND = re.compile(
    r"cmd (LC_(?:LOAD(?:_WEAK|_UPWARD)?|REEXPORT)_DYLIB)\s+cmdsize \d+\s+name (.+?) \(offset"
)
REQUIRED_IMPORT = re.compile(r"\(undefined\) external (\S+) \(from (.+)\)")


class IOS10Cache:
    def __init__(self, maps):
        self.data = maps
        if maps[:16].rstrip(b"\0 ") != b"dyld_v1   arm64":
            raise ValueError("Expected an iOS 9 or 10 ARM64 dyld shared cache.")
        mapping_offset, mapping_count, image_offset, image_count = struct.unpack_from("<4I", maps, 16)
        self.mappings = [
            struct.unpack_from("<QQQII", maps, mapping_offset + 32 * i)[:3]
            for i in range(mapping_count)
        ]
        self.images = {}
        for i in range(image_count):
            address, _, _, name, _ = struct.unpack_from("<QQQII", maps, image_offset + 32 * i)
            self.images[self.string(name, len(maps))] = address
        if "/usr/lib/libSystem.B.dylib" not in self.images:
            raise ValueError("The image table does not contain libSystem.")
        self.image_exports = cache(self.read_image_exports)

    def string(self, offset, limit):
        end = self.data.find(b"\0", offset, limit)
        if end < 0:
            raise ValueError("Unterminated string in the dyld cache.")
        return self.data[offset:end].decode("ascii")

    def uleb(self, offset, limit):
        result = 0
        for shift in range(0, 64, 7):
            if offset >= limit:
                break
            byte = self.data[offset]
            offset += 1
            result |= (byte & 127) << shift
            if byte < 128:
                return result, offset
        raise ValueError("Invalid export trie offset in the dyld cache.")

    def exports(self, start, size):
        end = start + size
        pending = [(start, "")]
        visited = set()
        while pending:
            node, name = pending.pop()
            if not start <= node < end or node in visited:
                raise ValueError("Invalid export trie node in the dyld cache.")
            visited.add(node)
            terminal_size, offset = self.uleb(node, end)
            if terminal_size:
                yield name
            offset += terminal_size
            if offset >= end:
                raise ValueError("Invalid export trie terminal in the dyld cache.")
            count = self.data[offset]
            offset += 1
            for _ in range(count):
                edge_name = self.string(offset, end)
                child, offset = self.uleb(offset + len(edge_name) + 1, end)
                pending.append((start + child, name + edge_name))

    def read_image_exports(self, library):
        address = self.images[library]
        for base, size, start in self.mappings:
            if base <= address < base + size:
                image = start + address - base
                break
        else:
            raise ValueError(f"No cache mapping for {library}.")

        magic, _, _, _, count, command_size, _, _ = struct.unpack_from("<8I", self.data, image)
        if magic != 0xFEEDFACF:
            raise ValueError(f"Invalid Mach-O header for {library}.")
        command = image + 32
        limit = command + command_size
        names = set()
        reexports = []
        for _ in range(count):
            cmd, size = struct.unpack_from("<2I", self.data, command)
            if size < 8 or command + size > limit:
                raise ValueError(f"Invalid Mach-O load command for {library}.")
            if cmd in {0x22, 0x80000022, 0x80000033}:
                position = command + (8 if cmd == 0x80000033 else 40)
                trie, length = struct.unpack_from("<2I", self.data, position)
                if length:
                    names.update(self.exports(trie, length))
            elif cmd == 0x8000001F:
                name_offset, = struct.unpack_from("<I", self.data, command + 8)
                reexports.append(self.string(command + name_offset, command + size))
            command += size
        return names, reexports

    def provides(self, symbol, library):
        pending = [library]
        visited = set()
        while pending:
            library = pending.pop()
            if library in visited or library not in self.images:
                continue
            visited.add(library)
            names, reexports = self.image_exports(library)
            if symbol in names:
                return True
            pending.extend(reexports)
        return False


def xcrun(*args):
    return subprocess.check_output(["xcrun", *args], text=True)


def audit(system, binaries):
    checked = 0
    missing = []
    for binary in binaries:
        libraries = {}
        for kind, library in DYLIB_COMMAND.findall(xcrun("otool", "-l", binary)):
            name = Path(library).name.split(".")[0]
            if name in libraries:
                raise ValueError(f"{binary.name}: ambiguous import library {name}.")
            libraries[name] = library
            if kind != "LC_LOAD_WEAK_DYLIB" and library not in system.images:
                missing.append(f"{binary.name}: unavailable library {library}")
        for line in xcrun("nm", "-um", binary).splitlines():
            if "(undefined) external " not in line:
                continue
            match = REQUIRED_IMPORT.search(line)
            if not match:
                missing.append(f"{binary.name}: required import without an identified provider: {line.strip()}")
                continue
            symbol, name = match.groups()
            checked += 1
            library = libraries.get(name)
            if not system.provides(symbol, library):
                missing.append(f"{binary.name}: {symbol} from {library or name}")
    if missing:
        for error in missing:
            print(error, file=sys.stderr)
        print(f"{len(missing)} unavailable dependencies or imports.", file=sys.stderr)
    else:
        print(f"Resolved {checked} required imports across the package binaries.")
    return int(bool(missing))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cache", type=Path)
    parser.add_argument("binaries", type=Path, nargs="+")
    args = parser.parse_args()
    try:
        with args.cache.open("rb") as stream, mmap.mmap(stream.fileno(), 0, access=mmap.ACCESS_READ) as data:
            return audit(IOS10Cache(data), args.binaries)
    except (OSError, ValueError, struct.error, subprocess.CalledProcessError) as error:
        sys.exit(f"iOS ABI audit: {error}")


if __name__ == "__main__":
    sys.exit(main())
