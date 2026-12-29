// SPDX-License-Identifier: GPL-3.0-only
#import "SafariService.h"
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

@interface UIViewController (LegacySEViewServices)
- (NSString *)_hostApplicationBundleIdentifier;
@end

static BOOL isService;
static __weak UIViewController *loadingController;

static BOOL TestHost(NSString *identifier) {
    return [identifier isEqual:@"com.rexac.legacy-se.browser"] || [identifier isEqual:@"com.ld.TakeBrowser"];
}

BOOL LSPrepareHost(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    NSString *identifier = bundle.bundleIdentifier;
    if ([identifier isEqual:@"com.apple.springboard"] || !identifier.length) return NO;
    isService = [identifier isEqual:@"com.apple.SafariViewService"];
    if (!isService)
        return [bundle.bundlePath.pathExtension isEqual:@"app"] && (LS_SYSTEM_WIDE || TestHost(identifier));
    NSLog(@"LegacySE: Safari service active");
    if (LS_SYSTEM_WIDE) return YES;
    Class cls = NSClassFromString(@"SFBrowserServiceViewController");
    SEL selector = NSSelectorFromString(@"loadURL:");
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return YES;
    IMP load = method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^(UIViewController *controller, NSURL *url) {
        // Safari can start a request before the web view joins the responder chain.
        UIViewController *previous = loadingController;
        loadingController = controller;
        @try {
            ((void (*)(id, SEL, id))load)(controller, selector, url);
        } @finally {
            loadingController = previous;
        }
    }));
    return YES;
}

static NSString *Client(UIViewController *controller) {
    for (; controller; controller = controller.parentViewController) {
        if (![controller respondsToSelector:@selector(_hostApplicationBundleIdentifier)]) continue;
        NSString *identifier = [controller _hostApplicationBundleIdentifier];
        if (identifier.length) return identifier;
    }
    return nil;
}

BOOL LSAllowsSafariClient(UIView *view) {
    if (!isService || LS_SYSTEM_WIDE) return YES;
    NSString *client = Client(loadingController);
    if (!client && [view isKindOfClass:WKWebView.class]) {
        id delegate = ((WKWebView *)view).navigationDelegate;
        if ([delegate isKindOfClass:UIViewController.class]) client = Client(delegate);
    }
    for (UIResponder *parent = view; !client && parent; parent = parent.nextResponder) {
        if ([parent isKindOfClass:UIViewController.class]) client = Client((UIViewController *)parent);
    }
    if (!client) client = Client(view.window.rootViewController);
    if (TestHost(client)) {
        NSLog(@"LegacySE: Safari test client");
        return YES;
    }
    if (client) NSLog(@"LegacySE: using system Safari client");
    else NSLog(@"LegacySE: Safari client unavailable");
    return NO;
}
