// SPDX-License-Identifier: GPL-3.0-only
#import "EngineView.h"
#import "PagePicker.h"
#import "PageScript.h"
#import "PrivateSession.h"
#import "YZPageView.h"
#import "PageMedia.h"
#import <objc/runtime.h>
#import <mach/mach.h>
#import <QuartzCore/QuartzCore.h>
#import <WebKit/WKError.h>
#import <WebKit/WKWebView.h>
#import <WebKit/WKBackForwardList.h>
#import <WebKit/WKBackForwardListItem.h>
#import <WebKit/WKNavigationAction.h>
#include "webgl/yozora_gl.h"

static NSString *const Resources = @"/Library/Application Support/LegacySE/Yozora";

// The engine delivers copied text on the WebCore thread.
static void WriteClipboard(const char *bytes, size_t length) {
    NSString *text = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
    if (!text) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIPasteboard.generalPasteboard.string = text;
    });
}

@interface YZPageView (LSGestures)
- (void)tap:(UITapGestureRecognizer *)gesture;
- (CGPoint)viewportPointForScreenPoint:(CGPoint)point;
@end

@interface LSEditablePageView : YZPageView
@end

@implementation LSEditablePageView

- (void)tap:(UITapGestureRecognizer *)gesture {
    BOOL editing = self.isFirstResponder && !_selectionActive && _inputKind != YOZORA_INPUT_NONE;
    [UIMenuController.sharedMenuController setMenuVisible:NO animated:NO];
    [super tap:gesture];
    if (editing) {
        _selectionAnchor = [self viewportPointForScreenPoint:[gesture locationInView:self]];
        _selectionMenuWanted = YES;
    }
}

- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
    if (action == @selector(selectAll:) && _inputKind == YOZORA_INPUT_PASSWORD)
        return self.isFirstResponder;
    if (action == @selector(paste:) &&
        ![UIPasteboard.generalPasteboard containsPasteboardTypes:UIPasteboardTypeListString])
        return NO;
    return [super canPerformAction:action withSender:sender];
}

- (void)selectAll:(id)sender {
    // A password selection uses the caret menu, even after a long pause.
    if (_inputKind == YOZORA_INPUT_PASSWORD) _tapTime = CACurrentMediaTime();
    [super selectAll:sender];
}
@end

typedef void (^ScriptReply)(id, NSError *);

static void ScriptFinished(void *context, LSScriptResult status, const uint16_t *text, size_t length) {
    @autoreleasepool {
        ScriptReply reply = (__bridge_transfer ScriptReply)context;
        id result = nil;
        NSInteger error = 0;
        switch (status) {
            case LSResultText:
                result = [[NSString alloc] initWithCharacters:text length:length];
                break;
            case LSResultJSON: {
                NSString *string = [[NSString alloc] initWithCharacters:text length:length];
                NSData *json = [string dataUsingEncoding:NSUTF8StringEncoding];
                result = [NSJSONSerialization JSONObjectWithData:json options:NSJSONReadingAllowFragments error:nil];
                if (!result) error = WKErrorJavaScriptResultTypeIsUnsupported;
                break;
            }
            case LSResultNoPage: error = WKErrorWebContentProcessTerminated; break;
            case LSResultException: error = WKErrorJavaScriptExceptionOccurred; break;
            case LSResultUnsupported: error = WKErrorJavaScriptResultTypeIsUnsupported; break;
            case LSResultUndefined: break;
        }
        reply(result, error ? [NSError errorWithDomain:@"WKErrorDomain" code:error userInfo:nil] : nil);
    }
}

static void RunScript(yozora_core *core, NSString *script, BOOL synchronous, ScriptReply reply) {
    NSMutableData *source = [NSMutableData dataWithLength:script.length * sizeof(unichar)];
    if (script.length) [script getCharacters:source.mutableBytes range:NSMakeRange(0, script.length)];
    LSRunPageScript(core, source.bytes, script.length, synchronous, ScriptFinished,
                    (__bridge_retained void *)[reply copy]);
}

static NSURL *AppDirectory(NSSearchPathDirectory root, NSString *name) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *base = [files URLsForDirectory:root inDomains:NSUserDomainMask].firstObject;
    NSURL *directory = [base URLByAppendingPathComponent:@"com.rexac.legacy-se.yozora" isDirectory:YES];
    if (name) directory = [directory URLByAppendingPathComponent:name isDirectory:YES];
    NSDictionary *permissions = @{NSFilePosixPermissions: @0700};
    if (!directory || ![files createDirectoryAtURL:directory withIntermediateDirectories:YES
                                        attributes:permissions error:nil]) return nil;
    if (![files setAttributes:permissions ofItemAtPath:directory.path error:nil]) return nil;
    return directory;
}

// Mirrors Yozora app/app_main.m. Only the main queue ends the background task.
static void FlushInBackground(dispatch_queue_t queue) {
    UIApplication *app = UIApplication.sharedApplication;
    __block UIBackgroundTaskIdentifier task = UIBackgroundTaskInvalid;
    void (^finish)(void) = ^{
        if (task == UIBackgroundTaskInvalid) return;
        UIBackgroundTaskIdentifier current = task;
        task = UIBackgroundTaskInvalid;
        [app endBackgroundTask:current];
    };
    task = [app beginBackgroundTaskWithExpirationHandler:finish];
    dispatch_async(queue, ^{
        yozora_flush_http_cache();
        yozora_flush_bytecode_cache();
        yozora_flush_site_data();
        dispatch_async(dispatch_get_main_queue(), finish);
    });
}

// Set the policy before the synchronous JavaScriptCore initialization call.
static BOOL nativeJITPool;
static int jitReservationError;

int LSUseNativeJITPool(void) {
    return nativeJITPool;
}

void LSRecordJITError(int error) {
    jitReservationError = error;
}

static BOOL jitSelected;
static NSURL *jitStartupMarker;
static dispatch_once_t jitInitialization;

