// SPDX-License-Identifier: GPL-3.0-only
#include "config.h"
#include "PageScript.h"
#include "YozoraCoreInternal.h"
#include "YozoraCoreThread.h"
#include "DOMWrapperWorld.h"
#include "Document.h"
#include "DocumentInlines.h"
#include "DocumentPage.h"
#include "Editor.h"
#include "FocusController.h"
#include "FrameDestructionObserverInlines.h"
#include "JSDOMWindowBase.h"
#include "LocalFrame.h"
#include "LocalFrameInlines.h"
#include "Page.h"
#include "ScriptController.h"
#include "SecurityOrigin.h"
#include "UserContentController.h"
#include "UserScript.h"
#include <JavaScriptCore/APICast.h>
#include <JavaScriptCore/JavaScript.h>
#include <algorithm>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

using namespace WebCore;

extern "C" void LSPasteText(yozora_core* core, const char* bytes, size_t length, yozora_input_kind kind)
{
    if (!core || !length || kind == YOZORA_INPUT_NONE)
        return;
    YozoraCoreThread::post([core, text = std::string(bytes, length), kind] {
        if (!yozora_core_is_live(core) || !core->page || yozora_core_input_kind(core) != kind)
            return;
        RefPtr frame = core->page->focusController().focusedOrMainFrame();
        if (!frame || !frame->editor().canEdit())
            return;
        // Insert once as a paste. A line break in the clipboard must not act as Return.
        frame->editor().pasteAsPlainText(String::fromUTF8(std::span<const char> { text.data(), text.size() }), false);
        core->rendering = true;
    });
}

extern "C" void LSResetUserScripts(yozora_core* core)
{
    YozoraCoreThread::post([core] {
        if (!yozora_core_is_live(core) || !core->page)
            return;
        auto& controller = static_cast<UserContentController&>(core->page->userContentProviderForFrame());
        controller.removeUserScripts(mainThreadNormalWorldSingleton());
    });
}

extern "C" void LSAddUserScript(yozora_core* core, const char* bytes, size_t length, int atEnd, int mainOnly)
{
    std::string source(bytes, length);
    YozoraCoreThread::post([core, source = std::move(source), atEnd, mainOnly] {
        if (!yozora_core_is_live(core) || !core->page)
            return;
        auto& controller = static_cast<UserContentController&>(core->page->userContentProviderForFrame());
        auto time = atEnd ? UserScriptInjectionTime::DocumentEnd : UserScriptInjectionTime::DocumentStart;
        auto frames = mainOnly ? UserContentInjectedFrames::InjectInTopFrameOnly : UserContentInjectedFrames::InjectInAllFrames;
        auto script = makeUnique<UserScript>(String::fromUTF8(std::span<const char> { source.data(), source.size() }),
            URL { }, Vector<String> { }, Vector<String> { }, time, frames);
        controller.addUserScript(mainThreadNormalWorldSingleton(), WTF::move(script));
    });
}

extern "C" void LSRunPageScript(yozora_core* core, const uint16_t* characters, size_t length,
    int synchronous, LSScriptReply reply, void* user)
{
    // Copy before posting. An NSString can contain embedded nulls.
    std::vector<JSChar> script(length);
    if (length)
        std::copy_n(characters, length, script.begin());
    auto evaluate = [core, script = std::move(script), synchronous, reply, user] {
        if (!yozora_core_is_live(core) || !core->page)
            return reply(user, LSResultNoPage, nullptr, 0);
        RefPtr frame = core->page->localMainFrame();
        auto* global = frame ? frame->script().globalObject(mainThreadNormalWorldSingleton()) : nullptr;
        if (!global)
            return reply(user, LSResultNoPage, nullptr, 0);

        JSContextRef context = ::toRef(static_cast<JSC::JSGlobalObject*>(global));
        JSStringRef source = JSStringCreateWithCharacters(script.data(), script.size());
        JSValueRef exception = nullptr;
        JSValueRef value = JSEvaluateScript(context, source, nullptr, nullptr, 1, &exception);
        JSStringRelease(source);
        if (exception || !value)
            return reply(user, LSResultException, nullptr, 0);
        if (JSValueIsUndefined(context, value) || (synchronous && JSValueIsNull(context, value)))
            return reply(user, LSResultUndefined, nullptr, 0);

        JSValueProtect(context, value);
        JSStringRef result = synchronous ? JSValueToStringCopy(context, value, &exception)
                                         : JSValueCreateJSONString(context, value, 0, &exception);
        JSValueUnprotect(context, value);
        if (!result)
            return reply(user, LSResultUnsupported, nullptr, 0);
        static_assert(sizeof(JSChar) == sizeof(uint16_t));
        auto* text = reinterpret_cast<const uint16_t*>(JSStringGetCharactersPtr(result));
        reply(user, synchronous ? LSResultText : LSResultJSON, text, JSStringGetLength(result));
        JSStringRelease(result);
    };
    if (synchronous)
        YozoraCoreThread::call(std::move(evaluate));
    else
        YozoraCoreThread::post(std::move(evaluate));
}

