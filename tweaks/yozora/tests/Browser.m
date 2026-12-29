// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <SafariServices/SafariServices.h>
#import "SessionCheck.h"

@interface Browser : UIViewController <UIApplicationDelegate, WKNavigationDelegate, UIWebViewDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation Browser {
    UISegmentedControl *_api;
    UILabel *_status;
    UIButton *_test;
    UIView *_page;
    NSUInteger _document;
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

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.whiteColor;
    _api = [[UISegmentedControl alloc] initWithItems:@[@"WK", @"UI", @"Private", @"HTTPS", @"Safari"]];
    _api.frame = CGRectMake(6, 28, self.view.bounds.size.width - 12, 32);
    _api.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _api.selectedSegmentIndex = 0;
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
    [self loadPage];
}

- (void)loadPage {
    NSInteger mode = _api.selectedSegmentIndex;
    NSURL *URL = [NSURL URLWithString:@"https://example.org/"];
    if (mode == 4) {
        SFSafariViewController *safari = [[SFSafariViewController alloc] initWithURL:URL];
        [self presentViewController:safari animated:YES completion:nil];
        return;
    }
    [_page removeFromSuperview];
    _document = 0;
    _test.hidden = mode >= 3;
    [_test setTitle:mode == 2 ? @"Stores" : @"HTML" forState:UIControlStateNormal];
    _status.text = @"Loading";
    CGRect frame = UIEdgeInsetsInsetRect(self.view.bounds, UIEdgeInsetsMake(100, 0, 0, 0));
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

- (void)runTest {
    if (_api.selectedSegmentIndex == 2) {
        SessionCheck *check = [[SessionCheck alloc] initWithFrame:_page.frame];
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
    _status.text = @"Loading";
    _document = _document % 3 + 1;
    [_test setTitle:@[@"HTML", @"Data", @"File"][_document % 3] forState:UIControlStateNormal];
    if (_document == 3) {
        NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                               inDomains:NSUserDomainMask].firstObject;
        NSURL *file = [documents URLByAppendingPathComponent:@"Browser.txt"];
        if (wk) [web loadFileURL:file allowingReadAccessToURL:file];
        else [ui loadRequest:[NSURLRequest requestWithURL:file]];
        return;
    }
    NSString *source = @"<meta name=viewport content='width=device-width'><h2 id='local'></h2>"
        "<script>window.pageToken='原页';document.getElementById('local').textContent="
        "location.href+' · '+(typeof BigInt==='function'?'BigInt':'Legacy JS');</script>";
    if (_document == 1) {
        if (wk) [web loadHTMLString:source baseURL:nil];
        else [ui loadHTMLString:source baseURL:nil];
    } else {
        NSData *data = [source dataUsingEncoding:NSUTF8StringEncoding];
        if (wk) [web loadData:data MIMEType:@"text/html" characterEncodingName:@"UTF-8" baseURL:nil];
        else [ui loadData:data MIMEType:@"text/html" textEncodingName:@"UTF-8" baseURL:nil];
    }
}

- (void)finished:(UIView *)host {
    if (host != _page) return;
    NSString *engine = @"System";
    for (UIView *child in host.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"LSEngineView")]) engine = @"Yozora";
    }
    NSString *loaded = [engine stringByAppendingString:@" · loaded"];
    _status.text = loaded;
    if (_api.selectedSegmentIndex >= 3 || _document == 3) return;
    void (^report)(BOOL) = ^(BOOL ok) {
        if (host == self->_page)
            self->_status.text = [loaded stringByAppendingString:ok ? @" · JS OK" : @" · JS failed"];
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
