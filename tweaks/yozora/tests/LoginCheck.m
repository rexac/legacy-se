// SPDX-License-Identifier: GPL-3.0-only
#import "LoginCheck.h"
#import "CheckResult.h"
#import <WebKit/WebKit.h>
#import "Loopback.h"

static char URLObservation;
static NSString *const MobileAgent = @"Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) "
    "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1";
static NSString *const CustomAgent = @"Mozilla/5.0 (iPhone; CPU iPhone OS 10_0_2 like Mac OS X) "
    "AppleWebKit/602.1.50 (KHTML, like Gecko) Version/13.0.1 Mobile/14A456 Safari/604.1 Zebra";

@interface WKNavigationAction (SEOriginalRequest)
- (NSURL *)_originalURL;
@end

// Exercise the return link through the page's normal WebCore tap path.
@interface SEReturnTap : UITapGestureRecognizer
@end
@implementation SEReturnTap
- (CGPoint)locationInView:(UIView *)view { return CGPointMake(52, 32); }
@end

@interface LoginCheck () <WKNavigationDelegate, UIWebViewDelegate>
@end

@interface SELoginWebView : WKWebView
@property(nonatomic) NSUInteger delegateChanges;
@end

@implementation SELoginWebView
- (void)setNavigationDelegate:(id<WKNavigationDelegate>)delegate {
    if (self.navigationDelegate != delegate) ++_delegateChanges;
    [super setNavigationDelegate:delegate];
}
@end

@implementation LoginCheck {
    SELoopback *_fixture;
    NSURLRequest *_request;
    UILabel *_report;
    WKNavigation *_navigation;
    UIView *_host;
    NSMutableArray<NSString *> *_events;
    BOOL _ready;
    WKWebView *_probe;
    BOOL _actionCancelled;
    BOOL _responseCancelled;
    BOOL _unexpectedCommit;
    BOOL _allowedRequest;
    BOOL _allowedRedirect;
    BOOL _allowedResponse;
    BOOL _observedDestination;
    BOOL _allowedReload;
    NSUInteger _reloadStage;
    NSUInteger _delegateChanges;
    WKFrameInfo *_initialTarget;
}