// A registry on the WebCore thread ties a post to the originating page. The
// handler index is captured in a closure installed before the document scripts.
namespace {
struct MessageRoute {
    void* owner;
    uint64_t generation;
    std::string names;
    LSMessageReply deliver;
};

auto& routes()
{
    static auto* table = new std::unordered_map<yozora_core*, MessageRoute>;
    return *table;
}

JSValueRef postMessage(JSContextRef context, JSObjectRef, JSObjectRef, size_t count,
    const JSValueRef arguments[], JSValueRef* exception)
{
    JSValueRef empty = JSValueMakeUndefined(context);
    if (count != 4 || !JSValueIsNumber(context, arguments[1]) || !JSValueIsNumber(context, arguments[3])
        || !JSValueIsStrictEqual(context, arguments[0], JSContextGetGlobalObject(context)))
        return empty;

    // Read the actual document *after* serializing, since getters may navigate.
    JSStringRef json = JSValueCreateJSONString(context, arguments[2], 0, exception);
    if (!json)
        return empty;
    auto* window = dynamicDowncast<JSDOMWindowBase>(::toJS(context));
    auto* document = window ? window->scriptExecutionContext() : nullptr;
    if (document && document->isFullyActive() && document->frame()) {
        auto entry = routes().find(yozora_core_for_page(document->page()));
        if (entry != routes().end() && JSValueToNumber(context, arguments[3], nullptr) == entry->second.generation) {
            auto origin = document->securityOrigin().toString().utf8();
            auto url = document->url().string().utf8();
            LSFrameMessage message {
                document->securityOrigin().isOpaque() ? nullptr : origin.data(),
                url.data(), document->frame()->isMainFrame(),
                static_cast<size_t>(JSValueToNumber(context, arguments[1], nullptr)),
                reinterpret_cast<const uint16_t*>(JSStringGetCharactersPtr(json)), JSStringGetLength(json)
            };
            auto& route = entry->second;
            route.deliver(route.owner, route.generation, &message);
        }
    }
    JSStringRelease(json);
    return empty;
}
}

extern "C" void LSSetHandlers(yozora_core* core, void* owner, uint64_t generation, const char* names, LSMessageReply deliver)
{
    MessageRoute route { owner, generation, names, deliver };
    YozoraCoreThread::post([core, route = std::move(route)] {
        routes().insert_or_assign(core, route);
    });
}

extern "C" void LSRemoveHandlers(yozora_core* core)
{
    YozoraCoreThread::post([core] { routes().erase(core); });
}

void LSInstallHandlers(yozora_core* core, JSContextRef context)
{
    auto entry = routes().find(core);
    if (entry == routes().end())
        return;
    JSStringRef names = JSStringCreateWithUTF8CString(entry->second.names.c_str());
    JSValueRef handlers = JSValueMakeFromJSONString(context, names);
    JSStringRelease(names);
    if (!handlers)
        return;
    static const char installer[] = R"JS((function(names, post, generation) {
        const handlers = Object.create(null);
        const frame = window;
        names.forEach(function(name, index) {
            const handler = Object.freeze({
                postMessage: function(body) { post(frame, index, body, generation); }
            });
            Object.defineProperty(handlers, name, {value: handler, enumerable: true});
        });
        const webkit = frame.webkit || {};
        Object.defineProperty(webkit, 'messageHandlers', {value: handlers, configurable: true});
        if (!frame.webkit) Object.defineProperty(frame, 'webkit', {value: webkit, configurable: true});
    }))JS";
    JSValueProtect(context, handlers);
    JSStringRef source = JSStringCreateWithUTF8CString(installer);
    JSValueRef function = JSEvaluateScript(context, source, nullptr, nullptr, 1, nullptr);
    JSStringRelease(source);
    if (function && JSValueIsObject(context, function)) {
        JSValueRef args[] = { handlers, JSObjectMakeFunctionWithCallback(context, nullptr, postMessage),
            JSValueMakeNumber(context, entry->second.generation) };
        JSObjectCallAsFunction(context, JSValueToObject(context, function, nullptr), nullptr, 3, args, nullptr);
    }
    JSValueUnprotect(context, handlers);
}
