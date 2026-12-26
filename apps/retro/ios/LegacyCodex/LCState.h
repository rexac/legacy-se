#import <Foundation/Foundation.h>
NSArray *LCSegmentItems(NSArray *items,NSSet *expanded);
NSArray *LCTimelineItemsWithDeferredProcess(NSArray *items, NSDictionary *pages, NSString *threadID);
BOOL LCNewUserAcknowledges(NSArray *items,NSSet *previous,NSString *text);
NSDictionary *LCQueueAcknowledgement(NSDictionary *event,NSString *threadID,NSString *text,NSSet *previous);
NSDictionary *LCReduceThreadEvent(NSDictionary *snapshot,NSDictionary *event);
NSString *LCProcessPath(NSString *threadID, NSString *turnID, NSString *cursor);
NSString *LCServerOrigin(NSString *address);
