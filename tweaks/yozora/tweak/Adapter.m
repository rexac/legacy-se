// SPDX-License-Identifier: GPL-3.0-only
#import "BackForwardList.h"
#import "FrameMessages.h"
#import "NavigationPolicy.h"
#import "SafariService.h"
#import <WebKit/WebKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#include <fcntl.h>
#include <sys/sysctl.h>
#include <unistd.h>

@interface WKWebView (LegacySEViewport)
- (UIEdgeInsets)_computedContentInset;
@end

static NSString *const Library = @"/Library/Application Support/LegacySE/Yozora/LegacyEngine.dylib";
static NSHashTable<UIView *> *hosts;
static WKWebView *navigationSource;
static WKNavigation *(*loadSystemHTML)(WKWebView *, SEL, NSString *, NSURL *);
static IMP loadSystemRequest;
static BOOL enabled;
static BOOL engineRemoved;
static dispatch_source_t engineWatch;
static char engineKey;
static char stateKey;
static char restoreKey;
static char sessionKey;
static char requestKey;

static LSEngineView *Engine(UIView *host) {
    return objc_getAssociatedObject(host, &engineKey);
}

static NSDictionary *PageState(UIView *host) {
    return objc_getAssociatedObject(host, &stateKey);
}

// Safari places its toolbars over the web view. WKWebView combines explicit
// obscured insets with the scroll view's inset policy on iOS 9 and 10.
static CGRect PageFrame(UIView *host) {
    if (![host isKindOfClass:WKWebView.class]) return host.bounds;
    WKWebView *view = (WKWebView *)host;
    UIEdgeInsets insets = [view respondsToSelector:@selector(_computedContentInset)]
        ? [view _computedContentInset] : view.scrollView.contentInset;
    CGRect frame = UIEdgeInsetsInsetRect(view.bounds, insets);
    if (CGRectIsEmpty(frame)) return view.bounds;
    frame = CGRectIntersection(frame, view.bounds);
    return CGRectIsEmpty(frame) ? view.bounds : frame;
}

