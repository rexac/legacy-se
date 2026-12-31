// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <SafariServices/SafariServices.h>
#import <dlfcn.h>
#include <errno.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>
#import "SessionCheck.h"
#import "LoginCheck.h"
#import "Loopback.h"
#import "EditingCheck.h"
#import "DocumentCheck.h"
#import "CheckResult.h"
#import "RestoreCheck.h"
#import "HTTPSCheck.h"

// A successful reservation can consume the process's only JIT slot. Run this
// check in the UIKit-only launch, independently of any engine measurement.
static int jitProbeError;

static int CheckJITReservation(void) {
    size_t size = (size_t)getpagesize();
    void *page = mmap(NULL, size, PROT_READ | PROT_WRITE | PROT_EXEC,
                      MAP_ANON | MAP_PRIVATE | MAP_JIT, -1, 0);
    if (page == MAP_FAILED) return errno;
    if (munmap(page, size)) return errno;
    return 0;
}

@protocol SEExecutionMode
+ (BOOL)prepareJavaScriptBeforeUIApplication;
- (NSString *)javaScriptExecutionMode;
@end

@interface Browser : UIViewController <UIApplicationDelegate, WKNavigationDelegate, UIWebViewDelegate,
                                       WKScriptMessageHandler, SFSafariViewControllerDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation Browser {
    UISegmentedControl *_api;
    UILabel *_status;
    UIButton *_test;
    UIView *_page;
    NSUInteger _document;
    WKUserContentController *_messages;
    BOOL _mainReceived;
    BOOL _frameReceived;
    BOOL _wrongOrigin;
    SELoopback *_safariFixture;
    __weak SFSafariViewController *_safari;
    BOOL _safariLoaded;
    NSInteger _previousMode;
    BOOL _editingCheck;
    UILabel *_launchLabel;
    NSTimeInterval _launchTime;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                           inDomains:NSUserDomainMask].firstObject;
    NSURL *sample = [documents URLByAppendingPathComponent:@"Browser.txt"];
    if (sample) [@"Browser" writeToURL:sample atomically:YES encoding:NSUTF8StringEncoding error:nil];
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = self;
    [self.window makeKeyAndVisible];
    if (_launchLabel) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            [self startWhenActive];
        });
    }
    return YES;
}

- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url options:(NSDictionary *)options {
    if (_safariFixture) {
        NSString *expected = [@"legacy-se-test://signin/return?state=" stringByAppendingString:_safariFixture.state];
        if (!_safariFixture.cookieReturned || ![url.absoluteString isEqual:expected]) return NO;
        _safariFixture = nil;
        _api.selectedSegmentIndex = _previousMode;
        _status.text = _safariLoaded ? @"Safari return OK · Load OK" : @"Safari return OK · Check load";
        [_safari dismissViewControllerAnimated:YES completion:nil];
        _safari = nil;
        return YES;
    }
    if (![_page isKindOfClass:LoginCheck.class] || ![(LoginCheck *)_page receiveURL:url]) return NO;
    if (NSProcessInfo.processInfo.environment[@"SE_LOGIN"]) {
        if (_api.selectedSegmentIndex == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_api.selectedSegmentIndex = 1;
                SEReport(@"ui-login", @"running");
                [self showLogin:NO];
            });
        } else {
            SEReport(@"login", @"passed");
        }
    }
    return YES;
}

- (void)safariViewController:(SFSafariViewController *)controller didCompleteInitialLoad:(BOOL)success {
    if (controller != _safari) return;
    _safariLoaded = success;
    if (NSProcessInfo.processInfo.environment[@"SE_SAFARI"]) [self checkSafari:60];
}

- (void)checkSafari:(NSUInteger)remaining {
    if (!_safari || !_safariFixture) return;
    NSString *engine = _safariFixture.reportedEngine;
    if (_safariLoaded && !engine && remaining) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [self checkSafari:remaining - 1];
        });
        return;
    }
    BOOL valid = _safariLoaded && _safariFixture.cookieReturned && engine && _safari.presentingViewController;
    NSString *stage = valid ? [@"safari-" stringByAppendingString:engine] : @"safari";
    _status.text = stage;
    _safariFixture = nil;
    [_safari dismissViewControllerAnimated:YES completion:^{
        SEReport(stage, valid && !self.presentedViewController ? @"passed" : @"failed");
    }];
    _safari = nil;
}