- (void)dealloc {
    if ([_host isKindOfClass:WKWebView.class]) {
        [_host removeObserver:self forKeyPath:@"URL" context:&URLObservation];
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                       change:(NSDictionary *)change context:(void *)context {
    if (context == &URLObservation) {
        if (object == _host && [change[NSKeyValueChangeNewKey] isEqual:_fixture.destination])
            _observedDestination = YES;
        return;
    }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (void)startWithWK:(BOOL)wk submit:(BOOL)submit {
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
        SEReport(@"loopback", @"failed");
        return;
    }
    _report.text = @"Opening sign-in page";
    CGRect frame = UIEdgeInsetsInsetRect(self.bounds, UIEdgeInsetsMake(84, 0, 0, 0));
    _request = submit ? _fixture.submission : [NSURLRequest requestWithURL:_fixture.start
        cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:23];
    if (!submit && !wk && NSProcessInfo.processInfo.environment[@"SE_LOGIN"]) {
        NSMutableURLRequest *custom = [_request mutableCopy];
        [custom setValue:@"fr-CA, fr;q=0.8" forHTTPHeaderField:@"Accept-Language"];
        _request = custom;
    }
    if (wk) {
        WKWebView *view = [[SELoginWebView alloc] initWithFrame:frame configuration:[WKWebViewConfiguration new]];
        _host = view;
        view.navigationDelegate = self;
        if (submit && NSProcessInfo.processInfo.environment[@"SE_POST"])
            view.customUserAgent = CustomAgent;
        [view addObserver:self forKeyPath:@"URL" options:NSKeyValueObservingOptionNew context:&URLObservation];
        _probe = [[WKWebView alloc] initWithFrame:frame configuration:[WKWebViewConfiguration new]];
        _probe.navigationDelegate = self;
        NSURL *url = [_fixture.start.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"reject-action"];
        [_probe loadRequest:[NSURLRequest requestWithURL:url]];
    } else {
        UIWebView *view = [[UIWebView alloc] initWithFrame:frame];
        _host = view;
        view.delegate = self;
        [view loadRequest:_request];
    }
    _host.autoresizingMask = self.autoresizingMask;
    [self addSubview:_host];
}

- (void)webView:(WKWebView *)view decidePolicyForNavigationAction:(WKNavigationAction *)action
    decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
    NSURLRequest *request = action.request;
    BOOL valid = [action isKindOfClass:WKNavigationAction.class] && action.targetFrame.isMainFrame &&
        [request.URL isEqual:request.mainDocumentURL];
    if (view == _host && _reloadStage && [request.URL isEqual:_fixture.destination]) {
        WKSecurityOrigin *origin = action.targetFrame.securityOrigin;
        WKBackForwardListItem *current = view.backForwardList.currentItem;
        _allowedReload = ((SELoginWebView *)view).delegateChanges == _delegateChanges &&
            [[request valueForHTTPHeaderField:@"Accept-Language"] isEqual:NSLocale.preferredLanguages.firstObject] &&
            [current.URL isEqual:_fixture.destination] && [current.initialURL isEqual:_request.URL] &&
            !view.backForwardList.backItem && !view.backForwardList.forwardItem &&
            action.targetFrame.isMainFrame && action.navigationType == WKNavigationTypeReload &&
            request.cachePolicy == NSURLRequestReloadIgnoringLocalCacheData &&
            (_reloadStage != 2 || ([action isKindOfClass:WKNavigationAction.class] &&
                                  [action.targetFrame.request.URL isEqual:view.URL] &&
                                  [origin.protocol isEqual:view.URL.scheme] && [origin.host isEqual:view.URL.host] &&
                                  origin.port == view.URL.port.integerValue && view.isLoading && view.estimatedProgress < 1));
        decide(_allowedReload ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
        if (!_allowedReload) SEReport(@"post", @"failed");
        return;
    }
    if (view == _host && [request.URL isEqual:_fixture.destination] && [_request.HTTPMethod isEqual:@"GET"]) {
        WKFrameInfo *target = action.targetFrame;
        WKSecurityOrigin *before = _initialTarget.securityOrigin;
        WKSecurityOrigin *after = target.securityOrigin;
        BOOL sameTarget = _initialTarget && target &&
            (_initialTarget.request.URL == target.request.URL || [_initialTarget.request.URL isEqual:target.request.URL]) &&
            (before.protocol == after.protocol || [before.protocol isEqual:after.protocol]) &&
            (before.host == after.host || [before.host isEqual:after.host]) && before.port == after.port;
        _allowedRedirect = valid && [request.HTTPMethod isEqual:@"GET"] && !_allowedRedirect &&
            sameTarget && request.timeoutInterval == _request.timeoutInterval &&
            ((SELoginWebView *)view).delegateChanges == _delegateChanges &&
            (![action respondsToSelector:@selector(_originalURL)] || [[action _originalURL] isEqual:_request.URL]) &&
            [[request valueForHTTPHeaderField:@"Accept-Language"] isEqual:NSLocale.preferredLanguages.firstObject];
        decide(_allowedRedirect ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
        return;
    }
    if (view == _probe && [request.URL.lastPathComponent isEqual:@"reject-action"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            _actionCancelled = valid;
            decide(WKNavigationActionPolicyCancel);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{
                NSURL *url = [_fixture.start.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"reject-response"];
                [view loadRequest:[NSURLRequest requestWithURL:url]];
            });
        });
        return;
    }
    if (view == _host && [request.URL isEqual:_request.URL]) {
        _initialTarget = action.targetFrame;
        _delegateChanges = ((SELoginWebView *)view).delegateChanges;
        _allowedRequest = valid && [request.HTTPMethod isEqual:_request.HTTPMethod];
        // Both target systems support allowing the URL in this browser.
        decide((WKNavigationActionPolicy)(WKNavigationActionPolicyAllow + 2));
        return;
    }
    decide(WKNavigationActionPolicyAllow);
}

- (void)webView:(WKWebView *)view decidePolicyForNavigationResponse:(WKNavigationResponse *)info
    decisionHandler:(void (^)(WKNavigationResponsePolicy))decide {
    NSHTTPURLResponse *response = (id)info.response;
    BOOL valid = info.isForMainFrame && info.canShowMIMEType && [response isKindOfClass:NSHTTPURLResponse.class]
        && response.statusCode == 200 && [response.MIMEType isEqual:@"text/html"];
    if (view == _probe) {
        dispatch_async(dispatch_get_main_queue(), ^{
            _responseCancelled = valid && [response.URL.lastPathComponent isEqual:@"reject-response"];
            decide(WKNavigationResponsePolicyCancel);
            _navigation = [(WKWebView *)_host loadRequest:_request];
        });
        return;
    }
    if ([response.URL isEqual:_fixture.destination]) _allowedResponse = valid;
    decide(WKNavigationResponsePolicyAllow);
}

- (BOOL)webView:(UIWebView *)view shouldStartLoadWithRequest:(NSURLRequest *)request
    navigationType:(UIWebViewNavigationType)type {
    if ([request.URL isEqual:_request.URL]) {
        _allowedRequest = [request.HTTPMethod isEqual:_request.HTTPMethod] &&
            (!_request.HTTPBody || [request.HTTPBody isEqualToData:_request.HTTPBody]);
    }
    return YES;
}

- (void)record:(NSString *)event navigation:(WKNavigation *)navigation {
    if (navigation && navigation != _navigation) event = @"wrong navigation";
    [_events addObject:event];
    _report.text = [_events componentsJoinedByString:@" → "];
}

- (void)finish:(NSURL *)url {
    SEReadPage(_host, @"document.title + '\\n' + navigator.userAgent", ^(NSString *value) {
        NSArray *parts = [value componentsSeparatedByString:@"\n"];
        [self complete:url title:parts.firstObject userAgent:parts.lastObject];
    });
}

- (void)complete:(NSURL *)url title:(NSString *)title userAgent:(NSString *)agent {
    if (_reloadStage) {
        [self completeReload:url title:title userAgent:agent];
        return;
    }
    BOOL wk = [_host isKindOfClass:WKWebView.class];
    NSArray *expected = wk ? @[@"start", @"302", @"commit", @"finish"] : @[@"start", @"finish"];
    BOOL policy = _allowedRequest && (!wk || (_observedDestination && _actionCancelled && _responseCancelled && _allowedResponse &&
                  !_fixture.rejectedRequestArrived && _fixture.responseRequested && !_unexpectedCommit));
    BOOL post = [_request.HTTPMethod isEqual:@"POST"];
    if (wk && !post) policy = policy && _allowedRedirect && _fixture.returnRequests == 1;
    NSString *expectedAgent = wk && post && NSProcessInfo.processInfo.environment[@"SE_POST"] ? CustomAgent : MobileAgent;
    BOOL agentOK = [agent isEqual:expectedAgent] && [_fixture.initialUserAgent isEqual:agent] &&
                   [_fixture.redirectUserAgent isEqual:agent];
    _ready = policy && [_events isEqual:expected] && [url isEqual:_fixture.destination] && [title isEqual:@"Cookie OK"] &&
             _fixture.submissions == (post ? 1 : 0);
    NSString *engine = @"System";
    for (UIView *child in _host.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"LSEngineView")]) engine = @"Yozora";
    }
    NSString *result = post ? @"POST OK" : @"Cookie OK";
    _report.text = [NSString stringWithFormat:@"%@ · %@ · %@", engine, _ready ? result : @"Check failed",
                    policy ? @"Policy OK" : @"Policy failed"];
    _report.text = [_report.text stringByAppendingFormat:@"\n%@",
                    [_events componentsJoinedByString:@" → "]];
    if (post && NSProcessInfo.processInfo.environment[@"SE_REPORT"]) {
        BOOL valid = _ready && agentOK && [engine isEqual:@"Yozora"];
        SEReadPage(_host, @"typeof BigInt", ^(NSString *value) {
            BOOL passed = valid && [value isEqual:@"function"];
            if (passed && wk) [self reloadWithAgent:nil fromOrigin:NO];
            else SEReport(@"post", passed ? @"passed" : @"failed");
        });
    } else if (!post && NSProcessInfo.processInfo.environment[@"SE_LOGIN"]) {
        NSString *stage = wk ? @"wk-return" : @"ui-return";
        NSString *language = [_request valueForHTTPHeaderField:@"Accept-Language"] ?: NSLocale.preferredLanguages.firstObject;
        BOOL languageOK = [_fixture.initialLanguage isEqual:language] && [_fixture.redirectLanguage isEqual:language];
        if (!_ready || !agentOK || !languageOK || !_fixture.cookieReturned || ![engine isEqual:@"Yozora"]) {
            SEReport(stage, @"failed");
            return;
        }
        SEReport(stage, @"running");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [self tapReturn:stage deadline:NSProcessInfo.processInfo.systemUptime + 10];
        });
    }
}

