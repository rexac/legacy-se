// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include "yozora_core.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    LSHostStart,
    LSPageStart,
    LSRedirect,
    LSCommit,
    LSFinish,
    LSFailure,
    LSCancel,
    LSAppLink,
    LSObserverClosed
} LSNavigationEvent;

// All notifications, including the final release of the context, run on the core thread.
typedef void (*LSObserver)(void *, uint64_t, LSNavigationEvent, const char *, yozora_page_error);
void LSObserve(yozora_core *, LSObserver, void *);
void LSNextLoad(yozora_core *, uint64_t);
void LSUnobserve(yozora_core *);

#ifdef __cplusplus
}
#endif
