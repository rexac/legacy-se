// SPDX-License-Identifier: GPL-3.0-only
#import "RestoreCheck.h"
#import "CheckResult.h"
#import <WebKit/WebKit.h>

typedef NS_ENUM(NSUInteger, RestoreStep) { RestoreBefore, RestoreDisabled, RestoreEnabled, RestoreAfter };

@interface RestoreCheck () <WKNavigationDelegate, UIWebViewDelegate>
@end

@implementation RestoreCheck {
    WKWebView *_wk;
    UIWebView *_ui;
    UILabel *_first;
    UILabel *_second;
    BOOL _cycle;
    RestoreStep _step;
    BOOL _wkReady;
    BOOL _uiReady;
    BOOL _failed;
}

- (void)startWithSwitch:(BOOL)cycle {
    _cycle = cycle;
    CGFloat width = self.bounds.size.width;
    CGFloat height = (self.bounds.size.height - 28) / 2;
    _first = [[UILabel alloc] initWithFrame:CGRectMake(12, 28, width - 24, 40)];
    _second = [[UILabel alloc] initWithFrame:CGRectMake(12, 28 + height, width - 24, 40)];
    _wk = [[WKWebView alloc] initWithFrame:CGRectMake(0, 68, width, height - 40)
                            configuration:[WKWebViewConfiguration new]];
    _ui = [[UIWebView alloc] initWithFrame:CGRectMake(0, 68 + height, width, height - 40)];
    _wk.navigationDelegate = self;
    _ui.delegate = self;
    for (UIView *view in @[_first, _second, _wk, _ui]) [self addSubview:view];
    [self loadPages];
}

- (void)loadPages {
    // A distinct generation detects callbacks left over from the first load.
    NSString *source = @"<meta name=viewport content='width=device-width'><h2 id=r></h2>"
        "<script>window.generation=%d;document.getElementById('r').textContent='%@ '+"
        "(typeof BigInt==='function'?'modern':'legacy')</script>";
    int generation = _step == RestoreEnabled ? 2 : 1;
    [_wk loadHTMLString:[NSString stringWithFormat:source, generation, @"First"] baseURL:nil];
    [_ui loadHTMLString:[NSString stringWithFormat:source, generation, @"Second"] baseURL:nil];
}

- (void)fail {
    _failed = YES;
    SEReport(@"runtime", @"failed");
}

- (void)waitForSwitch:(BOOL)enabled remaining:(NSUInteger)remaining {
    if (_failed) return;
    if (!remaining || !self.window || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        [self fail];
        return;
    }
    NSString *path = @"/var/mobile/Library/Preferences/com.rexac.legacy-se.yozora.plist";
    NSNumber *value = [NSDictionary dictionaryWithContentsOfFile:path][@"Enabled"];
    if (![value isKindOfClass:NSNumber.class] || value.boolValue != enabled) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [self waitForSwitch:enabled remaining:remaining - 1];
        });
        return;
    }
    _step = enabled ? RestoreEnabled : RestoreDisabled;
    _wkReady = _uiReady = NO;
    // Send the same notification as the PreferenceLoader switch. Off must
    // restore both pages automatically. On applies to the next navigation.
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        CFSTR("com.rexac.legacy-se.yozora/changed"), NULL, NULL, true);
    if (enabled) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (!self->_failed) [self checkCancelledHandoff];
        });
    }
}

- (void)checkCancelledHandoff {
    WKBackForwardListItem *item = _wk.backForwardList.currentItem;
    WKNavigation *pending = [_wk loadHTMLString:@"<script>window.generation=99</script>" baseURL:nil];
    if (!pending || _wk.backForwardList.currentItem != item) {
        [self fail];
        return;
    }
    [_wk stopLoading];
    SEReadPage(_wk, @"String(window.generation)", ^(NSString *value) {
        if (![value isEqual:@"1"] || self->_wk.backForwardList.currentItem != item) {
            [self fail];
            return;
        }
        [self loadPages];
    });
}

- (void)finished:(UIView *)host {
    if (_failed) return;
    BOOL first = host == _wk;
    BOOL attached = NO;
    for (UIView *child in host.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"LSEngineView")]) attached = YES;
    }
    UILabel *label = first ? _first : _second;
    label.text = [NSString stringWithFormat:@"%@ %@", first ? @"First" : @"Second", attached ? @"Yozora" : @"System"];
    if (!NSProcessInfo.processInfo.environment[@"SE_REPORT"]) return;
    if (first ? _wkReady : _uiReady) return;
    RestoreStep step = _step;
    BOOL modern = step == RestoreBefore || step == RestoreEnabled;
    int generation = _cycle && (step == RestoreEnabled || step == RestoreAfter) ? 2 : 1;
    NSString *expected = [NSString stringWithFormat:@"%d:%@ %@", generation, first ? @"First" : @"Second",
                          modern ? @"modern" : @"legacy"];
    SEReadPage(host, @"window.generation+':'+document.getElementById('r').textContent", ^(NSString *value) {
        if (self->_failed || self->_step != step) return;
        if (attached != modern || ![value isEqual:expected]) {
            [self fail];
            return;
        }
        if (first) self->_wkReady = YES;
        else self->_uiReady = YES;
        if (!self->_wkReady || !self->_uiReady) return;
        SEReport(@[@"before", @"disabled", @"enabled", @"after"][step], @"passed");
        if (self->_cycle && (step == RestoreBefore || step == RestoreDisabled)) {
            [self waitForSwitch:step == RestoreDisabled remaining:160];
        } else if (step != RestoreAfter) {
            self->_step = RestoreAfter;
            self->_wkReady = self->_uiReady = NO;
        }
    });
}

- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation { [self finished:view]; }
- (void)webViewDidFinishLoad:(UIWebView *)view { [self finished:view]; }
@end
