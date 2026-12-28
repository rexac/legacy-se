#include <dlfcn.h>
#include <errno.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/time.h>
#include <time.h>

// The Rust static library can reference clock_gettime, which iOS 9 lacks.
__attribute__((visibility("hidden")))
int LCLegacyClockGetTime(int clock, struct timespec *time) __asm__("_clock_gettime");

// Darwin clock IDs used by the static library.
enum {
    LCClockRealtime = 0,
    LCClockMonotonicRaw = 4,
    LCClockMonotonic = 6,
    LCClockUptimeRaw = 8,
};

static pthread_once_t clockSetup = PTHREAD_ONCE_INIT;
static int (*systemClockGetTime)(int, struct timespec *);
static mach_timebase_info_data_t timebase;

static void setupClock(void) {
    systemClockGetTime = dlsym(RTLD_NEXT, "clock_gettime");
    if (!systemClockGetTime)
        mach_timebase_info(&timebase);
}

int LCLegacyClockGetTime(int clock, struct timespec *time) {
    pthread_once(&clockSetup, setupClock);
    if (systemClockGetTime)
        return systemClockGetTime(clock, time);

    switch (clock) {
        case LCClockRealtime: {
            struct timeval wallTime;
            if (gettimeofday(&wallTime, NULL) != 0)
                return -1;
            time->tv_sec = wallTime.tv_sec;
            time->tv_nsec = wallTime.tv_usec * 1000L;
            return 0;
        }
        case LCClockMonotonic:
        case LCClockMonotonicRaw:
        case LCClockUptimeRaw: {
            if (!timebase.denom) {
                errno = EIO;
                return -1;
            }
            uint64_t elapsed = (unsigned __int128)mach_absolute_time() * timebase.numer / timebase.denom;
            time->tv_sec = elapsed / 1000000000ULL;
            time->tv_nsec = elapsed % 1000000000ULL;
            return 0;
        }
        default:
            errno = EINVAL;
            return -1;
    }
}