- (void)safariViewControllerDidFinish:(SFSafariViewController *)controller {
    if (controller != _safari) return;
    _api.selectedSegmentIndex = _previousMode;
    _status.text = _safariLoaded && _safariFixture.cookieReturned ? @"Safari closed · Load OK" : @"Check Safari load";
    _safariFixture = nil;
    _safari = nil;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.whiteColor;
    if (NSProcessInfo.processInfo.environment[@"SE_REPORT"]) {
        _launchTime = NSDate.timeIntervalSinceReferenceDate;
        _launchLabel = [[UILabel alloc] initWithFrame:self.view.bounds];
        _launchLabel.textAlignment = NSTextAlignmentCenter;
        _launchLabel.text = @"SE Browser · UIKit";
        [self.view addSubview:_launchLabel];
        SEReport(@"window", @"running");
        return;
    }
    [self startPage];
}

- (void)applicationDidBecomeActive:(UIApplication *)application {
    [self startWhenActive];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self startWhenActive];
}

- (void)startWhenActive {
    if (!_launchLabel) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_launchLabel) return;
        if (NSDate.timeIntervalSinceReferenceDate - self->_launchTime > 20) {
            self->_launchLabel = nil;
            SEReport(@"inactive", @"failed");
            return;
        }
        UIApplicationState state = UIApplication.sharedApplication.applicationState;
        if (state != UIApplicationStateActive) {
            SEReport(state == UIApplicationStateBackground ? @"background" : @"inactive", @"running");
            return;
        }
        if (!self.view.window.isKeyWindow) {
            SEReport(@"no-key-window", @"running");
            return;
        }
        UILabel *label = self->_launchLabel;
        self->_launchLabel = nil;
        if (!CGSizeEqualToSize(self.view.bounds.size, CGSizeMake(320, 568))) {
            SEReport(@"window", @"failed");
            return;
        }
        if ([NSProcessInfo.processInfo.environment[@"SE_NATIVE"] isEqual:@"UIKit"]) {
            if (NSProcessInfo.processInfo.environment[@"SE_JIT_PROBE"]) {
                if (jitProbeError)
                    SEReport([NSString stringWithFormat:@"jit-errno-%d", jitProbeError], @"failed");
                else
                    SEReport(@"jit-reserved", @"passed");
                return;
            }
            SEReport(@"native", @"passed");
            return;
        }
        [label removeFromSuperview];
        SEReport(@"active", @"running");
        [self startPage];
    });
}

