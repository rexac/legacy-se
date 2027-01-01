// SPDX-License-Identifier: GPL-3.0-only
#import "YZPageView.h"

@interface LSPageMedia : NSObject
@property(nonatomic, copy) BOOL (^openInHost)(NSURL *stream);
- (instancetype)initWithPage:(YZPageView *)page allowFloating:(BOOL)floating;
- (void)handleRequest:(const yozora_media_request *)request;
- (void)updateLayers;
- (void)detach;
- (void)shutDown;
@end
