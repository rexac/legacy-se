// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#include <stdlib.h>

static void OpenAdapter(void) {
    if (!dlopen("/Library/Application Support/LegacySE/Yozora/Adapter.dylib", RTLD_NOW | RTLD_LOCAL))
        NSLog(@"LegacySE: adapter unavailable");
}

// Keep WebKit out of the loader's dependencies. The standalone browser
// initializes its own JavaScriptCore before UIApplicationMain.
__attribute__((constructor)) static void LoadAdapter(void) {
    @autoreleasepool {
        NSBundle *bundle = NSBundle.mainBundle;
        NSString *identifier = bundle.bundleIdentifier;
        if (!identifier.length || [identifier isEqual:@"com.apple.springboard"] ||
            [identifier isEqual:@"com.sqmrak.yozora"]) return;
        if (![bundle.bundlePath.pathExtension isEqual:@"app"] &&
            ![identifier isEqual:@"com.apple.SafariViewService"]) return;
        if ([identifier isEqual:@"com.rexac.legacy-se.browser"] &&
            (getenv("SE_JIT_PROBE") || getenv("SE_EARLY_JIT"))) {
            [NSNotificationCenter.defaultCenter addObserverForName:@"SEBrowserReadyForWebKit"
                object:nil queue:nil usingBlock:^(NSNotification *note) { OpenAdapter(); }];
            return;
        }
        OpenAdapter();
    }
}
