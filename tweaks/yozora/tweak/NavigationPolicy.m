// SPDX-License-Identifier: GPL-3.0-only
#import "BackForwardList.h"
#import "FrameMessages.h"
#import "NavigationPolicy.h"
#import <objc/runtime.h>
#include <string.h>

// WKNavigationDelegatePrivate.h in WebKit 601 and 602. The intervening value
// means download. The host can ask WebKit to load a URL without opening an app.
static const NSInteger AllowWithoutTryingAppLink = WKNavigationActionPolicyAllow + 2;

static void LogAction(BOOL native, WKNavigationType type, NSURLRequest *request,
                      NSURL *current, BOOL mainFrame) {
    NSLog(@"LegacySE: WK %@ action type=%ld main=%d sameURL=%d cache=%lu",
          native ? @"native" : @"adapted", (long)type, mainFrame,
          [request.URL isEqual:current], (unsigned long)request.cachePolicy);
}

// The host owns the first native load so it can continue on a system fallback.
// Subsequent WebCore actions use an isolated source to leave that load alone.
@interface LSAuthorization : NSObject <WKNavigationDelegate>
@property(nonatomic, weak) id<WKNavigationDelegate> delegate;
@property(nonatomic, weak) WKWebView *host;
@property(nonatomic, strong) WKWebView *source;
@property(nonatomic, strong) WKNavigation *navigation;
@property(nonatomic, copy) NSURLRequest *request;
@property(nonatomic, copy) BOOL (^start)(WKWebView *, WKNavigation *);
@property(nonatomic, copy) LSPolicyReply redirectReply;
@property(nonatomic, strong) NSURL *redirectSource;
@property(nonatomic) BOOL reload;
@property(nonatomic, copy) LSRestorePage restore;
@property(nonatomic, strong) NSURL *documentOrigin;
@property(nonatomic, strong) WKFrameInfo *nativeTarget;
#if !LS_SYSTEM_WIDE
@property(nonatomic) BOOL observeOnly;
@property(nonatomic) BOOL followRedirect;
#endif
@end

static char authorizationKey;
static char nativeTargetKey;
static char targetFrameKey;
static char reloadTypeKey;
static char frameDocumentKey;
static char documentOriginKey;
static char redirectSourceKey;
static char policyRequestKey;

