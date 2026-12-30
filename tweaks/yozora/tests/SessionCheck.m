// SPDX-License-Identifier: GPL-3.0-only
#import "SessionCheck.h"
#import "CheckResult.h"
#import "Loopback.h"
#import <WebKit/WebKit.h>

@interface SessionCheck () <WKNavigationDelegate>
@end

@implementation SessionCheck {
    SELoopback *_fixture;
    NSMutableArray<WKWebView *> *_stores;
    UILabel *_report;
    NSString *_key;
    NSString *_probe;
    BOOL _passed;
    BOOL _usedSystem;
    void (^_completion)(BOOL);
    NSUInteger _step;
}

- (void)start:(void (^)(BOOL))completion {
    _completion = [completion copy];
    _fixture = [SELoopback new];
    NSURL *file = [NSBundle.mainBundle URLForResource:@"SessionCheck" withExtension:@"js"];
    _probe = file ? [NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nil] : nil;
    if (!_fixture || !_probe.length) {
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
    _report.text = @"Cookie / local / session / IndexedDB\n";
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
    _fixture = nil;
    if (_step < 7) _report.text = [_report.text stringByAppendingFormat:@"\nFailed at step %lu", (unsigned long)_step + 1];
    // Give the database queue and its reply to the core time to retire both stores.
    BOOL verified = passed && !_usedSystem;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        SEReport(@"stores", verified ? @"passed" : @"failed");
    });
    completion(passed);
}

- (void)next {
    if (!_completion) return;
    if (_step == 7) {
        [self finish:_passed];
        return;
    }
    SEReport([NSString stringWithFormat:@"store-%lu", (unsigned long)_step + 1], @"running");
    if (_step < 4) {
        WKWebViewConfiguration *config = [WKWebViewConfiguration new];
        if (_step == 3) {
            // A second page shares A's cookies, localStorage and IndexedDB, with fresh sessionStorage.
            config = _stores[1].configuration;
        } else if (_step) {
            config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
        }
        WKWebView *view = [[WKWebView alloc] initWithFrame:self.bounds configuration:config];
        view.navigationDelegate = self;
        [_stores addObject:view];
        [self insertSubview:view belowSubview:_report];
        NSURL *url = _step == 3 ? _fixture.destination : _fixture.start;
        [view loadRequest:[NSURLRequest requestWithURL:url]];
    } else {
        [self checkStore:_step - 4];
    }
}

- (void)checkStore:(NSUInteger)index {
    WKWebView *view = _stores[index];
    NSString *marker = @[@"regular", @"privateA", @"privateB", @"privateA"][index];
    BOOL write = _step < 3;
    NSString *mode = index == 3 ? @"'peer'" : (write ? @"true" : @"false");
    NSString *script = [NSString stringWithFormat:@"%@('%@','%@',%@)", _probe, _key, marker, mode];
    __weak SessionCheck *weakSelf = self;
    [view evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
        if (error) [weakSelf finish:NO];
        else [weakSelf readStore:index];
    }];
}

- (void)readStore:(NSUInteger)index {
    if (!_completion) return;
    WKWebView *view = _stores[index];
    NSString *script = [NSString stringWithFormat:
        @"[window['%@'],document.title==='Cookie OK' && document.cookie.indexOf('se_%@=')===-1]",
        _key, _fixture.state];
    NSString *name = @[@"Regular", @"Private A", @"Private B", @"Peer A"][index];
    BOOL write = _step < 3;
    NSString *engine = @"System";
    for (UIView *child in view.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"LSEngineView")]) engine = @"Yozora";
    }
    if ([engine isEqual:@"System"]) _usedSystem = YES;
    __weak SessionCheck *weakSelf = self;
    [view evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
        SessionCheck *check = weakSelf;
        if (!check || !check->_completion) return;
        BOOL valid = !error && [result isKindOfClass:NSArray.class] && [result count] == 2;
        if (valid && result[0] == NSNull.null) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                [weakSelf readStore:index];
            });
            return;
        }
        NSArray *values = valid && [result[0] isKindOfClass:NSArray.class] ? result[0] : nil;
        NSString *outcome = values ? [values componentsJoinedByString:@" / "] : @"script failed";
        BOOL network = valid && [result[1] isEqual:@YES] && [view.URL isEqual:check->_fixture.destination];
        if (!network || ![values isEqual:@[@"ok", @"ok", @"ok", @"ok"]]) check->_passed = NO;
        check->_report.text = [check->_report.text stringByAppendingFormat:@"\n%@ · %@ · %@\n%@", name, engine,
                               network ? (write ? @"write" : @"read") : @"HTTP failed", outcome];
        // Keep probing other stores and remove the test entries even after a failed write.
        ++check->_step;
        [check next];
    }];
}

- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation {
    if (_step < 4 && view == _stores.lastObject) {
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