// JavaScriptCore chooses a tier once per process. An interrupted start affects
// only this application's profile, even when several apps use the same switch.
static void StartJavaScript(NSURL *profile) {
    NSDictionary *settings = [NSDictionary dictionaryWithContentsOfFile:LSPreferencesPath];
    NSNumber *value = settings[@"JIT"];
    jitSelected = [value isKindOfClass:NSNumber.class] && value.boolValue;
    BOOL requested = jitSelected && HostSupportsJIT();
    nativeJITPool = NSProcessInfo.processInfo.operatingSystemVersion.majorVersion == 9;
    if (jitSelected && !requested) NSLog(@"LegacySE: JIT host entitlement unavailable");
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *marker = [profile URLByAppendingPathComponent:@"JITStarting"];
    if (!requested) {
        [files removeItemAtURL:marker error:nil];
    } else {
        NSDate *changed = [[files attributesOfItemAtPath:LSPreferencesPath error:nil] fileModificationDate];
        NSDate *started = [[files attributesOfItemAtPath:marker.path error:nil] fileModificationDate];
        if (started && [changed compare:started] == NSOrderedDescending)
            [files removeItemAtURL:marker error:nil];
        requested = [NSData.data writeToURL:marker options:NSDataWritingWithoutOverwriting error:nil];
        if (requested) jitStartupMarker = marker;
    }
    yozora_set_jit_requested(requested);
    yozora_initialize_javascript();
    if (requested) {
        yozora_jit_info info = {0};
        yozora_jit_info_read(&info);
        if (!info.active) {
            NSLog(@"LegacySE: JIT interpreter reservation error=%d", jitReservationError);
            [files removeItemAtURL:jitStartupMarker error:nil];
            jitStartupMarker = nil;
        }
    }
}

static BOOL StartEngine(void) {
    static dispatch_once_t once;
    static BOOL ready;
    dispatch_once(&once, ^{
        NSURL *profile = AppDirectory(NSApplicationSupportDirectory, nil);
        if (!profile) {
            NSLog(@"LegacySE: profile directory unavailable");
            return;
        }
        [profile setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
        char error[256];
        yozora_set_clipboard_writer(WriteClipboard);
        dispatch_once(&jitInitialization, ^{ StartJavaScript(profile); });
        if (!yozora_set_site_data(profile.path.fileSystemRepresentation, error, sizeof(error))) {
            NSLog(@"LegacySE: site storage unavailable");
            return;
        }
        NSURL *http = AppDirectory(NSCachesDirectory, @"HTTP");
        NSURL *scripts = AppDirectory(NSCachesDirectory, @"Bytecode");
        const size_t budget = 64 * 1024 * 1024;
        if (http) yozora_set_http_cache(http.path.fileSystemRepresentation, budget, error, sizeof(error));
        if (scripts) yozora_set_bytecode_cache(scripts.path.fileSystemRepresentation, budget, error, sizeof(error));
        yozora_options options = {
            .javascript = 1, .text_zoom_percent = 100, .block_third_party_cookies = 1,
            .web_fonts = 1, .webgl = 1, .reduce_motion = UIAccessibilityIsReduceMotionEnabled()
        };
        yozora_set_options(&options);
        dispatch_queue_t queue = dispatch_queue_create("com.rexac.legacy-se.yozora.flush", DISPATCH_QUEUE_SERIAL);
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil
                        usingBlock:^(NSNotification *note) {
            FlushInBackground(queue);
            yozora_set_background(1);
            yozora_gl_set_allowed(0);
        }];
        [center addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:nil
                        usingBlock:^(NSNotification *note) {
            yozora_gl_set_allowed(1);
            yozora_set_background(0);
        }];
        [center addObserverForName:UIApplicationDidReceiveMemoryWarningNotification object:nil queue:nil
                        usingBlock:^(NSNotification *note) { yozora_release_memory_async(); }];
        ready = YES;
    });
    return ready;
}

@interface LSStoreOwner : NSObject {
@public
    LSStoreHandle *handle;
}
@end

@implementation LSStoreOwner
- (void)dealloc { LSReleaseStore(handle); }
@end

@interface LSEngineView () <YZPageViewDelegate, UIGestureRecognizerDelegate>
- (instancetype)initWithFrame:(CGRect)frame privateStore:(id)store popupCore:(yozora_core *)popupCore;
- (void)drawFrame:(CADisplayLink *)link;
- (BOOL)followLink:(NSURLRequest *)request;
- (BOOL)consumeAuthorizedLink:(NSURL *)url;
- (BOOL)acceptsGeneration:(uint64_t)generation;
- (void)receiveEvent:(LSNavigationEvent)event generation:(uint64_t)generation URL:(NSURL *)url
              origin:(NSURL *)origin pageError:(yozora_page_error)error;
- (void)receiveMessage:(id)body handler:(NSUInteger)index generation:(uint64_t)generation
                address:(NSURL *)address origin:(NSURL *)origin mainFrame:(BOOL)mainFrame;
@end

@interface LSFrameTarget : NSObject
@property(nonatomic, weak) LSEngineView *view;
@end
@implementation LSFrameTarget
- (void)tick:(CADisplayLink *)link { [self.view drawFrame:link]; }
@end

static NSURL *PolicyURL(const char *bytes);

static void NavigationChanged(void *owner, uint64_t generation, LSNavigationEvent event,
                              const char *address, const char *securityOrigin, const LSHistoryChange *history, yozora_page_error error) {
    @autoreleasepool {
        if (event == LSObserverClosed) {
            (void)CFBridgingRelease(owner);
            return;
        }
        LSFrameTarget *target = (__bridge LSFrameTarget *)owner;
        NSURL *url = PolicyURL(address);
        NSURL *origin = PolicyURL(securityOrigin);
        NSURL *initial = PolicyURL(history->initialURL);
        NSString *title = history->title ? [NSString stringWithUTF8String:history->title] : nil;
        NSUInteger index = history->index, count = history->count;
        BOOL traversal = history->traversal;
        dispatch_async(dispatch_get_main_queue(), ^{
            LSEngineView *view = target.view;
            // Commits are ordered even if UIKit already queued another load.
            if (event == LSCommit && view.historyCommitted)
                view.historyCommitted(index, count, traversal, initial ?: url, url);
            if (event == LSFinish && view.historyTitleChanged)
                view.historyTitleChanged(title);
            [view receiveEvent:event generation:generation URL:url origin:origin pageError:error];
        });
    }
}

static NSString *PolicyText(const char *bytes) {
    return bytes && *bytes ? [NSString stringWithUTF8String:bytes] : nil;
}

static NSURL *PolicyURL(const char *bytes) {
    NSString *text = PolicyText(bytes);
    return text ? [NSURL URLWithString:text] : nil;
}

static NSURLRequestCachePolicy PlatformCachePolicy(LSRequestCache cache) {
    switch (cache) {
        case LSCacheProtocol: return NSURLRequestUseProtocolCachePolicy;
        case LSCacheReload: return NSURLRequestReloadIgnoringLocalCacheData;
        case LSCachePreferStored: return NSURLRequestReturnCacheDataElseLoad;
        case LSCacheOnlyStored: return NSURLRequestReturnCacheDataDontLoad;
    }
    return NSURLRequestUseProtocolCachePolicy;
}

