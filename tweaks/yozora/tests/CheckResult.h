// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>

void SEReport(NSString *stage, NSString *status);
void SEReadPage(UIView *host, NSString *script, void (^completion)(NSString *));
UIView *SEInputView(UIView *view);
