// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include "yozora_core.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct LSStoreHandle LSStoreHandle;
yozora_core *LSCreatePrivateCore(LSStoreHandle **, const char *fonts, const char *roots, char *error, size_t capacity);
void LSReleaseStore(LSStoreHandle *);

#ifdef __cplusplus
}

#include <memory>
#include <pal/SessionID.h>
#include <wtf/RefPtr.h>

namespace WebCore {
class CacheStorageProvider;
class DatabaseProvider;
class NetworkStorageSession;
class Page;
class StorageNamespace;
class PageConfiguration;
}

// The WK data store, its pages and in-flight requests each retain the session.
// Only the WebCore thread accesses or releases the objects below.
struct LSPrivateSession {
    static std::shared_ptr<LSPrivateSession> create();
    static std::shared_ptr<LSPrivateSession> forID(PAL::SessionID);
    static std::shared_ptr<LSPrivateSession> forPage(WebCore::Page*);
    ~LSPrivateSession();

    PAL::SessionID id;
    std::unique_ptr<WebCore::NetworkStorageSession> cookies;
    RefPtr<WebCore::StorageNamespace> local;
    RefPtr<WebCore::CacheStorageProvider> caches;
    RefPtr<WebCore::DatabaseProvider> databases;

private:
    LSPrivateSession();
};

struct LSStoreHandle {
    std::shared_ptr<LSPrivateSession> session;
};

WebCore::PageConfiguration LSPageConfiguration(yozora_core&, const std::shared_ptr<LSPrivateSession>&);
#endif