static void DecidePolicy(void *owner, uint64_t generation, const LSPolicy *info) {
    @autoreleasepool {
        LSFrameTarget *target = (__bridge LSFrameTarget *)owner;
        uint64_t token = info->token;
        NSURL *url = PolicyURL(info->url);
        if (!url) {
            LSResolvePolicy(token, NO);
            return;
        }
        NSMutableDictionary *headers = [NSMutableDictionary dictionary];
        for (size_t i = 0; i < info->count; ++i) {
            NSString *name = PolicyText(info->headers[i].name);
            if (name) headers[name] = PolicyText(info->headers[i].value) ?: @"";
        }
        NSURLResponse *response = nil;
        NSURL *requestURL = PolicyURL(info->requestURL) ?: url;
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:info->response ? requestURL : url];
        request.cachePolicy = PlatformCachePolicy(info->cache);
        request.HTTPMethod = PolicyText(info->method) ?: @"GET";
        if (info->response) {
            if (info->status) {
                response = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:info->status
                                                      HTTPVersion:nil headerFields:headers];
            } else {
                response = [[NSURLResponse alloc] initWithURL:url MIMEType:PolicyText(info->mime)
                                        expectedContentLength:info->length textEncodingName:PolicyText(info->encoding)];
            }
        } else {
            request.allHTTPHeaderFields = headers;
        }
        BOOL main = info->mainFrame, supported = info->supported, isResponse = info->response;
        LSActionDetails action = info->action;
        NSURL *source = PolicyURL(info->source);
        NSURL *origin = PolicyURL(info->origin);
        dispatch_async(dispatch_get_main_queue(), ^{
            LSEngineView *view = target.view;
            request.mainDocumentURL = main ? url : view.URL;
            BOOL link = main && !isResponse && !action.redirect && action.canHandle && action.sourceMainFrame &&
                action.type == WKNavigationTypeLinkActivated && [request.HTTPMethod isEqual:@"GET"] &&
                ([url.scheme isEqual:@"https"] || [url.scheme isEqual:@"http"]);
            LSPolicyReply reply = ^(BOOL allow) {
                if (allow && link && [target.view acceptsGeneration:generation] && [target.view followLink:request])
                    allow = NO;
                LSResolvePolicy(token, allow);
            };
            if (![view acceptsGeneration:generation]) reply(NO);
            else if (main && !isResponse && !action.redirect && [view consumeAuthorizedLink:url]) reply(YES);
            else if (!isResponse && view.requestPolicy) view.requestPolicy(request, action, main, source, origin, requestURL, reply);
            else if (response && view.responsePolicy) view.responsePolicy(response, request, main, supported, reply);
            else reply(NO);
        });
    }
}

static NSInteger NetworkError(yozora_page_error error) {
    switch (error) {
        case YOZORA_PAGE_ERROR_DNS: return NSURLErrorCannotFindHost;
        case YOZORA_PAGE_ERROR_CONNECTION: return NSURLErrorCannotConnectToHost;
        case YOZORA_PAGE_ERROR_TIMEOUT: return NSURLErrorTimedOut;
        case YOZORA_PAGE_ERROR_TLS: return NSURLErrorSecureConnectionFailed;
        case YOZORA_PAGE_ERROR_INTERRUPTED: return NSURLErrorNetworkConnectionLost;
        default: return NSURLErrorCannotLoadFromNetwork;
    }
}

static void MessagePosted(void *owner, uint64_t generation, const LSFrameMessage *message) {
    @autoreleasepool {
        LSFrameTarget *target = (__bridge LSFrameTarget *)owner;
        NSUInteger index = message->handler;
        BOOL mainFrame = message->mainFrame;
        NSURL *origin = message->origin ? [NSURL URLWithString:[NSString stringWithUTF8String:message->origin]] : nil;
        NSURL *address = message->address ? [NSURL URLWithString:[NSString stringWithUTF8String:message->address]] : nil;
        NSString *json = [[NSString alloc] initWithCharacters:message->body length:message->length];
        NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
        id value = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingAllowFragments error:nil] : nil;
        if (!value) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            [target.view receiveMessage:value handler:index generation:generation address:address
                                 origin:origin mainFrame:mainFrame];
        });
    }
}

static yozora_core *CreateCore(id store) {
    char error[256];
    const char *fonts = [Resources stringByAppendingPathComponent:@"fonts"].fileSystemRepresentation;
    const char *roots = [Resources stringByAppendingPathComponent:@"ca-bundle.crt"].fileSystemRepresentation;
    if (store) {
        static char ownerKey;
        LSStoreOwner *owner = objc_getAssociatedObject(store, &ownerKey);
        if (!owner) {
            owner = [LSStoreOwner new];
            objc_setAssociatedObject(store, &ownerKey, owner, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return LSCreatePrivateCore(&owner->handle, fonts, roots, error, sizeof(error));
    } else {
        return yozora_core_create(fonts, roots, error, sizeof(error));
    }
}

// Suspended pages retain the DOM and JS heap. The tab keeps the history list.
@interface LSStoredPage : NSObject
@property(nonatomic) yozora_core *core;
@property(nonatomic, strong) LSFrameTarget *target;
@property(nonatomic) uint64_t generation;
@property(nonatomic, weak) WKBackForwardListItem *item;
@property(nonatomic, strong) NSObject *tab;
@property(nonatomic, copy) NSArray *handlers;
@end
@implementation LSStoredPage
- (void)dealloc {
    if (!_core) return;
    LSRemoveHandlers(_core);
    LSUnobserve(_core);
    yozora_core_destroy_async(_core);
}
@end

// Main queue only. A tab token outlives its weak view during deallocation.
static NSMutableArray<LSStoredPage *> *historyPages;
static CFTimeInterval historyCooldown;

static NSUInteger HistoryCapacity(void) {
    if (CACurrentMediaTime() < historyCooldown) return 0;
    vm_statistics64_data_t vm = {0};
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    mach_port_t host = mach_host_self();
    kern_return_t status = host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &count);
    mach_port_deallocate(mach_task_self(), host);
    if (status != KERN_SUCCESS) return 2;

    // Discount inactive memory because reclaiming it can require I/O.
    uint64_t pages = (uint64_t)vm.free_count + vm.inactive_count / 2;
    uint64_t availableMiB = pages * vm_page_size / (1024 * 1024);
    NSUInteger capacity = MIN(6, availableMiB / 48);
    task_vm_info_data_t task = {0};
    count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&task, &count) == KERN_SUCCESS &&
        count >= TASK_VM_INFO_REV1_COUNT) {
        uint64_t budget = NSProcessInfo.processInfo.physicalMemory / 4;
        if (task.phys_footprint >= budget) return 0;
        capacity = MIN(capacity, (budget - task.phys_footprint) / (32ULL << 20));
    }
    if ([NSProcessInfo.processInfo.environment[@"SE_HISTORY_TRACE"] boolValue])
        NSLog(@"Yozora history: available %llu footprint %llu limit %lu", availableMiB,
              (uint64_t)task.phys_footprint >> 20, (unsigned long)capacity);
    return capacity;
}

