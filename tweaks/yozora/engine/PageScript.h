// SPDX-License-Identifier: GPL-3.0-only
#pragma once

#include "yozora_core.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    LSResultUndefined,
    LSResultText,
    LSResultJSON,
    LSResultNoPage,
    LSResultException,
    LSResultUnsupported
} LSScriptResult;

// Runs once on the core thread. Characters are valid only during the callback.
typedef void (*LSScriptReply)(void *, LSScriptResult, const uint16_t *, size_t);
void LSRunPageScript(yozora_core *, const uint16_t *, size_t, int synchronous, LSScriptReply, void *);

#ifdef __cplusplus
}
#endif
