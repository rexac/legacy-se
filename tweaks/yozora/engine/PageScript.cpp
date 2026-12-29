// SPDX-License-Identifier: GPL-3.0-only
#include "config.h"
#include "PageScript.h"
#include "YozoraCoreInternal.h"
#include "YozoraCoreThread.h"
#include "DOMWrapperWorld.h"
#include "JSDOMWindowBase.h"
#include "LocalFrame.h"
#include "Page.h"
#include "ScriptController.h"
#include <JavaScriptCore/APICast.h>
#include <JavaScriptCore/JavaScript.h>
#include <algorithm>
#include <utility>
#include <vector>

using namespace WebCore;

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
