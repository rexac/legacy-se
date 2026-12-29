// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>
#include "yozora_core.h"

// Owned by the page view. Only the owner may close the associated core.
@interface LSPagePicker : UIView
+ (instancetype)takeRequestFrom:(yozora_core *)core inView:(UIView *)view;
- (void)cancel;
@end