static void TrimHistory(NSObject *closedTab, NSUInteger capacity) {
    for (NSInteger i = (NSInteger)historyPages.count - 1; i >= 0; --i) {
        LSStoredPage *page = historyPages[i];
        if (!page.item || page.tab == closedTab) [historyPages removeObjectAtIndex:i];
    }
    if (historyPages.count > capacity)
        [historyPages removeObjectsInRange:NSMakeRange(0, historyPages.count - capacity)];
}

static char positionKey;

@implementation LSEngineView {
    id _store;
    NSObject *_tab;
    LSStoredPage *_outgoing;
    NSMutableArray *_scripts;
    int _restoreY;
    CFTimeInterval _restoreDeadline;
    BOOL _restoring;
    NSURL *_authorizedLink;
    BOOL _linkStarted;
    uint64_t _policySequence;
    yozora_core *_core;
    YZPageView *_page;
    LSPageMedia *_media;
    CADisplayLink *_link;
    LSFrameTarget *_target;
    BOOL _pending;
    uint64_t _generation;
    NSURL *_callbackURL;
    CFTimeInterval _nextStateUpdate;
    CGSize _viewport;
    LSEngineView *_popup;
    UINavigationBar *_popupBar;
    __weak LSPagePicker *_picker;
    NSCache<NSUUID *, UIView *> *_previews;
    UIView *_swipe;
    UIView *_slidingPage;
    UIView *_underPage;
    BOOL _backward;
    BOOL _waitingForPaint;
}

+ (BOOL)prepareJavaScriptBeforeUIApplication {
    NSDictionary *settings = [NSDictionary dictionaryWithContentsOfFile:LSPreferencesPath];
    if (![settings[@"Enabled"] boolValue] || ![settings[@"JIT"] boolValue] || !HostSupportsJIT()) return NO;
    NSURL *profile = AppDirectory(NSApplicationSupportDirectory, nil);
    if (!profile) return NO;
    dispatch_once(&jitInitialization, ^{ StartJavaScript(profile); });
    return YES;
}

- (NSString *)javaScriptExecutionMode {
    yozora_jit_info info = {0};
    yozora_jit_info_read(&info);
    if (info.active) return info.pool_used ? @"jit-active" : @"jit-idle";
    return jitSelected ? @"jit-unavailable" : @"jit-off";
}

- (instancetype)initWithFrame:(CGRect)frame {
    return [self initWithFrame:frame privateStore:nil];
}

- (instancetype)initWithFrame:(CGRect)frame privateStore:(id)store {
    return [self initWithFrame:frame privateStore:store popupCore:NULL];
}

- (instancetype)initWithFrame:(CGRect)frame privateStore:(id)store popupCore:(yozora_core *)popupCore {
    self = [super initWithFrame:frame];
    if (!self) {
        if (popupCore) yozora_core_destroy_async(popupCore);
        return nil;
    }
    _core = popupCore;
    if (!_core) {
        if (!StartEngine()) return nil;
        _store = store;
        _core = CreateCore(store);
        if (!_core) {
            NSLog(@"LegacySE: core creation failed");
            return nil;
        }
    }
    self.clipsToBounds = YES;
    self.backgroundColor = UIColor.whiteColor;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _page = [[LSEditablePageView alloc] initWithFrame:self.bounds];
    _page.core = _core;
    _page.delegate = self;
    [self addSubview:_page];
    // Alook's original scroll view is a sibling of the replacement page.
    if (!popupCore && [NSBundle.mainBundle.bundleIdentifier isEqual:@"com.ld.TakeBrowser"]) {
        _previews = [NSCache new];
        _previews.countLimit = 2;
        UIPanGestureRecognizer *history = [[UIPanGestureRecognizer alloc]
            initWithTarget:self action:@selector(swipeHistory:)];
        history.maximumNumberOfTouches = 1;
        history.cancelsTouchesInView = NO;
        history.delegate = self;
        [_page addGestureRecognizer:history];
    }
    _tab = [NSObject new];
    if (!historyPages) historyPages = [NSMutableArray array];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(discardPages:)
        name:UIApplicationDidReceiveMemoryWarningNotification object:nil];
    _target = [LSFrameTarget new];
    _target.view = self;
    LSObserve(_core, NavigationChanged, (__bridge_retained void *)_target);
    LSFrameTarget *clock = [LSFrameTarget new];
    clock.view = self;
    _link = [CADisplayLink displayLinkWithTarget:clock selector:@selector(tick:)];
    _link.paused = YES;
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    [self layoutIfNeeded];
    return self;
}

- (void)discardPages:(NSNotification *)note {
    if ([NSProcessInfo.processInfo.environment[@"SE_HISTORY_TRACE"] boolValue]) NSLog(@"Yozora history: pressure");
    historyCooldown = CACurrentMediaTime() + 30;
    [historyPages removeAllObjects];
    [_previews removeAllObjects];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (_tab) TrimHistory(_tab, NSUIntegerMax);
    [_link invalidate];
    [_media shutDown];
    [_picker cancel];
    _page.delegate = nil;
    _page.core = NULL;
    if (_core) {
        LSRemoveHandlers(_core);
        LSUnobserve(_core);
        yozora_core_destroy_async(_core);
    }
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    if (gesture.delegate != self) return [super gestureRecognizerShouldBegin:gesture];
    if (_swipe || _popup || _picker) return NO;
    CGPoint velocity = [(UIPanGestureRecognizer *)gesture velocityInView:self];
    if (fabs(velocity.x) <= 2 * fabs(velocity.y)) return NO;
    return velocity.x > 0 ? self.canGoBack : self.canGoForward;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
        shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return [other.view isDescendantOfView:_page];
}

