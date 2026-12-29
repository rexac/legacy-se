// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <SafariServices/SafariServices.h>
#import "SessionCheck.h"
#import "LoginCheck.h"
#import "Loopback.h"
#import "EditingCheck.h"
#import "DocumentCheck.h"
#import "CheckResult.h"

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
    UILabel *_firstEngine;
    UILabel *_secondEngine;
    UILabel *_launchLabel;
    NSString *_firstRuntime;
    NSString *_secondRuntime;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                           inDomains:NSUserDomainMask].firstObject;
    NSURL *sample = [documents URLByAppendingPathComponent:@"Browser.txt"];
    if (sample) [@"Browser" writeToURL:sample atomically:YES encoding:NSUTF8StringEncoding error:nil];
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = self;
    [self.window makeKeyAndVisible];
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
    return [_page isKindOfClass:LoginCheck.class] && [(LoginCheck *)_page receiveURL:url];
}

- (void)safariViewController:(SFSafariViewController *)controller didCompleteInitialLoad:(BOOL)success {
    if (controller == _safari) _safariLoaded = success;
}

- (void)safariViewControllerDidFinish:(SFSafariViewController *)controller {
    if (controller != _safari) return;
    _api.selectedSegmentIndex = _previousMode;
    _status.text = _safariLoaded && _safariFixture.cookieReturned ? @"Safari closed · Load OK" : @"Check Safari load";
    _safariFixture = nil;
    _safari = nil;
}

// Keep both views mounted across removal. Only a host load callback updates
// the native label. The page independently reports which JS runtime ran it.
- (void)showRestoreCheck {
    CGFloat width = self.view.bounds.size.width;
    CGFloat height = (self.view.bounds.size.height - 28) / 2;
    _firstEngine = [[UILabel alloc] initWithFrame:CGRectMake(12, 28, width - 24, 40)];
    _secondEngine = [[UILabel alloc] initWithFrame:CGRectMake(12, 28 + height, width - 24, 40)];
    WKWebView *wk = [[WKWebView alloc] initWithFrame:CGRectMake(0, 68, width, height - 40)
                                      configuration:[WKWebViewConfiguration new]];
    UIWebView *ui = [[UIWebView alloc] initWithFrame:CGRectMake(0, 68 + height, width, height - 40)];
    wk.navigationDelegate = self;
    ui.delegate = self;
    for (UIView *view in @[_firstEngine, _secondEngine, wk, ui]) [self.view addSubview:view];
    NSString *source = @"<meta name=viewport content='width=device-width'><h2 id=r></h2>"
        "<script>document.getElementById('r').textContent='%@ '+(typeof BigInt==='function'?'modern':'legacy')</script>";
    [wk loadHTMLString:[NSString stringWithFormat:source, @"First"] baseURL:nil];
    [ui loadHTMLString:[NSString stringWithFormat:source, @"Second"] baseURL:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.whiteColor;
    if (NSProcessInfo.processInfo.environment[@"SE_REPORT"]) {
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
    if (!_launchLabel) return;
    UILabel *label = _launchLabel;
    _launchLabel = nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.view.window.isKeyWindow || application.applicationState != UIApplicationStateActive) {
            SEReport(@"window", @"failed");
            return;
        }
        if ([NSProcessInfo.processInfo.environment[@"SE_NATIVE"] isEqual:@"UIKit"]) {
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
    if ([environment[@"SE_RESTORE"] isEqual:@"1"]) {
        [self showRestoreCheck];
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
    if ([environment[@"SE_STORES"] isEqual:@"WK"]) {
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
            return;
        }
        SFSafariViewController *safari = [[SFSafariViewController alloc] initWithURL:_safariFixture.start];
        _safari = safari;
        _safariLoaded = NO;
        safari.delegate = self;
        [self presentViewController:safari animated:YES completion:nil];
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
    if (!_firstEngine && (host != _page || _messages)) return;
    NSString *engine = @"System";
    for (UIView *child in host.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"LSEngineView")]) engine = @"Yozora";
    }
    if (_firstEngine) {
        BOOL first = [host isKindOfClass:WKWebView.class];
        if (first) _firstEngine.text = [@"First " stringByAppendingString:engine];
        else _secondEngine.text = [@"Second " stringByAppendingString:engine];
        if (!NSProcessInfo.processInfo.environment[@"SE_REPORT"]) return;
        SEReadPage(host, @"document.getElementById('r').textContent", ^(NSString *value) {
            BOOL modern = [engine isEqual:@"Yozora"];
            NSString *expected = [NSString stringWithFormat:@"%@ %@", first ? @"First" : @"Second",
                                  modern ? @"modern" : @"legacy"];
            if (![value isEqual:expected]) {
                SEReport(@"runtime", @"failed");
                return;
            }
            if (first) self->_firstRuntime = engine;
            else self->_secondRuntime = engine;
            if ([self->_firstRuntime isEqual:self->_secondRuntime])
                SEReport(modern ? @"before" : @"after", @"passed");
        });
        return;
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
                SEReport(engine, ok && [value isEqual:expected] ? @"passed" : @"failed");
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
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(Browser.class));
    }
}
