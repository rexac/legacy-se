"""Select Yozora's CPU raster path and register the host API in the upstream CMake target."""

from pathlib import Path
import re
import shutil
import subprocess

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
# Keep text at native resolution on narrow Retina screens during a fling.
wide = "scene->width >= 768 && scene->scale == 2.0f"
if cpu.count(wide) != 1:
    raise SystemExit("Review the upstream scrolling resolution policy.")
raster.write_text(cpu.replace(wide, "scene->scale == 2.0f"))

for patch in ("HostNavigation.patch", "PrivateSession.patch"):
    subprocess.run(["git", "apply", "--no-index", "--exclude=core/yozora_navigation.c", engine / patch], check=True)

runtime = core / "yozora_core.cpp"
source = runtime.read_text()
page_settings = "    auto& settings = core->page->settings();\n"
if source.count(page_settings) != 1:
    raise SystemExit("Review the page settings in yozora_core.cpp.")
runtime.write_text(source.replace(page_settings, page_settings + """#if ENABLE(CSS_SELECTOR_JIT)
    // Use the normal selector matcher in embedded pages independently of JavaScriptCore's JIT.
    settings.setCSSSelectorJITCompilerEnabled(false);
#endif
"""))

project = Path("core/Core.cmake")
target = project.read_text()
anchor = '"${yozora_root}/core/core/YozoraTranslate.cpp"'
if target.count(anchor) != 1:
    raise SystemExit("Review the YozoraCore source list before updating the engine.")
for name in ("PageScript.cpp", "PageScript.h", "HostNavigation.inc", "HostNavigation.h", "DocumentHistory.h",
             "PrivateSession.cpp", "PrivateSession.h"):
    shutil.copyfile(engine / name, core / name)
client = core / "YozoraPageClient.cpp"
source = client.read_text()
install = "        yozora_install_gamepad(m_frame, world);"
if source.count(install) != 1 or source.count('#include "YozoraCoreInternal.h"') != 1:
    raise SystemExit("Review the normal-world installation point in YozoraPageClient.cpp.")
source = source.replace('#include "YozoraCoreInternal.h"', '#include "YozoraCoreInternal.h"\n#include "PageScript.h"')
client.write_text(source.replace(install, """        if (auto* global = m_frame.script().globalObject(world))
            LSInstallHandlers(&m_core, ::toRef(static_cast<JSC::JSGlobalObject*>(global)));
""" + install))
sources = [anchor, '"${yozora_root}/core/core/PageScript.cpp"', '"${yozora_root}/core/core/PrivateSession.cpp"']
project.write_text(target.replace(anchor, "\n        ".join(sources)))
