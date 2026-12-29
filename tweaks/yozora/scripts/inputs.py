"""Populate the upstream download cache before compilation, preserving its hashes."""
import concurrent.futures
import json
from pathlib import Path
import subprocess
import sys
import time
from urllib.error import HTTPError, URLError

sys.path.insert(0, str(Path("scripts").resolve()))
from fetch_core import main as fetch_webkit, verify_archive
from fetch_darwin_sources import fetch_sources


def fetch(pair):
    directory, source = pair
    directory.mkdir(parents=True, exist_ok=True)
    path = directory / source["archive"]
    if path.exists():
        verify_archive(path, source)
        return
    partial = path.with_suffix(".partial")
    url = source["url"]
    if url == "https://zlib.net/zlib-1.3.2.tar.xz":
        url = "https://github.com/madler/zlib/releases/download/v1.3.2/" + path.name
    subprocess.run(["curl", "--proto", "=https", "-fsSL", "--retry", "3",
                    "--max-time", "240", "-o", partial, url], check=True)
    verify_archive(partial, source)
    partial.replace(path)
    print("Verified", path.name, flush=True)


def supplemental_sources(manifest, group):
    # Each retry checks the files already downloaded and resumes with the missing ones.
    for delay in (3, 10, 30, None):
        try:
            fetch_sources(Path("core") / manifest, group)
            return
        except (URLError, TimeoutError, ConnectionError) as error:
            if delay is None:
                raise
            if isinstance(error, HTTPError) and error.code not in (408, 429, 500, 502, 503, 504):
                raise
            print(f"Retrying {manifest} in {delay}s", flush=True)
            time.sleep(delay)


cache = Path("build/cache")
archives = [(cache, json.loads(Path("core/source.json").read_text()))]
if sys.argv[2:] == ["--webkit-only"]:
    fetch(archives[0])
    fetch_webkit()
    sys.exit(0)
kit = Path(sys.argv[1])
manifests = ["deps"]
if not (kit / "runtime-ready").exists():
    manifests.append("build-tools")
if not (kit / "deps-ready").exists():
    manifests.extend(["web-deps", "text-deps"])
for manifest in manifests:
    entries = json.loads(Path(f"core/{manifest}.json").read_text())
    directory = cache / "webcore" if manifest == "web-deps" else cache
    archives.extend((directory, item) for item in entries.values() if "archive" in item)
with concurrent.futures.ThreadPoolExecutor(max_workers=5) as pool:
    list(pool.map(fetch, archives))

fetch_webkit()
supplemental_sources("darwin-sources.json", "webkit-ios")
supplemental_sources("network-sources.json", None)