// The policy-only load starts at the destination. Expose the original
// WebCore navigation URL while keeping action.request at the current hop.
static void MarkRedirectAction(WKNavigationAction *action, NSURL *source) {
    SEL selector = NSSelectorFromString(@"_originalURL");
    Method method = class_getInstanceMethod(WKNavigationAction.class, selector);
    if (!method || !source) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        IMP original = method_getImplementation(method);
        method_setImplementation(method, imp_implementationWithBlock(^NSURL *(WKNavigationAction *sender) {
            return objc_getAssociatedObject(sender, &redirectSourceKey) ?: ((id (*)(id, SEL))original)(sender, selector);
        }));
    });
    objc_setAssociatedObject(action, &redirectSourceKey, source, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// The native loader has no committed document for an adapted view. Describe
// the visible document on this action's real target frame before asking the host.
static void SetDocumentFrame(WKNavigationAction *action, NSURL *document, LSAuthorization *gate) {
    WKFrameInfo *target = gate.nativeTarget ?: action.targetFrame;
    if (!target || (!document && !gate.nativeTarget)) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SEL typeSelector = @selector(navigationType);
        Method type = class_getInstanceMethod(WKNavigationAction.class, typeSelector);
        IMP originalType = method_getImplementation(type);
        method_setImplementation(type, imp_implementationWithBlock(^WKNavigationType(WKNavigationAction *sender) {
            if (objc_getAssociatedObject(sender, &reloadTypeKey)) return WKNavigationTypeReload;
            return ((WKNavigationType (*)(id, SEL))originalType)(sender, typeSelector);
        }));
        SEL frameSelector = @selector(targetFrame);
        Method frame = class_getInstanceMethod(WKNavigationAction.class, frameSelector);
        IMP originalFrame = method_getImplementation(frame);
        method_setImplementation(frame, imp_implementationWithBlock(^WKFrameInfo *(WKNavigationAction *sender) {
            return objc_getAssociatedObject(sender, &targetFrameKey) ?: ((id (*)(id, SEL))originalFrame)(sender, frameSelector);
        }));
        SEL requestSelector = @selector(request);
        Method request = class_getInstanceMethod(WKFrameInfo.class, requestSelector);
        IMP originalRequest = method_getImplementation(request);
        method_setImplementation(request, imp_implementationWithBlock(^NSURLRequest *(WKFrameInfo *sender) {
            return objc_getAssociatedObject(sender, &frameDocumentKey) ?: ((id (*)(id, SEL))originalRequest)(sender, requestSelector);
        }));
        SEL originSelector = @selector(securityOrigin);
        Method securityOrigin = class_getInstanceMethod(WKFrameInfo.class, originSelector);
        IMP originalOrigin = method_getImplementation(securityOrigin);
        method_setImplementation(securityOrigin, imp_implementationWithBlock(^WKSecurityOrigin *(WKFrameInfo *sender) {
            return objc_getAssociatedObject(sender, &documentOriginKey) ?: ((id (*)(id, SEL))originalOrigin)(sender, originSelector);
        }));
    });
    if (!gate.nativeTarget) {
        objc_setAssociatedObject(target, &frameDocumentKey, [NSURLRequest requestWithURL:document], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(target, &documentOriginKey, LSSecurityOrigin(gate.documentOrigin), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(action, &targetFrameKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (gate.reload) objc_setAssociatedObject(action, &reloadTypeKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// WKWebView canonicalizes an empty HTTP path before asking the delegate.
// Keep the authority, query and fragment intact when comparing the action.
static NSURL *DocumentURL(NSURL *url) {
    NSURLComponents *parts = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:YES];
    if (parts.percentEncodedPath.length) return url;
    parts.percentEncodedPath = @"/";
    return parts.URL ?: url;
}

static BOOL MatchesRequest(NSURLRequest *request, NSURLRequest *initial) {
    return [DocumentURL(request.URL) isEqual:DocumentURL(initial.URL)] &&
           [request.HTTPMethod isEqual:initial.HTTPMethod];
}

// Keep the host's GET request options on a same-origin redirect. WebCore
// supplies the current hop's headers, including its referrer and cookie policy.
static NSURLRequest *RedirectRequest(NSURLRequest *previous, NSURLRequest *next) {
    NSURL *from = previous.URL;
    NSURL *to = next.URL;
    if (!from || ![from.scheme.lowercaseString isEqual:to.scheme.lowercaseString] ||
        ![from.host.lowercaseString isEqual:to.host.lowercaseString]) return nil;
    NSInteger standardPort = [to.scheme.lowercaseString isEqual:@"https"] ? 443 : 80;
    NSInteger oldPort = from.port ? from.port.integerValue : standardPort;
    NSInteger newPort = to.port ? to.port.integerValue : standardPort;
    if (oldPort != newPort) return nil;
    NSMutableURLRequest *result = [previous mutableCopy];
    result.URL = to;
    result.mainDocumentURL = to;
    result.allHTTPHeaderFields = next.allHTTPHeaderFields;
    result.cachePolicy = next.cachePolicy;
    return result;
}

NSMutableURLRequest *LSReloadRequest(LSEngineView *page, NSURL *url) {
    NSURLRequest *previous = objc_getAssociatedObject(page, &policyRequestKey);
    NSMutableURLRequest *request = [previous.URL isEqual:url] ? [previous mutableCopy] :
        [NSMutableURLRequest requestWithURL:url];
    request.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    request.mainDocumentURL = url;
    request.allHTTPHeaderFields = nil;
    [request setValue:NSLocale.preferredLanguages.firstObject forHTTPHeaderField:@"Accept-Language"];
    return request;
}

#if !LS_SYSTEM_WIDE
static __weak WKWebView *policyView;
static __weak WKNavigationAction *policyAction;

// Restrict reads to the native action being delivered on the main thread.
// Only the getter names enter the diagnostic log.
static void ObserveActionReads(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSString *name in @[@"request", @"sourceFrame", @"targetFrame", @"_originalURL",
                                 @"navigationType", @"_isUserInitiated", @"_shouldOpenExternalURLs",
                                 @"_shouldOpenAppLinks", @"_canHandleRequest"]) {
            SEL selector = NSSelectorFromString(name);
            Method method = class_getInstanceMethod(WKNavigationAction.class, selector);
            if (!method) continue;
            IMP original = method_getImplementation(method);
            void (^observe)(WKNavigationAction *) = ^(WKNavigationAction *sender) {
                if (NSThread.isMainThread && policyAction == sender)
                    NSLog(@"LegacySE: WK action read %@", name);
            };
            char type[16] = {0};
            method_getReturnType(method, type, sizeof(type));
            if (type[0] == '@') {
                method_setImplementation(method, imp_implementationWithBlock(^id(WKNavigationAction *sender) {
                    observe(sender);
                    return ((id (*)(id, SEL))original)(sender, selector);
                }));
            } else if (!strcmp(type, @encode(NSInteger))) {
                method_setImplementation(method, imp_implementationWithBlock(^NSInteger(WKNavigationAction *sender) {
                    observe(sender);
                    return ((NSInteger (*)(id, SEL))original)(sender, selector);
                }));
            } else if (!strcmp(type, @encode(BOOL))) {
                method_setImplementation(method, imp_implementationWithBlock(^BOOL(WKNavigationAction *sender) {
                    observe(sender);
                    return ((BOOL (*)(id, SEL))original)(sender, selector);
                }));
            }
        }
    });
}

static void LogDecisionContext(WKWebView *view) {
    BOOL main = NSThread.isMainThread;
    NSLog(@"LegacySE: WK action reply main=%d synchronous=%d", main, main && policyView == view);
}

void LSRecordPolicyRead(UIView *view, SEL selector) {
    if (NSThread.isMainThread && view == policyView)
        NSLog(@"LegacySE: WK policy read %@", NSStringFromSelector(selector));
}

static BOOL SameOrigin(WKSecurityOrigin *origin, NSURL *url) {
    NSInteger port = url.port.integerValue;
    NSInteger defaultPort = [url.scheme isEqual:@"https"] ? 443 : 80;
    return [origin.protocol isEqual:url.scheme] && [origin.host isEqual:url.host] &&
           (origin.port ?: defaultPort) == (port ?: defaultPort);
}

static NSInteger ActionFlag(WKNavigationAction *action, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    IMP getter = [action respondsToSelector:selector] ? [action methodForSelector:selector] : NULL;
    return getter ? ((BOOL (*)(id, SEL))getter)(action, selector) : -1;
}

static void LogNativeFrames(WKWebView *view, WKNavigationAction *action) {
    NSURL *current = view.URL;
    NSURLRequest *request = action.request;
    WKFrameInfo *source = action.sourceFrame;
    WKFrameInfo *target = action.targetFrame;
    WKBackForwardList *history = view.backForwardList;
    WKBackForwardListItem *item = history.currentItem;
    NSLog(@"LegacySE: WK action state url=%d targetURL=%d documentMatch=%d title=%d visible=%d",
          current != nil, target.request.URL != nil, [request.mainDocumentURL isEqual:request.URL],
          view.title.length > 0, view.window != nil);
    NSLog(@"LegacySE: WK action frames source=%d sourceMain=%d target=%d document=%d headers=%lu",
          [source.request.URL isEqual:current], source.isMainFrame,
          [target.request.URL isEqual:current], [request.mainDocumentURL isEqual:current],
          (unsigned long)request.allHTTPHeaderFields.count);
    NSLog(@"LegacySE: WK action context sourceFrame=%d targetOrigin=%d historyItem=%d historyURL=%d historyInitialURL=%d back=%d forward=%d loading=%d complete=%d",
          source != nil, SameOrigin(target.securityOrigin, current), item != nil,
          [item.URL isEqual:current], [item.initialURL isEqual:current],
          view.canGoBack, view.canGoForward, view.isLoading, view.estimatedProgress >= 1);
    NSString *agent = [request valueForHTTPHeaderField:@"User-Agent"];
    NSLog(@"LegacySE: WK action transport encoding=%d connection=%d host=%d fetchSite=%d upgrade=%d",
          [request valueForHTTPHeaderField:@"Accept-Encoding"].length != 0,
          [request valueForHTTPHeaderField:@"Connection"].length != 0,
          [request valueForHTTPHeaderField:@"Host"].length != 0,
          [request valueForHTTPHeaderField:@"Sec-Fetch-Site"].length != 0,
          [request valueForHTTPHeaderField:@"Upgrade-Insecure-Requests"].length != 0);
    NSLog(@"LegacySE: WK host overrides load=%d reload=%d",
          [view methodForSelector:@selector(loadRequest:)] != [WKWebView instanceMethodForSelector:@selector(loadRequest:)],
          [view methodForSelector:@selector(reloadFromOrigin)] != [WKWebView instanceMethodForSelector:@selector(reloadFromOrigin)]);
    SEL originalSelector = NSSelectorFromString(@"_originalURL");
    if ([action respondsToSelector:originalSelector]) {
        IMP getter = [action methodForSelector:originalSelector];
        NSURL *original = ((NSURL *(*)(id, SEL))getter)(action, originalSelector);
        NSLog(@"LegacySE: WK original URL present=%d request=%d current=%d",
              original != nil, [original isEqual:request.URL], [original isEqual:current]);
    }
    NSLog(@"LegacySE: WK action request GET=%d cookies=%d body=%d agent=%d customAgent=%d referer=%d origin=%d external=%ld appLinks=%ld userInitiated=%ld",
          [request.HTTPMethod isEqual:@"GET"], request.HTTPShouldHandleCookies,
          request.HTTPBody != nil || request.HTTPBodyStream != nil, agent.length != 0,
          agent.length != 0 && [agent isEqual:view.customUserAgent],
          [request valueForHTTPHeaderField:@"Referer"].length != 0,
          [request valueForHTTPHeaderField:@"Origin"].length != 0,
          (long)ActionFlag(action, @"_shouldOpenExternalURLs"), (long)ActionFlag(action, @"_shouldOpenAppLinks"),
          (long)ActionFlag(action, @"_isUserInitiated"));
    NSLog(@"LegacySE: WK action headers accept=%d language=%d cacheControl=%d pragma=%d",
          [request valueForHTTPHeaderField:@"Accept"].length != 0,
          [request valueForHTTPHeaderField:@"Accept-Language"].length != 0,
          [request valueForHTTPHeaderField:@"Cache-Control"].length != 0,
          [request valueForHTTPHeaderField:@"Pragma"].length != 0);
}
#endif

void LSCancelAuthorization(UIView *view) {
    LSAuthorization *gate = objc_getAssociatedObject(view, &authorizationKey);
    if (!gate) return;
    WKWebView *browser = (WKWebView *)view;
    if (browser.navigationDelegate == gate) browser.navigationDelegate = gate.delegate;
    objc_setAssociatedObject(view, &authorizationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (gate.source.navigationDelegate == gate) [gate.source stopLoading];
    if (gate.redirectReply) {
        NSLog(@"LegacySE: WK redirect revoked");
        gate.redirectReply(NO);
    }
}

BOOL LSAuthorizingReload(WKWebView *view) {
    LSAuthorization *gate = objc_getAssociatedObject(view, &authorizationKey);
    return gate.reload;
}

@implementation LSAuthorization
- (BOOL)respondsToSelector:(SEL)selector {
    return [super respondsToSelector:selector] || (!self.source && [self.delegate respondsToSelector:selector]);
}

- (id)forwardingTargetForSelector:(SEL)selector {
    return self.source ? nil : self.delegate;
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)view {
    if (self.source) {
        WKWebView *host = self.host;
        if (host && objc_getAssociatedObject(host, &authorizationKey) == self)
            LSCancelAuthorization(host);
        return;
    }
    id<WKNavigationDelegate> delegate = self.delegate;
    LSCancelAuthorization(view);
    if ([delegate respondsToSelector:_cmd]) [delegate webViewWebContentProcessDidTerminate:view];
}

#if !LS_SYSTEM_WIDE
- (void)webView:(WKWebView *)view didCommitNavigation:(WKNavigation *)navigation {
    if (self.source) return;
    id<WKNavigationDelegate> delegate = self.delegate;
    if (self.observeOnly && view.navigationDelegate == self) LSCancelAuthorization(view);
    if ([delegate respondsToSelector:_cmd]) [delegate webView:view didCommitNavigation:navigation];
}
#endif

- (void)webView:(WKWebView *)view decidePolicyForNavigationAction:(WKNavigationAction *)action
    decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
    id<WKNavigationDelegate> delegate = self.delegate;
    if (self.source) {
        // Finish the temporary navigation before handing the decision to the app.
        WKWebView *host = self.host;
        decide(WKNavigationActionPolicyCancel);
        if (!host || objc_getAssociatedObject(host, &authorizationKey) != self) return;
        if (view != self.source || !action.targetFrame.isMainFrame ||
            !MatchesRequest(action.request, self.request) || host.navigationDelegate != delegate ||
            ![delegate respondsToSelector:_cmd]) {
            LSCancelAuthorization(host);
            return;
        }
        self.source.navigationDelegate = nil;
        [self askHost:host action:action completion:nil];
        return;
    }
#if !LS_SYSTEM_WIDE
    if (self.observeOnly) {
        if (!self.followRedirect) LSCancelAuthorization(view);
        self.followRedirect = NO;
        LogAction(YES, action.navigationType, action.request, view.URL, action.targetFrame.isMainFrame);
        LogNativeFrames(view, action);
        if (![delegate respondsToSelector:_cmd]) {
            decide(WKNavigationActionPolicyAllow);
            return;
        }
        WKWebView *previous = policyView;
        WKNavigationAction *previousAction = policyAction;
        policyView = view;
        policyAction = action;
        __weak WKWebView *observedView = view;
        [delegate webView:view decidePolicyForNavigationAction:action decisionHandler:^(WKNavigationActionPolicy policy) {
            LogDecisionContext(observedView);
            NSLog(@"LegacySE: WK system action decision=%ld", (long)policy);
            decide(policy);
        }];
        policyView = previous;
        policyAction = previousAction;
        return;
    }
#endif
    if (![delegate respondsToSelector:_cmd]) {
        LSCancelAuthorization(view);
        decide(WKNavigationActionPolicyCancel);
        return;
    }
    if (!action.targetFrame.isMainFrame) {
        [delegate webView:view decidePolicyForNavigationAction:action decisionHandler:decide];
        return;
    }
    if (self.restore) {
        NSURL *url = action.request.URL;
        NSString *scheme = url.scheme.lowercaseString;
        if (([url.host isEqual:self.request.URL.host] && [url.port isEqual:self.request.URL.port]) ||
            !([scheme isEqual:@"https"] || [scheme isEqual:@"http"])) {
            [delegate webView:view decidePolicyForNavigationAction:action decisionHandler:decide];
            return;
        }
        // The session document is local to Alook. Only the destination belongs
        // to the engine. Keep the original policy decision and navigation identity.
        [self askHost:view action:action completion:decide];
        return;
    }
    // A live tab may now contain a form submission at the very same URL.
    BOOL otherAction = self.reload && (action.navigationType != WKNavigationTypeReload ||
        action.request.HTTPBody || action.request.HTTPBodyStream || !action.request.HTTPShouldHandleCookies);
    if (otherAction || !MatchesRequest(action.request, self.request)) {
        NSLog(@"LegacySE: using system transformed request");
        LSCancelAuthorization(view);
        [delegate webView:view decidePolicyForNavigationAction:action decisionHandler:decide];
        return;
    }
    view.navigationDelegate = delegate;
    [self askHost:view action:action completion:decide];
}

- (void)askHost:(WKWebView *)view action:(WKNavigationAction *)action
    completion:(void (^)(WKNavigationActionPolicy))decide {
    id<WKNavigationDelegate> delegate = self.delegate;
    if (self.redirectReply) MarkRedirectAction(action, self.redirectSource);
    if (self.source) {
        NSURL *document = self.reload ? self.request.URL : view.backForwardList.currentItem.URL;
        SetDocumentFrame(action, document, self);
    }
    LogAction(YES, action.navigationType, action.request, view.URL, action.targetFrame.isMainFrame);
#if !LS_SYSTEM_WIDE
    LogNativeFrames(view, action);
    WKWebView *previous = policyView;
    WKNavigationAction *previousAction = policyAction;
    policyView = view;
    policyAction = action;
#endif
    NSLog(@"LegacySE: WK native action requested");
    __weak WKWebView *weakView = view;
    __block BOOL answered = NO;
    [delegate webView:view decidePolicyForNavigationAction:action decisionHandler:^(WKNavigationActionPolicy policy) {
#if !LS_SYSTEM_WIDE
        LogDecisionContext(weakView);
#endif
        dispatch_async(dispatch_get_main_queue(), ^{
            if (answered) return;
            answered = YES;
            WKWebView *host = weakView;
            if (!host || objc_getAssociatedObject(host, &authorizationKey) != self) {
                NSLog(@"LegacySE: WK stale action decision");
                if (decide) decide(WKNavigationActionPolicyCancel);
                return;
            }
            BOOL allowed = policy == WKNavigationActionPolicyAllow || policy == AllowWithoutTryingAppLink;
            if (self.restore && !allowed) {
                // Alook can discard an intermediate action while rebuilding history.
                decide(policy);
                return;
            }
            LSPolicyReply redirect = self.redirectReply;
            self.redirectReply = nil;
            LSCancelAuthorization(host);
            if (redirect) {
                NSLog(@"LegacySE: WK redirect decision=%ld", (long)policy);
                redirect(allowed);
                return;
            }
            if (self.reload && ![DocumentURL(host.URL) isEqual:DocumentURL(self.request.URL)]) {
                if (decide) decide(WKNavigationActionPolicyCancel);
                return;
            }
            if (allowed) {
                NSLog(@"LegacySE: WK native action allowed");
                // BindWK snapshots the original target while the first navigation starts.
                // The isolated policy loader has its own, unrelated blank document.
                objc_setAssociatedObject(host, &nativeTargetKey, action.targetFrame, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                BOOL started = self.restore ? self.restore(host, self.navigation, action.request)
                                            : self.start(host, self.navigation);
                objc_setAssociatedObject(host, &nativeTargetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (started) {
                    if (decide) decide(WKNavigationActionPolicyCancel);
                    return;
                }
            } else NSLog(@"LegacySE: WK native action declined policy=%ld", (long)policy);
            if (decide) decide(policy);
        });
    }];
#if !LS_SYSTEM_WIDE
    policyView = previous;
    policyAction = previousAction;
#endif
}
@end

static LSAuthorization *InstallAuthorization(WKWebView *view) {
#if !LS_SYSTEM_WIDE
    ObserveActionReads();
#endif
    LSAuthorization *gate = [LSAuthorization new];
    gate.host = view;
    gate.delegate = view.navigationDelegate;
    objc_setAssociatedObject(view, &authorizationKey, gate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return gate;
}

#if !LS_SYSTEM_WIDE
void LSObserveSystemNavigation(WKWebView *view, BOOL followRedirect) {
    if (![view.navigationDelegate respondsToSelector:@selector(webView:decidePolicyForNavigationAction:decisionHandler:)]) return;
    LSAuthorization *gate = InstallAuthorization(view);
    gate.observeOnly = YES;
    gate.followRedirect = followRedirect;
    view.navigationDelegate = gate;
}
#endif

static WKNavigation *RequestAction(WKWebView *view, LSAuthorization *gate, NSURLRequest *request) {
    gate.request = request;
    WKWebView *loader = view;
    if (gate.reload || gate.redirectReply) {
        WKWebViewConfiguration *config = [WKWebViewConfiguration new];
        config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
        config.preferences.javaScriptEnabled = NO;
        gate.source = [[WKWebView alloc] initWithFrame:CGRectZero configuration:config];
        gate.source.customUserAgent = view.customUserAgent;
        loader = gate.source;
        if (!loader) {
            LSCancelAuthorization(view);
            return nil;
        }
    }
    loader.navigationDelegate = gate;
    gate.navigation = LSLoadNativeRequest(loader, request);
    if (!gate.navigation) LSCancelAuthorization(view);
    return gate.navigation;
}

BOOL LSIsAlookRestore(NSURL *url) {
    if (![url.host isEqual:@"127.0.0.1"] || !url.query.length ||
        ![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.ld.TakeBrowser"]) return NO;
    NSString *path = url.path.lowercaseString;
    return [path containsString:@"restore"] || [path containsString:@"session"];
}

WKNavigation *LSRestoreAlook(WKWebView *view, NSURLRequest *request, LSRestorePage restore) {
    LSAuthorization *gate = InstallAuthorization(view);
    gate.restore = restore;
    return RequestAction(view, gate, request);
}

WKNavigation *LSAuthorizeNativeReload(WKWebView *view, NSURLRequest *request, WKNavigation *(^reload)(void),
                                     BOOL (^start)(WKWebView *, WKNavigation *)) {
    LSAuthorization *gate = InstallAuthorization(view);
    gate.request = request;
    gate.start = start;
    gate.reload = YES;
    view.navigationDelegate = gate;
    gate.navigation = reload();
    if (!gate.navigation) LSCancelAuthorization(view);
    return gate.navigation;
}

WKNavigation *LSAuthorizeRequest(WKWebView *view, NSURLRequest *request, LSEngineView *reloadPage,
                                 BOOL (^start)(WKWebView *, WKNavigation *)) {
    LSAuthorization *gate = InstallAuthorization(view);
    gate.start = start;
    gate.reload = reloadPage != nil;
    gate.documentOrigin = reloadPage.documentOrigin;
    return RequestAction(view, gate, request);
}

// Public Objective-C delegate properties backed by the WebCore policy event.
@interface LSAction : NSObject
@property(nonatomic, copy) NSURLRequest *request;
@property(nonatomic) WKNavigationType navigationType;
@property(nonatomic, strong) WKFrameInfo *sourceFrame;
@property(nonatomic, strong) WKFrameInfo *targetFrame;
@property(nonatomic, strong, getter=_originalURL) NSURL *originalURL;
@property(nonatomic, getter=_isUserInitiated) BOOL userInitiated;
@property(nonatomic, getter=_canHandleRequest) BOOL canHandle;
@property(nonatomic, getter=_shouldOpenExternalSchemes) BOOL externalSchemes;
@end
@implementation LSAction
- (BOOL)_shouldOpenExternalURLs { return self.externalSchemes; }
- (BOOL)_shouldOpenAppLinks { return NO; }
- (id)_userInitiatedAction { return nil; }
- (NSInteger)_syntheticClickType { return 0; }
@end

@interface LSResponse : NSObject
@property(nonatomic, getter=isForMainFrame) BOOL forMainFrame;
@property(nonatomic) BOOL canShowMIMEType;
@property(nonatomic, strong) NSURLResponse *response;
@property(nonatomic, copy, getter=_request) NSURLRequest *request;
@property(nonatomic, strong, getter=_frame) WKFrameInfo *frame;
@end
@implementation LSResponse
@end

static void BindWK(WKWebView *view, LSEngineView *page, NSURLRequest *authorizedRequest) {
    __weak WKWebView *weakView = view;
    __weak LSEngineView *weakPage = page;
    objc_setAssociatedObject(page, &policyRequestKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    if ([view.navigationDelegate respondsToSelector:@selector(webView:decidePolicyForNavigationAction:decisionHandler:)]) {
        WKFrameInfo *nativeTarget = objc_getAssociatedObject(view, &nativeTargetKey);
        __block NSURLRequest *initial = authorizedRequest;
        page.requestPolicy = ^(NSURLRequest *request, LSActionDetails details, BOOL main, NSURL *source,
                               NSURL *origin, NSURL *originalURL, LSPolicyReply reply) {
            if (main) {
                LSEngineView *current = weakPage;
                if (!current) {
                    reply(NO);
                    return;
                }
                NSURLRequest *first = initial;
                initial = nil;
                if (first && MatchesRequest(request, first)) {
                    if ([first.HTTPMethod isEqual:@"GET"])
                        objc_setAssociatedObject(current, &policyRequestKey, first, OBJC_ASSOCIATION_COPY_NONATOMIC);
                    reply(YES);
                    return;
                }
                NSURLRequest *next = nil;
                if (details.redirect && [request.HTTPMethod isEqual:@"GET"])
                    next = RedirectRequest(objc_getAssociatedObject(current, &policyRequestKey), request);
                objc_setAssociatedObject(current, &policyRequestKey, next, OBJC_ASSOCIATION_COPY_NONATOMIC);
                if (next) request = next;
            }
            WKWebView *host = weakView;
            id<WKNavigationDelegate> delegate = host.navigationDelegate;
            if (![delegate respondsToSelector:@selector(webView:decidePolicyForNavigationAction:decisionHandler:)]) {
                reply(host != nil);
                return;
            }
            if (main && details.redirect && details.canHandle && details.type == WKNavigationTypeOther &&
                [request.HTTPMethod isEqual:@"GET"] && ([request.URL.scheme isEqual:@"https"] ||
                                                        [request.URL.scheme isEqual:@"http"])) {
                if (objc_getAssociatedObject(host, &authorizationKey)) {
                    reply(NO);
                    return;
                }
                LSAuthorization *gate = InstallAuthorization(host);
                gate.redirectReply = reply;
                gate.redirectSource = originalURL;
                if (LSWaitingForCommit(host)) gate.nativeTarget = nativeTarget;
                else gate.documentOrigin = weakPage.documentOrigin;
                RequestAction(host, gate, request);
                return;
            }
            LSAction *action = [LSAction new];
            action.request = request;
            action.navigationType = details.type;
            action.originalURL = originalURL;
            action.userInitiated = details.userGesture;
            action.canHandle = details.canHandle;
            action.externalSchemes = details.appLink;
            NSURLRequest *from = source ? [NSURLRequest requestWithURL:source] : nil;
            action.sourceFrame = LSFrameInfo(host, from, origin, details.sourceMainFrame);
            action.targetFrame = LSFrameInfo(host, request, origin, main);
            LogAction(NO, action.navigationType, request, host.URL, main);
            NSLog(@"LegacySE: WK navigation policy requested");
            [delegate webView:host decidePolicyForNavigationAction:(id)action decisionHandler:^(WKNavigationActionPolicy policy) {
                if (policy == AllowWithoutTryingAppLink) {
                    NSLog(@"LegacySE: WK navigation allowed in browser");
                    NSString *scheme = request.URL.scheme.lowercaseString;
                    reply([scheme isEqual:@"http"] || [scheme isEqual:@"https"] || [scheme isEqual:@"about"]);
                } else {
                    if (policy == WKNavigationActionPolicyAllow) NSLog(@"LegacySE: WK navigation allowed");
                    else if (policy == WKNavigationActionPolicyCancel) NSLog(@"LegacySE: WK navigation cancelled");
                    else NSLog(@"LegacySE: WK navigation unsupported decision");
                    reply(policy == WKNavigationActionPolicyAllow);
                }
            }];
        };
    }
    if ([view.navigationDelegate respondsToSelector:@selector(webView:decidePolicyForNavigationResponse:decisionHandler:)]) {
        page.responsePolicy = ^(NSURLResponse *response, NSURLRequest *request, BOOL main, BOOL supported, LSPolicyReply reply) {
            WKWebView *host = weakView;
            id<WKNavigationDelegate> delegate = host.navigationDelegate;
            if (![delegate respondsToSelector:@selector(webView:decidePolicyForNavigationResponse:decisionHandler:)]) {
                reply(host != nil);
                return;
            }
            LSResponse *info = [LSResponse new];
            info.response = response;
            info.request = request;
            info.frame = LSFrameInfo(host, request, response.URL, main);
            info.forMainFrame = main;
            info.canShowMIMEType = supported;
            NSLog(@"LegacySE: WK response policy requested");
            [delegate webView:host decidePolicyForNavigationResponse:(id)info decisionHandler:^(WKNavigationResponsePolicy policy) {
                if (policy == WKNavigationResponsePolicyAllow) NSLog(@"LegacySE: WK response allowed");
                else NSLog(@"LegacySE: WK response declined");
                reply(policy == WKNavigationResponsePolicyAllow);
            }];
        };
    }
}

void LSBindPolicy(UIView *host, LSEngineView *page, NSURLRequest *original, BOOL authorized) {
    page.requestPolicy = nil;
    page.responsePolicy = nil;
    if ([host isKindOfClass:WKWebView.class]) {
        BindWK((WKWebView *)host, page, authorized ? original : nil);
        return;
    }
    __weak UIWebView *weakView = (UIWebView *)host;
    if (![weakView.delegate respondsToSelector:@selector(webView:shouldStartLoadWithRequest:navigationType:)]) return;
    __block NSURLRequest *initial = original;
    page.requestPolicy = ^(NSURLRequest *request, LSActionDetails details, BOOL main, NSURL *source,
                           NSURL *origin, NSURL *originalURL, LSPolicyReply reply) {
        UIWebView *view = weakView;
        id<UIWebViewDelegate> delegate = view.delegate;
        if (main && initial) {
            if (MatchesRequest(request, initial)) request = initial;
            initial = nil;
        }
        UIWebViewNavigationType kind = details.type < 0 ? UIWebViewNavigationTypeOther : details.type;
        BOOL needed = [delegate respondsToSelector:@selector(webView:shouldStartLoadWithRequest:navigationType:)];
        reply(view && (!needed || [delegate webView:view shouldStartLoadWithRequest:request navigationType:kind]));
    };
}
