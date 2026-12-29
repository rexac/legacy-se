// SPDX-License-Identifier: GPL-3.0-only
#import "HTTPSCheck.h"
#import "CheckResult.h"
#import <WebKit/WebKit.h>

@interface HTTPSCheck () <WKNavigationDelegate, UIWebViewDelegate>
@end

@implementation HTTPSCheck {
    UIView *_host;
    BOOL _testingRejection;
    BOOL _finished;
}

- (void)start {
    WKWebView *wk = [[WKWebView alloc] initWithFrame:self.bounds configuration:[WKWebViewConfiguration new]];
    _host = wk;
    wk.navigationDelegate = self;
    [self addSubview:wk];
    [self load];
}

- (void)load {
    NSString *stage = _testingRejection ? @"tls-reject" : @"tls-trusted";
    SEReport(stage, @"running");
    NSString *address = _testingRejection ? @"https://127.0.0.1:18736/" : @"https://example.org/";
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:address]];
    request.timeoutInterval = 10;
    if ([_host isKindOfClass:WKWebView.class]) [(WKWebView *)_host loadRequest:request];
    else [(UIWebView *)_host loadRequest:request];
}

- (void)finish:(BOOL)passed {
    if (_finished) return;
    _finished = YES;
    SEReport(passed ? @"https" : (_testingRejection ? @"tls-reject" : @"tls-trusted"),
             passed ? @"passed" : @"failed");
}

- (void)loaded:(UIView *)host {
    if (_finished || host != _host) return;
    if (_testingRejection || !SEInputView(host)) {
        [self finish:NO];
        return;
    }
    SEReadPage(host, @"location.origin+'|'+document.title+'|'+typeof BigInt", ^(NSString *value) {
        if (![value isEqual:@"https://example.org|Example Domain|function"]) {
            [self finish:NO];
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->_finished || host != self->_host || self->_testingRejection) return;
            self->_testingRejection = YES;
            [self load];
        });
    });
}

- (void)failed:(UIView *)host error:(NSError *)error {
    if (_finished || host != _host) return;
    if (!_testingRejection || !SEInputView(host) || ![error.domain isEqual:NSURLErrorDomain] ||
        error.code != NSURLErrorSecureConnectionFailed) {
        [self finish:NO];
        return;
    }
    if ([host isKindOfClass:UIWebView.class]) {
        [self finish:YES];
        return;
    }
    [(WKWebView *)host setNavigationDelegate:nil];
    [host removeFromSuperview];
    _testingRejection = NO;
    UIWebView *ui = [[UIWebView alloc] initWithFrame:self.bounds];
    _host = ui;
    ui.delegate = self;
    [self addSubview:ui];
    dispatch_async(dispatch_get_main_queue(), ^{ [self load]; });
}

- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation { [self loaded:view]; }
- (void)webViewDidFinishLoad:(UIWebView *)view { [self loaded:view]; }
- (void)webView:(WKWebView *)view didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self failed:view error:error];
}
- (void)webView:(WKWebView *)view didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self failed:view error:error];
}
- (void)webView:(UIWebView *)view didFailLoadWithError:(NSError *)error { [self failed:view error:error]; }
@end
