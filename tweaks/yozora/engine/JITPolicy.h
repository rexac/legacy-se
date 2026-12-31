// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>

static NSString *const LSPreferencesPath = @"/var/mobile/Library/Preferences/com.rexac.legacy-se.yozora.plist";

// The host's signing rights govern executable memory for the loaded engine.
typedef struct __SecTask *LSHostTask;
extern LSHostTask SecTaskCreateFromSelf(CFAllocatorRef);
extern CFTypeRef SecTaskCopyValueForEntitlement(LSHostTask, CFStringRef, CFErrorRef *);

static inline BOOL HostSupportsJIT(void) {
    LSHostTask task = SecTaskCreateFromSelf(NULL);
    if (!task) return NO;
    CFTypeRef value = SecTaskCopyValueForEntitlement(task, CFSTR("dynamic-codesigning"), NULL);
    CFRelease(task);
    BOOL allowed = value && CFEqual(value, kCFBooleanTrue);
    if (value) CFRelease(value);
    return allowed;
}
