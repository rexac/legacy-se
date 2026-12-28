"""Select the ARM64 embedding targets in a clean Yozora checkout."""
from pathlib import Path


def replace(file, original, replacement):
    path = Path(file)
    source = path.read_text()
    if source.count(original) != 1:
        raise SystemExit(f"Review upstream {file}: expected one occurrence of {original!r}")
    path.write_text(source.replace(original, replacement))


replace("scripts/build_core_deps.sh", "in armv7 arm64; do", "in arm64; do")
replace("scripts/build_text_deps.sh", "yozora_slices=(armv7 arm64)", "yozora_slices=(arm64)")
replace("scripts/build_text_deps.sh", '    mkdir -p "${yozora_build}/universal"', "    exit 0")
# Build the library graph and link it once, in the consumer.
replace("scripts/build_webcore_ios.sh",
        '    cmake --build "${yozora_build}/${YOZORA_SLICE}" --target yozora-skia --parallel "${yozora_jobs}"',
        "")
replace("scripts/build_webcore_ios.sh", "yozora-page yozora-js YozoraCore", "YozoraCore")
# The browser's theme and translation catalog belong to the standalone app.
replace("app/YZPageView.m", "[YZTheme accentColor]", "[UIColor blueColor]")
replace("app/YZPageView.m", 'YZT(@"Поделиться")', '@"分享"')
