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
void LSResetUserScripts(yozora_core *);
void LSPasteText(yozora_core *, const char *bytes, size_t length, yozora_input_kind kind);
void LSAddUserScript(yozora_core *, const char *, size_t, int atEnd, int mainOnly);

typedef struct {
    const char *origin;
    const char *address;
    int mainFrame;
    size_t handler;
    const uint16_t *body;
    size_t length;
} LSFrameMessage;

// The bridge borrows the navigation observer's context until LSRemoveHandlers.
typedef void (*LSMessageReply)(void *, uint64_t, const LSFrameMessage *);
void LSSetHandlers(yozora_core *, void *, uint64_t, const char *names, LSMessageReply);
void LSRemoveHandlers(yozora_core *);

#ifdef __cplusplus
}
#include <JavaScriptCore/JavaScript.h>
void LSInstallHandlers(yozora_core *, JSContextRef);
#endif
