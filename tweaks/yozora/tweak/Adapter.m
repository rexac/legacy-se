// SPDX-License-Identifier: GPL-3.0-only
#import "EngineView.h"
#import <WebKit/WebKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>

static NSString *const Settings = @"/var/mobile/Library/Preferences/com.rexac.legacy-se.yozora.plist";
static NSString *const Library = @"/Library/Application Support/LegacySE/Yozora/LegacyEngine.dylib";
static NSHashTable<UIView *> *hosts;
static WKWebView *navigationSource;
static WKNavigation *(*loadSystemHTML)(WKWebView *, SEL, NSString *, NSURL *);
static BOOL enabled;
static char engineKey;
static char restoreKey;
static char handlersKey;

static LSEngineView *Engine(UIView *host) {
    return objc_getAssociatedObject(host, &engineKey);
}

static void Detach(UIView *host) {
    LSEngineView *page = Engine(host);
    if (!page) return;
    page.navigationEvent = nil;
    [page stopLoading];
    [page removeFromSuperview];
    objc_setAssociatedObject(host, &engineKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(host, &restoreKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [hosts removeObject:host];
}

static void Refresh(void) {
    // PreferenceLoader writes the mobile user's plist outside the host app's defaults container.
    NSDictionary *settings = [NSDictionary dictionaryWithContentsOfFile:Settings];
    NSNumber *value = settings[@"Enabled"];
    BOOL requested = [value isKindOfClass:NSNumber.class] && value.boolValue;
    enabled = requested && [NSFileManager.defaultManager fileExistsAtPath:Library];
    if (!settings) NSLog(@"LegacySE: preferences unavailable");
    else if (!requested) NSLog(@"LegacySE: switch off");
    else if (!enabled) NSLog(@"LegacySE: engine file unavailable");
    else NSLog(@"LegacySE: switch on");
    if (!enabled) {
        navigationSource = nil;
        for (UIView *host in hosts.allObjects) {
            void (^restore)(void) = objc_getAssociatedObject(host, &restoreKey);
            Detach(host);
            if (restore) restore();
        }
    }
}

static void Changed(CFNotificationCenterRef center, void *observer, CFStringRef name,
                    const void *object, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{ Refresh(); });
}

static BOOL Eligible(UIView *host, NSURL *url, NSURLRequest *request, NSString *html) {
    if (!enabled || !NSThread.isMainThread || (!request && !html)) return NO;
    NSString *scheme = url.scheme.lowercaseString;
    BOOL blank = html && (!url || [url.absoluteString isEqualToString:@"about:blank"]);
    BOOL web = [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"];
    if (!blank && (!web || !url.host.length || url.user || url.password)) return NO;
    if (request && (![request.HTTPMethod isEqualToString:@"GET"] ||
        request.allHTTPHeaderFields.count || request.HTTPBody || request.HTTPBodyStream ||
        !request.HTTPShouldHandleCookies || request.cachePolicy != NSURLRequestUseProtocolCachePolicy))
        return NO;
    if ([host isKindOfClass:WKWebView.class]) {
        WKWebViewConfiguration *config = ((WKWebView *)host).configuration;
        id<WKNavigationDelegate> delegate = ((WKWebView *)host).navigationDelegate;
        if ([delegate respondsToSelector:@selector(webView:decidePolicyForNavigationAction:decisionHandler:)] ||
            [delegate respondsToSelector:@selector(webView:decidePolicyForNavigationResponse:decisionHandler:)])
            return NO;
        if (!config.websiteDataStore.persistent) {
            // Yozora's private mode applies to the entire process. Keep concurrent
            // WK stores isolated even when a persistent page is still loading.
            NSLog(@"LegacySE: using system private data store");
            return NO;
        }
        NSSet *handlers = objc_getAssociatedObject(config.userContentController, &handlersKey);
        if (handlers.count) {
            NSLog(@"LegacySE: using system frame message handlers");
            return NO;
        }
        if (!config.preferences.javaScriptEnabled || config.userContentController.userScripts.count) return NO;
    } else if ([((UIWebView *)host).delegate respondsToSelector:@selector(webView:shouldStartLoadWithRequest:navigationType:)]) {
        return NO;
    }
    return YES;
}

static LSEngineView *Open(UIView *host, NSURL *url, NSURLRequest *request, NSString *html) {
    if (!Eligible(host, url, request, html)) {
        if (enabled) NSLog(@"LegacySE: using system navigation for request or configuration");
        Detach(host);
        return nil;
    }
    LSEngineView *page = Engine(host);
    if (!page) {
        static Class viewClass;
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
        page = [[viewClass alloc] initWithFrame:host.bounds];
    }
    BOOL started = html ? [page loadHTML:html baseURL:url ?: [NSURL URLWithString:@"about:blank"]]
                        : [page loadURL:url];
    if (!started) {
        NSLog(@"LegacySE: engine unavailable, using system navigation");
        Detach(host);
        return nil;
    }
    if (!Engine(host)) {
        [(id)host stopLoading];
        objc_setAssociatedObject(host, &engineKey, page, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [hosts addObject:host];
        [host addSubview:page];
    }
    __weak UIView *weakHost = host;
    void (^restore)(void) = ^{
        UIView *view = weakHost;
        if ([view isKindOfClass:WKWebView.class]) {
            if (html) [(WKWebView *)view loadHTMLString:html baseURL:url];
            else [(WKWebView *)view loadRequest:request];
        } else {
            if (html) [(UIWebView *)view loadHTMLString:html baseURL:url];
            else [(UIWebView *)view loadRequest:request];
        }
    };
    objc_setAssociatedObject(host, &restoreKey, restore, OBJC_ASSOCIATION_COPY_NONATOMIC);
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

static WKNavigation *StartWK(WKWebView *host, LSEngineView *page) {
    __block WKNavigation *navigation = NewNavigation();
    __block BOOL committed = NO;
    __weak WKWebView *weakHost = host;
    page.navigationEvent = ^(LSNavigationEvent event, NSError *error) {
        WKWebView *view = weakHost;
        id<WKNavigationDelegate> delegate = view.navigationDelegate;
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
        NSURL *url = page.URL;
        return url ? [NSURLRequest requestWithURL:url] : nil;
    }));
}

static void HookLoad(Class cls, SEL selector, BOOL wk, BOOL html) {
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return;
    IMP original = method_getImplementation(method);
    id block;
    if (wk && html) {
        loadSystemHTML = (WKNavigation *(*)(WKWebView *, SEL, NSString *, NSURL *))original;
        block = ^WKNavigation *(WKWebView *host, NSString *source, NSURL *url) {
            LSEngineView *page = Open(host, url, nil, source);
            if (page) return StartWK(host, page);
            return ((id (*)(id, SEL, id, id))original)(host, selector, source, url);
        };
    } else if (wk) {
        block = ^WKNavigation *(WKWebView *host, NSURLRequest *request) {
            LSEngineView *page = Open(host, request.URL, request, nil);
            if (page) return StartWK(host, page);
            return ((id (*)(id, SEL, id))original)(host, selector, request);
        };
    } else if (html) {
        block = ^(UIWebView *host, NSString *source, NSURL *url) {
            LSEngineView *page = Open(host, url, nil, source);
            if (page) StartUI(host, page);
            else ((void (*)(id, SEL, id, id))original)(host, selector, source, url);
        };
    } else {
        block = ^(UIWebView *host, NSURLRequest *request) {
            LSEngineView *page = Open(host, request.URL, request, nil);
            if (page) StartUI(host, page);
            else ((void (*)(id, SEL, id))original)(host, selector, request);
        };
    }
    method_setImplementation(method, imp_implementationWithBlock(block));
}

static LSEngineView *OpenData(UIView *host, NSData *data, NSString *mime, NSString *encoding, NSURL *url) {
    if (enabled && [mime.lowercaseString isEqualToString:@"text/html"] &&
        [encoding.lowercaseString isEqualToString:@"utf-8"] && data.length <= (96u << 20)) {
        NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (html) return Open(host, url, nil, html);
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
        if (page) return StartWK(host, page);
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
        if (selector == @selector(reload)) return [page reload];
        [page stopLoading];
        return NO;
    };
    if (returnsNavigation) {
        method_setImplementation(method, imp_implementationWithBlock(^WKNavigation *(WKWebView *host) {
            LSEngineView *page = Engine(host);
            if (!page) return ((id (*)(id, SEL))original)(host, selector);
            return perform(page) ? StartWK(host, page) : nil;
        }));
    } else {
        method_setImplementation(method, imp_implementationWithBlock(^(UIView *host) {
            LSEngineView *page = Engine(host);
            if (!page) ((void (*)(id, SEL))original)(host, selector);
            else if (perform(page)) StartUI((UIWebView *)host, page);
        }));
    }
}

static void HookState(Class cls, SEL selector) {
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return;
    IMP original = method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^BOOL(UIView *host) {
        LSEngineView *page = Engine(host);
        if (!page) return ((BOOL (*)(id, SEL))original)(host, selector);
        if (selector == @selector(canGoBack)) return page.canGoBack;
        if (selector == @selector(canGoForward)) return page.canGoForward;
        return page.loading;
    }));
}

