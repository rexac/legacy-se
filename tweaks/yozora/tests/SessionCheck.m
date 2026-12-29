// SPDX-License-Identifier: GPL-3.0-only
#import "SessionCheck.h"
#import <WebKit/WebKit.h>

@interface SessionCheck () <WKNavigationDelegate>
@end

@implementation SessionCheck {
    NSMutableArray<WKWebView *> *_stores;
    UILabel *_report;
    NSString *_key;
    void (^_completion)(BOOL);
    NSUInteger _step;
}

- (void)start:(void (^)(BOOL))completion {
    _completion = [completion copy];
    _key = [@"SE" stringByAppendingString:NSUUID.UUID.UUIDString];
    _stores = [NSMutableArray array];
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _report = [[UILabel alloc] initWithFrame:UIEdgeInsetsInsetRect(self.bounds, UIEdgeInsetsMake(0, 10, 0, 10))];
    _report.autoresizingMask = self.autoresizingMask;
    _report.numberOfLines = 0;
    _report.backgroundColor = UIColor.whiteColor;
    _report.text = @"Cookie + localStorage\n";
    [self addSubview:_report];
    __weak SessionCheck *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [weakSelf finish:NO];
    });
    [self next];
}

- (void)finish:(BOOL)passed {
    if (!_completion) return;
    void (^completion)(BOOL) = _completion;
    _completion = nil;
    for (WKWebView *view in _stores) {
        view.navigationDelegate = nil;
        [view removeFromSuperview];
    }
    [_stores removeAllObjects];
    if (!passed) _report.text = [_report.text stringByAppendingFormat:@"\nFailed at step %lu", (unsigned long)_step + 1];
    completion(passed);
}

- (void)next {
    if (!_completion) return;
    if (_step == 6) {
        [self finish:YES];
        return;
    }
    if (_step < 3) {
        WKWebViewConfiguration *config = [WKWebViewConfiguration new];
        if (_step) config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
        WKWebView *view = [[WKWebView alloc] initWithFrame:self.bounds configuration:config];
        view.navigationDelegate = self;
        [_stores addObject:view];
        [self insertSubview:view belowSubview:_report];
        [view loadHTMLString:@"<!doctype html><title>Session</title>"
                     baseURL:[NSURL URLWithString:@"https://session.legacy-se.invalid/"]];
    } else {
        [self checkStore:_step - 3];
    }
}

- (void)checkStore:(NSUInteger)index {
    WKWebView *view = _stores[index];
    NSString *name = @[@"Regular", @"Private A", @"Private B"][index];
    NSString *marker = @[@"regular", @"privateA", @"privateB"][index];
    BOOL write = _step < 3;
    // Each store must start empty, retain its own value through the other
    // stores' writes, then remove just this run's two test entries.
    NSString *script = [NSString stringWithFormat:
        @"(function(){var k='%@',v='%@',write=%@;"
        "function matches(value){"
        " var found=document.cookie.split(/;\\s*/).filter(function(p){return p.indexOf(k+'=')===0});"
        " return localStorage.getItem(k)===value && (value===null ? found.length===0 :"
        " found.length===1 && found[0]===k+'='+value);"
        "}"
        "var before=matches(write?null:v);"
        "if(write){localStorage.setItem(k,v);document.cookie=k+'='+v+';path=/;max-age=60'}"
        "else{localStorage.removeItem(k);document.cookie=k+'=;path=/;max-age=0'}"
        "return before && matches(write?v:null)})()", _key, marker, write ? @"true" : @"false"];
    NSString *engine = @"System";
    for (UIView *child in view.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"LSEngineView")]) engine = @"Yozora";
    }
    __weak SessionCheck *weakSelf = self;
    [view evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
        SessionCheck *check = weakSelf;
        if (!check || !check->_completion) return;
        BOOL passed = !error && [result isEqual:@YES];
        check->_report.text = [check->_report.text stringByAppendingFormat:@"\n%@ · %@ · %@ %@", name, engine,
                              write ? @"write" : @"read", passed ? @"OK" : @"failed"];
        if (!passed) {
            [check finish:NO];
            return;
        }
        ++check->_step;
        [check next];
    }];
}

- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation {
    if (_step < 3 && view == _stores.lastObject) {
        view.navigationDelegate = nil;
        [self checkStore:_step];
    }
}

- (void)webView:(WKWebView *)view didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self finish:NO];
}

- (void)webView:(WKWebView *)view didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self finish:NO];
}
@end
