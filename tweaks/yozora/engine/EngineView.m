// SPDX-License-Identifier: GPL-3.0-only
#import "EngineView.h"
#import "PagePicker.h"
#import "PageScript.h"
#import "YZPageView.h"
#import <QuartzCore/QuartzCore.h>
#import <WebKit/WKError.h>
#include "webgl/yozora_gl.h"

static NSString *const Resources = @"/Library/Application Support/LegacySE/Yozora";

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
        yozora_set_jit_requested(0);
        yozora_initialize_javascript();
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

@interface LSEngineView () <YZPageViewDelegate>
- (instancetype)initWithFrame:(CGRect)frame popupCore:(yozora_core *)popupCore;
- (void)drawFrame:(CADisplayLink *)link;
@end

@interface LSFrameTarget : NSObject
@property(nonatomic, weak) LSEngineView *view;
@end
@implementation LSFrameTarget
- (void)tick:(CADisplayLink *)link { [self.view drawFrame:link]; }
@end

@implementation LSEngineView {
    yozora_core *_core;
    YZPageView *_page;
    CADisplayLink *_link;
    BOOL _pending;
    CGSize _viewport;
    LSEngineView *_popup;
    UINavigationBar *_popupBar;
    __weak LSPagePicker *_picker;
}

- (instancetype)initWithFrame:(CGRect)frame {
    return [self initWithFrame:frame popupCore:NULL];
}

- (instancetype)initWithFrame:(CGRect)frame popupCore:(yozora_core *)popupCore {
    self = [super initWithFrame:frame];
    if (!self) {
        if (popupCore) yozora_core_destroy_async(popupCore);
        return nil;
    }
    _core = popupCore;
    if (!_core) {
        if (!StartEngine()) return nil;
        char error[256];
        _core = yozora_core_create([Resources stringByAppendingPathComponent:@"fonts"].fileSystemRepresentation,
                                   [Resources stringByAppendingPathComponent:@"ca-bundle.crt"].fileSystemRepresentation,
                                   error, sizeof(error));
        if (!_core) {
            NSLog(@"LegacySE: core creation failed");
            return nil;
        }
    }
    self.clipsToBounds = YES;
    self.backgroundColor = UIColor.whiteColor;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _page = [[YZPageView alloc] initWithFrame:self.bounds];
    _page.core = _core;
    _page.delegate = self;
    [self addSubview:_page];
    LSFrameTarget *target = [LSFrameTarget new];
    target.view = self;
    _link = [CADisplayLink displayLinkWithTarget:target selector:@selector(tick:)];
    _link.paused = YES;
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    [self layoutIfNeeded];
    return self;
}

- (void)dealloc {
    [_link invalidate];
    [_picker cancel];
    _page.delegate = nil;
    _page.core = NULL;
    if (_core) yozora_core_destroy_async(_core);
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    _link.paused = !self.window;
    if (_core) yozora_core_set_suspended(_core, !self.window);
}

- (void)layoutSubviews {
    [super layoutSubviews];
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
        _popup = [[LSEngineView alloc] initWithFrame:self.bounds popupCore:child];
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
    [self updatePopup];
    [_page advanceFlingAtTime:link.timestamp];
    yozora_scene *scene = yozora_core_take_scene(_core);
    if (scene) {
        [_page showScene:scene];
        yozora_scene_release(scene);
    } else [_page syncScrollOffset];
    if (!_popup && !_picker) {
        [_page updateSelection];
        [_page updateInput];
        _picker = [LSPagePicker takeRequestFrom:_core inView:self];
    }
    yozora_load_state state = yozora_core_state(_core);
    if (state == YOZORA_LOAD_LOADING) _pending = YES;
    if (_pending && (state == YOZORA_LOAD_COMPLETE || state == YOZORA_LOAD_FAILED)) {
        _pending = NO;
        if (self.navigationFinished) self.navigationFinished(state == YOZORA_LOAD_COMPLETE);
    }
}

- (BOOL)loadURL:(NSURL *)URL {
    char error[256];
    [self closeControls];
    [_page resetZoom];
    _pending = yozora_core_load(_core, URL.absoluteString.UTF8String, error, sizeof(error));
    return _pending;
}

- (BOOL)loadHTML:(NSString *)html baseURL:(NSURL *)URL {
    NSData *data = [html dataUsingEncoding:NSUTF8StringEncoding];
    [self closeControls];
    [_page resetZoom];
    _pending = data && yozora_core_load_html(_core, data.bytes, data.length, URL.absoluteString.UTF8String);
    return _pending;
}

- (NSURL *)URL {
    const char *value = yozora_core_url(_core);
    return value && *value ? [NSURL URLWithString:[NSString stringWithUTF8String:value]] : nil;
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
- (BOOL)loading { return _pending || yozora_core_state(_core) == YOZORA_LOAD_LOADING; }
- (double)progress { return yozora_core_progress(_core); }
- (BOOL)goBack {
    [self closeControls];
    return yozora_core_back(_core);
}
- (BOOL)goForward {
    [self closeControls];
    return yozora_core_forward(_core);
}
- (BOOL)reload {
    [self closeControls];
    return yozora_core_reload(_core);
}
- (void)stopLoading {
    [self closeControls];
    _pending = NO;
    yozora_core_stop(_core);
}
@end
