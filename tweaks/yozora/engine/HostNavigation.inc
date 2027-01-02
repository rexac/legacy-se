// SPDX-License-Identifier: GPL-3.0-only
// Included in yozora_core.cpp. The table belongs to the WebCore thread, so a
// warm build can use the upstream core layout in every other translation unit.
#include "HostNavigation.h"
#include "yozora_useragent.h"
#include "Document.h"
#include "FormData.h"
#include "LocalFrame.h"
#include "SecurityOrigin.h"
#include "DocumentHistory.h"
#include <unordered_map>
#include <utility>
#include <vector>

// Copy the caller's bytes before releasing the UIKit request. Construct the
// WebCore objects on the core thread, scoped to this navigation only.
struct LSRequestData {
    std::vector<std::pair<std::string, std::string>> headers;
    std::vector<uint8_t> body;
    bool post;
    double timeout;

    void apply(WebCore::ResourceRequest& request) const
    {
        using namespace WebCore;
        using namespace WTF::StringLiterals;
        request.setTimeoutInterval(timeout);
        for (const auto& [name, value] : headers)
            request.setHTTPHeaderField(String::fromUTF8(name.c_str()), String::fromUTF8(value.c_str()));
        if (!headers.empty())
            request.setCachePolicy(ResourceRequestCachePolicy::DoNotUseAnyCache);
        if (post) {
            request.setHTTPMethod("POST"_s);
            request.setHTTPBody(FormData::create(std::span<const uint8_t> { body.data(), body.size() }));
        }
    }
};

struct LSPageObserver {
    LSObserver callback;
    void* owner;
    uint64_t requested { 0 };
    uint64_t current { 0 };
    LSPolicyObserver action { nullptr };
    LSPolicyObserver response { nullptr };
    LSDocumentHistory<WebCore::SubstituteData> documents { };
    std::string initialURL { };
    std::string userAgent { };
    std::string language { };
    WebCore::NavigationType hostNavigationType { WebCore::NavigationType::Other };
};

struct PendingPolicy {
    yozora_core* core;
    WebCore::PolicyAction allowed;
    WTF::CompletionHandler<void(WebCore::PolicyAction)> decision;
    std::string link;
};

static auto& pendingPolicies()
{
    static auto* policies = new std::unordered_map<uint64_t, PendingPolicy>;
    return *policies;
}

static void cancelPolicies(yozora_core* core)
{
    // Invoking a decision can re-enter WebCore. Remove it before calling out.
    std::vector<uint64_t> tokens;
    for (const auto& [token, policy] : pendingPolicies()) {
        if (policy.core == core)
            tokens.push_back(token);
    }
    for (auto token : tokens) {
        auto node = pendingPolicies().extract(token);
        if (!node.empty())
            node.mapped().decision(WebCore::PolicyAction::Ignore);
    }
}

extern "C" void LSCancelPolicies(yozora_core* core)
{
    YozoraCoreThread::post([core] { cancelPolicies(core); });
}

static auto& pageObservers()
{
    static auto* observers = new std::unordered_map<yozora_core*, LSPageObserver>;
    return *observers;
}

static void prepareHostRequest(yozora_core& core, WebCore::ResourceRequest& request, WebCore::NavigationType type)
{
    auto entry = pageObservers().find(&core);
    if (entry == pageObservers().end())
        return;
    entry->second.hostNavigationType = type;
    const auto& language = entry->second.language;
    if (!language.empty() && request.url().protocolIsInHTTPFamily()) {
        using namespace WTF::StringLiterals;
        request.setHTTPHeaderField("Accept-Language"_s, String::fromUTF8(language.c_str()));
    }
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
        auto observer = WTF::move(entry->second);
        observers.erase(entry);
        cancelPolicies(core);
        observer.callback(observer.owner, 0, LSObserverClosed, nullptr, nullptr, nullptr, YOZORA_PAGE_ERROR_OTHER);
    });
}

const char* LSCustomUserAgent(yozora_core& core)
{
    auto entry = pageObservers().find(&core);
    if (entry == pageObservers().end() || entry->second.userAgent.empty())
        return nullptr;
    return entry->second.userAgent.c_str();
}