// Key previews by the actual history entry, including repeated visits to one URL.
- (WKBackForwardList *)hostHistory {
    UIView *host = self.superview;
    return [host isKindOfClass:NSClassFromString(@"WKWebView")] ? ((WKWebView *)host).backForwardList : nil;
}

static char previewKey;

- (void)rememberCurrentPage {
    WKBackForwardListItem *item = self.hostHistory.currentItem;
    if (item && !_outgoing && !_restoring)
        objc_setAssociatedObject(item, &positionKey, @(yozora_core_scroll_y(_core)), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!_previews || !item || !self.window || self.hidden) return;
    UIView *preview = [_page snapshotViewAfterScreenUpdates:NO];
    if (!preview) return;
    NSUUID *key = objc_getAssociatedObject(item, &previewKey) ?: NSUUID.UUID;
    objc_setAssociatedObject(item, &previewKey, key, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [_previews setObject:preview forKey:key];
}

- (void)clearSwipe {
    [_swipe removeFromSuperview];
    _slidingPage = nil;
    _underPage = nil;
    _swipe = nil;
    _waitingForPaint = NO;
}

- (void)positionSwipe:(CGFloat)progress {
    CGFloat width = self.bounds.size.width;
    CGFloat offset = _backward ? progress : 1 - progress;
    _slidingPage.transform = CGAffineTransformMakeTranslation(width * offset, 0);
    _underPage.transform = CGAffineTransformMakeTranslation(-width * 0.25 * (1 - offset), 0);
}

- (void)beginSwipe {
    WKBackForwardList *history = self.hostHistory;
    id item = _backward ? history.backItem : history.forwardItem;
    NSUUID *key = item ? objc_getAssociatedObject(item, &previewKey) : nil;
    UIView *destination = key ? [_previews objectForKey:key] : nil;
    if (!destination) {
        destination = [[UIView alloc] initWithFrame:self.bounds];
        destination.backgroundColor = _page.backgroundColor ?: self.backgroundColor;
    }
    UIView *current = [_page snapshotViewAfterScreenUpdates:NO];
    if (!current) return;
    _swipe = [[UIView alloc] initWithFrame:self.bounds];
    _swipe.userInteractionEnabled = NO;
    _swipe.backgroundColor = self.backgroundColor;
    _slidingPage = _backward ? current : destination;
    _underPage = _backward ? destination : current;
    for (UIView *page in @[_underPage, _slidingPage]) {
        page.transform = CGAffineTransformIdentity;
        page.frame = self.bounds;
        page.layer.shadowOpacity = 0;
        [_swipe addSubview:page];
    }
    _slidingPage.layer.shadowPath = [UIBezierPath bezierPathWithRect:self.bounds].CGPath;
    _slidingPage.layer.shadowOffset = CGSizeMake(-2, 0);
    _slidingPage.layer.shadowRadius = 6;
    _slidingPage.layer.shadowOpacity = 0.22;
    [self addSubview:_swipe];
}

- (void)swipeHistory:(UIPanGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        _backward = [gesture velocityInView:self].x > 0;
        if (!UIAccessibilityIsReduceMotionEnabled()) [self beginSwipe];
    }
    CGPoint delta = [gesture translationInView:self];
    CGFloat distance = _backward ? delta.x : -delta.x;
    CGFloat width = MAX(1, self.bounds.size.width);
    CGFloat progress = MIN(1, MAX(0, distance / width));
    if (gesture.state == UIGestureRecognizerStateBegan || gesture.state == UIGestureRecognizerStateChanged) {
        [self positionSwipe:progress];
        return;
    }
    BOOL complete = gesture.state == UIGestureRecognizerStateEnded && self.window && !_popup && !_picker &&
        distance >= MAX(60, width * 0.25) && distance > 2 * fabs(delta.y) &&
        (_backward ? self.canGoBack : self.canGoForward);
    UIView *overlay = _swipe;
    if (overlay) {
        [UIView animateWithDuration:0.12 + 0.16 * (complete ? 1 - progress : progress)
                              delay:0 options:UIViewAnimationOptionCurveEaseOut
                         animations:^{ [self positionSwipe:complete ? 1 : 0]; }
                         completion:^(BOOL finished) {
            if (self->_swipe != overlay) return;
            if (!complete || !self->_pending) {
                [self clearSwipe];
                return;
            }
            self->_waitingForPaint = YES;
            // Never leave a preview covering a stalled navigation.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                if (self->_swipe == overlay) [self clearSwipe];
            });
        }];
    }
    if (!complete) return;
    // The snapshots animate independently while the host authorizes the load.
    UIView *host = self.superview;
    if ([host isKindOfClass:NSClassFromString(@"WKWebView")]) {
        WKWebView *view = (WKWebView *)host;
        if (_backward) [view goBack];
        else [view goForward];
    } else if ([host isKindOfClass:UIWebView.class]) {
        UIWebView *view = (UIWebView *)host;
        if (_backward) [view goBack];
        else [view goForward];
    }
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if ([NSProcessInfo.processInfo.environment[@"SE_MEDIA_TRACE"] boolValue])
        NSLog(@"SEMedia: window %d pending %d", self.window != nil, _pending);
    if (!self.window) {
        [_media detach];
        [self clearSwipe];
        [_previews removeAllObjects];
    }
    _link.paused = !self.window;
    if (_core) yozora_core_set_suspended(_core, !self.window);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (_swipe && !CGSizeEqualToSize(_swipe.bounds.size, self.bounds.size)) [self clearSwipe];
    _page.frame = self.bounds;
    if (_popup) {
        _popupBar.frame = CGRectMake(0, 0, self.bounds.size.width, 44);
        _popup.frame = UIEdgeInsetsInsetRect(self.bounds, UIEdgeInsetsMake(44, 0, 0, 0));
    }
    if (!CGSizeEqualToSize(self.bounds.size, _viewport)) [self pageViewDidChangeRasterFactor:_page];
}

- (void)pageViewDidChangeRasterFactor:(YZPageView *)view {
    CGSize size = self.bounds.size;
    if (!_core || size.width < 1 || size.height < 1) return;
    CGFloat scale = UIScreen.mainScreen.scale;
    if (yozora_core_resize_display(_core, size.width, size.height, scale, scale * view.rasterFactor))
        _viewport = size;
}

- (void)pageView:(YZPageView *)view tappedAtPoint:(CGPoint)point {
    yozora_core_tap(_core, point.x, point.y);
}

- (void)pageViewDidScroll:(YZPageView *)view { [view syncScrollOffset]; }