static void HookMessageRegistration(void) {
    // WebKit retains the handlers. Track only their names so that WebKit also
    // supplies the frame and security origin when an app requires native messages.
    Class cls = WKUserContentController.class;
    SEL add = @selector(addScriptMessageHandler:name:);
    Method registration = class_getInstanceMethod(cls, add);
    IMP originalAdd = method_getImplementation(registration);
    method_setImplementation(registration, imp_implementationWithBlock(^(WKUserContentController *controller,
                                                                  id handler, NSString *name) {
        ((void (*)(id, SEL, id, id))originalAdd)(controller, add, handler, name);
        NSMutableSet *names = objc_getAssociatedObject(controller, &handlersKey);
        if (!names) {
            names = [NSMutableSet set];
            objc_setAssociatedObject(controller, &handlersKey, names, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [names addObject:[name copy]];
    }));
    SEL remove = @selector(removeScriptMessageHandlerForName:);
    Method removal = class_getInstanceMethod(cls, remove);
    IMP originalRemove = method_getImplementation(removal);
    method_setImplementation(removal, imp_implementationWithBlock(^(WKUserContentController *controller,
                                                              NSString *name) {
        ((void (*)(id, SEL, id))originalRemove)(controller, remove, name);
        NSMutableSet *names = objc_getAssociatedObject(controller, &handlersKey);
        [names removeObject:name];
    }));
}

static void HookScripts(void) {
    SEL evaluate = @selector(evaluateJavaScript:completionHandler:);
    Method wk = class_getInstanceMethod(WKWebView.class, evaluate);
    IMP originalWK = method_getImplementation(wk);
    method_setImplementation(wk, imp_implementationWithBlock(^(WKWebView *host, NSString *source,
                                                               void (^completion)(id, NSError *)) {
        LSEngineView *page = Engine(host);
        if (page) [page evaluateScript:source completion:completion];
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
            LSEngineView *page = Engine(host);
            if (!page) return ((id (*)(id, SEL))original)(host, selector);
            if (selector == @selector(URL)) return page.URL;
            return page.title;
        }));
    }
    SEL selector = @selector(estimatedProgress);
    Method method = class_getInstanceMethod(WKWebView.class, selector);
    IMP original = method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^double(WKWebView *host) {
        LSEngineView *page = Engine(host);
        return page ? page.progress : ((double (*)(id, SEL))original)(host, selector);
    }));
}

__attribute__((constructor)) static void Install(void) {
    @autoreleasepool {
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
        HookWKProperties();
        HookUIRequest();
        HookDocuments();
        HookMessageRegistration();
        HookScripts();
    }
}
