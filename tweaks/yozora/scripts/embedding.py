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
raster.write_text(cpu)

# HTML supplied by an app can have no base URL. Only accept the exact blank
# document here. Network loads continue to use the upstream HTTP(S) checks.
loader = core / "yozora_core.cpp"
for patch in ("HostNavigation.patch", "PrivateSession.patch"):
    subprocess.run(["git", "apply", "--no-index", engine / patch], check=True)
source = loader.read_text()
address = "URL url({ }, String::fromUTF8(address.c_str()));\n    if (!url.isValid() || !url.protocolIsInHTTPFamily()"
prefix = "|| !has_http_prefix(base_url))"
for before, after in (
    (address, address.replace("!url.protocolIsInHTTPFamily()", "(!url.protocolIsInHTTPFamily() && !url.isAboutBlank())")),
    (prefix, '|| (!has_http_prefix(base_url) && std::strcmp(base_url, "about:blank")))'),
):
    if source.count(before) != 1:
        raise SystemExit("Review inline HTML handling in yozora_core.cpp before updating the engine.")
    source = source.replace(before, after)
loader.write_text(source)

project = Path("core/Core.cmake")
target = project.read_text()
anchor = '"${yozora_root}/core/core/YozoraTranslate.cpp"'
if target.count(anchor) != 1:
    raise SystemExit("Review the YozoraCore source list before updating the engine.")
for name in ("PageScript.cpp", "PageScript.h", "HostNavigation.inc", "HostNavigation.h",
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
