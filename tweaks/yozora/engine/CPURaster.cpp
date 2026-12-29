// SPDX-License-Identifier: GPL-3.0-only
#include "YozoraMetal.h"

// YozoraRaster::paintTile tries Metal on every Apple ARM64 target. Its Metal
// surface pool needs iOS 11. Returning an empty image selects SkSurfaces::Raster
// in the caller, just as YozoraMetal.mm does when GPU painting is disabled.
sk_sp<SkImage> yozora_metal_tile(int, int, size_t, SkImage*, void*,
    void (*)(SkCanvas&, SkImage*, void*), void*, void**, bool*, bool*)
{
    return nullptr;
}