- (void)pageView:(YZPageView *)view shareText:(NSString *)text fromRect:(CGRect)rect {
    UIResponder *parent = self;
    while (parent && ![parent isKindOfClass:UIViewController.class]) parent = parent.nextResponder;
    if (!parent || !text.length) return;
    UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:@[text]
                                                                        applicationActivities:nil];
    sheet.popoverPresentationController.sourceView = view;
    sheet.popoverPresentationController.sourceRect = rect;
    [(UIViewController *)parent presentViewController:sheet animated:YES completion:nil];
}

- (void)closePopup {
    [_popup removeFromSuperview];
    [_popupBar removeFromSuperview];
    _popup = nil;
    _popupBar = nil;
}

- (void)closeControls {
    [_picker cancel];
    [self closePopup];
}

- (void)updatePopup {
    if (_popup && yozora_core_close_requested(_popup->_core)) [self closePopup];
    yozora_core *child = yozora_core_take_popup(_core);
    if (child) {
        // Keep WebCore's opener and script context by adopting the existing child page.
        if (_popup || _picker || [self.superview isKindOfClass:LSEngineView.class]) {
            yozora_core_destroy_async(child);
            return;
        }
        _popup = [[LSEngineView alloc] initWithFrame:self.bounds privateStore:nil popupCore:child];
        if (!_popup) return;
        [_page endEditing:YES];
        UINavigationItem *item = [UINavigationItem new];
        item.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                             target:self action:@selector(closePopup)];
        _popupBar = [UINavigationBar new];
        _popupBar.translucent = NO;
        _popupBar.items = @[item];
        [self addSubview:_popupBar];
        [self addSubview:_popup];
        [self setNeedsLayout];
    }
    if (_popup) {
        NSString *host = _popup.URL.host ?: @"";
        if (![_popupBar.topItem.title isEqualToString:host]) _popupBar.topItem.title = host;
    }
}

- (void)drawFrame:(CADisplayLink *)link {
    if (self.stateChanged && link.timestamp >= _nextStateUpdate) {
        _nextStateUpdate = link.timestamp + 0.2;
        self.stateChanged(self);
    }
    [self updatePopup];
    yozora_media_request request;
    while (yozora_core_take_media(_core, &request)) {
        if (!_media) {
            _media = [[LSPageMedia alloc] initWithPage:_page allowFloating:_previews != nil];
            __weak LSEngineView *weakView = self;
            _media.openInHost = ^BOOL(NSURL *stream) {
                LSEngineView *view = weakView;
                NSURL *url = view.URL;
                if (!([url.host isEqual:@"m.youtube.com"] || [url.host isEqual:@"www.youtube.com"]) ||
                    !view.scriptMessage || ![view.handlerNames containsObject:@"VideoHandler"] ||
                    ![stream.host isEqual:@"127.0.0.1"]) return NO;
                // Keep the signed source and its request headers inside the stream proxy.
                NSMutableDictionary *message = [@{
                    @"msgId": @"get", @"src": stream.absoluteString, @"title": view.title ?: @"",
                    @"referer": url.absoluteString, @"isMainFrame": @YES, @"autoPlay": @1,
                    @"videoEnable": @YES, @"video": @YES, @"cues": @[]
                } mutableCopy];
                view.scriptMessage(@"VideoHandler", [message copy], url, view.documentOrigin, YES);
                message[@"msgId"] = @"play";
                message[@"autoPlay"] = @0;
                if (!view.scriptMessage) return NO;
                view.scriptMessage(@"VideoHandler", [message copy], url, view.documentOrigin, YES);
                return YES;
            };
        }
        [_media handleRequest:&request];
    }
    if (_restoreY) {
        if (_page.active || link.timestamp > _restoreDeadline) {
            _restoreY = 0;
        } else {
            yozora_core_scroll(_core, _restoreY - yozora_core_scroll_y(_core));
            if (yozora_core_scroll_y(_core) == _restoreY) _restoreY = 0;
        }
    }
    [_page advanceFlingAtTime:link.timestamp];
    yozora_scene *scene = yozora_core_take_scene(_core);
    if (scene) {
        [_page showScene:scene];
        if (_waitingForPaint && !_pending) [self clearSwipe];
        yozora_scene_release(scene);
    } else [_page syncScrollOffset];
    [_media updateLayers];
    if (!_popup && !_picker) {
        [_page updateInput];
        [_page updateSelection];
        _picker = [LSPagePicker takeRequestFrom:_core inView:self];
    }
}

- (void)openAppLink:(NSURL *)url {
    UIApplication *app = UIApplication.sharedApplication;
    if (!self.window || app.applicationState != UIApplicationStateActive || !url.scheme.length) return;
    for (NSDictionary *entry in [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleURLTypes"]) {
        for (NSString *scheme in entry[@"CFBundleURLSchemes"]) {
            if ([scheme caseInsensitiveCompare:url.scheme] != NSOrderedSame) continue;
            // The host owns this scheme. Deliver the original URL only to that
            // app and let its existing handler validate the sign-in state.
            id<UIApplicationDelegate> delegate = app.delegate;
            if ([delegate respondsToSelector:@selector(application:openURL:options:)])
                [delegate application:app openURL:url options:@{}];
            else if ([delegate respondsToSelector:@selector(application:openURL:sourceApplication:annotation:)])
                [delegate application:app openURL:url sourceApplication:nil annotation:nil];
            else if ([delegate respondsToSelector:@selector(application:handleOpenURL:)])
                [delegate application:app handleOpenURL:url];
            return;
        }
    }
    UIResponder *parent = self;
    while (parent && ![parent isKindOfClass:UIViewController.class]) parent = parent.nextResponder;
    UIViewController *controller = (UIViewController *)parent;
    if (!controller || controller.presentedViewController) return;
    NSString *title = [NSString stringWithFormat:@"打开 %@ 链接？", url.scheme];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:nil
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"打开" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [app openURL:url];
    }]];
    [controller presentViewController:alert animated:YES completion:nil];
}

