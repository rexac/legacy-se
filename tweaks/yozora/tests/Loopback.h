// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>

@interface SELoopback : NSObject
@property(nonatomic, readonly) NSString *state;
@property(nonatomic, readonly) NSURL *start;
@property(nonatomic, readonly) NSURL *destination;
@property(nonatomic, readonly) NSURLRequest *submission;
@property(atomic, readonly) NSUInteger submissions;
@property(atomic, readonly) NSUInteger returnRequests;
@property(atomic, readonly) BOOL rejectedRequestArrived;
@property(atomic, readonly) BOOL responseRequested;
@property(atomic, readonly) BOOL cookieReturned;
@property(atomic, copy, readonly) NSString *initialUserAgent;
@property(atomic, copy, readonly) NSString *redirectUserAgent;
@property(atomic, copy, readonly) NSString *initialLanguage;
@property(atomic, copy, readonly) NSString *redirectLanguage;
@property(atomic, copy, readonly) NSString *reportedEngine;
@end
