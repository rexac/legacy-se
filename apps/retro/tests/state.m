#import "LCState.h"
#include <assert.h>
int main(void){@autoreleasepool {
 assert([LCServerOrigin(@" HTTPS://example.test:8443/ ") isEqual:@"https://example.test:8443"]);
 assert([LCServerOrigin(@"http://[fd00::5]:8888/") isEqual:@"http://[fd00::5]:8888"]);
 for(NSString *address in @[@"example.test",@"file:///tmp",@"http://user:pass@example.test",@"http://@example.test",@"https://example.test/path",@"http://example.test/?",@"http://example.test/#",@"http://example.test:0",@"http://example.test:65536",@"https://example.test/%2F",@"http://example.test\\elsewhere.test"])assert(!LCServerOrigin(address));
 assert([LCProcessPath(@"t",@"turn",nil) isEqual:@"/api/threads/t/process/turn?direction=older"]);
 assert([LCProcessPath(@"t",@"turn",@"") isEqual:LCProcessPath(@"t",@"turn",nil)]);
 assert([LCProcessPath(@"t",@"turn",@"before+tail/=") hasSuffix:@"&cursor=before%2Btail%2F%3D"]);
 NSArray *items=@[@{@"id":@"u",@"kind":@"user",@"text":@"same"},@{@"id":@"r",@"kind":@"reasoning"},@{@"id":@"c",@"kind":@"command"},@{@"id":@"f",@"kind":@"agent",@"status":@"final_answer"},@{@"id":@"s",@"kind":@"system"}];
 NSArray *closed=LCSegmentItems(items,[NSSet set]);assert(closed.count==4);assert([closed[1][@"nativeProcessKey"] isEqual:@"r"]);
 NSArray *open=LCSegmentItems(items,[NSSet setWithObject:@"r"]);assert(open.count==7);assert([open[2][@"id"] isEqual:@"r"]);assert([open[3][@"id"] isEqual:@"c"]);
 assert([open[2][@"nativeProcessGroup"] isEqual:@"r"]);
 assert([open[3][@"nativeProcessGroup"] isEqual:@"r"]);
 assert([open[1][@"nativeProcessCount"] intValue]==2);
 assert([open[4][@"nativeProcessFooter"] boolValue]);
 assert([open[5] isEqual:items[3]]);
 assert([open[4][@"nativeProcessKey"] isEqual:open[1][@"nativeProcessKey"]]);
 assert(!LCNewUserAcknowledges(items,[NSSet setWithObject:@"u"],@"same"));assert(LCNewUserAcknowledges([items arrayByAddingObject:@{@"id":@"u2",@"kind":@"user",@"text":@"same"}],[NSSet setWithObject:@"u"],@"same"));assert(!LCNewUserAcknowledges(items,[NSSet set],nil));
 NSDictionary *queue=@{@"type":@"turn_queued",@"threadId":@"t",@"text":@"same",@"queuedId":@"q"};assert(LCQueueAcknowledgement(queue,@"t",@"same",[NSSet set]));assert(!LCQueueAcknowledgement(queue,@"other",@"same",[NSSet set]));assert(!LCQueueAcknowledgement(queue,@"t",@"same",[NSSet setWithObject:@"q"]));assert(!LCQueueAcknowledgement(@{@"type":@"turn_queue_state",@"threadId":@"t",@"queue":@[queue]},@"t",@"same",[NSSet set]));
 NSArray *deferred=LCSegmentItems(@[@{@"id":@"d",@"kind":@"system",@"deferredProcess":@YES,@"turnId":@"turn"}],[NSSet set]);assert(deferred.count==1);
 NSMutableArray *history = [NSMutableArray array];
 for (NSUInteger i = 0; i < 88; i++) {
  NSString *turnID = [NSString stringWithFormat:@"turn-%lu", (unsigned long)i];
  [history addObject:@{@"id":turnID, @"turnId":turnID, @"kind":@"user", @"text":turnID,
                       @"deferredProcess":@(i < 87), @"deferredProcessCursor":@"cursor"}];
 }
 NSDictionary *firstDetail = @{@"id":@"detail", @"kind":@"command", @"turnId":@"turn-0"};
 NSDictionary *pages = @{@"t/turn-0":@{@"items":@[history[0], firstDetail], @"nextCursor":NSNull.null}};
 NSArray *timeline = LCTimelineItemsWithDeferredProcess(history, pages, @"t");
 NSArray *historyRows = LCSegmentItems(timeline, [NSSet set]);
 NSMutableArray *userRows = [NSMutableArray array];
 for (NSDictionary *row in historyRows) {
  if ([row[@"kind"] isEqual:@"user"]) [userRows addObject:row];
 }
 assert([userRows isEqualToArray:history]);
 assert([historyRows[1][@"nativeProcessKey"] isEqual:@"deferred-process:turn-0"]);
 NSArray *expandedHistory = LCSegmentItems(timeline, [NSSet setWithObject:@"deferred-process:turn-0"]);
 assert([expandedHistory[2][@"id"] isEqual:firstDetail[@"id"]]);
 assert([expandedHistory[2][@"nativeProcessGroup"] isEqual:@"deferred-process:turn-0"]);
 assert([expandedHistory[3][@"nativeProcessFooter"] boolValue]);
 NSArray *unloaded = LCTimelineItemsWithDeferredProcess(history, @{}, @"t");
 NSArray *unloadedExpanded = LCSegmentItems(unloaded, [NSSet setWithObject:@"deferred-process:turn-0"]);
 assert([unloadedExpanded[2][@"nativeDeferred"] boolValue]);
 assert([unloadedExpanded[2][@"nativeProcessLast"] boolValue]);
 assert([unloadedExpanded[2][@"deferredProcessCursor"] isEqual:@"cursor"]);
 NSDictionary *snapshot=@{@"thread":@{@"id":@"t",@"status":@"running",@"activeTurnId":@"turn2"},@"items":@[]};
 NSDictionary *updated=LCReduceThreadEvent(snapshot,@{@"method":@"item/agentMessage/delta",@"receivedAt":@"2026-12-25T00:00:00Z",@"params":@{@"turnId":@"turn2",@"itemId":@"a",@"delta":@"Hello"}});assert([updated[@"items"][0][@"text"] isEqual:@"Hello"]);
 updated=LCReduceThreadEvent(updated,@{@"method":@"item/agentMessage/delta",@"params":@{@"turnId":@"turn2",@"itemId":@"a",@"delta":@" world"}});assert([updated[@"items"][0][@"text"] isEqual:@"Hello world"]);
 updated=LCReduceThreadEvent(updated,@{@"method":@"item/completed",@"params":@{@"turnId":@"turn2",@"item":@{@"id":@"a",@"type":@"agentMessage",@"phase":@"final_answer",@"text":@"Hello world"}}});assert([updated[@"items"][0][@"status"] isEqual:@"final_answer"]);
 NSDictionary *late=LCReduceThreadEvent(updated,@{@"method":@"turn/completed",@"params":@{@"turn":@{@"id":@"turn1",@"status":@"completed"}}});assert([late[@"thread"][@"status"] isEqual:@"running"]);
 NSDictionary *done=LCReduceThreadEvent(updated,@{@"method":@"turn/completed",@"params":@{@"turn":@{@"id":@"turn2",@"status":@"completed"}}});assert([done[@"thread"][@"status"] isEqual:@"idle"]);assert(!done[@"thread"][@"activeTurnId"]);
 NSDictionary *tokens=LCReduceThreadEvent(done,@{@"method":@"thread/tokenUsage/updated",@"params":@{@"tokenUsage":@{@"total":@{@"inputTokens":@400,@"outputTokens":@30,@"totalTokens":@430,@"cachedInputTokens":@100},@"modelContextWindow":@128000}}});assert([tokens[@"tokenUsage"][@"total"] isEqual:@430]);assert([tokens[@"tokenUsage"][@"input"] isEqual:@400]);assert([tokens[@"tokenUsage"][@"modelContextWindow"] isEqual:@128000]);
 NSDictionary *plan=LCReduceThreadEvent(done,@{@"method":@"turn/plan/updated",@"params":@{@"plan":@[@{@"step":@"Inspect",@"status":@"completed"},@{@"step":@"Apply",@"status":@"pending"}]}});assert([plan[@"plan"][0][@"text"] isEqual:@"Inspect"]);assert([plan[@"plan"][0][@"completed"] boolValue]);assert(![plan[@"plan"][1][@"completed"] boolValue]);
 NSDictionary *nullTurn=LCReduceThreadEvent(done,@{@"method":@"turn/completed",@"params":@{@"turn":NSNull.null}});assert([nullTurn[@"thread"][@"status"] isEqual:@"idle"]);
 NSDictionary *busy=LCReduceThreadEvent(updated,@{@"method":@"thread/status/changed",@"params":@{@"status":@{@"type":@"idle"}}});assert([busy[@"thread"][@"status"] isEqual:@"running"]);
 puts("PASS: timeline grouping, expansion, repeated-text acknowledgements, queue event identity and thread isolation");
}return 0;}
