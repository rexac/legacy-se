#import "LCCompatibility.h"

void LCOpenURL(NSURL *url) {
    UIApplication *application = UIApplication.sharedApplication;
    if (@available(iOS 10.0, *)) {
        [application openURL:url options:@{} completionHandler:nil];
    } else {
        [application openURL:url];
    }
}

@interface LCTimerTarget : NSObject
@property(nonatomic, copy) void (^handler)(NSTimer *);
- (void)fire:(NSTimer *)timer;
@end

@implementation LCTimerTarget
- (void)fire:(NSTimer *)timer {
    self.handler(timer);
}
@end

NSTimer *LCScheduleRepeatingTimer(NSTimeInterval interval, void (^handler)(NSTimer *)) {
    LCTimerTarget *target = [LCTimerTarget new];
    target.handler = handler;
    return [NSTimer scheduledTimerWithTimeInterval:interval target:target
                                         selector:@selector(fire:) userInfo:nil repeats:YES];
}
