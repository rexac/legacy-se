// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>

@interface SessionCheck : UIView
- (void)start:(void (^)(BOOL passed))completion;
@end
