// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <SafariServices/SafariServices.h>

@interface Browser : UIViewController <UIApplicationDelegate, WKNavigationDelegate, UIWebViewDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation Browser {
    UISegmentedControl *_api;
    UILabel *_status;
    UIView *_page;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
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
    _status = [[UILabel alloc] initWithFrame:CGRectMake(10, 64, self.view.bounds.size.width - 20, 32)];
    _status.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:_status];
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
    _status.text = @"Loading";
    CGRect frame = UIEdgeInsetsInsetRect(self.view.bounds, UIEdgeInsetsMake(100, 0, 0, 0));
    NSString *html = @"<meta name='viewport' content='width=device-width'>"
        "<h2 id='result'>JavaScript off</h2><button onclick='this.textContent=\"Tapped\"'>Tap</button>"
        "<p><input placeholder='Keyboard'></p><script>"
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

- (void)finished:(UIView *)host {
    if (host != _page) return;
    _status.text = @"System · loaded";
    for (UIView *child in host.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"LSEngineView")]) _status.text = @"Yozora · loaded";
    }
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