extern "C" void LSNextLoad(yozora_core* core, uint64_t generation, LSPolicyObserver action, LSPolicyObserver response,
    const char* userAgent, const char* language)
{
    char clean[YOZORA_USER_AGENT_MAX + 1] { };
    if (userAgent)
        yozora_user_agent_normalize(userAgent, clean, sizeof clean);
    YozoraCoreThread::post([core, generation, action, response, agent = std::string(clean),
                              preferred = std::string(language ? language : "")] {
        cancelPolicies(core);
        auto entry = pageObservers().find(core);
        if (entry != pageObservers().end()) {
            entry->second.requested = generation;
            entry->second.action = action;
            entry->second.response = response;
            entry->second.userAgent = agent;
            entry->second.language = preferred;
            entry->second.hostNavigationType = WebCore::NavigationType::Other;
        }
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
    if (event == LSHostStart) {
        observer.current = observer.requested;
        observer.hostNavigationType = WebCore::NavigationType::Other;
    }
    if (event == LSHostStart || event == LSPageStart)
        observer.initialURL = url ? url : "";
    LSHistoryChange history { };
    WTF::CString origin;
    if (event == LSCommit) {
        auto& documents = observer.documents;
        documents.commit(core.token);
        history.index = documents.next - 1;
        history.count = documents.entries.size();
        history.traversal = documents.traversalToken == core.token;
        history.initialURL = observer.initialURL.c_str();
        auto* frame = core.page->localMainFrame();
        auto* document = frame ? frame->document() : nullptr;
        if (document && !document->securityOrigin().isOpaque())
            origin = document->securityOrigin().toString().utf8();
    }
    if (event == LSFinish)
        history.title = core.title.data();
    observer.callback(observer.owner, observer.current, event, url, origin.data(), &history, core.page_error);
}

// One tab owns one navigation list, even when several documents are alive.
// A zero offset transfers the list to a fresh page before its first request.
extern "C" int LSTransferHistory(yozora_core* from, yozora_core* to, int offset)
{
    bool moved = false;
    YozoraCoreThread::call([&] {
        auto source = pageObservers().find(from);
        auto destination = pageObservers().find(to);
        if (source == pageObservers().end() || destination == pageObservers().end())
            return;
        auto& documents = source->second.documents;
        if (offset) {
            if (!to->suspended || !documents.next)
                return;
            uint64_t token = 0;
            if (yozora_navigation_traverse(from->navigation, offset, &token) != YOZORA_OK)
                return;
            auto time = static_cast<int64_t>(WTF::WallTime::now().secondsSinceEpoch().milliseconds());
            if (yozora_navigation_commit(from->navigation, token, to->url.data(), "", time) != YOZORA_OK) {
                yozora_navigation_cancel(from->navigation, token);
                return;
            }
            yozora_navigation_finish(from->navigation, token);
            documents.traverse(token, documents.next - 1 + offset);
            from->token = token;
        }
        std::swap(from->navigation, to->navigation);
        std::swap(from->token, to->token);
        std::swap(documents, destination->second.documents);
        yozora_navigation_snapshot snapshot { };
        yozora_navigation_read(to->navigation, &snapshot);
        pthread_mutex_lock(&to->lock);
        to->shared.can_go_back = to->can_go_back = snapshot.can_go_back;
        to->shared.can_go_forward = to->can_go_forward = snapshot.can_go_forward;
        pthread_mutex_unlock(&to->lock);
        moved = true;
        if (offset) {
            reportNavigation(*to, LSHostStart, to->url.data());
            reportNavigation(*to, LSCommit, to->url.data());
            reportNavigation(*to, LSFinish, to->url.data());
        }
    });
    return moved;
}

static bool isAppLink(const WebCore::NavigationAction& action,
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
    return true;
}

static bool offerAppLink(yozora_core& core, const WebCore::NavigationAction& action,
    const WebCore::ResourceRequest& request, bool mainFrame)
{
    if (!isAppLink(action, request, mainFrame))
        return false;
    reportNavigation(core, LSAppLink, request.url().string().utf8().data());
    return true;
}

extern "C" void LSResolvePolicy(uint64_t token, int allow)
{
    YozoraCoreThread::post([token, allow] {
        auto node = pendingPolicies().extract(token);
        if (node.empty())
            return;
        auto& pending = node.mapped();
        if (allow && !pending.link.empty())
            reportNavigation(*pending.core, LSAppLink, pending.link.c_str());
        pending.decision(allow ? pending.allowed : WebCore::PolicyAction::Ignore);
    });
}

static void askHost(const LSPageObserver& observer, LSPolicyObserver callback, LSPolicy& info,
    const WebCore::HTTPHeaderMap& headers, PendingPolicy&& pending)
{
    static uint64_t nextToken = 0;
    info.token = ++nextToken;
    pendingPolicies().emplace(info.token, WTF::move(pending));
    std::vector<std::pair<WTF::CString, WTF::CString>> strings;
    for (const auto& header : headers)
        strings.emplace_back(header.key.utf8(), header.value.utf8());
    std::vector<LSHeader> fields;
    for (const auto& [name, value] : strings)
        fields.push_back({ name.data(), value.data() });
    info.headers = fields.data();
    info.count = fields.size();
    callback(observer.owner, observer.requested, &info);
}

static LSRequestCache hostCachePolicy(WebCore::ResourceRequestCachePolicy policy)
{
    using WebCore::ResourceRequestCachePolicy;
    switch (policy) {
    case ResourceRequestCachePolicy::UseProtocolCachePolicy:
        return LSCacheProtocol;
    case ResourceRequestCachePolicy::ReturnCacheDataElseLoad:
        return LSCachePreferStored;
    case ResourceRequestCachePolicy::ReturnCacheDataDontLoad:
        return LSCacheOnlyStored;
    default:
        return LSCacheReload;
    }
}

bool LSDecideAction(yozora_core& core, bool mainFrame, const WebCore::NavigationAction& action,
    const WebCore::ResourceRequest& request, bool redirect, bool allowed, WTF::CompletionHandler<void(WebCore::PolicyAction)>& decision)
{
    auto entry = pageObservers().find(&core);
    if (entry == pageObservers().end() || !entry->second.action)
        return false;
    auto url = request.url().string().utf8();
    auto original = action.originalRequest().url().string().utf8();
    auto method = request.httpMethod().utf8();
    const auto& requester = action.requester();
    auto source = requester ? requester->url.string().utf8() : WTF::CString();
    auto origin = requester ? requester->securityOrigin->toString().utf8() : WTF::CString();
    LSPolicy info { };
    info.url = url.data();
    // Keep the first URL across every hop of a main-frame redirect chain.
    info.requestURL = mainFrame && redirect && !entry->second.initialURL.empty()
        ? entry->second.initialURL.c_str() : original.data();
    info.source = source.data();
    info.origin = origin.data();
    info.method = method.data();
    info.cache = hostCachePolicy(request.cachePolicy());
    info.mainFrame = mainFrame;
    info.action.sourceMainFrame = requester ? requester->frameID == requester->topFrameID : mainFrame;
    auto type = action.type();
    if (mainFrame && core.begun && core.url == url) {
        // An explicit reload uses a new FrameLoadRequest. The generic
        // WebCore load path can report Other for a same-URL document.
        auto hostType = std::exchange(entry->second.hostNavigationType, WebCore::NavigationType::Other);
        if (type == WebCore::NavigationType::Other)
            type = hostType;
    }
    info.action.type = type == WebCore::NavigationType::Other ? -1 : static_cast<int>(type);
    info.action.userGesture = action.processingUserGesture();
    info.action.appLink = isAppLink(action, request, mainFrame);
    info.action.canHandle = allowed;
    info.action.redirect = redirect;
    auto result = allowed ? WebCore::PolicyAction::Use : WebCore::PolicyAction::Ignore;
    std::string link;
    if (info.action.appLink)
        link = url.data();
    askHost(entry->second, entry->second.action, info, request.httpHeaderFields(),
        { &core, result, WTF::move(decision), WTF::move(link) });
    return true;
}

bool LSDecideResponse(yozora_core& core, bool mainFrame, const WebCore::ResourceResponse& response,
    const WebCore::ResourceRequest& request, bool supported, WebCore::PolicyAction allowed,
    WTF::CompletionHandler<void(WebCore::PolicyAction)>& decision)
{
    auto entry = pageObservers().find(&core);
    if (entry == pageObservers().end() || !entry->second.response)
        return false;
    auto url = response.url().string().utf8();
    auto requestURL = request.url().string().utf8();
    auto method = request.httpMethod().utf8();
    auto mime = response.mimeType().utf8();
    auto encoding = response.textEncodingName().utf8();
    LSPolicy info { };
    info.url = url.data();
    info.requestURL = requestURL.data();
    info.method = method.data();
    info.cache = hostCachePolicy(request.cachePolicy());
    info.mainFrame = mainFrame;
    info.response = true;
    info.supported = supported;
    info.status = response.httpStatusCode();
    info.mime = mime.data();
    info.encoding = encoding.data();
    info.length = response.expectedContentLength();
    askHost(entry->second, entry->second.response, info, response.httpHeaderFields(),
        { &core, allowed, WTF::move(decision), { } });
    return true;
}
