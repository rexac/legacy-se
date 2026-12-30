"""Select the ARM64 embedding targets in a clean Yozora checkout."""
from pathlib import Path


def replace(file, original, replacement, *, through_end=False):
    path = Path(file)
    source = path.read_text()
    if source.count(original) != 1:
        raise SystemExit(f"Review upstream {file}: expected one occurrence of {original!r}")
    before, _, after = source.partition(original)
    path.write_text(before + replacement + ("\n" if through_end else after))


replace("scripts/build_core_deps.sh", "in armv7 arm64; do", "in arm64; do")
# Retain the runtime and web link probes, then verify their thin binaries directly.
replace("scripts/build_runtime_ios.sh", "in armv7 arm64; do", "in arm64; do")
replace("scripts/build_runtime_ios.sh",
        '"${yozora_lipo}" -create "${yozora_deps}/armv7/yozora-runtime-probe"',
        'python3 -B "${yozora_root}/scripts/verify_core_ios.py" "${yozora_otool}" '
        '"${yozora_prefix}/yozora-runtime-probe" "${yozora_tc}/nm"', through_end=True)
replace("scripts/verify_core_ios.py", '(("armv7", "5.0"), ("arm64", "7.0"))', '(("arm64", "7.0"),)')
# A complete build of just arm64 must still emit web/yozora-inputs.json for WebCore.
replace("scripts/build_web_deps.py", "partial = bool(arches or only)", "partial = bool(only)")
replace("scripts/test_web_deps.py", 'else ("armv7", "arm64")', 'else ("arm64",)')
replace("scripts/test_web_deps.py", 'result = builds / "yozora-web-deps"',
        'result = builds / "arm64/yozora-web-deps"')
replace("scripts/test_web_deps.py",
        '        subprocess.run([tc / "lipo", "-create", builds / "armv7/yozora-web-deps", '
        'builds / "arm64/yozora-web-deps", "-output", result], check=True)', "")
replace("scripts/build_text_deps.sh", "yozora_slices=(armv7 arm64)", "yozora_slices=(arm64)")
replace("scripts/build_text_deps.sh", '    mkdir -p "${yozora_build}/universal"', "    exit 0\nfi", through_end=True)
# Build the library graph and link it once, in the consumer.
replace("scripts/build_webcore_ios.sh",
        '    cmake --build "${yozora_build}/${YOZORA_SLICE}" --target yozora-skia --parallel "${yozora_jobs}"',
        "")
replace("scripts/build_webcore_ios.sh", "yozora-page yozora-js YozoraCore", "YozoraCore")
# The browser's theme and translation catalog belong to the standalone app.
replace("app/YZPageView.m", "[YZTheme accentColor]", "[UIColor blueColor]")
replace("app/YZPageView.m", "[YZSettings hdPages]", "NO")
replace("app/YZPageView.m", 'YZT(@"Поделиться")', '@"分享"')