- (void)startPage {
    NSDictionary *environment = NSProcessInfo.processInfo.environment;
    if (environment[@"SE_HTTPS"] && environment[@"SE_REPORT"]) {
        HTTPSCheck *check = [[HTTPSCheck alloc] initWithFrame:self.view.bounds];
        [self.view addSubview:check];
        [check start];
        return;
    }
    if (environment[@"SE_ALOOK"] && environment[@"SE_REPORT"]) {
        // Open a per-run loopback URL through the installed browser's registered scheme.
        NSString *run = environment[@"SE_REPORT"];
        if (![[NSUUID alloc] initWithUUIDString:run]) return;
        NSString *prefix = [environment[@"SE_ALOOK"] isEqual:@"host"] ?
            @"alook://127.0.0.1:18735/" : @"alook://http://127.0.0.1:18735/";
        NSURL *url = [NSURL URLWithString:[prefix stringByAppendingString:run]];
        SEReport(@"alook", @"running");
        if (!url || ![UIApplication.sharedApplication openURL:url]) SEReport(@"alook", @"failed");
        return;
    }
    if ([environment[@"SE_RESTORE"] isEqual:@"1"] || [environment[@"SE_RESTORE"] isEqual:@"cycle"]) {
        RestoreCheck *check = [[RestoreCheck alloc] initWithFrame:self.view.bounds];
        [self.view addSubview:check];
        [check startWithSwitch:[environment[@"SE_RESTORE"] isEqual:@"cycle"]];
        return;
    }
    NSString *documents = environment[@"SE_DOCUMENTS"];
    if ([documents isEqual:@"WK"] || [documents isEqual:@"UI"]) {
        DocumentCheck *check = [[DocumentCheck alloc] initWithFrame:self.view.bounds];
        [self.view addSubview:check];
        [check startWithWK:[documents isEqual:@"WK"]];
        return;
    }
    _api = [[UISegmentedControl alloc] initWithItems:@[@"WK", @"UI", @"Private", @"HTTPS", @"Safari"]];
    _api.frame = CGRectMake(6, 28, self.view.bounds.size.width - 12, 32);
    _api.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    NSString *editing = environment[@"SE_EDITING"];
    NSString *post = environment[@"SE_POST"];
    _editingCheck = [editing isEqual:@"WK"] || [editing isEqual:@"UI"];
    _api.selectedSegmentIndex = [editing isEqual:@"UI"] || [post isEqual:@"UI"] ||
        [environment[@"SE_PAGE"] isEqual:@"UI"] ? 1 : 0;
    [_api addTarget:self action:@selector(loadPage) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:_api];
    _status = [[UILabel alloc] initWithFrame:CGRectMake(10, 64, self.view.bounds.size.width - 86, 32)];
    _status.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _status.adjustsFontSizeToFitWidth = YES;
    [self.view addSubview:_status];
    _test = [UIButton buttonWithType:UIButtonTypeSystem];
    _test.frame = CGRectMake(self.view.bounds.size.width - 76, 60, 74, 40);
    _test.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [_test addTarget:self action:@selector(runTest) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_test];
    if (environment[@"SE_SAFARI"]) {
        SEReport(@"safari", @"running");
        _api.selectedSegmentIndex = 4;
        [self loadPage];
    } else if ([environment[@"SE_LOGIN"] isEqual:@"WK"]) {
        SEReport(@"bridge", @"running");
        WKWebView *wk = [[WKWebView alloc] initWithFrame:[self pageFrame] configuration:[WKWebViewConfiguration new]];
        _page = wk;
        [self.view addSubview:wk];
        [self loadBridge:wk];
    } else if ([environment[@"SE_STORES"] isEqual:@"WK"]) {
        _api.selectedSegmentIndex = 2;
        _previousMode = 2;
        [_test setTitle:@"Stores" forState:UIControlStateNormal];
        [self runTest];
    } else if ([post isEqual:@"WK"] || [post isEqual:@"UI"]) {
        _previousMode = _api.selectedSegmentIndex;
        [self showLogin:YES];
    } else {
        [self loadPage];
    }
}

- (CGRect)pageFrame {
    return UIEdgeInsetsInsetRect(self.view.bounds, UIEdgeInsetsMake(100, 0, 0, 0));
}

- (void)loadPage {
    NSInteger mode = _api.selectedSegmentIndex;
    if (mode == 4) {
        _safariFixture = [SELoopback new];
        if (!_safariFixture) {
            _api.selectedSegmentIndex = _previousMode;
            _status.text = @"Loopback unavailable";
            SEReport(@"loopback", @"failed");
            return;
        }
        SFSafariViewController *safari = [[SFSafariViewController alloc] initWithURL:_safariFixture.start];
        _safari = safari;
        _safariLoaded = NO;
        safari.delegate = self;
        [self presentViewController:safari animated:!NSProcessInfo.processInfo.environment[@"SE_SAFARI"] completion:nil];
        return;
    }
    _previousMode = mode;
    [self removeBridge];
    NSURL *URL = [NSURL URLWithString:@"https://example.org/"];
    [_page removeFromSuperview];
    _document = 0;
    _test.hidden = mode >= 3;
    [_test setTitle:mode == 2 ? @"Stores" : @"HTML" forState:UIControlStateNormal];
    _status.text = @"Loading";
    CGRect frame = [self pageFrame];
    NSString *html = @"<meta name='viewport' content='width=device-width'>"
        "<h2 id='result'>JavaScript off</h2><button onclick='this.textContent=\"Tapped\"'>Tap</button>"
        "<p><input placeholder='Keyboard'></p>"
        "<p><select onchange='this.nextSibling.textContent=this.value'>"
        "<option>First</option><option disabled>Disabled</option><option>Second</option></select><span></span></p>"
        "<p><input type='file' onchange='readSample(this)'><span></span></p>"
        "<button id='popup'>Open popup</button><script>"
        "window.pageToken='原页';"
        "function readSample(input){"
        " var f=input.files[0]; if(!f||f.name!=='Browser.txt'||f.size!==7)return;"
        " var r=new FileReader(); r.onload=function(){if(r.result==='Browser')input.nextSibling.textContent='File OK'};"
        " r.readAsText(f);"
        "}"
        "var child,button=document.getElementById('popup');"
        "button.onclick=function(){"
        " child=window.open('about:blank','login');"
        " if(!child){button.textContent='Blocked';return;}"
        " var doc=child.document;doc.open();"
        " doc.write('<meta name=viewport content=width=device-width><button>Return</button>');doc.close();"
        " doc.querySelector('button').setAttribute('onclick',"
        "   'opener.postMessage(\"returned\",\"https://example.org\");window.close()');"
        "};"
        "window.onmessage=function(e){"
        " if(child&&e.source===child&&e.origin==='https://example.org'&&e.data==='returned')button.textContent='Popup OK';"
        "};"
        "document.getElementById('result').textContent=typeof BigInt==='function'?'BigInt available':'Legacy JS';"
        "</script>";
    if (_editingCheck) html = SEEditingHTML();
    if (mode == 1) {
        UIWebView *ui = [[UIWebView alloc] initWithFrame:frame];
        _page = ui;
        ui.delegate = self;
        [ui loadHTMLString:html baseURL:URL];
    } else {
        WKWebViewConfiguration *config = [WKWebViewConfiguration new];
        if (mode == 2) config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
        WKWebView *wk = [[WKWebView alloc] initWithFrame:frame configuration:config];
        _page = wk;
        wk.navigationDelegate = self;
        if (mode == 3) [wk loadRequest:[NSURLRequest requestWithURL:URL]];
        else [wk loadHTMLString:html baseURL:URL];
    }
    _page.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_page];
}

