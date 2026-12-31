"""Select the WebKit objects with embedding-specific changes."""

import hashlib
import json
from pathlib import Path
import sys


def object_targets(commands, source):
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

# iOS 9 uses WebKit's native MAP_JIT reservation. Keep a failed reservation
# empty so JavaScriptCore selects its interpreter before executing any script.
tree = Path("build/sources") / source["directory"]
allocator = tree / "Source/WTF/wtf/posix/OSAllocatorPOSIX.cpp"
pool = tree / "Source/JavaScriptCore/jit/ExecutableAllocator.cpp"
manifest = json.loads(Path("core/patches/sources.json").read_text())
for unit, patch in [(allocator, "webkit-yozora-jit"), (pool, "webkit-yozora-jit-writer")]:
    entry = next(item for item in manifest[patch] if item["path"] == str(unit.relative_to(tree)))
    if hashlib.sha256(unit.read_bytes()).hexdigest() != entry["after"]:
        raise SystemExit(f"Review the Yozora allocator patches for {unit.name}.")


def adapt_allocator(unit, condition, replacement):
    text = unit.read_text()
    if text.count(condition) != 1 or text.count('#include "config.h"') != 1:
        raise SystemExit(f"Review the JIT pool policy in {unit.name}.")
    text = text.replace('#include "config.h"', '''#include "config.h"
#include <cerrno>
extern "C" int LSUseNativeJITPool(void);
extern "C" void LSRecordJITError(int);''')
    unit.write_text(text.replace(condition, replacement))


failed = "if (!result && executable && (flags & MAP_EXECUTABLE_FOR_JIT)) {"
adapt_allocator(allocator, failed, failed + """
        int error = errno;
        if (LSUseNativeJITPool()) {
            LSRecordJITError(error);
            return result.leakSpan().data();
        }""")
adapt_allocator(pool, "if (!g_jscConfig.useFastJITPermissions) {",
                "if (!g_jscConfig.useFastJITPermissions && !LSUseNativeJITPool()) {")

commands = json.load(sys.stdin)
targets = set()
for unit in (database, request, allocator, pool):
    matches = list(object_targets(commands, unit))
    if len(matches) != 1:
        raise SystemExit(f"Expected one WebKit object for {unit.name}, found {matches}.")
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
