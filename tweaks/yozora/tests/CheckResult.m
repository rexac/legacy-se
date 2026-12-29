// SPDX-License-Identifier: GPL-3.0-only
#import "CheckResult.h"
#import <WebKit/WebKit.h>

// Only fixed diagnostic labels leave the test. Never serialize page text or the clipboard.
void SEReport(NSString *stage, NSString *status) {
    NSString *run = NSProcessInfo.processInfo.environment[@"SE_REPORT"];
    if (!run.length || ![[NSUUID alloc] initWithUUIDString:run]) return;
    NSProcessInfo *process = NSProcessInfo.processInfo;
    NSDictionary *report = @{@"run": run, @"pid": @(process.processIdentifier),
        @"active": @(UIApplication.sharedApplication.applicationState == UIApplicationStateActive),
        @"stage": stage, @"status": status};
    NSURL *directory = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                            inDomains:NSUserDomainMask].firstObject;
    [report writeToURL:[directory URLByAppendingPathComponent:@"SE-Result.plist"] atomically:YES];
}

void SEReadPage(UIView *host, NSString *script, void (^completion)(NSString *)) {
    if ([host isKindOfClass:WKWebView.class]) {
        [(WKWebView *)host evaluateJavaScript:script completionHandler:^(id value, NSError *error) {
            completion(!error && [value isKindOfClass:NSString.class] ? value : nil);
        }];
    } else {
        completion([(UIWebView *)host stringByEvaluatingJavaScriptFromString:script]);
    }
}