- (void)receiveEvent:(LSNavigationEvent)event generation:(uint64_t)generation URL:(NSURL *)url
              origin:(NSURL *)origin pageError:(yozora_page_error)error {
    if (generation != _generation) return;
    if (_linkStarted && event == LSHostStart) {
        _linkStarted = NO;
        event = LSPageStart;
    }
    if (event == LSAppLink) {
        [self openAppLink:url];
        return;
    }
    NSError *failure = nil;
    if (event == LSFailure || event == LSCancel) {
        NSInteger code = event == LSCancel ? NSURLErrorCancelled : NetworkError(error);
        failure = [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:nil];
    }
    if (event == LSHostStart || event == LSPageStart) {
        if (!_outgoing && !_restoring) [self rememberCurrentPage];
        _pending = YES;
    }
    if (event == LSCommit) {
        _documentOrigin = origin;
        _outgoing = nil;
        TrimHistory(nil, HistoryCapacity());
        _restoreY = (_restoring || !self.hostHistory.currentItem) ? 0 : [objc_getAssociatedObject(self.hostHistory.currentItem, &positionKey) intValue];
        _restoreDeadline = CACurrentMediaTime() + 5;
        _restoring = NO;
    }
    if (failure) {
        [self rollbackPage];
        generation = _generation;
        url = nil;
    }
    if (failure || event == LSFinish) _pending = NO;
    // A successful VM start alone does not exercise generated page code.
    if (event == LSFinish && jitStartupMarker) {
        [NSFileManager.defaultManager removeItemAtURL:jitStartupMarker error:nil];
        jitStartupMarker = nil;
    }
    _callbackURL = url;
    if (self.stateChanged) self.stateChanged(self);
    if (generation != _generation) return;
    if (self.navigationEvent) self.navigationEvent(event, failure);
    // The core publishes its UI snapshot on the next tick. A script scheduled
    // in didFinish can complete sooner, while the old redirect URL is visible.
    if (event != LSFinish) _callbackURL = nil;
}

- (void)receiveMessage:(id)body handler:(NSUInteger)index generation:(uint64_t)generation
                address:(NSURL *)address origin:(NSURL *)origin mainFrame:(BOOL)mainFrame {
    if (generation == _generation && index < self.handlerNames.count && self.scriptMessage)
        self.scriptMessage(self.handlerNames[index], body, address, origin, mainFrame);
}

- (void)activate:(LSStoredPage *)page {
    _target.view = nil;
    [_media shutDown];
    _media = nil;
    _target = page.target;
    _target.view = self;
    _generation = page.generation;
    _core = page.core;
    page.core = NULL;
    _page.core = _core;
    [self pageViewDidChangeRasterFactor:_page];
    _callbackURL = nil;
    _restoreY = 0;
    if (self.window) yozora_core_set_suspended(_core, 0);
}

- (BOOL)switchToPage:(LSStoredPage *)destination offset:(int)offset {
    WKBackForwardListItem *item = self.hostHistory.currentItem;
    if (!item || self.hidden || _pending || _outgoing || _popup || _picker) return NO;
    [self rememberCurrentPage];
    NSUInteger capacity = HistoryCapacity();
    if (!capacity && !destination) {
        [historyPages removeAllObjects];
        return NO;
    }
    BOOL suspended = yozora_core_set_suspended(_core, 1);
    if (!suspended && !destination) return NO;
    if (!destination) {
        destination = [LSStoredPage new];
        destination.core = CreateCore(_store);
        if (destination.core) {
            destination.target = [LSFrameTarget new];
            LSObserve(destination.core, NavigationChanged, (__bridge_retained void *)destination.target);
            for (void (^install)(yozora_core *) in _scripts) install(destination.core);
        }
    }
    if (!destination.core || !LSTransferHistory(_core, destination.core, offset)) {
        if (suspended && self.window) yozora_core_set_suspended(_core, 0);
        return NO;
    }
    LSStoredPage *old = [LSStoredPage new];
    old.core = _core;
    old.target = _target;
    old.generation = _generation;
    old.handlers = self.handlerNames;
    [self activate:destination];
    // Remove the resumed page before inserting its replacement. On a full
    // cache this preserves the other neighbour as well as the page just left.
    [historyPages removeObjectIdenticalTo:destination];
    if (suspended) {
        old.item = item;
        old.tab = _tab;
        [historyPages addObject:old];
        if (!offset) _outgoing = old;
    }
    TrimHistory(nil, capacity);
    _restoring = offset != 0;
    return YES;
}

// A rejected provisional navigation leaves the previous document active.
- (void)rollbackPage {
    if (!_outgoing || !LSTransferHistory(_core, _outgoing.core, 0)) return;
    LSStoredPage *failed = [LSStoredPage new];
    failed.core = _core;
    failed.target = _target;
    [historyPages removeObjectIdenticalTo:_outgoing];
    [self activate:_outgoing];
    _outgoing = nil;
}

// A link has already passed the host's policy. Keep the outgoing page
// suspended and let a new main frame follow the link and its redirects.
- (BOOL)followLink:(NSURLRequest *)request {
    if ([[self.URL.absoluteString componentsSeparatedByString:@"#"].firstObject
            isEqual:[request.URL.absoluteString componentsSeparatedByString:@"#"].firstObject]) return NO;
    if (![self switchToPage:nil offset:0]) return NO;
    NSMutableURLRequest *next = [NSMutableURLRequest requestWithURL:request.URL];
    [next setValue:[request valueForHTTPHeaderField:@"Referer"] forHTTPHeaderField:@"Referer"];
    if (![self loadRequest:next]) return NO;
    _authorizedLink = request.URL;
    _linkStarted = YES;
    return YES;
}

- (BOOL)consumeAuthorizedLink:(NSURL *)url {
    BOOL matches = [_authorizedLink isEqual:url];
    _authorizedLink = nil;
    return matches;
}

- (void)resetUserScripts {
    _scripts = [NSMutableArray array];
    LSResetUserScripts(_core);
}

- (void)addUserScript:(NSString *)source atEnd:(BOOL)atEnd mainFrameOnly:(BOOL)mainOnly {
    NSData *bytes = [source dataUsingEncoding:NSUTF8StringEncoding];
    if (!bytes.length) return;
    void (^install)(yozora_core *) = ^(yozora_core *core) {
        LSAddUserScript(core, bytes.bytes, bytes.length, atEnd, mainOnly);
    };
    [_scripts addObject:install];
    install(_core);
}

- (BOOL)acceptsGeneration:(uint64_t)generation { return _generation == generation; }

- (void)prepareLoad {
    ++_policySequence;
    _authorizedLink = nil;
    _linkStarted = NO;
    _callbackURL = nil;
    LSNextLoad(_core, _generation + 1, self.requestPolicy ? DecidePolicy : NULL,
               self.responsePolicy ? DecidePolicy : NULL, self.customUserAgent.UTF8String,
               [NSLocale.preferredLanguages.firstObject UTF8String]);
    if (self.handlerNames.count) {
        NSData *json = [NSJSONSerialization dataWithJSONObject:self.handlerNames options:0 error:nil];
        NSString *names = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
        if (names.length)
            LSSetHandlers(_core, (__bridge void *)_target, _generation + 1, names.UTF8String, MessagePosted);
        else LSRemoveHandlers(_core);
    } else LSRemoveHandlers(_core);
}