// A WK client may update its address bar from KVO instead of delegate events.
// Publish one consistent snapshot so getters also report the correct old value.
static void PublishState(WKWebView *view, LSEngineView *page) {
    if (!view || Engine(view) != page) return;
    CGRect frame = PageFrame(view);
    if (!CGRectEqualToRect(page.frame, frame)) page.frame = frame;
    NSDictionary *before = PageState(view);
    BOOL provisional = LSWaitingForCommit(view);
    NSURL *url = page.URL;
    if (!url && provisional) url = view.backForwardList.currentItem.URL;
    NSDictionary *after = @{
        @"URL": url ?: NSNull.null,
        @"title": (provisional ? view.backForwardList.currentItem.title : page.title) ?: NSNull.null,
        @"loading": @(page.loading),
        @"estimatedProgress": @(page.progress),
        @"canGoBack": @(provisional ? view.backForwardList.backItem != nil : page.canGoBack),
        @"canGoForward": @(provisional ? view.backForwardList.forwardItem != nil : page.canGoForward)
    };
    if ([after isEqual:before]) return;
    NSMutableArray *changed = [NSMutableArray array];
    for (NSString *key in after) {
        if (![after[key] isEqual:before[key]]) {
            [changed addObject:key];
            [view willChangeValueForKey:key];
        }
    }
    objc_setAssociatedObject(view, &stateKey, after, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (NSString *key in changed.reverseObjectEnumerator) [view didChangeValueForKey:key];
}

static void Detach(UIView *host) {
    LSCancelAuthorization(host);
    LSEngineView *page = Engine(host);
    if (!page) return;
    if ([host isKindOfClass:WKWebView.class]) LSDetachHistory((WKWebView *)host);
    page.historyCommitted = nil;
    page.historyTitleChanged = nil;
    page.navigationEvent = nil;
    page.stateChanged = nil;
    objc_setAssociatedObject(host, &stateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    page.scriptMessage = nil;
    page.requestPolicy = nil;
    page.responsePolicy = nil;
    [page stopLoading];
    [page removeFromSuperview];
    objc_setAssociatedObject(host, &engineKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(host, &restoreKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(host, &requestKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [hosts removeObject:host];
}

static void Refresh(void) {
    // PreferenceLoader writes the mobile user's plist outside the host app's defaults container.
    NSDictionary *settings = [NSDictionary dictionaryWithContentsOfFile:LSPreferencesPath];
    NSNumber *value = settings[@"Enabled"];
    BOOL requested = [value isKindOfClass:NSNumber.class] && value.boolValue;
    enabled = requested && !engineRemoved && [NSFileManager.defaultManager fileExistsAtPath:Library];
    if (!settings) NSLog(@"LegacySE: preferences unavailable");
    else if (!requested) NSLog(@"LegacySE: switch off");
    else if (!enabled) NSLog(@"LegacySE: engine file unavailable");
    else NSLog(@"LegacySE: switch on");
    if (!enabled) {
        navigationSource = nil;
        for (UIView *host in hosts.allObjects) {
            void (^restore)(void) = objc_getAssociatedObject(host, &restoreKey);
            BOOL provisional = LSWaitingForCommit(host);
            Detach(host);
            if (restore && !provisional) restore();
        }
    }
}

// dpkg can unlink the loaded image while its views are still on screen.
// The host keeps the old code mapped until exit, including during upgrades.
static void WatchEngine(void) {
    if (engineWatch || engineRemoved) return;
    int fd = open(Library.fileSystemRepresentation, O_EVTONLY | O_CLOEXEC);
    if (fd < 0) return;
    engineWatch = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, fd,
        DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE, dispatch_get_main_queue());
    if (!engineWatch) {
        close(fd);
        return;
    }
    dispatch_source_set_cancel_handler(engineWatch, ^{ close(fd); });
    dispatch_source_set_event_handler(engineWatch, ^{
        engineRemoved = YES;
        dispatch_source_cancel(engineWatch);
        engineWatch = nil;
        Refresh();
    });
    dispatch_resume(engineWatch);
}

static void Changed(CFNotificationCenterRef center, void *observer, CFStringRef name,
                    const void *object, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{ Refresh(); });
}

static BOOL SupportedHeaders(NSDictionary<NSString *, NSString *> *headers) {
    static NSSet *allowed;
    static NSCharacterSet *invalidName, *invalidValue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        allowed = [NSSet setWithArray:@[@"accept", @"accept-language", @"content-type", @"user-agent"]];
        NSString *characters = @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_";
        invalidName = [NSCharacterSet characterSetWithCharactersInString:characters].invertedSet;
        invalidValue = [NSCharacterSet characterSetWithRange:NSMakeRange(32, 95)].invertedSet;
    });
    for (NSString *name in headers) {
        NSString *lower = name.lowercaseString;
        if (![allowed containsObject:lower] && ![lower hasPrefix:@"x-"]) return NO;
        if ([name rangeOfCharacterFromSet:invalidName].location != NSNotFound ||
            !headers[name].length || [headers[name] rangeOfCharacterFromSet:invalidValue].location != NSNotFound)
            return NO;
    }
    return YES;
}

// Capture mutable arguments before loading. Switching back to the native view
// must use the same API and bytes that the app originally provided.
@interface LSInlineDocument : NSObject
@property(nonatomic, copy) NSString *html;
@property(nonatomic, copy) NSData *bytes;
@property(nonatomic, copy) NSString *type;
@property(nonatomic, copy) NSString *encoding;
@end

@implementation LSInlineDocument
- (BOOL)loadInPage:(LSEngineView *)page baseURL:(NSURL *)url {
    NSURL *base = url ?: [NSURL URLWithString:@"about:blank"];
    if (_html) return [page loadHTML:_html baseURL:base];
    return [page loadData:_bytes type:_type.lowercaseString encoding:_encoding baseURL:base];
}

- (void)restoreInView:(UIView *)view baseURL:(NSURL *)url {
    if ([view isKindOfClass:WKWebView.class]) {
        WKWebView *wk = (WKWebView *)view;
        if (_html) [wk loadHTMLString:_html baseURL:url];
        else [wk loadData:_bytes MIMEType:_type characterEncodingName:_encoding baseURL:url];
    } else {
        UIWebView *ui = (UIWebView *)view;
        if (_html) [ui loadHTMLString:_html baseURL:url];
        else [ui loadData:_bytes MIMEType:_type textEncodingName:_encoding baseURL:url];
    }
}
@end

static BOOL Eligible(UIView *host, NSURL *url, NSURLRequest *request, LSInlineDocument *document) {
    if (!enabled) return NO;
    if (!NSThread.isMainThread || (!request && !document)) {
        NSLog(@"LegacySE: using system load context");
        return NO;
    }
    if (!LSAllowsSafariClient(host)) return NO;
    // Report only fixed capability labels. One request can require several features.
    BOOL eligible = YES;
    NSString *scheme = url.scheme.lowercaseString;
    BOOL blank = document && (!url || [url.absoluteString isEqualToString:@"about:blank"]);
    BOOL web = [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"];
    if (!blank && (!web || !url.host.length || url.user || url.password)) {
        NSLog(@"LegacySE: using system URL handler");
        eligible = NO;
    }
    if (request) {
        BOOL post = [request.HTTPMethod isEqual:@"POST"];
        BOOL get = [request.HTTPMethod isEqual:@"GET"] && !request.HTTPBody;
        if ((!get && !post) || request.HTTPBodyStream) {
            NSLog(@"LegacySE: using system request body or method");
            eligible = NO;
        }
        if (!SupportedHeaders(request.allHTTPHeaderFields)) {
            NSLog(@"LegacySE: using system request headers");
            eligible = NO;
        }
        if (!request.HTTPShouldHandleCookies || request.cachePolicy != NSURLRequestUseProtocolCachePolicy) {
            NSLog(@"LegacySE: using system request policy");
            eligible = NO;
        }
    }
    if ([host isKindOfClass:WKWebView.class]) {
        WKWebViewConfiguration *config = ((WKWebView *)host).configuration;
        if (!LSCanBridge(config.userContentController)) {
            NSLog(@"LegacySE: using system frame message handlers");
            eligible = NO;
        }
        if (!config.preferences.javaScriptEnabled) {
            NSLog(@"LegacySE: using system script preferences");
            eligible = NO;
        }
        if (config.userContentController.userScripts.count) NSLog(@"LegacySE: WK user scripts configured");
    }
    return eligible;
}

// Alook 17.7 writes its generated mobile preset to customUserAgent even
// when Default is selected. Match the local OS and build as well as the preset.
static BOOL IsAlookDefaultAgent(NSString *agent) {
    NSBundle *app = NSBundle.mainBundle;
    if (!agent.length || ![app.bundleIdentifier isEqual:@"com.ld.TakeBrowser"] ||
        ![[app objectForInfoDictionaryKey:@"CFBundleShortVersionString"] isEqual:@"17.7"]) return NO;
    NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
    if (os.majorVersion != 9 && os.majorVersion != 10) return NO;
    char build[32] = {0};
    size_t length = sizeof(build);
    if (sysctlbyname("kern.osversion", build, &length, NULL, 0) != 0 ||
        !length || length > sizeof(build) || build[length - 1] != '\0') return NO;
    NSString *version = os.patchVersion == 0 ? [NSString stringWithFormat:@"%ld_%ld", (long)os.majorVersion, (long)os.minorVersion]
        : [NSString stringWithFormat:@"%ld_%ld_%ld", (long)os.majorVersion, (long)os.minorVersion, (long)os.patchVersion];
    NSString *prefix = [NSString stringWithFormat:@"Mozilla/5.0 (iPhone; CPU iPhone OS %@ like Mac OS X) AppleWebKit/", version];
    NSString *suffix = [NSString stringWithFormat:@" (KHTML, like Gecko) Version/13.0.1 Mobile/%s Safari/604.1", build];
    if (![agent hasPrefix:prefix] || ![agent hasSuffix:suffix] || agent.length <= prefix.length + suffix.length) return NO;
    NSString *webkit = [agent substringWithRange:NSMakeRange(prefix.length, agent.length - prefix.length - suffix.length)];
    NSString *pattern = os.majorVersion == 9 ? @"^601(\\.[0-9]+)+$" : @"^602(\\.[0-9]+)+$";
    return [webkit rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

static NSString *EngineUserAgent(WKWebView *view) {
    NSString *agent = view.customUserAgent;
    return IsAlookDefaultAgent(agent) ? nil : agent;
}

static LSEngineView *Open(UIView *host, NSURL *url, NSURLRequest *request, LSInlineDocument *document, BOOL authorized) {
    LSCancelAuthorization(host);
    if (!Eligible(host, url, request, document)) {
        Detach(host);
        return nil;
    }
    LSEngineView *page = Engine(host);
    if (!page) {
        static Class viewClass;
        WatchEngine();
        if (!viewClass) {
            if (!dlopen(Library.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL)) {
                NSLog(@"LegacySE: engine load failed");
                return nil;
            }
            viewClass = NSClassFromString(@"LSEngineView");
            if (!viewClass) {
                NSLog(@"LegacySE: engine class unavailable");
                return nil;
            }
        }
        WKWebsiteDataStore *store = nil;
        if ([host isKindOfClass:WKWebView.class]) {
            store = ((WKWebView *)host).configuration.websiteDataStore;
            if (!store) return nil;
            if (store.persistent) store = nil;
        }
        page = [[viewClass alloc] initWithFrame:PageFrame(host) privateStore:store];
    }
    if ([host isKindOfClass:WKWebView.class]) {
        WKWebView *view = (WKWebView *)host;
        page.customUserAgent = EngineUserAgent(view);
        LSBindHandlers(view, page);
    }
    request = [request copy];
    NSURLRequest *engineRequest = request;
    NSString *requestAgent = [request valueForHTTPHeaderField:@"User-Agent"];
    if (!page.customUserAgent && IsAlookDefaultAgent(requestAgent)) {
        NSMutableURLRequest *adjusted = [request mutableCopy];
        [adjusted setValue:nil forHTTPHeaderField:@"User-Agent"];
        engineRequest = adjusted;
    }
    LSBindPolicy(host, page, engineRequest, authorized);
    BOOL started = document ? [document loadInPage:page baseURL:url] : [page loadRequest:engineRequest];
    if (!started) {
        NSLog(@"LegacySE: engine unavailable, using system navigation");
        Detach(host);
        return nil;
    }
    if (!Engine(host)) {
        if (!authorized) [(id)host stopLoading];
        objc_setAssociatedObject(host, &engineKey, page, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if ([host isKindOfClass:WKWebView.class]) LSAttachHistory((WKWebView *)host, page);
        [hosts addObject:host];
        [host addSubview:page];
    }
    __weak UIView *weakHost = host;
    void (^restore)(void) = ^{
        UIView *view = weakHost;
        if (document) [document restoreInView:view baseURL:url];
        else if ([view isKindOfClass:WKWebView.class]) [(WKWebView *)view loadRequest:request];
        else [(UIWebView *)view loadRequest:request];
    };
    // Restoring the native view must never submit a form a second time.
    if ([request.HTTPMethod isEqual:@"POST"]) restore = nil;
    objc_setAssociatedObject(host, &restoreKey, restore, OBJC_ASSOCIATION_COPY_NONATOMIC);
    if ([host isKindOfClass:UIWebView.class])
        objc_setAssociatedObject(host, &requestKey, request, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [host bringSubviewToFront:page];
    NSLog(@"LegacySE: page attached");
    return page;
}

static WKNavigation *NewNavigation(void) {
    // WKNavigation owns a WebKit C++ object initialized only by WebKit. Obtain
    // a real identity without loading the caller's content a second time.
    if (!navigationSource) {
        WKWebViewConfiguration *config = [WKWebViewConfiguration new];
        config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
        config.preferences.javaScriptEnabled = NO;
        navigationSource = [[WKWebView alloc] initWithFrame:CGRectZero configuration:config];
    }
    WKNavigation *navigation = loadSystemHTML(navigationSource, @selector(loadHTMLString:baseURL:),
                                               @"<!doctype html>", nil);
    [navigationSource stopLoading];
    return navigation;
}

static WKNavigation *StartWK(WKWebView *host, LSEngineView *page, WKNavigation *identity) {
    __block WKNavigation *navigation = identity ?: NewNavigation();
    __block BOOL committed = NO;
    __weak WKWebView *weakHost = host;
    page.stateChanged = ^(LSEngineView *sender) {
        PublishState(weakHost, sender);
    };
    page.navigationEvent = ^(LSNavigationEvent event, NSError *error) {
        WKWebView *view = weakHost;
        id<WKNavigationDelegate> delegate = view.navigationDelegate;
        if (event == LSHostStart || event == LSPageStart) NSLog(@"LegacySE: WK provisional load");
        if (event == LSCommit) NSLog(@"LegacySE: WK document committed");
        if (event == LSFinish) NSLog(@"LegacySE: WK load finished");
        if (event == LSCancel) NSLog(@"LegacySE: WK load cancelled");
        if (event == LSFailure) NSLog(@"LegacySE: WK load failed");
        if (event == LSPageStart) navigation = NewNavigation();
        if (!navigation) return;
        if (event == LSHostStart || event == LSPageStart) {
            committed = NO;
            if ([delegate respondsToSelector:@selector(webView:didStartProvisionalNavigation:)])
                [delegate webView:view didStartProvisionalNavigation:navigation];
        } else if (event == LSRedirect) {
            if ([delegate respondsToSelector:@selector(webView:didReceiveServerRedirectForProvisionalNavigation:)])
                [delegate webView:view didReceiveServerRedirectForProvisionalNavigation:navigation];
        } else if (event == LSCommit) {
            committed = YES;
            if ([delegate respondsToSelector:@selector(webView:didCommitNavigation:)])
                [delegate webView:view didCommitNavigation:navigation];
        } else if (event == LSFinish || error) {
            WKNavigation *finished = navigation;
            navigation = nil;
            if (error && LSWaitingForCommit(view)) Detach(view);
            if (!error) {
                if ([delegate respondsToSelector:@selector(webView:didFinishNavigation:)])
                    [delegate webView:view didFinishNavigation:finished];
            } else if (committed) {
                if ([delegate respondsToSelector:@selector(webView:didFailNavigation:withError:)])
                    [delegate webView:view didFailNavigation:finished withError:error];
            } else if ([delegate respondsToSelector:@selector(webView:didFailProvisionalNavigation:withError:)]) {
                [delegate webView:view didFailProvisionalNavigation:finished withError:error];
            }
        }
    };
    return navigation;
}

static void StartUI(UIWebView *host, LSEngineView *page) {
    __weak UIWebView *weakHost = host;
    page.navigationEvent = ^(LSNavigationEvent event, NSError *error) {
        UIWebView *view = weakHost;
        if (view && (event == LSPageStart || event == LSRedirect))
            objc_setAssociatedObject(view, &requestKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        id<UIWebViewDelegate> delegate = view.delegate;
        if ((event == LSHostStart || event == LSPageStart) && [delegate respondsToSelector:@selector(webViewDidStartLoad:)])
            [delegate webViewDidStartLoad:view];
        if (event == LSFinish && [delegate respondsToSelector:@selector(webViewDidFinishLoad:)])
            [delegate webViewDidFinishLoad:view];
        if (error && [delegate respondsToSelector:@selector(webView:didFailLoadWithError:)])
            [delegate webView:view didFailLoadWithError:error];
    };
}

static void HookUIRequest(void) {
    SEL selector = @selector(request);
    Method method = class_getInstanceMethod(UIWebView.class, selector);
    IMP original = method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^NSURLRequest *(UIWebView *host) {
        LSEngineView *page = Engine(host);
        if (!page) return ((id (*)(id, SEL))original)(host, selector);
        NSURLRequest *initial = objc_getAssociatedObject(host, &requestKey);
        if (initial) return initial;
        NSURL *url = page.URL;
        return url ? [NSURLRequest requestWithURL:url] : nil;
    }));
}

static LSEngineView *OpenHTML(UIView *host, NSString *source, NSURL *url) {
    LSInlineDocument *document = nil;
    if (enabled && source) {
        document = [LSInlineDocument new];
        document.html = source;
    }
    return Open(host, url, nil, document, NO);
}

WKNavigation *LSLoadNativeRequest(WKWebView *view, NSURLRequest *request) {
    return ((WKNavigation *(*)(id, SEL, id))loadSystemRequest)(view, @selector(loadRequest:), request);
}

static BOOL LSIsAlookRestore(NSURL *url) {
    if (![url.host isEqual:@"127.0.0.1"] || !url.query.length ||
        ![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.ld.TakeBrowser"]) return NO;
    NSString *path = url.path.lowercaseString;
    return [path containsString:@"restore"] || [path containsString:@"session"];
}

// Alook's local history page redirects without calling loadRequest: again.
// Take the provisional destination before system WebKit starts its player.
static void FollowSession(WKWebView *view, NSURL *local, NSURL *previous, NSObject *token, NSUInteger remaining) {
    __weak WKWebView *weakView = view;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 60), dispatch_get_main_queue(), ^{
        WKWebView *host = weakView;
        if (!host || objc_getAssociatedObject(host, &sessionKey) != token) return;
        NSURL *url = host.URL;
        BOOL web = [url.scheme isEqual:@"http"] || [url.scheme isEqual:@"https"];
        BOOL internal = [url.host isEqual:local.host] && [url.port isEqual:local.port];
        if (enabled && !Engine(host) && web && !internal && ![url isEqual:previous]) {
            objc_setAssociatedObject(host, &sessionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [host stopLoading];
            [host loadRequest:[NSURLRequest requestWithURL:url]];
        } else if (enabled && !Engine(host) && remaining > 1) {
            FollowSession(host, local, internal ? nil : previous, token, remaining - 1);
        } else {
            objc_setAssociatedObject(host, &sessionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    });
}

static void HookLoad(Class cls, SEL selector, BOOL wk, BOOL html) {
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return;
    IMP original = method_getImplementation(method);
    id block;
    if (wk && html) {
        loadSystemHTML = (WKNavigation *(*)(WKWebView *, SEL, NSString *, NSURL *))original;
        block = ^WKNavigation *(WKWebView *host, NSString *source, NSURL *url) {
            LSEngineView *page = OpenHTML(host, source, url);
            if (page) return StartWK(host, page, nil);
            return ((id (*)(id, SEL, id, id))original)(host, selector, source, url);
        };
    } else if (wk) {
        loadSystemRequest = original;
        block = ^WKNavigation *(WKWebView *host, NSURLRequest *request) {
            LSCancelAuthorization(host);
            objc_setAssociatedObject(host, &sessionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (enabled && [request.HTTPMethod isEqual:@"GET"] && LSIsAlookRestore(request.URL)) {
                Detach(host);
                NSURL *previous = host.URL;
                WKNavigation *navigation = LSLoadNativeRequest(host, request);
                if (navigation) {
                    NSObject *token = [NSObject new];
                    objc_setAssociatedObject(host, &sessionKey, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    FollowSession(host, request.URL, previous, token, 900);
                }
                return navigation;
            }
            if (enabled && [host.navigationDelegate respondsToSelector:@selector(webView:decidePolicyForNavigationAction:decisionHandler:)]
                && Eligible(host, request.URL, request, nil)) {
                NSURLRequest *snapshot = [request copy];
                return LSAuthorizeRequest(host, snapshot, nil, ^BOOL(WKWebView *view, WKNavigation *identity) {
                    LSEngineView *page = Open(view, snapshot.URL, snapshot, nil, YES);
                    if (!page) return NO;
                    StartWK(view, page, identity);
                    return YES;
                });
            }
            LSEngineView *page = Open(host, request.URL, request, nil, NO);
            if (page) return StartWK(host, page, nil);
#if !LS_SYSTEM_WIDE
            if (!enabled && [request.URL.host isEqual:@"127.0.0.1"] && request.URL.port.integerValue == 18735)
                LSObserveSystemNavigation(host, YES);
#endif
            return ((id (*)(id, SEL, id))original)(host, selector, request);
        };
    } else if (html) {
        block = ^(UIWebView *host, NSString *source, NSURL *url) {
            LSEngineView *page = OpenHTML(host, source, url);
            if (page) StartUI(host, page);
            else ((void (*)(id, SEL, id, id))original)(host, selector, source, url);
        };
    } else {
        block = ^(UIWebView *host, NSURLRequest *request) {
            LSEngineView *page = Open(host, request.URL, request, nil, NO);
            if (page) StartUI(host, page);
            else ((void (*)(id, SEL, id))original)(host, selector, request);
        };
    }
    method_setImplementation(method, imp_implementationWithBlock(block));
}

static LSEngineView *OpenData(UIView *host, NSData *data, NSString *mime, NSString *encoding, NSURL *url) {
    if (enabled && data && mime.length && encoding.length && data.length <= (96u << 20) &&
        [@[@"text/html", @"text/plain", @"text/xml", @"application/xml", @"application/xhtml+xml"]
         containsObject:mime.lowercaseString] &&
        [@[@"utf-8", @"utf8", @"utf-16", @"utf-16le", @"utf-16be", @"us-ascii", @"iso-8859-1",
           @"windows-1252", @"gbk", @"gb18030", @"big5", @"shift_jis"] containsObject:encoding.lowercaseString]) {
        LSInlineDocument *document = [LSInlineDocument new];
        document.bytes = data;
        document.type = mime;
        document.encoding = encoding;
        return Open(host, url, nil, document, NO);
    }
    if (enabled) NSLog(@"LegacySE: using system document loader");
    Detach(host);
    return nil;
}

static void HookDocuments(void) {
    SEL data = @selector(loadData:MIMEType:characterEncodingName:baseURL:);
    Method wk = class_getInstanceMethod(WKWebView.class, data);
    IMP originalWK = method_getImplementation(wk);
    method_setImplementation(wk, imp_implementationWithBlock(^WKNavigation *(WKWebView *host, NSData *bytes,
                                                      NSString *type, NSString *encoding, NSURL *url) {
        LSEngineView *page = OpenData(host, bytes, type, encoding, url);
        if (page) return StartWK(host, page, nil);
        return ((id (*)(id, SEL, id, id, id, id))originalWK)(host, data, bytes, type, encoding, url);
    }));

    SEL uiData = @selector(loadData:MIMEType:textEncodingName:baseURL:);
    Method ui = class_getInstanceMethod(UIWebView.class, uiData);
    IMP originalUI = method_getImplementation(ui);
    method_setImplementation(ui, imp_implementationWithBlock(^(UIWebView *host, NSData *bytes,
                                                        NSString *type, NSString *encoding, NSURL *url) {
        LSEngineView *page = OpenData(host, bytes, type, encoding, url);
        if (page) StartUI(host, page);
        else ((void (*)(id, SEL, id, id, id, id))originalUI)(host, uiData, bytes, type, encoding, url);
    }));

    SEL file = @selector(loadFileURL:allowingReadAccessToURL:);
    Method local = class_getInstanceMethod(WKWebView.class, file);
    IMP originalFile = method_getImplementation(local);
    method_setImplementation(local, imp_implementationWithBlock(^WKNavigation *(WKWebView *host, NSURL *url,
                                                                         NSURL *access) {
        if (enabled) NSLog(@"LegacySE: using system file access scope");
        Detach(host);
        return ((id (*)(id, SEL, id, id))originalFile)(host, file, url, access);
    }));
}

static void HookAction(Class cls, SEL selector, BOOL returnsNavigation) {
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return;
    IMP original = method_getImplementation(method);
    BOOL (^perform)(LSEngineView *) = ^BOOL(LSEngineView *page) {
        if (selector == @selector(goBack)) return [page goBack];
        if (selector == @selector(goForward)) return [page goForward];
        if (selector == @selector(reload) || selector == @selector(reloadFromOrigin)) return [page reload];
        [page stopLoading];
        return NO;
    };
    if (returnsNavigation) {
        method_setImplementation(method, imp_implementationWithBlock(^WKNavigation *(WKWebView *host) {
            LSCancelAuthorization(host);
            LSEngineView *page = Engine(host);
            if (LSWaitingForCommit(host) && (selector == @selector(goBack) || selector == @selector(goForward))) {
                Detach(host);
                page = nil;
            }
            BOOL reload = selector == @selector(reload) || selector == @selector(reloadFromOrigin);
            if (!page && reload && enabled && host.URL &&
                [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobilesafari"] &&
                [host.navigationDelegate respondsToSelector:@selector(webView:decidePolicyForNavigationAction:decisionHandler:)]) {
                NSURLRequest *request = [NSURLRequest requestWithURL:host.URL];
                if (Eligible(host, request.URL, request, nil)) {
                    return LSAuthorizeNativeReload(host, request, ^WKNavigation *{
                        return ((id (*)(id, SEL))original)(host, selector);
                    }, ^BOOL(WKWebView *view, WKNavigation *identity) {
                        LSEngineView *attached = Open(view, request.URL, request, nil, YES);
                        if (!attached) return NO;
                        StartWK(view, attached, identity);
                        return YES;
                    });
                }
            }
            if (reload)
                NSLog(@"LegacySE: WK %@ %@", NSStringFromSelector(selector), page ? @"adapted" : @"native");
            if (!page) {
#if !LS_SYSTEM_WIDE
                if (selector == @selector(reloadFromOrigin)) LSObserveSystemNavigation(host, NO);
#endif
                WKNavigation *navigation = ((id (*)(id, SEL))original)(host, selector);
#if !LS_SYSTEM_WIDE
                if (!navigation) LSCancelAuthorization(host);
#endif
                return navigation;
            }
            page.customUserAgent = EngineUserAgent(host);
            NSURL *url = page.URL;
            NSString *scheme = url.scheme.lowercaseString;
            if (selector == @selector(reloadFromOrigin) && loadSystemRequest &&
                ([scheme isEqual:@"http"] || [scheme isEqual:@"https"]) &&
                [host.navigationDelegate respondsToSelector:@selector(webView:decidePolicyForNavigationAction:decisionHandler:)]) {
                NSMutableURLRequest *request = LSReloadRequest(page, url);
                return LSAuthorizeRequest(host, request, page,
                                          ^BOOL(WKWebView *view, WKNavigation *identity) {
                    if (Engine(view) != page) return NO;
                    LSBindPolicy(view, page, request, YES);
                    if (!perform(page)) {
                        LSBindPolicy(view, page, nil, NO);
                        return NO;
                    }
                    StartWK(view, page, identity);
                    return YES;
                });
            }
            return perform(page) ? StartWK(host, page, nil) : nil;
        }));
    } else {
        method_setImplementation(method, imp_implementationWithBlock(^(UIView *host) {
#if !LS_SYSTEM_WIDE
            if (cls == WKWebView.class && selector == @selector(stopLoading)) NSLog(@"LegacySE: WK stop requested");
#endif
            LSCancelAuthorization(host);
            LSEngineView *page = Engine(host);
            if (!page) ((void (*)(id, SEL))original)(host, selector);
            else if (selector == @selector(stopLoading) && LSWaitingForCommit(host)) Detach(host);
            else if (perform(page)) StartUI((UIWebView *)host, page);
        }));
    }
}

static void HookState(Class cls, SEL selector) {
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return;
    IMP original = method_getImplementation(method);
    BOOL originReloadState = cls == WKWebView.class && selector == @selector(isLoading);
    method_setImplementation(method, imp_implementationWithBlock(^BOOL(UIView *host) {
#if !LS_SYSTEM_WIDE
        LSRecordPolicyRead(host, selector);
#endif
        LSEngineView *page = Engine(host);
        if (originReloadState && LSAuthorizingReload((WKWebView *)host)) return YES;
        if (!page || (!originReloadState && LSWaitingForCommit(host)))
            return ((BOOL (*)(id, SEL))original)(host, selector);
        NSDictionary *state = PageState(host);
        if (state) {
            NSString *key = selector == @selector(isLoading) ? @"loading" : NSStringFromSelector(selector);
            return [state[key] boolValue];
        }
        if (selector == @selector(canGoBack)) return page.canGoBack;
        if (selector == @selector(canGoForward)) return page.canGoForward;
        return page.loading;
    }));
}

static void HookScripts(void) {
    SEL evaluate = @selector(evaluateJavaScript:completionHandler:);
    Method wk = class_getInstanceMethod(WKWebView.class, evaluate);
    IMP originalWK = method_getImplementation(wk);
    method_setImplementation(wk, imp_implementationWithBlock(^(WKWebView *host, NSString *source,
                                                               void (^completion)(id, NSError *)) {
#if !LS_SYSTEM_WIDE
        LSRecordPolicyRead(host, evaluate);
#endif
        LSEngineView *page = Engine(host);
        if (page && !LSWaitingForCommit(host)) [page evaluateScript:source completion:completion];
        else ((void (*)(id, SEL, id, id))originalWK)(host, evaluate, source, completion);
    }));

    SEL string = @selector(stringByEvaluatingJavaScriptFromString:);
    Method ui = class_getInstanceMethod(UIWebView.class, string);
    IMP originalUI = method_getImplementation(ui);
    method_setImplementation(ui, imp_implementationWithBlock(^NSString *(UIWebView *host, NSString *source) {
        LSEngineView *page = Engine(host);
        if (page) return [page evaluateString:source];
        return ((id (*)(id, SEL, id))originalUI)(host, string, source);
    }));
}

static void HookWKProperties(void) {
    for (NSString *name in @[@"URL", @"title"]) {
        SEL selector = NSSelectorFromString(name);
        Method method = class_getInstanceMethod(WKWebView.class, selector);
        IMP original = method_getImplementation(method);
        method_setImplementation(method, imp_implementationWithBlock(^id(WKWebView *host) {
#if !LS_SYSTEM_WIDE
            LSRecordPolicyRead(host, selector);
#endif
            LSEngineView *page = Engine(host);
            if (!page || (selector == @selector(title) && LSWaitingForCommit(host)))
                return ((id (*)(id, SEL))original)(host, selector);
            id value = PageState(host)[name];
            if (value) return value == NSNull.null ? nil : value;
            if (selector == @selector(URL)) return page.URL ?: host.backForwardList.currentItem.URL;
            return page.title;
        }));
    }
    SEL selector = @selector(estimatedProgress);
    Method method = class_getInstanceMethod(WKWebView.class, selector);
    IMP original = method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^double(WKWebView *host) {
#if !LS_SYSTEM_WIDE
        LSRecordPolicyRead(host, selector);
#endif
        LSEngineView *page = Engine(host);
        if (LSAuthorizingReload(host)) return 0.05;
        if (!page) return ((double (*)(id, SEL))original)(host, selector);
        NSNumber *progress = PageState(host)[@"estimatedProgress"];
        return progress ? progress.doubleValue : page.progress;
    }));
}

__attribute__((constructor)) static void Install(void) {
    @autoreleasepool {
        if (!LSPrepareHost()) return;
        hosts = [NSHashTable weakObjectsHashTable];
        Refresh();
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), &engineKey,
            Changed, CFSTR("com.rexac.legacy-se.yozora/changed"), NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillEnterForegroundNotification
            object:nil queue:nil usingBlock:^(NSNotification *note) { Refresh(); }];
        for (Class cls in @[WKWebView.class, UIWebView.class]) {
            BOOL wk = cls == WKWebView.class;
            HookLoad(cls, @selector(loadRequest:), wk, NO);
            HookLoad(cls, @selector(loadHTMLString:baseURL:), wk, YES);
            HookAction(cls, @selector(goBack), wk);
            HookAction(cls, @selector(goForward), wk);
            HookAction(cls, @selector(reload), wk);
            HookAction(cls, @selector(stopLoading), NO);
            HookState(cls, @selector(canGoBack));
            HookState(cls, @selector(canGoForward));
            HookState(cls, @selector(isLoading));
        }
        HookAction(WKWebView.class, @selector(reloadFromOrigin), YES);
        LSInstallHistory(^WKNavigation *(WKWebView *view, int offset) {
            LSCancelAuthorization(view);
            LSEngineView *page = Engine(view);
            page.customUserAgent = EngineUserAgent(view);
            return [page goToOffset:offset] ? StartWK(view, page, nil) : nil;
        });
        HookWKProperties();
        HookUIRequest();
        HookDocuments();
        LSWatchHandlers();
        HookScripts();
    }
}