- (void)tapReturn:(NSString *)stage deadline:(NSTimeInterval)deadline {
    UIApplication *app = UIApplication.sharedApplication;
    if (!_fixture || !self.window || app.applicationState == UIApplicationStateBackground) {
        SEReport(stage, @"failed");
        return;
    }
    // An iOS storage alert can arrive after the document has committed.
    if (app.applicationState == UIApplicationStateInactive || !self.window.isKeyWindow) {
        if (NSProcessInfo.processInfo.systemUptime >= deadline) {
            SEReport(stage, @"failed");
            return;
        }
        SEReport(@"return-interrupted", @"running");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
            [self tapReturn:stage deadline:deadline];
        });
        return;
    }
    UIView *input = SEInputView(_host);
    SEReport(stage, @"running");
    if (input.window != self.window || ![input respondsToSelector:@selector(tap:)] ||
        ![app sendAction:@selector(tap:) to:input from:[SEReturnTap new] forEvent:nil])
        SEReport(stage, @"failed");
}

- (void)reloadWithAgent:(NSString *)agent fromOrigin:(BOOL)fromOrigin {
    WKWebView *view = (WKWebView *)_host;
    view.customUserAgent = agent;
    ++_reloadStage;
    _allowedReload = NO;
    [_events removeAllObjects];
    _navigation = fromOrigin ? [view reloadFromOrigin] : [view reload];
    if (!_navigation) SEReport(@"post", @"failed");
}

