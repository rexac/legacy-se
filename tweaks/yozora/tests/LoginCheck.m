// SPDX-License-Identifier: GPL-3.0-only
#import "LoginCheck.h"
#import <WebKit/WebKit.h>
#import "Loopback.h"

@interface LoginCheck () <WKNavigationDelegate, UIWebViewDelegate>
@end

@implementation LoginCheck {
    SELoopback *_fixture;
    UILabel *_report;
    WKNavigation *_navigation;
    UIView *_host;
    NSMutableArray<NSString *> *_events;
    BOOL _ready;
}

- (void)startWithWK:(BOOL)wk {
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _report = [[UILabel alloc] initWithFrame:CGRectMake(10, 0, self.bounds.size.width - 20, 84)];
    _report.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _report.numberOfLines = 0;
    _report.font = [UIFont systemFontOfSize:15];
    [self addSubview:_report];
    _events = [NSMutableArray array];
    _fixture = [SELoopback new];
    if (!_fixture) {
        _report.text = @"Loopback unavailable";
        return;
    }
    _report.text = @"Opening sign-in page";
    CGRect frame = UIEdgeInsetsInsetRect(self.bounds, UIEdgeInsetsMake(84, 0, 0, 0));
    NSURLRequest *request = [NSURLRequest requestWithURL:_fixture.start];
    if (wk) {
        WKWebView *view = [[WKWebView alloc] initWithFrame:frame configuration:[WKWebViewConfiguration new]];
        _host = view;
        view.navigationDelegate = self;
        _navigation = [view loadRequest:request];
    } else {
        UIWebView *view = [[UIWebView alloc] initWithFrame:frame];
        _host = view;
        view.delegate = self;
        [view loadRequest:request];
    }
    _host.autoresizingMask = self.autoresizingMask;
    [self addSubview:_host];
}

- (void)record:(NSString *)event navigation:(WKNavigation *)navigation {
    if (navigation && navigation != _navigation) event = @"wrong navigation";
    [_events addObject:event];
    _report.text = [_events componentsJoinedByString:@" → "];
}

- (void)complete:(NSURL *)url title:(NSString *)title {
    BOOL wk = [_host isKindOfClass:WKWebView.class];
    NSArray *expected = wk ? @[@"start", @"302", @"commit", @"finish"] : @[@"start", @"finish"];
    _ready = [_events isEqual:expected] && [url isEqual:_fixture.destination] && [title isEqual:@"Cookie OK"];
    NSString *engine = @"System";
    for (UIView *child in _host.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"LSEngineView")]) engine = @"Yozora";
    }
    _report.text = [NSString stringWithFormat:@"%@ · %@\n%@", engine, _ready ? @"Cookie OK" : @"Check failed",
                    [_events componentsJoinedByString:@" → "]];
}

- (BOOL)receiveURL:(NSURL *)url {
    if (!_ready || !_fixture) return NO;
    NSString *expected = [@"legacy-se-test://signin/return?state=" stringByAppendingString:_fixture.state];
    if (![url.absoluteString isEqual:expected]) return NO;
    _fixture = nil;
    _report.text = [_report.text stringByAppendingString:@"\nApp return OK"];
    return YES;
}

- (void)webView:(WKWebView *)view didStartProvisionalNavigation:(WKNavigation *)navigation {
    [self record:@"start" navigation:navigation];
}
- (void)webView:(WKWebView *)view didReceiveServerRedirectForProvisionalNavigation:(WKNavigation *)navigation {
    [self record:[view.URL isEqual:_fixture.destination] ? @"302" : @"wrong redirect" navigation:navigation];
}
- (void)webView:(WKWebView *)view didCommitNavigation:(WKNavigation *)navigation {
    [self record:@"commit" navigation:navigation];
}
- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation {
    [self record:@"finish" navigation:navigation];
    NSURL *url = view.URL;
    NSString *script = @"document.title";
    [view evaluateJavaScript:script completionHandler:^(id title, NSError *error) {
        [self complete:url title:title];
    }];
}
- (void)webView:(WKWebView *)view didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self record:[NSString stringWithFormat:@"failure %ld", (long)error.code] navigation:navigation];
}
- (void)webViewDidStartLoad:(UIWebView *)view { [self record:@"start" navigation:nil]; }
- (void)webViewDidFinishLoad:(UIWebView *)view {
    [self record:@"finish" navigation:nil];
    NSString *script = @"document.title";
    [self complete:view.request.URL title:[view stringByEvaluatingJavaScriptFromString:script]];
}
- (void)webView:(UIWebView *)view didFailLoadWithError:(NSError *)error {
    [self record:[NSString stringWithFormat:@"failure %ld", (long)error.code] navigation:nil];
}
@end
