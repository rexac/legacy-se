// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>

@interface LoginCheck : UIView
- (void)startWithWK:(BOOL)wk;
- (BOOL)receiveURL:(NSURL *)url;
@end
