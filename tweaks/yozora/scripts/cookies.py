"""Use the same epoch clock for cookie parsing, deletion and retrieval in WebCore."""

import hashlib
import json
from pathlib import Path
import sys


def cookie_object(commands, source):
    # CMake may compile the curl file on its own or include it in a unified source.
    for command in commands:
        target = command.get("output", "")
        if not target.endswith(".cpp.o"):
            continue
        unit = Path(command["directory"]) / command["file"]
        if unit.name == source.name and unit.resolve() == source.resolve():
            yield target
        elif unit.name.startswith("UnifiedSource") and unit.is_file():
            if "CookieJarDB.cpp" in unit.read_text():
                yield target


source = json.loads(Path("core/source.json").read_text())
network = json.loads(Path("core/network-sources.json").read_text())
path = "Source/WebCore/platform/network/curl/CookieJarDB.cpp"
entry = next(item for item in network["files"] if item["path"] == path)
database = Path("build/sources") / source["directory"] / path
if hashlib.sha256(database.read_bytes()).hexdigest() != entry["sha256"]:
    raise SystemExit("Review upstream changes to CookieJarDB.cpp.")

targets = list(cookie_object(json.load(sys.stdin), database))
if len(targets) != 1:
    raise SystemExit(f"Expected one WebCore cookie database object, found {targets}.")

text = database.read_text()
before = "MonotonicTime::fromRawSeconds(expires / msPerSecond) <= MonotonicTime::now()"
if text.count(before) != 1 or text.count("(expires < ?)") != 1:
    raise SystemExit("Review WebCore cookie expiration before updating the engine.")
text = text.replace(before, "expires <= WallTime::now().secondsSinceEpoch().milliseconds()")
database.write_text(text.replace("(expires < ?)", "(expires <= ?)"))
print(targets[0])
