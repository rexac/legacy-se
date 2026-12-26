#if NATIVE_CODEX_PREVIEW
#import "LCPreviewAudit.h"
#import "LCViewController.h"
#import "LCLogin.h"
#import "LCRichText.h"
#import "LCDiagram.h"
#import "LCForm.h"
#import "LCContextPanel.h"
#import "LCApprovalBanner.h"
#import "LCBranchSheet.h"
#import "LCTerminal.h"
#import "LCThreadDrawer.h"
@interface LCViewController (Audit)
- (void)open:(NSDictionary *)thread;
- (void)rowAction:(UIButton *)button;
- (void)branchAt:(NSDictionary *)item;
- (void)toggleTheme;
- (void)theme;
- (void)create;
- (void)executionSettings;
- (void)goal;
- (void)showDrawer;
- (void)permissions;
- (void)files:(NSString *)path;
- (void)download:(NSDictionary *)file;
- (void)usagePanel;
- (void)changesPanel;
- (void)openContext:(NSString *)tab;
- (void)send;
- (void)appSettings;
- (void)documentPicker:(id)picker didPickDocumentAtURL:(NSURL *)url;
- (void)snapshot:(NSDictionary *)snapshot;
- (void)respondToRequest:(NSDictionary *)request accepted:(BOOL)accepted;
- (void)cancelEdit;
- (void)activateProcessControlAtIndex:(NSIndexPath *)index;
- (void)request:(NSString *)method path:(NSString *)path body:(id)body done:(void(^)(id,NSError *))done;
@end
static NSString *const directory=@"/tmp/native-codex-ui-audit";
static UIWindow *auditWindow;
static NSMutableArray *checks;
static void check(NSString *name,BOOL pass){[checks addObject:@{@"name":name,@"passed":@(pass)}];}
static void shot(NSString *name){[auditWindow layoutIfNeeded];UIViewController *controller=auditWindow.rootViewController;while(controller.presentedViewController)controller=controller.presentedViewController;UIView *target=(controller==auditWindow.rootViewController||[controller isKindOfClass:LCBranchSheet.class])?auditWindow:controller.view;[target layoutIfNeeded];CGSize size=target.bounds.size;NSDictionary *geometry=@{@"controller":NSStringFromClass(controller.class),@"renderTarget":target==auditWindow?@"window":@"presented UIKit view",@"bounds":NSStringFromCGRect(target.bounds),@"attachedToWindow":@(target.window!=nil)};[[NSJSONSerialization dataWithJSONObject:geometry options:NSJSONWritingPrettyPrinted error:nil] writeToFile:[directory stringByAppendingPathComponent:[name stringByAppendingString:@".json"]] atomically:YES];if(size.width<1||size.height<1){check([name stringByAppendingString:@" has visible dimensions"],NO);return;}UIGraphicsBeginImageContextWithOptions(size,YES,2);[target.layer renderInContext:UIGraphicsGetCurrentContext()];UIImage *image=UIGraphicsGetImageFromCurrentImageContext();UIGraphicsEndImageContext();[UIImagePNGRepresentation(image) writeToFile:[directory stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES];}
static NSMutableArray *actions;
static void next(void){if(!actions.count)return;void(^action)(void(^)(void))=actions.firstObject;[actions removeObjectAtIndex:0];action(^{dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/5),dispatch_get_main_queue(),^{next();});});}
static void syncAction(void(^action)(void)){[actions addObject:^(void(^done)(void)){action();done();}];}
static void asyncAction(void(^action)(void(^)(void))){[actions addObject:[action copy]];}
static void poll(NSString *name,BOOL(^condition)(void),NSTimeInterval deadline,void(^done)(void)){if(condition()){check(name,YES);done();return;}if(NSProcessInfo.processInfo.systemUptime>=deadline){check(name,NO);done();return;}dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/10),dispatch_get_main_queue(),^{poll(name,condition,deadline,done);});}
static void waitFor(NSString *name,BOOL(^condition)(void),void(^done)(void)){poll(name,condition,NSProcessInfo.processInfo.systemUptime+8,done);}
static void dismiss(LCViewController *root,void(^done)(void)){if(!root.presentedViewController){done();return;}[root dismissViewControllerAnimated:NO completion:done];}
void LCStartPreviewAudit(UIWindow *window){
 if([NSProcessInfo.processInfo.arguments containsObject:@"--audit-login"]){
  auditWindow=window;checks=[NSMutableArray array];[NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
  LCViewController *root=(id)[(UINavigationController *)window.rootViewController topViewController];
  waitFor(@"fresh launch presents login before a server connection",^BOOL{return [root.presentedViewController isKindOfClass:LCLogin.class];},^{
   LCLogin *login=(id)root.presentedViewController;
   UITextField *address=[login valueForKey:@"server"],*password=[login valueForKey:@"password"];UIButton *submit=[login valueForKey:@"submit"];
   [login.view layoutIfNeeded];
   check(@"login exposes the current server and a secure password field",[address.text isEqual:@"http://127.0.0.1:18889"]&&password.secureTextEntry&&login.preferredStatusBarStyle==UIStatusBarStyleLightContent);
   LCLogin *small=[LCLogin new];small.serverAddress=address.text;
   UIView *compact=small.view;compact.frame=CGRectMake(0,0,320,568);[compact setNeedsLayout];[compact layoutIfNeeded];
   UITextField *smallAddress=[small valueForKey:@"server"];UIButton *smallSubmit=[small valueForKey:@"submit"];
   CGRect addressRect=[smallAddress convertRect:smallAddress.bounds toView:compact],submitRect=[smallSubmit convertRect:smallSubmit.bounds toView:compact];
   check(@"address and login button fit a first-generation SE viewport",CGRectGetWidth(compact.bounds)==320&&CGRectGetHeight(compact.bounds)==568&&CGRectContainsRect(compact.bounds,addressRect)&&CGRectContainsRect(compact.bounds,submitRect));
   UIGraphicsBeginImageContextWithOptions(compact.bounds.size,YES,2);
   [compact.layer renderInContext:UIGraphicsGetCurrentContext()];
   UIImage *image=UIGraphicsGetImageFromCurrentImageContext();UIGraphicsEndImageContext();
   [UIImagePNGRepresentation(image) writeToFile:@"/tmp/retro-login-se25.png" atomically:YES];
   address.text=@"http://user:pass@localhost:18890";password.text=@"irrelevant";
   [submit sendActionsForControlEvents:UIControlEventTouchUpInside];check(@"embedded address credentials are rejected before connecting",[[[login valueForKey:@"error"] text] length]>0&&submit.enabled);
   address.text=@"http://localhost:18890/";password.text=@"wrong-fixture-password";
   [submit sendActionsForControlEvents:UIControlEventTouchUpInside];
   waitFor(@"rejected login leaves address editable",^BOOL{return address.enabled&&[[[login valueForKey:@"error"] text] containsString:@"登录未通过"];},^{
    check(@"failed login keeps the saved endpoint",[[NSUserDefaults.standardUserDefaults stringForKey:@"serverURL"] isEqual:@"http://127.0.0.1:18889"]);
    password.text=@"retro-preview-test";[submit sendActionsForControlEvents:UIControlEventTouchUpInside];
    waitFor(@"login reaches the entered server and saves its normalized address",^BOOL{
     return !root.presentedViewController&&[[NSUserDefaults.standardUserDefaults stringForKey:@"serverURL"] isEqual:@"http://localhost:18890"]&&[[root valueForKey:@"rows"] count]>0;
    },^{
     NSData *report=[NSJSONSerialization dataWithJSONObject:checks options:NSJSONWritingPrettyPrinted error:nil];
     [report writeToFile:@"/tmp/retro-login-25.json" atomically:YES];
    });
   });
  });
  return;
 }
 if([NSProcessInfo.processInfo.arguments containsObject:@"--audit-resume"]){
  LCViewController *root=(id)[(UINavigationController *)window.rootViewController topViewController];
  checks=[NSMutableArray array];
  BOOL fallback=[NSProcessInfo.processInfo.arguments containsObject:@"--fallback"];
  BOOL slowOpen=[NSProcessInfo.processInfo.arguments containsObject:@"--slow-socket-open"];
  NSString *expectedTransport=fallback?@"http":@"socket";
  NSTimeInterval start=NSProcessInfo.processInfo.systemUptime;
  if(fallback){
   waitFor(@"cold launch shows the local preview while the network responds",^BOOL{
    return [[root valueForKey:@"showingStartupPreview"] boolValue]&&[[root valueForKey:@"rawItems"] count]>0&&![root valueForKey:@"lastSnapshot"];
   },^{
    UITextView *input=[root valueForKey:@"input"];input.text=@"本机测试：同步后再发送";
    [input.delegate textViewDidChange:input];[root.view layoutIfNeeded];
    check(@"composer can queue a send while syncing",((UIButton *)[root valueForKey:@"sendButton"]).enabled);
    [root send];check(@"queued send stays local until state arrives",[root valueForKey:@"sendAfterSync"]!=nil&&![[root valueForKey:@"awaitingAcknowledgement"] boolValue]);
    [root send];check(@"queued send is cancellable",[root valueForKey:@"sendAfterSync"]==nil);
    [root send];
    check(@"cached timeline remains interactive while syncing",((UITableView *)[root valueForKey:@"table"]).userInteractionEnabled);
    NSDictionary *timing=[NSUserDefaults.standardUserDefaults dictionaryForKey:@"nativeCacheLoadTiming"];
    check(@"first cached screen records separate read and layout durations",timing[@"diskMs"]&&[timing[@"renderMs"] doubleValue]>0&&[timing[@"launchMs"] doubleValue]>=[timing[@"renderMs"] doubleValue]);
    UITableView *timeline=[root valueForKey:@"table"];
    UIView *body=[timeline.visibleCells.lastObject.contentView viewWithTag:102];
    CGPoint bodyPoint=[body convertPoint:CGPointMake(8,8) toView:root.view];
    if(!CGRectContainsPoint(timeline.frame,bodyPoint))bodyPoint=CGPointMake(70,CGRectGetMidY(timeline.frame));
    UIView *hit=[root.view hitTest:bodyPoint withEvent:nil];
    check(@"cached body hit test reaches a scrolling table without a nested text view",
          [body isKindOfClass:UILabel.class]&&[hit isDescendantOfView:timeline]&&timeline.scrollEnabled&&timeline.panGestureRecognizer.enabled);
    CGFloat scrollRange=MAX(0,timeline.contentSize.height-timeline.bounds.size.height);
    [timeline setContentOffset:CGPointMake(0,scrollRange*.30) animated:NO];
    [root.view setNeedsLayout];[root.view layoutIfNeeded];
    check(@"startup layout does not force browsing back to the latest message",
          scrollRange>1&&fabs(timeline.contentOffset.y-scrollRange*.30)<1&&![root valueForKey:@"lastSnapshot"]);
    UIButton *menu=[root valueForKey:@"menuButton"];
    CGPoint menuCenter=[menu convertPoint:CGPointMake(CGRectGetMidX(menu.bounds),CGRectGetMidY(menu.bounds)) toView:root.view];
    hit=[root.view hitTest:menuCenter withEvent:nil];
    [menu sendActionsForControlEvents:UIControlEventTouchUpInside];
    UIViewController *drawer=[root valueForKey:@"openDrawer"];
    check(@"sidebar opens through its control during synchronization",(hit==menu||[hit isDescendantOfView:menu])&&drawer.view.window!=nil);
    [(UIButton *)[drawer valueForKey:@"closeButton"] sendActionsForControlEvents:UIControlEventTouchUpInside];
    CGPoint inputPoint=[input convertPoint:CGPointMake(20,14) toView:root.view];
    hit=[root.view hitTest:inputPoint withEvent:nil];
    BOOL focus=[input becomeFirstResponder];
    check(@"sidebar closes and composer accepts focus before the network responds",
          ![root valueForKey:@"openDrawer"]&&(hit==input||[hit isDescendantOfView:input])&&focus&&![root valueForKey:@"lastSnapshot"]);
    [input resignFirstResponder];
    NSArray *cached=[root valueForKey:@"startupCachedItems"];
    check(@"first paint only lays out the last four cached messages",[[root valueForKey:@"rows"] count]==4&&cached.count>4);
    [timeline setContentOffset:CGPointZero animated:NO];
    [timeline.delegate scrollViewDidEndDragging:timeline willDecelerate:NO];
    check(@"older cached messages can be loaded before synchronization",[[root valueForKey:@"rows"] count]>4&&[[root valueForKey:@"rows"] count]<cached.count);
   });
  }
  waitFor([@"cold launch is restored from " stringByAppendingString:expectedTransport],^BOOL{
   NSDictionary *snapshot=[root valueForKey:@"lastSnapshot"];
   return snapshot&&![[root valueForKey:@"showingStartupPreview"] boolValue]&&[[root valueForKey:@"rawItems"] count]>4&&[snapshot[@"fixtureTransport"] isEqual:(fallback?@"http":@"socket")];
  },^{
   check([expectedTransport stringByAppendingString:@" restores live state within two seconds"],NSProcessInfo.processInfo.systemUptime-start<2);
   if(slowOpen){
    check(@"HTTP restores live state even while socket setup is blocked",![[root valueForKey:@"socket"] isEqual:NSNull.null]&&[[[root valueForKey:@"socket"] valueForKey:@"readyState"] integerValue]==0);
    NSArray *all=[root valueForKey:@"allTimelineRows"],*mounted=[root valueForKey:@"rows"];
    NSUInteger users=0;for(NSDictionary *item in all)if([item[@"kind"] isEqual:@"user"])users++;
    check(@"first live render mounts a window while the counter includes the full history",all.count>80&&mounted.count<=20&&[[root valueForKey:@"timelineTotalUserCount"] unsignedIntegerValue]==users);
    UITableView *table=[root valueForKey:@"table"];[table setContentOffset:CGPointZero animated:NO];
    [table.delegate scrollViewDidEndDragging:table willDecelerate:NO];
    check(@"more live history is accessible without losing the full count",[[root valueForKey:@"rows"] count]>mounted.count&&[[root valueForKey:@"timelineTotalUserCount"] unsignedIntegerValue]==users);
   }
   dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(slowOpen?6:fallback?5:1)*NSEC_PER_SEC),dispatch_get_main_queue(),^{
    [root request:@"GET" path:@"/api/audit" body:nil done:^(id data,NSError *error){
     if(fallback){
      BOOL received=NO;
      for(NSDictionary *row in [root valueForKey:@"rawItems"])if([row[@"text"] isEqual:@"本机测试：同步后再发送"])received=YES;
      check(@"queued draft is sent and acknowledged after synchronization",received&&![root valueForKey:@"sendAfterSync"]&&![[root valueForKey:@"awaitingAcknowledgement"] boolValue]);
     }
     check(@"startup subscribes to the saved thread immediately",!error&&[data[@"subscriptions"] isEqual:@[@"preview-research"]]);
     check(fallback?@"slow socket triggers one HTTP detail request":@"fast socket needs no HTTP detail request",!error&&[data[@"threadReads"] isEqual:(fallback?@[@"detail"]:@[])]);
     NSData *report=[NSJSONSerialization dataWithJSONObject:checks options:NSJSONWritingPrettyPrinted error:nil];
     [report writeToFile:fallback?@"/tmp/native-codex-fallback20.json":@"/tmp/native-codex-socket20.json" atomically:YES];
    }];
   });
  });
  return;
 }
 if(![NSProcessInfo.processInfo.arguments containsObject:@"--audit"])return;
 [UIView setAnimationsEnabled:NO];auditWindow=window;[NSFileManager.defaultManager removeItemAtPath:directory error:nil];checks=[NSMutableArray array];actions=[NSMutableArray array];[NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];LCViewController *root=(id)[(UINavigationController *)window.rootViewController topViewController];__block NSArray *rows;
 asyncAction(^(void(^done)(void)){waitFor(@"thread list loaded",^BOOL{return [[root valueForKey:@"rows"] count]>0;},done);});
 syncAction(^{shot(@"01-threads");check(@"fixture server selected",[[NSUserDefaults.standardUserDefaults stringForKey:@"serverURL"] isEqual:@"http://127.0.0.1:18889"]);rows=[[root valueForKey:@"rows"] copy];[[root valueForKey:@"drafts"] removeAllObjects];[[root valueForKey:@"draftAttachments"] removeAllObjects];[[root valueForKey:@"attachments"] removeAllObjects];[root setValue:@YES forKey:@"dark"];[NSUserDefaults.standardUserDefaults setBool:YES forKey:@"nativeDarkTheme"];[root theme];if(rows.count)[root open:rows[0]];});
 asyncAction(^(void(^done)(void)){waitFor(@"chat snapshot loaded",^BOOL{return [[root valueForKey:@"rawItems"] count]>0;},done);});
 syncAction(^{shot(@"02-chat-dark-bottom");check(@"dark theme selected",[[root valueForKey:@"dark"] boolValue]);UITableView *table=[root valueForKey:@"table"];[table setContentOffset:CGPointZero animated:NO];});
 syncAction(^{shot(@"03-chat-dark-top");UIView *composer=[root valueForKey:@"composer"],*input=[root valueForKey:@"input"];check(@"composer fits viewport",CGRectGetMaxY(composer.frame)<=CGRectGetHeight(root.view.bounds)+.1);check(@"input fits composer",CGRectContainsRect(composer.bounds,input.frame));NSString *source=@"中文😀 ![真实](a(b).png)\n\n```md\n![代码](fake.png)\n```\n`![行内](none.png)`";NSArray *images=LCMarkdownImages(source);check(@"AST excludes code images",images.count==1);check(@"UTF8 image ranges",images.count==1&&[[source substringWithRange:[images[0][@"range"] rangeValue]] isEqual:@"![真实](a(b).png)"]);NSString *rich=LCRichText(@"**bold** _italic_ ~~strike~~ `literal`\n\n- [x] done\n\n| A | B |\n|---|---|\n| 一 | 二 |",YES).string;check(@"native markdown rendered",[rich containsString:@"bold"]&&![rich containsString:@"**"]&&[rich containsString:@"☑"]);NSAttributedString *math=LCRichText(@"公式 \\(x^2\\) 以及 `\\(literal\\)`",YES);check(@"bracketed math excludes code",[math.string containsString:@"\uFFFC"]&&[math.string containsString:@"\\(literal\\)"]);[root toggleTheme];});
 syncAction(^{check(@"light theme selected",![[root valueForKey:@"dark"] boolValue]);shot(@"04-chat-light");UITableView *table=[root valueForKey:@"table"];if([table numberOfRowsInSection:0]>2)[table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:2 inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:NO];});
 syncAction(^{
  NSDictionary *base=[[root valueForKey:@"lastSnapshot"] copy];
  NSMutableDictionary *fixture=[base mutableCopy],*thread=[base[@"thread"] mutableCopy];
  thread[@"status"]=@"running";fixture[@"thread"]=thread;
  NSMutableArray *messages=[base[@"items"] mutableCopy];
  [messages insertObject:@{@"id":@"audit-interim",@"kind":@"agent",@"turnId":@"turn1",@"text":@"正在核对正式结果。",@"createdAt":@"2026-12-25T12:00:00Z"} atIndex:2];
  fixture[@"items"]=messages;
  [root snapshot:fixture];
  UITableView *table=[root valueForKey:@"table"];
  NSIndexPath *header=[NSIndexPath indexPathForRow:1 inSection:0],*detail=[NSIndexPath indexPathForRow:2 inSection:0];
  [table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:NO];
  [root activateProcessControlAtIndex:header];
  shot(@"22-process-group");
  UITableViewCell *first=[table cellForRowAtIndexPath:detail];
  check(@"reasoning starts collapsed",first&&[first.contentView viewWithTag:303].hidden);
  NSArray *expanded=[root valueForKey:@"rows"];
  check(@"intermediate reply stays in process group",[expanded[3][@"nativeProcessGroup"] isEqual:@"r1"]&&[expanded[3][@"id"] isEqual:@"audit-interim"]);
  check(@"running composer includes stop and execution settings",!((UIButton *)[root valueForKey:@"stopButton"]).hidden&&![[root valueForKey:@"settingsButton"] viewWithTag:201].hidden);
  [root activateProcessControlAtIndex:detail];
  shot(@"23-process-reasoning");
  check(@"reasoning expands in place",![[table cellForRowAtIndexPath:detail].contentView viewWithTag:303].hidden);
  [root activateProcessControlAtIndex:detail];
  check(@"reasoning can collapse",[[table cellForRowAtIndexPath:detail].contentView viewWithTag:303].hidden);
  [root activateProcessControlAtIndex:header];
  check(@"process group can collapse",[[root valueForKey:@"rows"] count]<expanded.count);
  [root snapshot:base];
 });
 __block NSDictionary *beforeHistory;
 syncAction(^{
  beforeHistory=[[root valueForKey:@"lastSnapshot"] copy];
  NSMutableDictionary *fixture=[beforeHistory mutableCopy];
  fixture[@"items"]=[@[@{@"id":@"audit-old-user",@"turnId":@"audit-old",@"kind":@"user",@"text":@"历史请求",@"deferredProcess":@YES}] arrayByAddingObjectsFromArray:beforeHistory[@"items"]];
  [root snapshot:fixture];
  [root activateProcessControlAtIndex:[NSIndexPath indexPathForRow:1 inSection:0]];
 });
 asyncAction(^(void(^done)(void)){waitFor(@"history automatically loads with no empty cursor",^BOOL{
  return [[[[root valueForKey:@"processPages"] objectForKey:@"preview-research/audit-old"] objectForKey:@"nextCursor"] isEqual:@"page+a/b="];
 },done);});
 syncAction(^{
  NSArray *rows=[root valueForKey:@"rows"];
  NSUInteger next=[rows indexOfObjectPassingTest:^BOOL(NSDictionary *row,NSUInteger i,BOOL *stop){return [row[@"turnId"] isEqual:@"audit-old"]&&[row[@"nativeDeferred"] boolValue];}];
  if(next!=NSNotFound)[root activateProcessControlAtIndex:[NSIndexPath indexPathForRow:next inSection:0]];
 });
 asyncAction(^(void(^done)(void)){waitFor(@"history follows encoded cursor and retains both pages",^BOOL{
  NSDictionary *page=[[root valueForKey:@"processPages"] objectForKey:@"preview-research/audit-old"];
  NSArray *items=page[@"items"];
  return page[@"nextCursor"]==NSNull.null&&items.count==2&&[items[0][@"id"] isEqual:@"audit-earliest"]&&[items[1][@"id"] isEqual:@"audit-newest"];
 },done);});
 syncAction(^{shot(@"24-historical-process");[root snapshot:beforeHistory];});
 syncAction(^{
  NSMutableDictionary *fixture=[beforeHistory mutableCopy];
  NSMutableArray *messages=[NSMutableArray array];
  for(NSUInteger i=0;i<89;i++){
   NSString *turn=[NSString stringWithFormat:@"stress-%lu",(unsigned long)i];
   [messages addObject:@{@"id":turn,@"kind":@"user",@"turnId":turn,@"text":@"历史消息"}];
   if(i==44)for(NSUInteger j=0;j<60;j++)[messages addObject:@{@"id":[NSString stringWithFormat:@"entry-%lu",(unsigned long)j],@"kind":@"command",@"turnId":turn,@"command":@"pwd"}];
   [messages addObject:@{@"id":[turn stringByAppendingString:@"-answer"],@"kind":@"agent",@"turnId":turn,@"status":@"final_answer",@"text":@"历史回复"}];
  }
  fixture[@"items"]=messages;
  [root snapshot:fixture];
  UITableView *table=[root valueForKey:@"table"];
  NSIndexPath *heading=[NSIndexPath indexPathForRow:89 inSection:0];
  [table scrollToRowAtIndexPath:heading atScrollPosition:UITableViewScrollPositionTop animated:NO];
  [table layoutIfNeeded];
  NSIndexPath *themeAnchor=[[table.indexPathsForVisibleRows sortedArrayUsingSelector:@selector(compare:)] firstObject];
  CGFloat inset=table.contentOffset.y-CGRectGetMinY([table rectForRowAtIndexPath:themeAnchor]);NSArray *beforeRows=[root valueForKey:@"rows"];
  [root toggleTheme];[root toggleTheme];[table layoutIfNeeded];
  CGFloat afterInset=table.contentOffset.y-CGRectGetMinY([table rectForRowAtIndexPath:themeAnchor]);
  check(@"theme switches preserve long timeline and scroll position",[root valueForKey:@"rows"]==beforeRows&&[table.indexPathsForVisibleRows containsObject:themeAnchor]&&fabs(afterInset-inset)<4);
  NSUInteger closed=[[root valueForKey:@"rows"] count];BOOL preserved=YES;
  for(int i=0;i<20;i++){
   [root activateProcessControlAtIndex:heading];
   [table layoutIfNeeded];
   preserved&=[[root valueForKey:@"rows"] count]==closed+61;
   [root activateProcessControlAtIndex:heading];
   [table layoutIfNeeded];
   preserved&=[[root valueForKey:@"rows"] count]==closed;
  }
  check(@"20 fold cycles preserve all 89 user rows",preserved&&[[root valueForKey:@"timelineUserRows"] count]==89);
  UITableViewCell *cell=[table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:90 inSection:0]];
  UIButton *branch=[cell.contentView viewWithTag:104];
  if(branch)[branch sendActionsForControlEvents:UIControlEventTouchUpInside];
  else [root branchAt:messages[0]];
 });
 asyncAction(^(void(^done)(void)){waitFor(@"branch button opens confirmation sheet directly",^BOOL{
  return [root.presentedViewController isKindOfClass:LCBranchSheet.class]&&root.presentedViewController.view.window!=nil;
 },done);});
 syncAction(^{
  shot(@"25-branch-sheet");LCBranchSheet *sheet=(id)root.presentedViewController;
  if([sheet isKindOfClass:LCBranchSheet.class]){
   UIView *shade=sheet.view.subviews.firstObject;
   check(@"branch backdrop keeps presenting chat visible",sheet.modalPresentationStyle==UIModalPresentationOverFullScreen&&CGColorGetAlpha(sheet.view.backgroundColor.CGColor)==0&&CGColorGetAlpha(shade.backgroundColor.CGColor)<.5);
   UIButton *first=[sheet valueForKey:@"before"];[first sendActionsForControlEvents:UIControlEventTouchUpInside];
   check(@"branch can select before current turn",!sheet.keepTurn);
   UIButton *second=[sheet valueForKey:@"after"];[second sendActionsForControlEvents:UIControlEventTouchUpInside];
   check(@"branch can retain current turn",sheet.keepTurn);
   check(@"branch options and confirmation fit narrow screen",CGRectGetMaxX(((UIButton *)[sheet valueForKey:@"confirm"]).frame)<=CGRectGetWidth(((UIView *)[sheet valueForKey:@"sheet"]).bounds));
  }
 });
 asyncAction(^(void(^done)(void)){dismiss(root,^{[root snapshot:beforeHistory];done();});});
 asyncAction(^(void(^done)(void)){waitFor(@"native Mermaid rendered",^BOOL{return LCDiagramImage(@"flowchart LR\nA[数据] --> B[分析]\nB --> C[结果]\n",YES,nil)!=nil;},done);});
 syncAction(^{shot(@"13-markdown-table-math-diagram");[root toggleTheme];[root executionSettings];});
 asyncAction(^(void(^done)(void)){waitFor(@"execution settings attached",^BOOL{return root.presentedViewController.view.window!=nil;},done);});
 syncAction(^{
  shot(@"05-execution-settings");LCForm *form=(id)[(UINavigationController *)root.presentedViewController topViewController];
  check(@"execution panel exposes scope and permissions summary",[[form valueForKey:@"scopeBadge"] text].length>0&&[form.fields.lastObject[@"summary"] length]>0);
  UIButton *reset=[form valueForKey:@"cancelButton"];
  BOOL hasOverride=[form.values[@"effort"] length]||[form.values[@"serviceTier"] length]||[form.values[@"mode"] length];
  check(@"reset button follows explicit overrides",reset.enabled==hasOverride);
  UINavigationController *nav=(id)root.presentedViewController;
  void(^openPermissions)(LCForm *)=form.fields.lastObject[@"action"];openPermissions(form);
  LCForm *permissions=(id)nav.topViewController;
  check(@"permissions opens without replacing the presented controller",root.presentedViewController==nav&&permissions!=form&&permissions.floating);
 });
 asyncAction(^(void(^done)(void)){waitFor(@"nested permissions view is visible",^BOOL{
  UINavigationController *nav=(id)root.presentedViewController;
  return [nav isKindOfClass:UINavigationController.class]&&[nav.topViewController isKindOfClass:LCForm.class]&&((LCForm *)nav.topViewController).floating&&nav.topViewController.view.window!=nil;
 },done);});
 syncAction(^{
  UINavigationController *nav=(id)root.presentedViewController;
  [[nav.topViewController valueForKey:@"closeButton"] sendActionsForControlEvents:UIControlEventTouchUpInside];
 });
 asyncAction(^(void(^done)(void)){waitFor(@"permissions returns directly to execution settings",^BOOL{
  UINavigationController *nav=(id)root.presentedViewController;
  return [nav isKindOfClass:UINavigationController.class]&&nav.viewControllers.count==1&&[nav.topViewController isKindOfClass:LCForm.class]&&[((LCForm *)nav.topViewController).heading hasPrefix:@"执行设置"];
 },done);
 });
 asyncAction(^(void(^done)(void)){dismiss(root,^{[root create];waitFor(@"new thread attached",^BOOL{return root.presentedViewController.view.window!=nil;},done);});});
 syncAction(^{shot(@"06-create-thread");LCForm *form=(id)[(UINavigationController *)root.presentedViewController topViewController];check(@"embedded directory exists",form.directoryLoad!=nil);check(@"directory starts at HDD",[form.values[@"cwd"] isEqual:@"/mnt/HDD"]);});
 asyncAction(^(void(^done)(void)){dismiss(root,^{[root permissions];waitFor(@"permissions attached",^BOOL{return root.presentedViewController.view.window!=nil;},done);});});
 syncAction(^{
  LCForm *panel=(id)root.presentedViewController;
  check(@"permissions is a transparent overlay", [panel isKindOfClass:LCForm.class]&&panel.floating&&panel.modalPresentationStyle==UIModalPresentationOverFullScreen&&CGColorGetAlpha(panel.view.backgroundColor.CGColor)==0);
  shot(@"07-permissions");
  UIButton *close=[panel valueForKey:@"closeButton"];
  [close sendActionsForControlEvents:UIControlEventTouchUpInside];
 });
 asyncAction(^(void(^done)(void)){waitFor(@"permissions close returns to the chat",^BOOL{return !root.presentedViewController&&[[root valueForKey:@"mode"] isEqual:@"chat"];},done);});
 asyncAction(^(void(^done)(void)){dismiss(root,^{[root goal];waitFor(@"goal attached",^BOOL{return root.presentedViewController.view.window!=nil;},done);});});
 syncAction(^{shot(@"08-goal");});
 asyncAction(^(void(^done)(void)){dismiss(root,^{[root files:@"/mnt/HDD"];waitFor(@"file listing loaded",^BOOL{return [[root valueForKey:@"mode"] isEqual:@"files"]&&[[root valueForKey:@"rows"] count]>2;},done);});});
 syncAction(^{shot(@"09-files");[root download:@{@"path":@"/mnt/HDD/readme.md",@"name":@"readme.md"}];});
 asyncAction(^(void(^done)(void)){waitFor(@"markdown preview attached",^BOOL{return [NSStringFromClass(root.presentedViewController.class) isEqual:@"LCPreview"]&&root.presentedViewController.view.window!=nil;},done);});
 asyncAction(^(void(^done)(void)){waitFor(@"markdown local image loaded",^BOOL{return [[root.presentedViewController valueForKey:@"markdownImages"] count]==1;},done);});
 syncAction(^{shot(@"10-markdown-preview");UITextView *text=[root.presentedViewController valueForKey:@"text"];check(@"markdown content loaded",[text.text containsString:@"原生文本预览"]);});
 asyncAction(^(void(^done)(void)){dismiss(root,^{[root download:@{@"path":@"/mnt/HDD/sample.pdf",@"name":@"sample.pdf"}];waitFor(@"PDF preview attached",^BOOL{return [NSStringFromClass(root.presentedViewController.class) isEqual:@"LCPreview"]&&root.presentedViewController.view.window!=nil;},done);});});
 syncAction(^{shot(@"11-pdf-preview");check(@"PDF page loaded",[[root.presentedViewController valueForKey:@"pages"] count]==1);});
 asyncAction(^(void(^done)(void)){dismiss(root,^{if(rows.count)[root open:rows[0]];waitFor(@"chat restored",^BOOL{return [[root valueForKey:@"mode"] isEqual:@"chat"]&&root.view.window!=nil;},done);});});
 syncAction(^{[root showDrawer];});
 syncAction(^{
  shot(@"12-thread-drawer");
  LCThreadDrawer *drawer=[root valueForKey:@"openDrawer"];
  check(@"drawer uses cached rows on first presentation",[[drawer valueForKey:@"rows"] count]>0);
  [drawer performSelector:@selector(close)];
  [root showDrawer];drawer=[root valueForKey:@"openDrawer"];
  check(@"drawer can reopen with cached content",[[drawer valueForKey:@"rows"] count]>0);
  [drawer performSelector:@selector(close)];
 });
 syncAction(^{[root openContext:@"plan"];});
 asyncAction(^(void(^done)(void)){waitFor(@"context attached",^BOOL{return [root.presentedViewController isKindOfClass:LCContextPanel.class]&&root.presentedViewController.view.window!=nil;},done);});
 for(NSString *tab in @[@"plan",@"diff",@"files",@"terminal",@"usage",@"queue",@"status",@"goal"]){
  syncAction(^{LCContextPanel *context=(id)root.presentedViewController;if(![context isKindOfClass:LCContextPanel.class])return;context.selectedTab=tab;[context performSelector:@selector(loadTab)];});
  asyncAction(^(void(^done)(void)){waitFor([@"context content " stringByAppendingString:tab],^BOOL{LCContextPanel *context=(id)root.presentedViewController;if(![context isKindOfClass:LCContextPanel.class])return NO;UIViewController *child=[context valueForKey:@"child"];if([tab isEqual:@"queue"])return [child.view respondsToSelector:@selector(tap:)]&&[[child.view valueForKey:@"cards"] count]==2;if([tab isEqual:@"files"])return [child respondsToSelector:@selector(upload)]&&[[[child valueForKey:@"directory"] valueForKey:@"entries"] count]>0;if([tab isEqual:@"status"])return [child isKindOfClass:LCForm.class]&&![[((LCForm *)child).values allValues] containsObject:@"正在读取…"];return child.view.window!=nil;},done);});
  syncAction(^{shot([@"context-" stringByAppendingString:tab]);});
 }
 syncAction(^{
  LCContextPanel *context=(id)root.presentedViewController;
  if(![context isKindOfClass:LCContextPanel.class]){check(@"terminal context exists",NO);return;}
  context.selectedTab=@"terminal";[context performSelector:@selector(loadTab)];
  LCTerminal *terminal=[context valueForKey:@"child"];
  if(![terminal isKindOfClass:LCTerminal.class]){check(@"terminal controller exists",NO);return;}
  shot(@"26-command-panel");
  CGFloat red=0;
  BOOL dark=[NSUserDefaults.standardUserDefaults boolForKey:@"nativeDarkTheme"];
  check(@"terminal follows active palette",[terminal.view.backgroundColor getRed:&red green:NULL blue:NULL alpha:NULL]&&(dark?red<.3:red>.8));
  check(@"terminal idle state disables run and shows working directory",!((UIButton *)[terminal valueForKey:@"run"]).enabled&&[((UITextField *)[terminal valueForKey:@"cwd"]).text isEqual:@"/mnt/HDD/Codex"]);
  UITextView *command=[terminal valueForKey:@"command"];command.text=@"printf fixture";[command.delegate textViewDidChange:command];
  [[terminal valueForKey:@"run"] sendActionsForControlEvents:UIControlEventTouchUpInside];
 });
 asyncAction(^(void(^done)(void)){waitFor(@"terminal renders mock command output",^BOOL{
  if(![root.presentedViewController isKindOfClass:LCContextPanel.class])return NO;
  LCTerminal *terminal=[root.presentedViewController valueForKey:@"child"];
  if(![terminal isKindOfClass:LCTerminal.class])return NO;
  return [[(UITextView *)[terminal valueForKey:@"output"] text] containsString:@"没有执行任何系统命令"];
 },done);});
 asyncAction(^(void(^done)(void)){dismiss(root,done);});
 syncAction(^{UITextView *input=[root valueForKey:@"input"];input.text=@"仅本地测试：核对原生消息确认和草稿。";[root send];});
 asyncAction(^(void(^done)(void)){waitFor(@"fixture send acknowledged",^BOOL{if([[root valueForKey:@"awaitingAcknowledgement"] boolValue])return NO;for(NSDictionary *item in [root valueForKey:@"rawItems"])if([item[@"text"] isEqual:@"仅本地测试：核对原生消息确认和草稿。"])return YES;return NO;},done);});
 syncAction(^{check(@"acknowledged draft cleared",((UITextView *)[root valueForKey:@"input"]).text.length==0);shot(@"14-fixture-send");[root appSettings];});
 asyncAction(^(void(^done)(void)){waitFor(@"settings attached",^BOOL{return [NSStringFromClass(root.presentedViewController.class) isEqual:@"LCSettingsPanel"]&&root.presentedViewController.view.window!=nil;},done);});
 syncAction(^{shot(@"15-settings");check(@"settings controls loaded",[root.presentedViewController valueForKey:@"modelButton"]!=nil);});
 asyncAction(^(void(^done)(void)){dismiss(root,^{NSURL *file=[NSURL fileURLWithPath:@"/tmp/native-audit-attachment.txt"];[@"Harmless local fixture attachment" writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:nil];[root documentPicker:nil didPickDocumentAtURL:file];waitFor(@"HTTP 201 upload accepted",^BOOL{return [[root valueForKey:@"attachments"] count]==1&&[[root valueForKey:@"uploadsInFlight"] unsignedIntegerValue]==0;},done);});});
 syncAction(^{check(@"upload MIME detected",[[[root valueForKey:@"attachments"] firstObject][@"mime"] isEqual:@"text/plain"]);shot(@"16-attachment");[root setValue:@"audit-edit" forKey:@"editingItemID"];((UITextView *)[root valueForKey:@"input"]).text=@"编辑最近消息";[root.view setNeedsLayout];});
 syncAction(^{shot(@"17-edit-message");check(@"edit chip visible",!((UIView *)[root valueForKey:@"editingChip"]).hidden);[root cancelEdit];check(@"edit cancelled",[root valueForKey:@"editingItemID"]==nil);NSMutableDictionary *snapshot=[[root valueForKey:@"lastSnapshot"] mutableCopy];snapshot[@"pendingRequests"]=@[@{@"id":@"fixture-approval",@"kind":@"command",@"title":@"本机测试审批",@"command":@"echo fixture; not executed"}];[root snapshot:snapshot];[root.view layoutIfNeeded];});
 syncAction(^{LCApprovalBanner *banner=[root valueForKey:@"approvalBanner"];check(@"approval visible",!banner.hidden&&banner.frame.size.height>0);UIView *composer=[root valueForKey:@"composer"];check(@"approval above composer",CGRectGetMaxY(banner.frame)<=composer.frame.origin.y);shot(@"18-approval");[root respondToRequest:banner.request accepted:YES];[root respondToRequest:@{@"id":@"fixture-permissions",@"kind":@"permissions",@"permissions":@{@"network":NSNull.null,@"fileSystem":@{@"read":@[@"/fixture"]}}} accepted:YES];[root respondToRequest:@{@"id":@"fixture-question",@"kind":@"user_input"} accepted:NO];[root respondToRequest:@{@"id":@"fixture-elicitation",@"kind":@"elicitation"} accepted:NO];});
 asyncAction(^(void(^done)(void)){[root request:@"GET" path:@"/api/audit" body:nil done:^(id data,NSError *error){NSArray *responses=data[@"responses"];check(@"four fixture replies",!error&&responses.count==4);if(responses.count==4){check(@"command approval payload",[responses[0][@"response"][@"decision"] isEqual:@"accept"]);check(@"null permission filtered",responses[1][@"response"][@"permissions"][@"network"]==nil);check(@"question skip payload",[responses[2][@"response"][@"answers"] count]==0);check(@"elicitation decline payload",[responses[3][@"response"][@"action"] isEqual:@"decline"]);}done();}];});
 syncAction(^{if(rows.count>1)[root open:rows[1]];});
 asyncAction(^(void(^done)(void)){waitFor(@"two recent threads have protected local snapshots",^BOOL{
  NSURL *file=[root valueForKey:@"startupCacheURL"];NSDictionary *saved=[NSDictionary dictionaryWithContentsOfURL:file];
  NSArray *entries=saved[@"entries"];return entries.count>=2&&[entries[0][@"thread"][@"id"] isEqual:@"preview-other"];
 },done);});
 syncAction(^{[root appSettings];});
 asyncAction(^(void(^done)(void)){waitFor(@"settings shows actual cache usage",^BOOL{
  UIViewController *settings=root.presentedViewController;
  return [NSStringFromClass(settings.class) isEqual:@"LCSettingsPanel"]&&((UIButton *)[settings valueForKey:@"clearCacheButton"]).enabled&&![[[settings valueForKey:@"cacheUsage"] text] containsString:@"正在读取"];
 },done);});
 asyncAction(^(void(^done)(void)){
  void(^limit)(NSUInteger,void(^)(NSError *))=[root.presentedViewController valueForKey:@"cacheLimitChanged"];
  limit(1,^(NSError *error){
   NSURL *file=[root valueForKey:@"startupCacheURL"];NSDictionary *attrs=[NSFileManager.defaultManager attributesOfItemAtPath:file.path error:nil];
   check(@"custom cache limit is persisted and applied",!error&&[NSUserDefaults.standardUserDefaults integerForKey:@"nativeCacheLimitMiB"]==1&&[attrs fileSize]>0&&[attrs fileSize]<=1024*1024);
   done();
  });
 });
 asyncAction(^(void(^done)(void)){
  void(^clear)(void(^)(NSError *))=[root.presentedViewController valueForKey:@"clearCache"];
  if(!clear){check(@"clear removes local snapshots and preserves current conversation",NO);done();return;}
  clear(^(NSError *error){
   NSURL *file=[root valueForKey:@"startupCacheURL"];
   check(@"clear removes local snapshots and preserves current conversation",!error&&![NSFileManager.defaultManager fileExistsAtPath:file.path]&&[root valueForKey:@"lastSnapshot"]!=nil);
   dismiss(root,^{[root setValue:@NO forKey:@"pauseCacheWrites"];[root open:rows.firstObject];done();});
  });
 });
 asyncAction(^(void(^done)(void)){waitFor(@"cache repopulates when enabled",^BOOL{
  return [NSFileManager.defaultManager fileExistsAtPath:((NSURL *)[root valueForKey:@"startupCacheURL"]).path];
 },done);});
 syncAction(^{[root appSettings];});
 asyncAction(^(void(^done)(void)){waitFor(@"settings is visible before logout",^BOOL{
  return [NSStringFromClass(root.presentedViewController.class) isEqual:@"LCSettingsPanel"]&&root.presentedViewController.view.window!=nil;
 },done);});
 syncAction(^{[[root.presentedViewController valueForKey:@"logoutButton"] sendActionsForControlEvents:UIControlEventTouchUpInside];});
 asyncAction(^(void(^done)(void)){waitFor(@"logout purges the cache and forgets the last thread",^BOOL{
  return [[root valueForKey:@"cacheAuthBlocked"] boolValue]&&![NSFileManager.defaultManager fileExistsAtPath:((NSURL *)[root valueForKey:@"startupCacheURL"]).path]&&![NSUserDefaults.standardUserDefaults stringForKey:@"nativeLastThread"];
 },done);});
 syncAction(^{NSDictionary *report=@{@"platform":@"Mac Catalyst; same UIKit sources; not an iOS 10 device test",@"checks":checks,@"completed":@YES};[[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted error:nil] writeToFile:[directory stringByAppendingPathComponent:@"report.json"] atomically:YES];[NSFileManager.defaultManager removeItemAtPath:@"/tmp/native-audit-attachment.txt" error:nil];});next();
}
#endif
