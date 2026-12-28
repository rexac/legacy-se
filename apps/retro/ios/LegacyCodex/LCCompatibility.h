#import <UIKit/UIKit.h>

void LCOpenURL(NSURL *url);
NSTimer *LCScheduleRepeatingTimer(NSTimeInterval interval, void (^handler)(NSTimer *));
