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
@property(nonatomic, strong) WKSecurityOrigin *securityOrigin;
@property(nonatomic, weak) WKWebView *webView;
@end
@implementation LSMessageFrame
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@interface WKScriptMessage (LegacySE)
- (instancetype)_initWithBody:(id)body webView:(WKWebView *)view frameInfo:(WKFrameInfo *)frame
                         name:(NSString *)name __attribute__((objc_method_family(init)));
@end

WKSecurityOrigin *LSSecurityOrigin(NSURL *origin) {
    LSMessageOrigin *source = [LSMessageOrigin new];
    source.protocol = origin.scheme ?: @"";
    source.host = origin.host ?: @"";
    source.port = origin.port.integerValue;
    return (id)source;
}

WKFrameInfo *LSFrameInfo(WKWebView *view, NSURLRequest *request, NSURL *origin, BOOL mainFrame) {
    LSMessageFrame *frame = [LSMessageFrame new];
    frame.mainFrame = mainFrame;
    frame.webView = view;
    frame.request = request;
    frame.securityOrigin = LSSecurityOrigin(origin);
    return (id)frame;
}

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
    if (Registrations(controller).count &&
        ![WKScriptMessage instancesRespondToSelector:@selector(_initWithBody:webView:frameInfo:name:)]) return NO;
    for (LSRegistration *record in Registrations(controller).allValues)
        if (!record.handler) return NO;
    return YES;
}

void LSBindHandlers(WKWebView *view, LSEngineView *page) {
    WKUserContentController *controller = view.configuration.userContentController;
    [page resetUserScripts];
    // Use the site's HLS rendition. Its MediaSource appends repeatedly
    // replace the local AVPlayer playlist before playback can advance.
    [page addUserScript:
        @"if (location.hostname==='m.youtube.com'||location.hostname==='www.youtube.com') {"
         "delete window.MediaSource;delete window.ManagedMediaSource;delete window.WebKitMediaSource;"
         "}"
        atEnd:NO mainFrameOnly:NO];
    for (WKUserScript *script in controller.userScripts) {
        [page addUserScript:script.source atEnd:script.injectionTime == WKUserScriptInjectionTimeAtDocumentEnd
              mainFrameOnly:script.isForMainFrameOnly];
    }
    NSDictionary *registered = [Registrations(controller) copy];
    if (registered[@"VideoHandler"] && [NSBundle.mainBundle.bundleIdentifier isEqual:@"com.ld.TakeBrowser"]) {
        // Notify Alook's own player when WebCore resolves an HTTP source.
        // Blob URLs stay in the document that owns their MediaSource.
        [page addUserScript:
            @"(function(){"
             "if(location.hostname==='m.youtube.com'||location.hostname==='www.youtube.com')return;"
             "function notify(event){"
             "const v=event.target;"
             "if(!event.isTrusted||!(v instanceof HTMLVideoElement)||!/^https?:\\/\\//i.test(v.currentSrc))return;"
             "const play=event.type==='play';"
             "if(play&&(v.muted||v.autoplay||v.paused))return;"
             "window.webkit.messageHandlers.VideoHandler.postMessage({"
             "msgId:play?'play':'get',src:v.currentSrc,title:document.title,referer:location.href,"
             "isMainFrame:window===top,autoPlay:play?0:1,videoEnable:true,video:true,cues:[]});"
             "if(play)v.pause();"
             "}"
             "document.addEventListener('loadedmetadata',notify,true);"
             "document.addEventListener('play',notify,true);"
             "})();"
              atEnd:NO mainFrameOnly:NO];
    }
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
        NSURLRequest *request = address ? [NSURLRequest requestWithURL:address] : nil;
        WKFrameInfo *frame = LSFrameInfo(host, request, origin, mainFrame);
        WKScriptMessage *message = [[WKScriptMessage alloc] _initWithBody:body webView:host frameInfo:frame name:name];
        if (message) [record.handler userContentController:sender didReceiveScriptMessage:message];
    };
}