- (void)removeBridge {
    [_messages removeScriptMessageHandlerForName:@"frameProbe"];
    [_messages removeAllUserScripts];
    _messages = nil;
}

- (void)loadBridge:(WKWebView *)view {
    _mainReceived = _frameReceived = _wrongOrigin = NO;
    _messages = view.configuration.userContentController;
    [_messages addScriptMessageHandler:self name:@"frameProbe"];
    [_messages addUserScript:[[WKUserScript alloc] initWithSource:@"window.hostStart='ready'"
        injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO]];
    [_messages addUserScript:[[WKUserScript alloc] initWithSource:@"window.hostTop=window.hostStart==='ready'"
        injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES]];
    NSString *end = @"window.webkit.messageHandlers.frameProbe.postMessage({source:'top',"
        "values:[42,true,null],scripts:window.startOK===true && !!document.getElementById('tail')})";
    [_messages addUserScript:[[WKUserScript alloc] initWithSource:end
        injectionTime:WKUserScriptInjectionTimeAtDocumentEnd forMainFrameOnly:YES]];
    NSString *source = @"<meta name=viewport content='width=device-width'><h2>Frame messages</h2>"
        "<script>window.startOK=window.hostTop</script>"
        "<iframe sandbox='allow-scripts' srcdoc=\"<script>"
        "window.webkit.messageHandlers.frameProbe.postMessage({source:'child',host:'bridge.legacy-se.invalid',"
        "scripts:window.hostStart==='ready' && typeof window.hostTop==='undefined'})"
        "</script>\"></iframe><span id=tail></span>"
        "<script>document.write(typeof BigInt==='function'?'BigInt':'Legacy JS')</script>";
    _status.text = @"Waiting for frames";
    [view loadHTMLString:source baseURL:[NSURL URLWithString:@"https://bridge.legacy-se.invalid:8443/"]];
}

- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message {
    if (![message isKindOfClass:WKScriptMessage.class]) return;
    if (_messages != controller || message.webView != _page || ![message.name isEqualToString:@"frameProbe"]) return;
    WKSecurityOrigin *origin = message.frameInfo.securityOrigin;
    BOOL trusted = [origin.protocol isEqualToString:@"https"] &&
                   [origin.host isEqualToString:@"bridge.legacy-se.invalid"] && origin.port == 8443;
    NSDictionary *body = [message.body isKindOfClass:NSDictionary.class] ? message.body : nil;
    if (![body[@"scripts"] isEqual:@YES]) _wrongOrigin = YES;
    else if (message.frameInfo.isMainFrame && trusted && [body[@"source"] isEqual:@"top"] &&
        [body[@"values"] isEqual:@[@42, @YES, NSNull.null]]) _mainReceived = YES;
    else if (!message.frameInfo.isMainFrame && origin && !origin.host.length &&
             [body[@"source"] isEqual:@"child"] && [body[@"host"] isEqual:@"bridge.legacy-se.invalid"]) _frameReceived = YES;
    else _wrongOrigin = YES;
    if (_wrongOrigin) _status.text = @"Wrong frame or origin";
    else if (_mainReceived && _frameReceived) _status.text = @"Frame origins OK";
    if (!NSProcessInfo.processInfo.environment[@"SE_LOGIN"]) return;
    if (_wrongOrigin) {
        SEReport(@"bridge", @"failed");
    } else if (_mainReceived && _frameReceived) {
        [self removeBridge];
        dispatch_async(dispatch_get_main_queue(), ^{
            SEReport(@"wk-login", @"running");
            [self showLogin:NO];
        });
    }
}

- (void)showLogin:(BOOL)submit {
    BOOL wk = _api.selectedSegmentIndex == 0;
    LoginCheck *login = [[LoginCheck alloc] initWithFrame:[self pageFrame]];
    [_page removeFromSuperview];
    _page = login;
    [self.view addSubview:login];
    _status.text = wk ? @"WK sign-in" : @"UI sign-in";
    [_test setTitle:submit ? @"Reset" : @"POST" forState:UIControlStateNormal];
    [login startWithWK:wk submit:submit];
}

- (void)runTest {
    if ([_page isKindOfClass:LoginCheck.class]) {
        if ([_test.currentTitle isEqual:@"POST"]) [self showLogin:YES];
        else [self loadPage];
        return;
    }
    if (_api.selectedSegmentIndex == 2) {
        SessionCheck *check = [[SessionCheck alloc] initWithFrame:[self pageFrame]];
        [_page removeFromSuperview];
        _page = check;
        [self.view addSubview:check];
        _status.text = @"Checking stores";
        __weak SessionCheck *current = check;
        [check start:^(BOOL passed) {
            if (current == self->_page) self->_status.text = passed ? @"Stores isolated" : @"Store check failed";
        }];
        return;
    }
    BOOL wk = [_page isKindOfClass:WKWebView.class];
    WKWebView *web = (WKWebView *)_page;
    UIWebView *ui = (UIWebView *)_page;
    [self removeBridge];
    _status.text = @"Loading";
    NSArray *choices = wk ? @[@"HTML", @"Data", @"File", @"Bridge", @"HTML", @"Login"] :
                            @[@"HTML", @"Data", @"File", @"Login"];
    _document = _document % choices.count + 1;
    [_test setTitle:choices[_document % choices.count] forState:UIControlStateNormal];
    if (_document == choices.count) {
        [self showLogin:NO];
        return;
    }
    if (_document == 4) {
        [self loadBridge:web];
        return;
    }
    if (_document == 3) {
        NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                               inDomains:NSUserDomainMask].firstObject;
        NSURL *file = [documents URLByAppendingPathComponent:@"Browser.txt"];
        if (wk) [web loadFileURL:file allowingReadAccessToURL:file];
        else [ui loadRequest:[NSURLRequest requestWithURL:file]];
        return;
    }
    NSString *source = @"<meta name=viewport content='width=device-width'><h2 id='local'></h2>"
        "<script>window.pageToken=typeof window.hostStart==='undefined'?'原页':'stale';document.getElementById('local').textContent="
        "location.href+' · '+(typeof BigInt==='function'?'BigInt':'Legacy JS');</script>";
    if (_document == 1 || _document == 5) {
        if (wk) [web loadHTMLString:source baseURL:nil];
        else [ui loadHTMLString:source baseURL:nil];
    } else {
        NSData *data = [source dataUsingEncoding:NSUTF8StringEncoding];
        if (wk) [web loadData:data MIMEType:@"text/html" characterEncodingName:@"UTF-8" baseURL:nil];
        else [ui loadData:data MIMEType:@"text/html" textEncodingName:@"UTF-8" baseURL:nil];
    }
}

