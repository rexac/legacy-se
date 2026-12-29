// SPDX-License-Identifier: GPL-3.0-only
#import "DocumentCheck.h"
#import <WebKit/WebKit.h>

@interface DocumentCheck () <WKNavigationDelegate, UIWebViewDelegate>
@end

@implementation DocumentCheck {
    WKWebView *_wk;
    UIWebView *_ui;
    UILabel *_report;
    NSUInteger _step;
    BOOL _waiting;
    BOOL _failed;
}

- (void)startWithWK:(BOOL)wk {
    _report = [[UILabel alloc] initWithFrame:CGRectMake(12, 28, self.bounds.size.width - 24, 230)];
    _report.numberOfLines = 0;
    _report.text = wk ? @"WK documents" : @"UI documents";
    [self addSubview:_report];
    CGRect frame = UIEdgeInsetsInsetRect(self.bounds, UIEdgeInsetsMake(260, 0, 0, 0));
    if (wk) {
        _wk = [[WKWebView alloc] initWithFrame:frame configuration:[WKWebViewConfiguration new]];
        _wk.navigationDelegate = self;
        [self addSubview:_wk];
    } else {
        _ui = [[UIWebView alloc] initWithFrame:frame];
        _ui.delegate = self;
        [self addSubview:_ui];
    }
    [self next];
}

- (void)next {
    _waiting = YES;
    switch (_step) {
        case 0:
            [self load:@"<body>海岸</body>" type:@"text/html" charset:@"UTF-16LE" encoding:NSUTF16LittleEndianStringEncoding];
            break;
        case 1:
            [self load:@"<b>café €</b>" type:@"text/plain" charset:@"windows-1252" encoding:NSWindowsCP1252StringEncoding];
            break;
        case 2:
            if (_wk) [_wk reload]; else [_ui reload];
            break;
        case 3:
        case 5:
            if (_wk) [_wk goBack]; else [_ui goBack];
            break;
        case 4:
            if (_wk) [_wk goForward]; else [_ui goForward];
            break;
        case 6:
            [self load:@"<body>Branch</body>" type:@"text/html" charset:@"UTF-8" encoding:NSUTF8StringEncoding];
            break;
    }
}

- (void)load:(NSString *)text type:(NSString *)type charset:(NSString *)charset encoding:(NSStringEncoding)encoding {
    NSURL *url = [NSURL URLWithString:@"https://inline.legacy-se.invalid/page"];
    NSMutableData *data = [[text dataUsingEncoding:encoding] mutableCopy];
    if (_wk) [_wk loadData:data MIMEType:type characterEncodingName:charset baseURL:url];
    else [_ui loadData:data MIMEType:type textEncodingName:charset baseURL:url];
    // The caller can reuse its buffer as soon as loadData returns.
    [data setLength:0];
}

- (void)fail {
    if (_failed) return;
    _failed = YES;
    _waiting = NO;
    _report.text = [_report.text stringByAppendingFormat:@"\nFailed at step %lu", (unsigned long)_step + 1];
}

- (void)verify:(NSString *)value {
    if (_failed) return;
    NSString *html = @"text/html|海岸";
    NSString *plain = @"text/plain|<b>café €</b>";
    NSArray *expected = @[html, plain, plain, html, plain, html, @"text/html|Branch"];
    BOOL forward = _wk ? _wk.canGoForward : _ui.canGoForward;
    if (![value isEqual:expected[_step]] || forward != (_step == 3 || _step == 5)) {
        [self fail];
        return;
    }
    NSArray *labels = @[@"Encoding", @"Plain text", @"Reload", @"Back", @"Forward", @"Back", @"Branch"];
    _report.text = [_report.text stringByAppendingFormat:@"\n%@ OK", labels[_step]];
    if (++_step == expected.count) {
        _report.text = [_report.text stringByAppendingString:@"\nDocuments OK"];
        return;
    }
    [self next];
}

- (void)finished:(UIView *)host {
    if (!_waiting) return;
    _waiting = NO;
    BOOL attached = NO;
    for (UIView *child in host.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"LSEngineView")]) attached = YES;
    }
    if (!attached) {
        [self fail];
        return;
    }
    // Wait for the core's committed history flags to reach the host getters.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        NSString *script = @"typeof BigInt==='function' && location.href==='https://inline.legacy-se.invalid/page' && "
            "document.contentType+'|'+document.body.textContent";
        if (self->_wk) {
            [self->_wk evaluateJavaScript:script completionHandler:^(id value, NSError *error) {
                [self verify:error ? nil : value];
            }];
        } else {
            [self verify:[self->_ui stringByEvaluatingJavaScriptFromString:script]];
        }
    });
}

- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation { [self finished:view]; }
- (void)webViewDidFinishLoad:(UIWebView *)view { [self finished:view]; }
- (void)webView:(WKWebView *)view didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error { [self fail]; }
- (void)webView:(WKWebView *)view didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error { [self fail]; }
- (void)webView:(UIWebView *)view didFailLoadWithError:(NSError *)error { [self fail]; }
@end
