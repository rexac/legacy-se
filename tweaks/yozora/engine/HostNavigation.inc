// SPDX-License-Identifier: GPL-3.0-only
// Included in yozora_core.cpp. The table belongs to the WebCore thread, so a
// warm build can use the upstream core layout in every other translation unit.
#include "HostNavigation.h"
#include <unordered_map>

struct LSPageObserver {
    LSObserver callback;
    void* owner;
    uint64_t requested { 0 };
    uint64_t current { 0 };
};

static auto& pageObservers()
{
    static auto* observers = new std::unordered_map<yozora_core*, LSPageObserver>;
    return *observers;
}

extern "C" void LSObserve(yozora_core* core, LSObserver callback, void* owner)
{
    YozoraCoreThread::post([core, callback, owner] {
        pageObservers().emplace(core, LSPageObserver { callback, owner });
    });
}

extern "C" void LSUnobserve(yozora_core* core)
{
    YozoraCoreThread::post([core] {
        auto& observers = pageObservers();
        auto entry = observers.find(core);
        if (entry == observers.end())
            return;
        auto observer = entry->second;
        observers.erase(entry);
        observer.callback(observer.owner, 0, LSObserverClosed, nullptr, YOZORA_PAGE_ERROR_OTHER);
    });
}

extern "C" void LSNextLoad(yozora_core* core, uint64_t generation)
{
    YozoraCoreThread::post([core, generation] {
        auto entry = pageObservers().find(core);
        if (entry != pageObservers().end())
            entry->second.requested = generation;
    });
}

static void reportNavigation(yozora_core& core, LSNavigationEvent event, const char* url)
{
    auto entry = pageObservers().find(&core);
    if (entry == pageObservers().end())
        return;
    auto& observer = entry->second;
    // Stopping the previous loader can emit a cancellation between the request
    // and the new provisional load. Keep its original generation until start.
    if (event == LSHostStart)
        observer.current = observer.requested;
    observer.callback(observer.owner, observer.current, event, url, core.page_error);
}

static bool offerAppLink(yozora_core& core, const WebCore::NavigationAction& action,
    const WebCore::ResourceRequest& request, bool mainFrame)
{
    const auto& requester = action.requester();
    if (!mainFrame || !requester || !requester->frameID || requester->frameID != requester->topFrameID
        || !requester->url.protocolIsInHTTPFamily() || !action.processingUserGesture())
        return false;
    const auto& url = request.url();
    if (!url.isValid() || url.protocolIsInHTTPFamily() || !url.user().isEmpty() || !url.password().isEmpty())
        return false;
    auto text = url.string().utf8();
    if (text.length() >= 4096 || yozora_address_external(text.data(), nullptr) != YOZORA_EXTERNAL_SCHEME)
        return false;
    reportNavigation(core, LSAppLink, text.data());
    return true;
}
