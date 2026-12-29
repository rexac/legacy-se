// SPDX-License-Identifier: GPL-3.0-only
#include "config.h"
#include "PrivateSession.h"
#include "CacheStorageProvider.h"
#include "CookieJarDB.h"
#include "DatabaseProvider.h"
#include "NetworkStorageSession.h"
#include "Page.h"
#include "StorageNamespace.h"
#include "YozoraBytecodeCache.h"
#include "YozoraCacheStorage.h"
#include "YozoraCoreThread.h"
#include "YozoraIDB.h"
#include <unordered_map>

using namespace WebCore;

static auto& sessions()
{
    static auto* index = new std::unordered_map<uint64_t, std::weak_ptr<LSPrivateSession>>;
    return *index;
}

LSPrivateSession::LSPrivateSession()
    : id(PAL::SessionID::generateEphemeralSessionID())
    , cookies(new NetworkStorageSession(id))
    , caches(YozoraCacheStorage::privateProvider())
    , databases(YozoraIDB::privateProvider(id))
{
    cookies->setCookieAcceptPolicy(CookieAcceptPolicy::OnlyFromMainDocumentDomain);
    // The upstream bytecode cache has a single process-wide directory.
    YozoraBytecodeCache::setPrivate(true);
}

LSPrivateSession::~LSPrivateSession()
{
    sessions().erase(id.toUInt64());
    if (sessions().empty())
        YozoraBytecodeCache::setPrivate(false);
}

std::shared_ptr<LSPrivateSession> LSPrivateSession::create()
{
    auto session = std::shared_ptr<LSPrivateSession>(new LSPrivateSession);
    sessions().emplace(session->id.toUInt64(), session);
    return session;
}

std::shared_ptr<LSPrivateSession> LSPrivateSession::forID(PAL::SessionID id)
{
    if (!id.isEphemeral())
        return nullptr;
    auto it = sessions().find(id.toUInt64());
    // An ephemeral page must never select the profile even if its owner is gone.
    RELEASE_ASSERT(it != sessions().end());
    auto session = it->second.lock();
    RELEASE_ASSERT(session);
    return session;
}

std::shared_ptr<LSPrivateSession> LSPrivateSession::forPage(Page* page)
{
    return page ? forID(page->sessionID()) : nullptr;
}

extern "C" void LSReleaseStore(LSStoreHandle* handle)
{
    if (handle)
        YozoraCoreThread::post([handle] { delete handle; });
}