- (BOOL)loadRequest:(NSURLRequest *)request {
    if ([NSProcessInfo.processInfo.environment[@"SE_MEDIA_TRACE"] boolValue]) {
        NSString *host = request.URL.host.lowercaseString;
        NSLog(@"SEMedia: request local %d youtube %d secure %d viewport %d active %d timeout %.0f",
              [host isEqual:@"127.0.0.1"], [host hasSuffix:@".youtube.com"],
              [request.URL.scheme isEqual:@"https"], !CGRectIsEmpty(self.bounds),
              UIApplication.sharedApplication.applicationState == UIApplicationStateActive, request.timeoutInterval);
    }
    NSDictionary *headers = request.allHTTPHeaderFields;
    NSMutableData *storage = [NSMutableData dataWithLength:headers.count * sizeof(LSHeader)];
    LSHeader *fields = storage.mutableBytes;
    size_t count = 0;
    for (NSString *key in headers)
        fields[count++] = (LSHeader){ key.UTF8String, [headers[key] UTF8String] };
    NSData *body = request.HTTPBody;
    if ([request.HTTPMethod isEqual:@"GET"]) [self switchToPage:nil offset:0];
    [self closeControls];
    [_page resetZoom];
    [self prepareLoad];
    ++_generation;
    _pending = LSLoadRequest(_core, request.URL.absoluteString.UTF8String, storage.bytes, count,
                             [request.HTTPMethod isEqual:@"POST"], body.bytes, body.length, request.timeoutInterval);
    if (!_pending) [self rollbackPage];
    return _pending;
}

- (BOOL)loadHTML:(NSString *)html baseURL:(NSURL *)URL {
    NSData *data = [html dataUsingEncoding:NSUTF8StringEncoding];
    return data && [self loadData:data type:@"text/html" encoding:@"UTF-8" baseURL:URL];
}

- (BOOL)loadData:(NSData *)bytes type:(NSString *)type encoding:(NSString *)encoding baseURL:(NSURL *)URL {
    [self closeControls];
    [_page resetZoom];
    [self prepareLoad];
    ++_generation;
    _pending = LSLoadData(_core, bytes.bytes, bytes.length, type.UTF8String, encoding.UTF8String,
                          URL.absoluteString.UTF8String);
    return _pending;
}

- (NSURL *)URL {
    const char *value = yozora_core_url(_core);
    NSURL *current = value && *value ? [NSURL URLWithString:[NSString stringWithUTF8String:value]] : nil;
    if ([_callbackURL isEqual:current]) _callbackURL = nil;
    return _callbackURL ?: current;
}

- (void)evaluateScript:(NSString *)script completion:(ScriptReply)completion {
    RunScript(_core, script, NO, ^(id result, NSError *error) {
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(result, error); });
    });
}

- (NSString *)evaluateString:(NSString *)script {
    __block NSString *value;
    RunScript(_core, script, YES, ^(id result, NSError *error) { value = result; });
    return value;
}
- (NSString *)title {
    const char *value = yozora_core_title(_core);
    return value ? [NSString stringWithUTF8String:value] : nil;
}
- (BOOL)canGoBack { return yozora_core_can_go_back(_core); }
- (BOOL)canGoForward { return yozora_core_can_go_forward(_core); }
- (BOOL)loading { return _pending; }
- (double)progress { return yozora_core_progress(_core); }
- (BOOL)goToOffset:(int)offset {
    if (!offset) return [self reload];
    [self closeControls];
    WKBackForwardListItem *item = [self.hostHistory itemAtIndex:offset];
    LSStoredPage *saved = nil;
    for (LSStoredPage *page in historyPages) {
        if (item && page.tab == _tab && page.item == item) saved = page;
    }
    // Alook updates customUserAgent while moving through history. A live
    // document retains its own agent. prepareLoad applies changes on new loads.
    BOOL sameHandlers = saved.handlers == self.handlerNames || [saved.handlers isEqual:self.handlerNames];
    if ([NSProcessInfo.processInfo.environment[@"SE_HISTORY_TRACE"] boolValue])
        NSLog(@"Yozora history: entries %lu hit %d handlers %d pending %d",
              (unsigned long)historyPages.count, saved.core != NULL, sameHandlers, _pending);
    if (saved.core && !_pending && sameHandlers) {
        uint64_t sequence = ++_policySequence;
        __weak LSEngineView *weakSelf = self;
        LSPolicyReply reply = ^(BOOL allow) {
            dispatch_async(dispatch_get_main_queue(), ^{
                LSEngineView *view = weakSelf;
                if (!view || sequence != view->_policySequence) return;
                view->_pending = NO;
                if (allow && [view.hostHistory itemAtIndex:offset] == item && [view switchToPage:saved offset:offset]) {
                    view->_pending = YES;
                } else {
                    [view receiveEvent:LSCancel generation:view->_generation URL:nil origin:nil pageError:YOZORA_PAGE_ERROR_OTHER];
                }
            });
        };
        _pending = YES;
        if (self.requestPolicy) {
            LSActionDetails details = { .type = WKNavigationTypeBackForward, .sourceMainFrame = 1, .canHandle = 1 };
            self.requestPolicy([NSURLRequest requestWithURL:item.URL], details, YES, self.URL,
                               self.documentOrigin, item.URL, reply);
        } else reply(YES);
        return YES;
    }
    if (item) [self switchToPage:nil offset:0];
    [self prepareLoad];
    if (!LSGoToOffset(_core, offset)) {
        [self rollbackPage];
        return NO;
    }
    ++_generation;
    _pending = YES;
    return YES;
}
- (BOOL)goBack { return self.canGoBack && [self goToOffset:-1]; }
- (BOOL)goForward { return self.canGoForward && [self goToOffset:1]; }
- (BOOL)reload {
    [self closeControls];
    [self prepareLoad];
    ++_generation;
    _pending = yozora_core_reload(_core);
    return _pending;
}
- (void)stopLoading {
    [self closeControls];
    ++_policySequence;
    LSCancelPolicies(_core);
    _pending = NO;
    yozora_core_stop(_core);
    [self rollbackPage];
    if (self.stateChanged) self.stateChanged(self);
}
@end