- (void)completeReload:(NSURL *)url title:(NSString *)title userAgent:(NSString *)agent {
    NSString *expectedAgent = _reloadStage == 1 ? MobileAgent : CustomAgent;
    BOOL passed = _allowedReload && [url isEqual:_fixture.destination] && [title isEqual:@"Cookie OK"] &&
        [_events isEqual:@[@"start", @"commit", @"finish"]] && [agent isEqual:expectedAgent] &&
        [_fixture.redirectUserAgent isEqual:expectedAgent] && _fixture.returnRequests == _reloadStage + 1 &&
        [_fixture.redirectLanguage isEqual:NSLocale.preferredLanguages.firstObject] && _fixture.submissions == 1;
    if (passed && _reloadStage == 1) [self reloadWithAgent:CustomAgent fromOrigin:YES];
    else SEReport(@"post", passed ? @"passed" : @"failed");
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
    if (view == _probe) return;
    [self record:@"start" navigation:navigation];
}
- (void)webView:(WKWebView *)view didReceiveServerRedirectForProvisionalNavigation:(WKNavigation *)navigation {
    [self record:[view.URL isEqual:_fixture.destination] ? @"302" : @"wrong redirect" navigation:navigation];
}
- (void)webView:(WKWebView *)view didCommitNavigation:(WKNavigation *)navigation {
    if (view == _probe) {
        _unexpectedCommit = YES;
        _ready = NO;
        _report.text = @"Rejected response committed";
        return;
    }
    [self record:@"commit" navigation:navigation];
}
- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation {
    if (view == _probe) return;
    [self record:@"finish" navigation:navigation];
    [self finish:view.URL];
}
- (void)webView:(WKWebView *)view didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (view == _probe) return;
    [self record:[NSString stringWithFormat:@"failure %ld", (long)error.code] navigation:navigation];
}
- (void)webViewDidStartLoad:(UIWebView *)view { [self record:@"start" navigation:nil]; }
- (void)webViewDidFinishLoad:(UIWebView *)view {
    [self record:@"finish" navigation:nil];
    [self finish:view.request.URL];
}
- (void)webView:(UIWebView *)view didFailLoadWithError:(NSError *)error {
    [self record:[NSString stringWithFormat:@"failure %ld", (long)error.code] navigation:nil];
}
@end
