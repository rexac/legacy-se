#include <math.h>
#import "LCState.h"
NSString *LCServerOrigin(NSString *address) {
 NSString *input=[address stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
 if(!input.length||[input rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound||[input rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound||[input containsString:@"\\"])return nil;
 NSURLComponents *parts=[NSURLComponents componentsWithString:input];
 NSString *scheme=parts.scheme.lowercaseString;
 if(![@[@"http",@"https"] containsObject:scheme?:@""]||!parts.host.length||parts.user!=nil||parts.password!=nil||parts.query!=nil||parts.fragment!=nil||(parts.percentEncodedPath.length&&![parts.percentEncodedPath isEqual:@"/"]))return nil;
 if(parts.port&&(parts.port.integerValue<1||parts.port.integerValue>65535))return nil;
 if([parts.host rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound)return nil;
 parts.scheme=scheme;parts.path=@"";
 return parts.URL.host.length?parts.URL.absoluteString:nil;
}
static NSDictionary *LCD(id value){return [value isKindOfClass:NSDictionary.class]?value:[NSDictionary dictionary];}
static NSString *LCS(id value){return [value isKindOfClass:NSString.class]?value:@"";}
NSString *LCProcessPath(NSString *threadID, NSString *turnID, NSString *cursor) {
 NSCharacterSet *safe=[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
 NSString *path=[NSString stringWithFormat:@"/api/threads/%@/process/%@?direction=older",
                 [threadID stringByAddingPercentEncodingWithAllowedCharacters:safe],
                 [turnID stringByAddingPercentEncodingWithAllowedCharacters:safe]];
 return cursor.length?[path stringByAppendingFormat:@"&cursor=%@",[cursor stringByAddingPercentEncodingWithAllowedCharacters:safe]]:path;
}
NSArray *LCTimelineItemsWithDeferredProcess(NSArray *items, NSDictionary *pages, NSString *threadID) {
 NSMutableSet *visibleIDs = [NSMutableSet set];
 for (NSDictionary *item in items) {
  if (LCS(item[@"id"]).length) [visibleIDs addObject:item[@"id"]];
 }
 NSMutableArray *timeline = [NSMutableArray array];
 for (NSDictionary *item in items) {
  [timeline addObject:item];
  NSString *turnID = LCS(item[@"turnId"]);
  if (![item[@"deferredProcess"] boolValue] || !turnID.length) continue;

  NSString *pageKey = [NSString stringWithFormat:@"%@/%@", threadID, turnID];
  NSDictionary *page = pages[pageKey];
  NSMutableDictionary *placeholder = [@{
   @"id": [@"deferred-process:" stringByAppendingString:turnID],
   @"kind": @"reasoning",
   @"turnId": turnID,
   @"deferredProcess": @YES
  } mutableCopy];
  if (item[@"deferredProcessCursor"]) placeholder[@"deferredProcessCursor"] = item[@"deferredProcessCursor"];
  if (page[@"state"]) placeholder[@"nativeProcessState"] = page[@"state"];
  else if ([item[@"recentProcessState"] isEqual:@"loading"] && !page[@"items"]) placeholder[@"nativeProcessState"] = @"loading";
  if (page[@"nextCursor"] == NSNull.null) placeholder[@"nativeProcessLoaded"] = @YES;
  [timeline addObject:placeholder];
  for (NSDictionary *detail in page[@"items"]) {
   NSString *itemID = LCS(detail[@"id"]);
   if ([visibleIDs containsObject:itemID]) continue;
   if (itemID.length) [visibleIDs addObject:itemID];
   [timeline addObject:detail];
  }
 }
 return timeline;
}
NSArray *LCSegmentItems(NSArray *items,NSSet *expanded){
 NSMutableArray *rows=[NSMutableArray array],*process=[NSMutableArray array];
 void (^flush)(void) = ^{
  if (!process.count) return;
  NSString *key = LCS(process.firstObject[@"id"]);
  NSMutableArray *details = [NSMutableArray array];
  NSUInteger count = 0;
  for (NSDictionary *item in process) {
   if (![item[@"deferredProcess"] boolValue]) {
    [details addObject:item];
    count++;
   } else {
    NSMutableDictionary *load = [item mutableCopy];
    load[@"nativeDeferred"] = @YES;
    NSString *state=LCS(item[@"nativeProcessState"]);
    BOOL complete=[item[@"nativeProcessLoaded"] boolValue];
    load[@"title"] = complete ? @"本轮没有可展示的执行明细" :
      [state isEqual:@"loading"] ? @"正在读取执行明细…" :
      [state isEqual:@"failed"] ? @"读取失败，重试" : @"加载更多执行明细";
    [details addObject:load];
   }
  }
  if(count)[details filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *item, NSDictionary *unused){
   return ![item[@"nativeDeferred"] boolValue]||![item[@"nativeProcessLoaded"] boolValue];
  }]];
  if (details.count) {
   BOOL open = [expanded containsObject:key];
   NSString *title = open ? @"收起执行过程" : @"展开执行过程";

   NSString *headerID = [@"process-" stringByAppendingString:key];
   [rows addObject:@{@"id":headerID, @"kind":@"native_process", @"nativeProcessKey":key,
                     @"nativeProcessOpen":@(open), @"nativeProcessCount":@(count), @"title":title}];
   if (open) {
    for (NSDictionary *detail in details) {
     NSMutableDictionary *nested = [detail mutableCopy];
     nested[@"nativeProcessGroup"] = key;
     if (!count) nested[@"nativeProcessLast"] = @YES;
     [rows addObject:nested];
    }
    if (count) {
     [rows addObject:@{@"id":[headerID stringByAppendingString:@"-footer"],
                       @"kind":@"native_process", @"nativeProcessKey":key,
                       @"nativeProcessOpen":@YES, @"nativeProcessFooter":@YES, @"title":@"收起执行过程"}];
    }
   }
  }
  [process removeAllObjects];
 };
 for(NSDictionary *item in items){NSString *kind=LCS(item[@"kind"]);BOOL final=[kind isEqual:@"agent"]&&[@[@"final",@"final_answer"] containsObject:LCS(item[@"status"])];if([kind isEqual:@"user"]||[kind isEqual:@"system"]||final){flush();[rows addObject:item];}else[process addObject:item];}flush();return rows;
}
BOOL LCNewUserAcknowledges(NSArray *items,NSSet *previous,NSString *text){if(!text)return NO;for(NSDictionary *item in items)if(![previous containsObject:LCS(item[@"id"])]&&[item[@"kind"] isEqual:@"user"]&&[LCS(item[@"text"]) isEqual:text])return YES;return NO;}
NSDictionary *LCQueueAcknowledgement(NSDictionary *event,NSString *threadID,NSString *text,NSSet *previous){if(!text||![event[@"threadId"] isEqual:threadID])return nil;if([event[@"type"] isEqual:@"turn_queued"]&&[LCS(event[@"text"]) isEqual:text]&&![previous containsObject:LCS(event[@"queuedId"])])return event;return nil;}
static NSString *LCText(id raw){if([raw isKindOfClass:NSString.class])return raw;if(![raw isKindOfClass:NSArray.class])return @"";NSMutableArray *parts=[NSMutableArray array];for(id entry in raw){if([entry isKindOfClass:NSString.class])[parts addObject:entry];else if([entry isKindOfClass:NSDictionary.class]&&[entry[@"text"] isKindOfClass:NSString.class])[parts addObject:entry[@"text"]];}return [parts componentsJoinedByString:@"\n"];}
NSDictionary *LCReduceThreadEvent(NSDictionary *snapshot,NSDictionary *event){
 if(!snapshot||![event[@"method"] isKindOfClass:NSString.class])return snapshot;NSString *method=event[@"method"];NSDictionary *p=[event[@"params"] isKindOfClass:NSDictionary.class]?event[@"params"]:[NSDictionary dictionary];NSMutableDictionary *next=[snapshot mutableCopy],*thread=[snapshot[@"thread"] mutableCopy];if(!thread)return snapshot;NSMutableArray *items=[snapshot[@"items"] mutableCopy]?:[NSMutableArray array];NSString *turn=LCS(p[@"turnId"]);if(!turn.length&&[p[@"turn"] isKindOfClass:NSDictionary.class])turn=LCS(p[@"turn"][@"id"]);NSString *current=LCS(thread[@"activeTurnId"]);BOOL terminal=[@[@"turn/completed",@"turn/interrupted",@"turn/interrupt"] containsObject:method];if(terminal&&turn.length&&current.length&&![turn isEqual:current])return snapshot;
 if([method isEqual:@"turn/started"]){thread[@"status"]=@"running";if(turn.length)thread[@"activeTurnId"]=turn;thread[@"canInterrupt"]=@YES;thread[@"activitySource"]=@"console";}
 else if(terminal){thread[@"status"]=[LCD(p[@"turn"])[@"status"] isEqual:@"failed"]?@"failed":@"idle";[thread removeObjectForKey:@"activeTurnId"];thread[@"canInterrupt"]=@NO;}
 if([method isEqual:@"thread/status/changed"]){id rawStatus=p[@"status"];NSString *status=LCS(rawStatus).length?rawStatus:LCS(LCD(rawStatus)[@"type"]);if(status.length&&!([status isEqual:@"idle"]&&LCS(thread[@"activeTurnId"]).length))thread[@"status"]=status;}
 if([method isEqual:@"thread/tokenUsage/updated"]&&[p[@"tokenUsage"] isKindOfClass:NSDictionary.class]){
  NSDictionary *usage=p[@"tokenUsage"],*total=[usage[@"total"] isKindOfClass:NSDictionary.class]?usage[@"total"]:usage;NSMutableDictionary *mapped=[NSMutableDictionary dictionary];
  NSDictionary *names=@{@"inputTokens":@"input",@"outputTokens":@"output",@"totalTokens":@"total",@"cachedInputTokens":@"cachedInput",@"reasoningOutputTokens":@"reasoningOutput",@"input":@"input",@"output":@"output",@"total":@"total"};
  for(NSString *key in names){id number=total[key];if([number isKindOfClass:NSNumber.class]&&isfinite([number doubleValue])&&[number doubleValue]>=0)mapped[names[key]]=number;}
  id capacity=usage[@"modelContextWindow"];if([capacity isKindOfClass:NSNumber.class]&&[capacity doubleValue]>0)mapped[@"modelContextWindow"]=capacity;
  if(mapped.count)next[@"tokenUsage"]=mapped;
 }
 if([method isEqual:@"thread/compacted"])next[@"compaction"]=@"completed";
 NSString *identifier=LCS(p[@"itemId"]);if(!identifier.length)identifier=LCS(p[@"id"]);NSDictionary *raw=[p[@"item"] isKindOfClass:NSDictionary.class]?p[@"item"]:nil;if(raw&&LCS(raw[@"id"]).length)identifier=raw[@"id"];NSUInteger index=NSNotFound;for(NSUInteger i=0;i<items.count;i++)if([items[i][@"id"] isEqual:identifier]){index=i;break;}
 NSDictionary *deltas=@{@"item/agentMessage/delta":@[@"agent",@"text"],@"item/reasoning/summaryTextDelta":@[@"reasoning",@"text"],@"item/reasoning/textDelta":@[@"reasoning",@"text"],@"item/plan/delta":@[@"plan",@"text"],@"item/commandExecution/outputDelta":@[@"command",@"output"],@"command/exec/outputDelta":@[@"command",@"output"],@"item/fileChange/outputDelta":@[@"file_change",@"diff"]};
 if(deltas[method]&&identifier.length){NSArray *mapping=deltas[method];NSMutableDictionary *item=index!=NSNotFound?[items[index] mutableCopy]:[@{@"id":identifier,@"kind":mapping[0],@"createdAt":LCS(event[@"receivedAt"]),@"status":@"inProgress"} mutableCopy];NSString *delta=LCS(p[@"delta"]);if(!delta.length)delta=LCS(p[@"text"]);if(!delta.length)delta=LCS(p[@"output"]);item[mapping[1]]=[LCS(item[mapping[1]]) stringByAppendingString:delta];if(turn.length||current.length)item[@"turnId"]=turn.length?turn:current;if(index==NSNotFound)[items addObject:item];else items[index]=item;}
 else if(raw&&[@[@"item/started",@"item/completed"] containsObject:method]&&identifier.length){NSDictionary *kinds=@{@"agentMessage":@"agent",@"userMessage":@"user",@"reasoning":@"reasoning",@"commandExecution":@"command",@"fileChange":@"file_change",@"plan":@"plan",@"dynamicToolCall":@"mcp",@"mcpToolCall":@"mcp",@"webSearch":@"search",@"imageView":@"image",@"imageGeneration":@"image",@"contextCompaction":@"compaction",@"collabAgentToolCall":@"agents",@"enteredReviewMode":@"review",@"exitedReviewMode":@"review"};NSString *type=LCS(raw[@"type"]);NSMutableDictionary *item=index!=NSNotFound?[items[index] mutableCopy]:[NSMutableDictionary dictionary];item[@"id"]=identifier;item[@"kind"]=kinds[type]?:@"unknown";item[@"createdAt"]=item[@"createdAt"]?:LCS(event[@"receivedAt"]);item[@"status"]=LCS(raw[@"phase"]).length?raw[@"phase"]:LCS(raw[@"status"]).length?raw[@"status"]:[method isEqual:@"item/completed"]?@"completed":@"inProgress";if(turn.length||current.length)item[@"turnId"]=turn.length?turn:current;NSString *text=LCText(raw[@"text"]);if(!text.length)text=LCText(raw[@"content"]);if(!text.length)text=LCText(raw[@"summary"]);if(text.length)item[@"text"]=text;for(NSString *key in @[@"command",@"path",@"title",@"exitCode",@"durationMs",@"imageData"])if(raw[key])item[key]=raw[key];if([raw[@"aggregatedOutput"] isKindOfClass:NSString.class])item[@"output"]=raw[@"aggregatedOutput"];if([raw[@"changes"] isKindOfClass:NSArray.class]){NSMutableArray *diffs=[NSMutableArray array];for(NSDictionary *change in raw[@"changes"]){if(LCS(change[@"diff"]).length)[diffs addObject:change[@"diff"]];if(!item[@"path"]&&change[@"path"])item[@"path"]=change[@"path"];}item[@"diff"]=[diffs componentsJoinedByString:@"\n"];}if(index==NSNotFound)[items addObject:item];else items[index]=item;}
 if([raw[@"type"] isEqual:@"contextCompaction"])next[@"compaction"]=[method isEqual:@"item/completed"]?@"completed":@"running";
 if([method isEqual:@"turn/plan/updated"]&&[p[@"plan"] isKindOfClass:NSArray.class]){NSMutableArray *steps=[NSMutableArray array];for(id rawStep in p[@"plan"]){NSDictionary *step=LCD(rawStep);NSString *text=LCS(rawStep).length?rawStep:LCS(step[@"step"]).length?step[@"step"]:LCS(step[@"text"]);if(text.length)[steps addObject:@{@"text":text,@"completed":@([step[@"status"] isEqual:@"completed"]||[step[@"completed"] boolValue])}];}next[@"plan"]=steps;}if([method isEqual:@"turn/diff/updated"]&&[p[@"diff"] isKindOfClass:NSString.class])next[@"diff"]=p[@"diff"];next[@"thread"]=thread;next[@"items"]=items;return next;
}
