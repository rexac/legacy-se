// SPDX-License-Identifier: GPL-3.0-only
#import "FrameMessages.h"
#import <objc/runtime.h>

// WKFrameInfo and WKSecurityOrigin own system WebKit objects. The Objective-C
// bridge supplies their public getters using the sending WebCore document.
@interface LSMessageOrigin : NSObject
@property(nonatomic, copy) NSString *protocol;
@property(nonatomic, copy) NSString *host;
@property(nonatomic) NSInteger port;
@end
@implementation LSMessageOrigin
@end

@interface LSMessageFrame : NSObject <NSCopying>
@property(nonatomic, getter=isMainFrame) BOOL mainFrame;
@property(nonatomic, strong) NSURLRequest *request;
@property(nonatomic, strong) LSMessageOrigin *securityOrigin;
@property(nonatomic, weak) WKWebView *webView;
@end
@implementation LSMessageFrame
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@interface LSMessage : NSObject
@property(nonatomic, strong) id body;
@property(nonatomic, copy) NSString *name;
@property(nonatomic, weak) WKWebView *webView;
@property(nonatomic, strong) LSMessageFrame *frameInfo;
@end
@implementation LSMessage
@end

// Only the user content controller owns the handler. Removing and registering
// the same name again must also invalidate any already queued messages.
@interface LSRegistration : NSObject
@property(nonatomic, weak) id<WKScriptMessageHandler> handler;
@end
@implementation LSRegistration
@end

static char registrationsKey;
static NSMutableDictionary<NSString *, LSRegistration *> *Registrations(WKUserContentController *controller) {
    return objc_getAssociatedObject(controller, &registrationsKey);
}

void LSWatchHandlers(void) {
    Class cls = WKUserContentController.class;
    SEL add = @selector(addScriptMessageHandler:name:);
    Method registration = class_getInstanceMethod(cls, add);
    IMP originalAdd = method_getImplementation(registration);
    method_setImplementation(registration, imp_implementationWithBlock(^(WKUserContentController *controller,
                                                                  id handler, NSString *name) {
        ((void (*)(id, SEL, id, id))originalAdd)(controller, add, handler, name);
        NSMutableDictionary *registrations = Registrations(controller);
        if (!registrations) {
            registrations = [NSMutableDictionary dictionary];
            objc_setAssociatedObject(controller, &registrationsKey, registrations, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        LSRegistration *record = [LSRegistration new];
        record.handler = handler;
        registrations[name] = record;
    }));
    SEL remove = @selector(removeScriptMessageHandlerForName:);
    Method removal = class_getInstanceMethod(cls, remove);
    IMP originalRemove = method_getImplementation(removal);
    method_setImplementation(removal, imp_implementationWithBlock(^(WKUserContentController *controller,
                                                              NSString *name) {
        ((void (*)(id, SEL, id))originalRemove)(controller, remove, name);
        [Registrations(controller) removeObjectForKey:name];
    }));
}

BOOL LSCanBridge(WKUserContentController *controller) {
    // Swift callbacks may require a concrete system WKScriptMessage.
    for (LSRegistration *record in Registrations(controller).allValues) {
        id handler = record.handler;
        if (!handler) return NO;
        NSString *name = NSStringFromClass([handler class]);
        if ([name containsString:@"."] || [name hasPrefix:@"_Tt"]) return NO;
    }
    return YES;
}

void LSBindHandlers(WKWebView *view, LSEngineView *page) {
    WKUserContentController *controller = view.configuration.userContentController;
    [page resetUserScripts];
    for (WKUserScript *script in controller.userScripts) {
        [page addUserScript:script.source atEnd:script.injectionTime == WKUserScriptInjectionTimeAtDocumentEnd
              mainFrameOnly:script.isForMainFrameOnly];
    }
    NSDictionary *registered = [Registrations(controller) copy];
    page.handlerNames = registered.allKeys;
    page.scriptMessage = nil;
    if (!registered.count) return;
    __weak WKWebView *weakView = view;
    __weak WKUserContentController *weakController = controller;
    page.scriptMessage = ^(NSString *name, id body, NSURL *address, NSURL *origin, BOOL mainFrame) {
        WKWebView *host = weakView;
        WKUserContentController *sender = weakController;
        LSRegistration *record = registered[name];
        if (!host || !sender || !record || record != Registrations(sender)[name]) return;
        LSMessageOrigin *source = [LSMessageOrigin new];
        source.protocol = origin.scheme ?: @"";
        source.host = origin.host ?: @"";
        source.port = origin.port.integerValue;
        LSMessageFrame *frame = [LSMessageFrame new];
        frame.mainFrame = mainFrame;
        frame.webView = host;
        frame.request = address ? [NSURLRequest requestWithURL:address] : nil;
        frame.securityOrigin = source;
        LSMessage *message = [LSMessage new];
        message.name = name;
        message.webView = host;
        message.body = body;
        message.frameInfo = frame;
        [record.handler userContentController:sender didReceiveScriptMessage:(id)message];
    };
}
