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
typedef struct {
    size_t index;
    size_t count;
    int traversal;
    const char *initialURL;
    const char *title;
} LSHistoryChange;

int LSTransferHistory(yozora_core *from, yozora_core *to, int offset);
int LSGoToOffset(yozora_core *, int offset);
typedef void (*LSObserver)(void *, uint64_t, LSNavigationEvent, const char *, const char *, const LSHistoryChange *, yozora_page_error);
typedef struct {
    const char *name;
    const char *value;
} LSHeader;

int LSLoadRequest(yozora_core *, const char *url, const LSHeader *, size_t count,
                  int post, const uint8_t *body, size_t length, double timeout);
int LSLoadData(yozora_core *, const char *bytes, size_t length, const char *mime,
               const char *encoding, const char *baseURL);

typedef struct {
    int type;
    int sourceMainFrame;
    int userGesture;
    int appLink;
    int canHandle;
    int redirect;
} LSActionDetails;

typedef enum {
    LSCacheProtocol,
    LSCacheReload,
    LSCachePreferStored,
    LSCacheOnlyStored,
} LSRequestCache;

typedef struct {
    uint64_t token;
    const char *url;
    const char *requestURL;
    const char *source;
    const char *origin;
    const char *method;
    const LSHeader *headers;
    size_t count;
    LSRequestCache cache;
    LSActionDetails action;
    int mainFrame;
    int response;
    int status;
    int supported;
    const char *mime;
    const char *encoding;
    long long length;
} LSPolicy;

typedef void (*LSPolicyObserver)(void *, uint64_t, const LSPolicy *);
void LSObserve(yozora_core *, LSObserver, void *);
void LSNextLoad(yozora_core *, uint64_t, LSPolicyObserver, LSPolicyObserver, const char *userAgent,
                const char *language);
void LSResolvePolicy(uint64_t, int allow);
void LSCancelPolicies(yozora_core *);
void LSUnobserve(yozora_core *);

#ifdef __cplusplus
}
#include "FrameLoaderTypes.h"
#include <wtf/CompletionHandler.h>
namespace WebCore {
class NavigationAction;
class ResourceRequest;
class ResourceResponse;
}
const char* LSCustomUserAgent(yozora_core&);
bool LSDecideAction(yozora_core&, bool mainFrame, const WebCore::NavigationAction&, const WebCore::ResourceRequest&,
    bool redirect, bool allowed, WTF::CompletionHandler<void(WebCore::PolicyAction)>&);
bool LSDecideResponse(yozora_core&, bool mainFrame, const WebCore::ResourceResponse&, const WebCore::ResourceRequest&, bool supported,
    WebCore::PolicyAction, WTF::CompletionHandler<void(WebCore::PolicyAction)>&);
#endif
