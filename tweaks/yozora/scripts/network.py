"""Rebuild the WebCore objects that handle cookie expiry and request languages."""

import hashlib
import json
from pathlib import Path
import sys


def network_objects(commands, source):
    # CMake may compile the curl file on its own or include it in a unified source.
    for command in commands:
        target = command.get("output", "")
        if not target.endswith(".cpp.o"):
            continue
        unit = Path(command["directory"]) / command["file"]
        if unit.name == source.name and unit.resolve() == source.resolve():
            yield target
        elif unit.name.startswith("UnifiedSource") and unit.is_file():
            if source.name in unit.read_text():
                yield target


source = json.loads(Path("core/source.json").read_text())
network = json.loads(Path("core/network-sources.json").read_text())
path = "Source/WebCore/platform/network/curl/CookieJarDB.cpp"
entry = next(item for item in network["files"] if item["path"] == path)
database = Path("build/sources") / source["directory"] / path
if hashlib.sha256(database.read_bytes()).hexdigest() != entry["sha256"]:
    raise SystemExit("Review upstream changes to CookieJarDB.cpp.")

# Yozora has already applied webkit-yozora-dns.patch to this file.
request = database.with_name("CurlRequest.cpp")
if hashlib.sha256(request.read_bytes()).hexdigest() != "31add825ef56fdd78804e2d18b0b7a4cfaf5637c6c7881268052db8ec95bd2f8":
    raise SystemExit("Review CurlRequest.cpp and the upstream DNS patch.")

commands = json.load(sys.stdin)
targets = set()
for unit in (database, request):
    matches = list(network_objects(commands, unit))
    if len(matches) != 1:
        raise SystemExit(f"Expected one WebCore object for {unit.name}, found {matches}.")
    targets.add(matches[0])

text = database.read_text()
before = "MonotonicTime::fromRawSeconds(expires / msPerSecond) <= MonotonicTime::now()"
if text.count(before) != 1 or text.count("(expires < ?)") != 1:
    raise SystemExit("Review WebCore cookie expiration before updating the engine.")
text = text.replace(before, "expires <= WallTime::now().secondsSinceEpoch().milliseconds()")
database.write_text(text.replace("(expires < ?)", "(expires <= ?)"))

# Curl appends all system languages, even when the caller supplied a header.
text = request.read_text()
before = "    for (const auto& language : userPreferredLanguages())"
if text.count(before) != 1:
    raise SystemExit("Review WebCore language negotiation.")
request.write_text(text.replace(before, """    if (header.contains(HTTPHeaderName::AcceptLanguage))
        return;
""" + before))
for target in sorted(targets):
    print(target)
