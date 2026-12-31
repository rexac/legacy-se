#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>

static void do_unlock(void) {
    Class cls = objc_getClass("SBLockScreenManager");
    NSLog(@"SBUnlock: class=%p", cls);
    if (!cls) return;
    id mgr = ((id(*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("sharedInstance"));
    NSLog(@"SBUnlock: mgr=%p", mgr);
    if (!mgr) return;
    NSDictionary *opts = @{
        @"SBUIUnlockOptionsBypassPasscodeKey": @YES,
        @"SBUIUnlockOptionsTurnOnScreenFirstKey": @YES,
        @"SBUIUnlockOptionsStartFadeInAnimation": @YES
    };
    ((void(*)(id, SEL, int, id))objc_msgSend)(mgr, sel_registerName("unlockUIFromSource:withOptions:"), 5, opts);
    NSLog(@"SBUnlock: called unlockUIFromSource");
}

__attribute__((constructor)) static void sbunlock_init(void) {
    NSLog(@"SBUnlock: loaded");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        do_unlock();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        do_unlock();
    });
}