- (void)finished:(UIView *)host {
    if (host != _page || _messages) return;
    NSString *engine = @"System";
    for (UIView *child in host.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"LSEngineView")]) engine = @"Yozora";
    }
    NSString *loaded = [engine stringByAppendingString:@" · loaded"];
    _status.text = loaded;
    if (_editingCheck) {
        _editingCheck = NO;
        SEReport(@"loaded", @"running");
        SECheckEditing(host, _status);
        return;
    }
    if (_api.selectedSegmentIndex >= 3 || _document == 3) return;
    void (^report)(BOOL) = ^(BOOL ok) {
        if (host != self->_page) return;
        self->_status.text = [loaded stringByAppendingString:ok ? @" · JS OK" : @" · JS failed"];
        if (NSProcessInfo.processInfo.environment[@"SE_PAGE"]) {
            SEReadPage(host, @"document.getElementById('result').textContent", ^(NSString *value) {
                NSString *expected = [engine isEqual:@"Yozora"] ? @"BigInt available" : @"Legacy JS";
                BOOL valid = ok && [value isEqual:expected];
                NSString *mode = NSProcessInfo.processInfo.environment[@"SE_JIT"];
                if (!mode || !valid) {
                    SEReport(engine, valid ? @"passed" : @"failed");
                    return;
                }
                NSString *exercise = @"(function(){"
                    "var style=document.createElement('style');"
                    "style.textContent='section[data-jit-check] > span:first-child + strong.probe { color: rgb(12, 34, 56); }';"
                    "document.head.appendChild(style);"
                    "var probe=document.createElement('section');"
                    "probe.setAttribute('data-jit-check','');"
                    "probe.innerHTML='<span></span><strong class=probe>CSS</strong>';"
                    "document.body.appendChild(probe);"
                    "var color=getComputedStyle(probe.lastElementChild).color;"
                    "function add(a,b){return a+b}var n=0;"
                    "for(var i=0;i<50000;i++)n=add(n,i);return String(n)+':'+color.replace(/\\s/g,'')})()";
                SEReadPage(host, exercise, ^(NSString *result) {
                    NSString *actual = nil;
                    for (UIView *child in host.subviews) {
                        if ([child respondsToSelector:@selector(javaScriptExecutionMode)])
                            actual = [(id<SEExecutionMode>)child javaScriptExecutionMode];
                    }
                    BOOL matched = [actual isEqual:mode] && [result isEqual:@"1249975000:rgb(12,34,56)"];
                    SEReport(actual ?: @"runtime", matched ? @"passed" : @"failed");
                });
            });
        }
    };
    if ([host isKindOfClass:UIWebView.class]) {
        NSString *value = [(UIWebView *)host stringByEvaluatingJavaScriptFromString:@"window.pageToken + (6 * 7)"];
        report([value isEqualToString:@"原页42"]);
        return;
    }
    WKWebView *wk = (WKWebView *)host;
    [wk evaluateJavaScript:@"[window.pageToken, 6 * 7, true, null]" completionHandler:^(id result, NSError *error) {
        if (error || !NSThread.isMainThread || ![result isEqual:@[@"原页", @42, @YES, NSNull.null]]) {
            report(NO);
            return;
        }
        [wk evaluateJavaScript:@"throw new Error('fixture')" completionHandler:^(id unused, NSError *failure) {
            report(!unused && [failure.domain isEqualToString:WKErrorDomain] &&
                   failure.code == WKErrorJavaScriptExceptionOccurred);
        }];
    }];
}
- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation { [self finished:view]; }
- (void)webViewDidFinishLoad:(UIWebView *)view { [self finished:view]; }
- (void)webView:(WKWebView *)view didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (_page == view) _status.text = @"WK load failed";
}
- (void)webView:(UIWebView *)view didFailLoadWithError:(NSError *)error {
    if (_page == view) _status.text = @"UI load failed";
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        if (getenv("SE_NATIVE") && getenv("SE_JIT_PROBE")) jitProbeError = CheckJITReservation();
        if (NSProcessInfo.processInfo.environment[@"SE_EARLY_JIT"]) {
            const char *engine = "/Library/Application Support/LegacySE/Yozora/LegacyEngine.dylib";
            if (!dlopen(engine, RTLD_NOW | RTLD_LOCAL)) return 1;
            Class page = NSClassFromString(@"LSEngineView");
            if (![page respondsToSelector:@selector(prepareJavaScriptBeforeUIApplication)] ||
                ![(Class<SEExecutionMode>)page prepareJavaScriptBeforeUIApplication]) return 1;
        }
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(Browser.class));
    }
}
