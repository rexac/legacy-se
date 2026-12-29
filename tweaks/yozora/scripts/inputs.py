"""Populate the upstream download cache before compilation, preserving its hashes."""
import concurrent.futures
import json
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path("scripts").resolve()))
from fetch_core import verify_archive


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


cache = Path("build/cache")
archives = [(cache, json.loads(Path("core/source.json").read_text()))]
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
