// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>

@interface LoginCheck : UIView
- (void)startWithWK:(BOOL)wk submit:(BOOL)submit;
- (BOOL)receiveURL:(NSURL *)url;
@end
