// One portrait tap on the paired iPhone SE. Both events are ready before contact.
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach_time.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <unistd.h>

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
    Hand = 3, RangeChanged = 1, TouchChanged = 2,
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

static HIDRef contact(int64_t screen, double x, double y, boolean_t down, uint64_t time) {
    HIDRef hand = IOHIDEventCreateDigitizerEvent(NULL, time, Hand, 0, 0, TouchChanged,
        0, 0, 0, 0, 0, 0, false, down, 0);
    if (!hand) return NULL;
    HIDRef finger = IOHIDEventCreateDigitizerFingerEvent(NULL, time, 1, 2,
        RangeChanged | TouchChanged, x, y, 0, 0, 0, down, down, 0);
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
    if (argc != 3) return 2;
    double x = coordinate(argv[1]);
    double y = coordinate(argv[2]);
    HIDRef client = IOHIDEventSystemClientCreate(NULL);
    if (!client) return 3;
    int64_t screen = screenID(client);
    if (!screen) return 4;
    mach_timebase_info_data_t scale;
    if (mach_timebase_info(&scale) != KERN_SUCCESS || !scale.numer) return 5;
    uint64_t start = mach_absolute_time();
    uint64_t end = start + 60000000ULL * scale.denom / scale.numer;
    HIDRef down = contact(screen, x, y, true, start);
    HIDRef up = contact(screen, x, y, false, end);
    if (!down || !up) return 6;
    IOHIDEventSystemClientDispatchEvent(client, down);
    mach_wait_until(end);
    IOHIDEventSetTimeStamp(up, mach_absolute_time());
    IOHIDEventSystemClientDispatchEvent(client, up);
    CFRelease(up);
    CFRelease(down);
    CFRelease(client);
    return 0;
}
