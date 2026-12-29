// SPDX-License-Identifier: GPL-3.0-only
#import "SessionCheck.h"
#import <WebKit/WebKit.h>

@interface SessionCheck () <WKNavigationDelegate>
@end

@implementation SessionCheck {
    NSMutableArray<WKWebView *> *_stores;
    UILabel *_report;
    NSString *_key;
    NSString *_probe;
    BOOL _passed;
    void (^_completion)(BOOL);
    NSUInteger _step;
}

- (void)start:(void (^)(BOOL))completion {
    _completion = [completion copy];
    NSURL *file = [NSBundle.mainBundle URLForResource:@"SessionCheck" withExtension:@"js"];
    _probe = file ? [NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nil] : nil;
    if (!_probe.length) {
        [self finish:NO];
        return;
    }
    _passed = YES;
    _key = [@"SE" stringByAppendingString:NSUUID.UUID.UUIDString];
    _stores = [NSMutableArray array];
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _report = [[UILabel alloc] initWithFrame:UIEdgeInsetsInsetRect(self.bounds, UIEdgeInsetsMake(0, 10, 0, 10))];
    _report.autoresizingMask = self.autoresizingMask;
    _report.numberOfLines = 0;
    _report.backgroundColor = UIColor.whiteColor;
    _report.font = [UIFont systemFontOfSize:15];
    _report.text = @"Cookie / localStorage / sessionStorage\n";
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
    if (_step < 6) _report.text = [_report.text stringByAppendingFormat:@"\nFailed at step %lu", (unsigned long)_step + 1];
    completion(passed);
}

- (void)next {
    if (!_completion) return;
    if (_step == 6) {
        [self finish:_passed];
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
    NSString *script = [NSString stringWithFormat:@"%@('%@','%@',%@)", _probe, _key, marker,
                        write ? @"true" : @"false"];
    NSString *engine = @"System";
    for (UIView *child in view.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"LSEngineView")]) engine = @"Yozora";
    }
    __weak SessionCheck *weakSelf = self;
    [view evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
        SessionCheck *check = weakSelf;
        if (!check || !check->_completion) return;
        BOOL valid = !error && [result isKindOfClass:NSArray.class] && [result count] == 3;
        NSString *outcome = valid ? [result componentsJoinedByString:@" / "] : @"script failed";
        if (![result isEqual:@[@"ok", @"ok", @"ok"]] || !valid) check->_passed = NO;
        check->_report.text = [check->_report.text stringByAppendingFormat:@"\n%@ · %@ · %@\n%@", name, engine,
                               write ? @"write" : @"read", outcome];
        // Keep probing other stores and remove the test entries even after a failed write.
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
