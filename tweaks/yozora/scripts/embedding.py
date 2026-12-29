"""Select Yozora's CPU raster path and register the host API in the upstream CMake target."""

from pathlib import Path
import re
import shutil

engine = Path(__file__).resolve().parents[1] / "engine"
core = Path("core/core")
raster = core / "YozoraRaster.cpp"
source = raster.read_text()
metal = re.compile(r"^#if defined\(__APPLE__\) && defined\(__arm64__\)\n(.*?)^#endif\n", re.M | re.S)
blocks = metal.findall(source)
if (len(blocks) != 2 or blocks[0].strip() != '#include "YozoraMetal.h"'
        or "job.image = yozora_metal_tile(" not in blocks[1] or "#" in blocks[1]):
    raise SystemExit("Review the Metal branch of YozoraRaster.cpp before updating the engine.")
cpu = metal.sub("", source)
if "yozora_metal" in cpu or "SkSurfaces::Raster(" not in cpu:
    raise SystemExit("Expected the upstream Skia CPU renderer.")
raster.write_text(cpu)

project = Path("core/Core.cmake")
target = project.read_text()
anchor = '"${yozora_root}/core/core/YozoraTranslate.cpp"'
if target.count(anchor) != 1:
    raise SystemExit("Review the YozoraCore source list before updating the engine.")
for name in ("PageScript.cpp", "PageScript.h"):
    shutil.copyfile(engine / name, core / name)
project.write_text(target.replace(anchor, anchor + '\n        "${yozora_root}/core/core/PageScript.cpp"'))
