// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>

@interface SELoopback : NSObject
@property(nonatomic, readonly) NSString *state;
@property(nonatomic, readonly) NSURL *start;
@property(nonatomic, readonly) NSURL *destination;
@end
