// One portrait tap or scroll. Prepare the entire gesture before contact.
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach_time.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <dlfcn.h>


typedef CFTypeRef HIDRef;
extern HIDRef IOHIDEventSystemClientCreate(CFAllocatorRef);
extern CFArrayRef IOHIDEventSystemClientCopyServices(HIDRef);
extern Boolean IOHIDServiceClientConformsTo(HIDRef, uint32_t, uint32_t);
extern CFNumberRef IOHIDServiceClientGetRegistryID(HIDRef);
extern void IOHIDEventSystemClientDispatchEvent(HIDRef, HIDRef);
extern HIDRef IOHIDEventCreateDigitizerEvent(CFAllocatorRef, uint64_t, uint32_t, uint32_t,
    uint32_t, uint32_t, uint32_t, double, double, double, double, double, boolean_t, boolean_t, uint32_t);
extern HIDRef IOHIDEventCreateDigitizerFingerEvent(CFAllocatorRef, uint64_t, uint32_t, uint32_t,
    uint32_t, double, double, double, double, double, boolean_t, boolean_t, uint32_t);
extern void IOHIDEventSetIntegerValue(HIDRef, uint32_t, CFIndex);
extern void IOHIDEventSetFloatValue(HIDRef, uint32_t, double);
extern void IOHIDEventSetSenderID(HIDRef, uint64_t);
extern void IOHIDEventSetTimeStamp(HIDRef, uint64_t);
extern void IOHIDEventAppendEvent(HIDRef, HIDRef, uint32_t);

enum {
    Hand = 3, RangeChanged = 1, TouchChanged = 2, PositionChanged = 4,
    Digitizer = 11 << 16, MajorRadius = Digitizer + 20,
    MinorRadius = Digitizer + 21, DisplayIntegrated = Digitizer + 25
};

static int64_t screenID(HIDRef client) {
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    if (!services) return 0;
    int64_t result = 0;
    for (CFIndex i = 0; i < CFArrayGetCount(services); ++i) {
        HIDRef service = CFArrayGetValueAtIndex(services, i);
        // Digitizers usage page, Touch Screen usage.
        if (!IOHIDServiceClientConformsTo(service, 0x0d, 0x04)) continue;
        CFNumberRef number = IOHIDServiceClientGetRegistryID(service);
        if (number && CFGetTypeID(number) == CFNumberGetTypeID() &&
            CFNumberGetValue(number, kCFNumberSInt64Type, &result)) break;
    }
    CFRelease(services);
    return result;
}

static HIDRef contact(int64_t screen, double x, double y, boolean_t down, bool moving, uint64_t time) {
    uint32_t mask = moving ? PositionChanged : TouchChanged;
    HIDRef hand = IOHIDEventCreateDigitizerEvent(NULL, time, Hand, 0, 0, mask,
        0, 0, 0, 0, 0, 0, false, down, 0);
    if (!hand) return NULL;
    HIDRef finger = IOHIDEventCreateDigitizerFingerEvent(NULL, time, 1, 2,
        moving ? mask : mask | RangeChanged, x, y, 0, 0, 0, down, down, 0);
    if (!finger) {
        CFRelease(hand);
        return NULL;
    }
    IOHIDEventSetIntegerValue(hand, DisplayIntegrated, 1);
    IOHIDEventSetFloatValue(finger, MajorRadius, 0.04);
    IOHIDEventSetFloatValue(finger, MinorRadius, 0.04);
    IOHIDEventAppendEvent(hand, finger, 0);
    IOHIDEventSetSenderID(hand, screen);
    CFRelease(finger);
    return hand;
}

static double coordinate(const char *text) {
    char *end;
    double value = strtod(text, &end);
    if (*end || !isfinite(value) || value <= 0 || value >= 1) exit(2);
    return value;
}

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "wake")) {
        void *h = dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_LAZY);
        if (!h) return 3;
        void (*undim)(void) = dlsym(h, "SBSUndimScreen");
        if (!undim) return 4;
        undim();
        return 0;
    }
    if (argc != 3 && argc != 5) return 2;
    double x = coordinate(argv[1]);
    double y = coordinate(argv[2]);
    bool scroll = argc == 5;
    double endX = scroll ? coordinate(argv[3]) : x;
    double endY = scroll ? coordinate(argv[4]) : y;
    HIDRef client = IOHIDEventSystemClientCreate(NULL);
    if (!client) return 3;
    int64_t screen = screenID(client);
    if (!screen) return 4;
    mach_timebase_info_data_t scale;
    if (mach_timebase_info(&scale) != KERN_SUCCESS || !scale.numer) return 5;
    enum { Steps = 24 };
    HIDRef events[Steps + 2];
    int last = scroll ? Steps + 1 : 1;
    uint64_t interval = (scroll ? 16000000ULL : 60000000ULL) * scale.denom / scale.numer;
    uint64_t start = mach_absolute_time();
    for (int i = 0; i <= last; ++i) {
        double fraction = i == last ? 1.0 : (double)i / Steps;
        // Ease out near the destination to keep the Settings list in view.
        fraction *= 2.0 - fraction;
        events[i] = contact(screen, x + (endX - x) * fraction, y + (endY - y) * fraction,
                            i < last, i > 0 && i < last, start + interval * i);
        if (!events[i]) return 6;
    }
    for (int i = 0; i <= last; ++i) {
        if (i) mach_wait_until(start + interval * i);
        IOHIDEventSetTimeStamp(events[i], mach_absolute_time());
        IOHIDEventSystemClientDispatchEvent(client, events[i]);
    }
    for (int i = 0; i <= last; ++i) CFRelease(events[i]);
    CFRelease(client);
    return 0;
}
