// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#include <errno.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>

// A successful reservation can consume the process's only JIT slot. Run this
// check in the UIKit-only launch, independently of any engine measurement.
static int jitProbeError;

static int CheckJITReservation(void) {
    size_t size = (size_t)getpagesize();
    void *page = mmap(NULL, size, PROT_READ | PROT_WRITE | PROT_EXEC,
                      MAP_ANON | MAP_PRIVATE | MAP_JIT, -1, 0);
    if (page == MAP_FAILED) return errno;
    if (munmap(page, size)) return errno;
    return 0;
}

@protocol SEStartup
+ (BOOL)prepareJavaScriptBeforeUIApplication;
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        if (getenv("SE_NATIVE") && getenv("SE_JIT_PROBE")) jitProbeError = CheckJITReservation();
        if (NSProcessInfo.processInfo.environment[@"SE_EARLY_JIT"]) {
            const char *engine = "/Library/Application Support/LegacySE/Yozora/LegacyEngine.dylib";
            if (!dlopen(engine, RTLD_NOW | RTLD_LOCAL)) return 1;
            Class page = NSClassFromString(@"LSEngineView");
            if (![page respondsToSelector:@selector(prepareJavaScriptBeforeUIApplication)] ||
                ![(Class<SEStartup>)page prepareJavaScriptBeforeUIApplication]) return 1;
        }
        [NSNotificationCenter.defaultCenter postNotificationName:@"SEBrowserReadyForWebKit" object:nil];
        NSString *path = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"BrowserUI.dylib"];
        void *ui = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
        if (!ui) return 1;
        int (*start)(int, char **, int) = dlsym(ui, "SEStartBrowser");
        return start ? start(argc, argv, jitProbeError) : 1;
    }
}
