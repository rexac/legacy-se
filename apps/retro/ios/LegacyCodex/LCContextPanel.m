#import "LCContextPanel.h"
#import "LCForm.h"
#import "LCIcon.h"
#import "LCGoalPanel.h"
#import "LCDirectoryView.h"
#import "LCTerminal.h"
static NSString *str(id value){return [value isKindOfClass:NSString.class]?value:@"";}
static NSString *encoded(NSString *value){return [value stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet];}
@interface LCContextFiles : UIViewController <UIDocumentPickerDelegate>
@property(nonatomic,strong) LCDirectoryView *directory;
@property(nonatomic,strong) UIButton *mkdirButton;
@property(nonatomic,strong) UIButton *uploadButton;
@property(nonatomic,strong) UILabel *status;
@property(nonatomic,copy) void(^request)(NSString *,NSString *,id,void(^)(id,NSError *));
@property(nonatomic,copy) void(^uploadFile)(NSURL *,NSString *,void(^)(NSError *));
@end
@implementation LCContextFiles
- (void)viewDidLoad {[super viewDidLoad];self.view.tintColor=[UIColor colorWithRed:.45 green:.64 blue:.9 alpha:1];self.mkdirButton=[UIButton buttonWithType:UIButtonTypeSystem];[self.mkdirButton setTitle:@"新建文件夹" forState:UIControlStateNormal];[self.mkdirButton addTarget:self action:@selector(mkdir) forControlEvents:UIControlEventTouchUpInside];self.uploadButton=[UIButton buttonWithType:UIButtonTypeSystem];[self.uploadButton setTitle:@"上传文件" forState:UIControlStateNormal];[self.uploadButton addTarget:self action:@selector(upload) forControlEvents:UIControlEventTouchUpInside];for(UIButton *button in @[self.mkdirButton,self.uploadButton]){button.titleLabel.font=[UIFont systemFontOfSize:11];[self.view addSubview:button];}self.status=[UILabel new];self.status.font=[UIFont systemFontOfSize:10];self.status.textColor=UIColor.grayColor;self.status.numberOfLines=2;[self.view addSubview:self.status];[self.view addSubview:self.directory];}
- (void)viewDidLayoutSubviews {[super viewDidLayoutSubviews];CGFloat w=self.view.bounds.size.width,h=self.view.bounds.size.height;self.mkdirButton.frame=CGRectMake(12,0,88,36);self.uploadButton.frame=CGRectMake(102,0,76,36);self.status.frame=CGRectMake(184,0,MAX(0,w-196),36);self.directory.frame=CGRectMake(12,40,w-24,MAX(0,h-52));}
- (void)mkdir {LCForm *form=[[LCForm alloc]initWithStyle:UITableViewStyleGrouped];form.heading=@"新建文件夹";form.fields=@[@{@"key":@"name",@"label":@"文件夹名称"}];form.values=[@{@"name":@""} mutableCopy];form.validate=^NSString *(NSDictionary *values){NSString *name=str(values[@"name"]);return !name.length||[name containsString:@"/"]||[name isEqual:@"."]||[name isEqual:@".."]?@"请输入有效的文件夹名称":nil;};__weak typeof(self) weak=self;form.commit=^(NSDictionary *values,void(^done)(NSError *)){weak.request(@"POST",@"/api/fs/directories",@{@"parent":weak.directory.path,@"name":values[@"name"]},^(id data,NSError *error){done(error);});};form.save=^(NSDictionary *values){[weak.directory refresh];};UINavigationController *nav=[[UINavigationController alloc]initWithRootViewController:form];nav.modalPresentationStyle=UIModalPresentationOverFullScreen;[self presentViewController:nav animated:YES completion:nil];}
- (void)upload {UIDocumentPickerViewController *picker=[[UIDocumentPickerViewController alloc]initWithDocumentTypes:@[@"public.item"] inMode:UIDocumentPickerModeImport];picker.delegate=self;[self presentViewController:picker animated:YES completion:nil];}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url {if(!self.uploadFile)return;self.uploadButton.enabled=NO;self.mkdirButton.enabled=NO;self.status.text=@"正在上传…";NSString *path=self.directory.path;__weak typeof(self) weak=self;self.uploadFile(url,path,^(NSError *error){weak.uploadButton.enabled=YES;weak.mkdirButton.enabled=YES;weak.status.text=error?error.localizedDescription:@"上传完成";if(!error)[weak.directory refresh];});}
@end
@interface LCQueueList : UIScrollView
@property(nonatomic,strong) NSArray *entries;
@property(nonatomic,strong) NSMutableArray *cards;
@property(nonatomic) BOOL dark;
@property(nonatomic,copy) void(^action)(NSDictionary *,NSString *);
- (void)render;
@end
@implementation LCQueueList
- (void)render {for(UIView *view in self.subviews)[view removeFromSuperview];self.cards=[NSMutableArray array];for(NSUInteger i=0;i<self.entries.count;i++){NSDictionary *entry=self.entries[i];UIView *card=[UIView new];card.layer.borderWidth=.5;card.layer.cornerRadius=6;card.layer.borderColor=(self.dark?[UIColor colorWithWhite:.24 alpha:1]:[UIColor colorWithWhite:.82 alpha:1]).CGColor;UILabel *label=[UILabel new];label.tag=1;label.text=[NSString stringWithFormat:@"#%lu  %@\n%@",(unsigned long)i+1,str(entry[@"model"]),str(entry[@"text"]).length?entry[@"text"]:@"仅附件"];label.font=[UIFont systemFontOfSize:12];label.numberOfLines=0;label.textColor=self.dark?[UIColor colorWithWhite:.86 alpha:1]:UIColor.darkTextColor;[card addSubview:label];NSArray *titles=@[@"编辑",@"上移",@"下移",@"移除"];for(NSUInteger j=0;j<titles.count;j++){UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];button.tag=10+j;button.accessibilityIdentifier=[NSString stringWithFormat:@"%lu:%lu",(unsigned long)i,(unsigned long)j];[button setTitle:titles[j] forState:UIControlStateNormal];button.titleLabel.font=[UIFont systemFontOfSize:11];button.enabled=!(j==1&&i==0)&&!(j==2&&i+1==self.entries.count);[button addTarget:self action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];[card addSubview:button];}[self addSubview:card];[self.cards addObject:card];}[self setNeedsLayout];}
- (void)layoutSubviews {[super layoutSubviews];CGFloat width=self.bounds.size.width-28,y=14;for(UIView *card in self.cards){UILabel *label=[card viewWithTag:1];CGFloat height=ceil([label sizeThatFits:CGSizeMake(MAX(1,width-24),CGFLOAT_MAX)].height);card.frame=CGRectMake(14,y,width,height+62);label.frame=CGRectMake(12,10,width-24,height);for(NSUInteger j=0;j<4;j++)[card viewWithTag:10+j].frame=CGRectMake(8+j*(width-16)/4,height+22,(width-16)/4,32);y+=height+74;}self.contentSize=CGSizeMake(self.bounds.size.width,y);}
- (void)tap:(UIButton *)button {NSArray *parts=[button.accessibilityIdentifier componentsSeparatedByString:@":"];NSUInteger index=[parts[0] integerValue],action=[parts[1] integerValue];if(index<self.entries.count&&self.action)self.action(self.entries[index],@[@"edit",@"up",@"down",@"delete"][action]);}
@end
@interface LCUsageView : UIScrollView
@property(nonatomic,strong) NSDictionary *snapshot;
@property(nonatomic) BOOL dark;
@property(nonatomic,strong) NSMutableArray *elements;
@property(nonatomic,copy) void(^compact)(void);
- (void)render;
@end
@implementation LCUsageView
- (void)addLine:(NSString *)text size:(CGFloat)size muted:(BOOL)muted {UILabel *label=[UILabel new];label.text=text;label.numberOfLines=0;label.font=size>=16?[UIFont boldSystemFontOfSize:size]:[UIFont systemFontOfSize:size];label.textColor=muted?UIColor.grayColor:self.dark?[UIColor colorWithWhite:.86 alpha:1]:UIColor.darkTextColor;[self addSubview:label];[self.elements addObject:label];}
- (NSString *)number:(id)value {if(![value isKindOfClass:NSNumber.class])return @"--";NSNumberFormatter *format=[NSNumberFormatter new];format.numberStyle=NSNumberFormatterDecimalStyle;return [format stringFromNumber:value];}
- (void)render {for(UIView *view in self.subviews)[view removeFromSuperview];self.elements=[NSMutableArray array];NSDictionary *usage=self.snapshot[@"tokenUsage"],*last=usage[@"last"],*thread=self.snapshot[@"thread"];double capacity=[usage[@"modelContextWindow"] doubleValue];BOOL known=capacity>0&&[last[@"total"] isKindOfClass:NSNumber.class];[self addLine:@"上下文压力" size:14 muted:NO];[self addLine:known?[NSString stringWithFormat:@"%.0f%%",100*[last[@"total"] doubleValue]/capacity]:@"--" size:32 muted:NO];if(known){UIProgressView *progress=[[UIProgressView alloc]initWithProgressViewStyle:UIProgressViewStyleDefault];progress.progress=MIN(1,[last[@"total"] doubleValue]/capacity);[self addSubview:progress];[self.elements addObject:progress];}[self addLine:@"最近一轮总 Token / 模型上下文容量（估算，不是账户配额）" size:11 muted:YES];[self addLine:[@"最近一轮                 " stringByAppendingString:[self number:last[@"total"]]] size:12 muted:NO];[self addLine:[@"模型容量                 " stringByAppendingString:[self number:usage[@"modelContextWindow"]]] size:12 muted:NO];[self addLine:@"线程累计用量" size:14 muted:NO];for(NSArray *entry in @[@[@"total",@"总量"],@[@"input",@"输入"],@[@"output",@"输出"],@[@"cachedInput",@"缓存输入"],@[@"reasoningOutput",@"推理输出"]])[self addLine:[NSString stringWithFormat:@"%@                 %@",entry[1],[self number:usage[entry[0]]]] size:12 muted:NO];UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];[button setTitle:@"压缩上下文" forState:UIControlStateNormal];button.titleLabel.font=[UIFont systemFontOfSize:12];button.layer.cornerRadius=6;button.layer.borderWidth=.5;button.layer.borderColor=UIColor.grayColor.CGColor;[button addTarget:self action:@selector(performCompact) forControlEvents:UIControlEventTouchUpInside];button.enabled=[thread[@"canRetry"] boolValue]&&![@[@"running",@"waiting_approval",@"waiting_input"] containsObject:thread[@"status"]?:@""]&&![self.snapshot[@"compaction"] isEqual:@"running"];[self addSubview:button];[self.elements addObject:button];[self addLine:[self.snapshot[@"compaction"] isEqual:@"running"]?@"正在压缩…":@"仅空闲、由控制台持有且无排队指令的线程可操作。" size:11 muted:YES];[self addLine:@"当前运行设置" size:14 muted:NO];NSDictionary *runtime=thread[@"runtimeSettings"];for(NSArray *entry in @[@[@"model",@"模型"],@[@"modelProvider",@"提供商"],@[@"effort",@"推理"],@[@"serviceTier",@"速度"],@[@"mode",@"模式"],@[@"approvalPolicy",@"审批"],@[@"sandbox",@"沙箱"]])[self addLine:[NSString stringWithFormat:@"%@    %@",entry[1],str(runtime[entry[0]]).length?runtime[entry[0]]:@"未提供"] size:12 muted:NO];[self setNeedsLayout];}
- (void)layoutSubviews {[super layoutSubviews];CGFloat y=16,w=MAX(1,self.bounds.size.width-32);for(UIView *element in self.elements){CGFloat h=[element isKindOfClass:UIProgressView.class]?4:[element isKindOfClass:UIButton.class]?34:ceil([element sizeThatFits:CGSizeMake(w,CGFLOAT_MAX)].height);element.frame=CGRectMake(16,y,w,h);y+=h+13;}self.contentSize=CGSizeMake(self.bounds.size.width,y+12);}
- (void)performCompact {if(self.compact)self.compact();}
@end
@interface LCContextPanel ()
@property(nonatomic,strong) UIView *card;
@property(nonatomic,strong) UILabel *heading;
@property(nonatomic,strong) UIButton *closeButton;
@property(nonatomic,strong) UIView *tabBorder;
@property(nonatomic,strong) UIView *tabIndicator;
@property(nonatomic,strong) LCTerminal *terminal;
@property(nonatomic,strong) UIColor *muted;
@property(nonatomic,strong) UIColor *ink;
@property(nonatomic,copy) NSString *visibleTab;
@property(nonatomic,strong) UIScrollView *tabs;
@property(nonatomic,strong) UIView *content;
@property(nonatomic,strong) UIViewController *child;
@property(nonatomic,strong) UILabel *errorLabel;
@property(nonatomic,strong) NSArray *tabDefinitions;
@property(nonatomic,strong) NSMutableArray *buttons;
@property(nonatomic,strong) NSArray *queue;
@property(nonatomic) BOOL dark;
@property(nonatomic) NSUInteger generation;
@end
@implementation LCContextPanel
- (void)setSnapshot:(NSDictionary *)snapshot {_snapshot=snapshot;if(self.isViewLoaded&&[@[@"plan",@"diff",@"usage"] containsObject:self.selectedTab])[self loadTab];}
- (void)viewDidLoad {
 [super viewDidLoad];self.dark=[NSUserDefaults.standardUserDefaults boolForKey:@"nativeDarkTheme"];
 self.automaticallyAdjustsScrollViewInsets=NO;self.view.backgroundColor=[UIColor colorWithWhite:0 alpha:.48];
 self.muted=self.dark?[UIColor colorWithRed:.64 green:.70 blue:.77 alpha:1]:[UIColor colorWithRed:.43 green:.48 blue:.55 alpha:1];
 self.ink=self.dark?[UIColor colorWithRed:.90 green:.93 blue:.96 alpha:1]:[UIColor colorWithRed:.14 green:.18 blue:.23 alpha:1];
 UIButton *shade=[UIButton buttonWithType:UIButtonTypeCustom];shade.frame=self.view.bounds;shade.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
 [shade addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];[self.view addSubview:shade];
 self.card=[UIView new];self.card.backgroundColor=self.dark?[UIColor colorWithRed:.086 green:.098 blue:.118 alpha:1]:[UIColor colorWithRed:.965 green:.974 blue:.985 alpha:1];self.card.layer.cornerRadius=12;self.card.clipsToBounds=YES;[self.view addSubview:self.card];
 self.heading=[UILabel new];self.heading.numberOfLines=2;
 NSMutableAttributedString *title=[[NSMutableAttributedString alloc]initWithString:@"INSPECT\n线程上下文" attributes:@{NSFontAttributeName:[UIFont boldSystemFontOfSize:15],NSForegroundColorAttributeName:self.ink}];
 [title addAttributes:@{NSFontAttributeName:[UIFont boldSystemFontOfSize:9],NSForegroundColorAttributeName:self.muted,NSKernAttributeName:@1.4} range:NSMakeRange(0,7)];
 self.heading.attributedText=title;[self.card addSubview:self.heading];
 self.closeButton=[UIButton buttonWithType:UIButtonTypeSystem];self.closeButton.accessibilityLabel=@"关闭线程上下文";
 [self.closeButton setImage:LCIcon(@"close",self.muted) forState:UIControlStateNormal];[self.closeButton addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];[self.card addSubview:self.closeButton];
 self.tabs=[UIScrollView new];self.tabs.showsHorizontalScrollIndicator=YES;self.tabs.indicatorStyle=self.dark?UIScrollViewIndicatorStyleWhite:UIScrollViewIndicatorStyleDefault;
 [self.card addSubview:self.tabs];
 self.tabDefinitions=@[@[@"goal",@"Goal",@"target"],@[@"plan",@"Plan",@"checklist"],@[@"diff",@"Diff",@"branch"],@[@"files",@"Files",@"folder"],@[@"terminal",@"命令",@"terminal"],@[@"usage",@"Usage",@"activity"],@[@"queue",@"队列",@"checklist"],@[@"status",@"状态",@"chip"]];
 self.buttons=[NSMutableArray array];
 for(NSUInteger i=0;i<self.tabDefinitions.count;i++){
  UIButton *button=[UIButton buttonWithType:UIButtonTypeCustom];button.tag=i;button.titleLabel.font=[UIFont systemFontOfSize:12];
  [button setTitle:self.tabDefinitions[i][1] forState:UIControlStateNormal];button.titleEdgeInsets=UIEdgeInsetsMake(0,4,0,0);
  [button addTarget:self action:@selector(selectTab:) forControlEvents:UIControlEventTouchUpInside];[self.tabs addSubview:button];[self.buttons addObject:button];
 }
 self.tabIndicator=[UIView new];self.tabIndicator.backgroundColor=self.dark?[UIColor colorWithRed:.45 green:.67 blue:.93 alpha:1]:[UIColor colorWithRed:.28 green:.44 blue:.65 alpha:1];self.tabIndicator.userInteractionEnabled=NO;[self.tabs addSubview:self.tabIndicator];
 self.tabBorder=[UIView new];self.tabBorder.backgroundColor=self.dark?[UIColor colorWithWhite:.24 alpha:1]:[UIColor colorWithRed:.81 green:.84 blue:.88 alpha:1];[self.card addSubview:self.tabBorder];
 self.content=[UIView new];[self.card addSubview:self.content];self.selectedTab=self.selectedTab?:@"plan";[self loadTab];
}
- (void)viewDidLayoutSubviews {
 [super viewDidLayoutSubviews];CGFloat w=self.view.bounds.size.width,h=MIN(750,self.view.bounds.size.height*.88);
 self.card.frame=CGRectMake(0,self.view.bounds.size.height-h,w,h);
 self.heading.frame=CGRectMake(16,14,w-66,43);self.closeButton.frame=CGRectMake(w-48,11,40,42);
 self.tabs.frame=CGRectMake(0,62,w,43);
 CGFloat x=4;
 for(NSUInteger i=0;i<self.buttons.count;i++){
  UIButton *button=self.buttons[i];NSArray *tab=self.tabDefinitions[i];
  CGFloat width=MAX(56,ceil([tab[1] sizeWithAttributes:@{NSFontAttributeName:button.titleLabel.font}].width)+33);
  button.frame=CGRectMake(x,0,width,38);x+=width;
  BOOL active=[self.selectedTab isEqual:tab[0]];UIColor *ink=active?self.ink:self.muted;
  if(!button.currentImage||((button.accessibilityTraits&UIAccessibilityTraitSelected)!=0)!=active){
   [button setImage:LCIcon(tab[2],ink) forState:UIControlStateNormal];[button setTitleColor:ink forState:UIControlStateNormal];
   button.accessibilityTraits=UIAccessibilityTraitButton|(active?UIAccessibilityTraitSelected:0);
  }
  if(active)self.tabIndicator.frame=CGRectMake(CGRectGetMinX(button.frame)+2,38,width-4,2);
 }
 self.tabs.contentSize=CGSizeMake(x+4,43);
 if(![self.visibleTab isEqual:self.selectedTab]){
  self.visibleTab=self.selectedTab;[self.tabs scrollRectToVisible:CGRectInset(self.tabIndicator.frame,-8,0) animated:NO];
 }
 self.tabBorder.frame=CGRectMake(0,105,w,1/UIScreen.mainScreen.scale);
 self.content.frame=CGRectMake(0,106,w,MAX(0,h-106));self.child.view.frame=self.content.bounds;
}
- (void)selectTab:(UIButton *)button {self.selectedTab=self.tabDefinitions[button.tag][0];[self loadTab];}
- (void)install:(UIViewController *)child {if(self.child){[self.child willMoveToParentViewController:nil];[self.child.view removeFromSuperview];[self.child removeFromParentViewController];}for(UIView *view in self.content.subviews)[view removeFromSuperview];self.child=child;[self addChildViewController:child];child.view.frame=self.content.bounds;child.view.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;[self.content addSubview:child.view];[child didMoveToParentViewController:self];[self.view setNeedsLayout];}
- (void)sections:(NSArray *)sections {LCForm *form=[[LCForm alloc]initWithStyle:UITableViewStyleGrouped];form.embedded=YES;form.readOnly=YES;form.fields=sections;form.values=[NSMutableDictionary dictionary];for(NSDictionary *section in sections)form.values[section[@"key"]]=section[@"value"]?:@"—";[self install:form];}
- (void)message:(NSString *)message {[self sections:@[@{@"key":@"message",@"label":@"",@"value":message}]];}
- (NSString *)threadPath:(NSString *)suffix {return [NSString stringWithFormat:@"/api/threads/%@/%@",encoded(str(self.snapshot[@"thread"][@"id"])),suffix];}
- (void)loadTab {NSUInteger generation=++self.generation;[self.view setNeedsLayout];NSString *tab=self.selectedTab;__weak typeof(self) weak=self;
 if([tab isEqual:@"goal"]){LCGoalPanel *goal=[LCGoalPanel new];goal.embedded=YES;goal.state=self.goalState?:@{@"supported":@NO};goal.request=^(NSString *method,NSDictionary *body,void(^done)(id,NSError *)){[weak requestMethod:method path:[weak threadPath:@"goal"] body:body done:done];};goal.changed=^(id state){weak.goalState=state;if(weak.goalChanged)weak.goalChanged(state);};[self install:goal];goal.request(@"GET",nil,^(id state,NSError *error){if(generation!=weak.generation)return;if(!error){goal.state=state;weak.goalState=state;[goal performSelector:@selector(render)];}});return;}
 if([tab isEqual:@"plan"]){NSMutableArray *lines=[NSMutableArray array];for(NSDictionary *step in self.snapshot[@"plan"])[lines addObject:[NSString stringWithFormat:@"%@  %@",[step[@"completed"] boolValue]?@"✓":@"○",str(step[@"text"])]];[self sections:@[@{@"key":@"plan",@"label":@"执行计划",@"value":lines.count?[lines componentsJoinedByString:@"\n\n"]:@"Codex 尚未生成计划"}]];return;}
 if([tab isEqual:@"diff"]){[self sections:@[@{@"key":@"diff",@"label":@"最新 Diff",@"value":str(self.snapshot[@"diff"]).length?self.snapshot[@"diff"]:@"暂无 Diff"}]];return;}
 if([tab isEqual:@"files"]){LCContextFiles *controller=[LCContextFiles new];LCDirectoryView *files=[[LCDirectoryView alloc]initWithFrame:CGRectZero];files.includesFiles=YES;files.path=str(self.snapshot[@"thread"][@"cwd"]).length?self.snapshot[@"thread"][@"cwd"]:@"/mnt/HDD";files.load=^(NSString *path,void(^done)(id,NSError *)){[weak requestMethod:@"GET" path:[@"/api/fs/list?path=" stringByAppendingString:encoded(path)] body:nil done:done];};files.openFile=^(NSDictionary *file){if(weak.openFile)weak.openFile(file);};controller.directory=files;controller.request=self.request;controller.uploadFile=self.uploadFile;[self install:controller];[files refresh];return;}
 if([tab isEqual:@"terminal"]){
  if(!self.terminal){self.terminal=[LCTerminal new];self.terminal.embedded=YES;
   self.terminal.directory=str(self.snapshot[@"thread"][@"cwd"]).length?self.snapshot[@"thread"][@"cwd"]:@"/mnt/HDD";self.terminal.request=self.request;}
  if(self.child!=self.terminal)[self install:self.terminal];return;
 }
 if([tab isEqual:@"usage"]){UIViewController *controller=[UIViewController new];LCUsageView *usage=[LCUsageView new];usage.snapshot=self.snapshot;usage.dark=self.dark;usage.compact=^{[weak compact];};controller.view=usage;[self install:controller];[usage render];return;}
 [self message:@"正在读取…"];NSString *path=[tab isEqual:@"queue"]?[self threadPath:@"queue"]:[@"/api/runtime/status?threadId=" stringByAppendingString:encoded(str(self.snapshot[@"thread"][@"id"]))];[self requestMethod:@"GET" path:path body:nil done:^(id data,NSError *error){if(generation!=weak.generation)return;if(error){[weak message:error.localizedDescription];return;}if([tab isEqual:@"queue"]){weak.queue=[data isKindOfClass:NSArray.class]?data:@[];[weak showQueue];return;}NSMutableArray *sections=[NSMutableArray array];for(NSArray *entry in @[@[@"mcp",@"MCP 服务器"],@[@"skills",@"Skills"],@[@"plugins",@"已安装插件"],@[@"hooks",@"Hooks"]]){NSDictionary *section=data[entry[0]];NSMutableArray *lines=[NSMutableArray array];for(NSDictionary *item in section[@"entries"])[lines addObject:[NSString stringWithFormat:@"%@  %@\n%@",str(item[@"name"]),str(item[@"status"]),str(item[@"description"])]];[sections addObject:@{@"key":entry[0],@"label":entry[1],@"value":lines.count?[lines componentsJoinedByString:@"\n\n"]:str(section[@"error"]).length?section[@"error"]:@"当前没有条目"}];}for(NSDictionary *quota in data[@"quotas"][@"entries"]){NSMutableArray *lines=[NSMutableArray array];for(NSString *key in @[@"primary",@"secondary"]){id window=quota[key];if([window isKindOfClass:NSDictionary.class])[lines addObject:[NSString stringWithFormat:@"剩余 %.0f%% · 已用 %.0f%%",MAX(0,100-[window[@"usedPercent"] doubleValue]),[window[@"usedPercent"] doubleValue]]];}[sections addObject:@{@"key":[@"quota-" stringByAppendingString:str(quota[@"id"])],@"label":str(quota[@"name"]),@"value":[lines componentsJoinedByString:@"\n"]}];}[weak sections:sections];}];
}
- (void)requestMethod:(NSString *)method path:(NSString *)path body:(id)body done:(void(^)(id,NSError *))done {if(self.request)self.request(method,path,body,done);}
- (void)compact {if([@[@"running",@"waiting_approval",@"waiting_input"] containsObject:self.snapshot[@"thread"][@"status"]?:@""]||![self.snapshot[@"thread"][@"canRetry"] boolValue]||[self.snapshot[@"compaction"] isEqual:@"running"]){[self message:@"请等待线程空闲后再压缩上下文"];return;}[self requestMethod:@"GET" path:[self threadPath:@"queue"] body:nil done:^(id queue,NSError *error){if(error){[self message:error.localizedDescription];return;}if([queue count]){[self message:@"请先处理排队指令，再压缩上下文"];return;}[self confirmCompact];}];}
- (void)confirmCompact {UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"压缩上下文？" message:@"整理模型上下文，对话和项目文件保留。" preferredStyle:UIAlertControllerStyleAlert];[alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];[alert addAction:[UIAlertAction actionWithTitle:@"压缩" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[self requestMethod:@"POST" path:[self threadPath:@"compact"] body:[NSDictionary dictionary] done:^(id data,NSError *error){[self message:error?error.localizedDescription:@"已请求压缩上下文"]; }];}]];[self presentViewController:alert animated:YES completion:nil];}
- (void)showQueue {if(!self.queue.count){[self message:@"没有待发送指令"];return;}UIViewController *controller=[UIViewController new];LCQueueList *list=[LCQueueList new];list.entries=self.queue;list.dark=self.dark;__weak typeof(self) weak=self;list.action=^(NSDictionary *entry,NSString *action){if([action isEqual:@"edit"]){[weak editQueue:entry];return;}if([action isEqual:@"delete"]){UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"移除排队指令？" message:nil preferredStyle:UIAlertControllerStyleAlert];[alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];[alert addAction:[UIAlertAction actionWithTitle:@"移除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *sender){[weak queueAction:action entry:entry];}]];[weak presentViewController:alert animated:YES completion:nil];return;}[weak queueAction:action entry:entry];};controller.view=list;[self install:controller];[list render];}
- (void)queueAction:(NSString *)action entry:(NSDictionary *)entry {NSMutableDictionary *body=[@{@"action":action,@"id":entry[@"id"]} mutableCopy];if([@[@"up",@"down"] containsObject:action]){NSMutableArray *ids=[NSMutableArray array];for(NSDictionary *item in self.queue)[ids addObject:item[@"id"]];NSUInteger index=[ids indexOfObject:entry[@"id"]];NSInteger target=(NSInteger)index+([action isEqual:@"up"]?-1:1);if(index==NSNotFound||target<0||target>=(NSInteger)ids.count)return;[ids exchangeObjectAtIndex:index withObjectAtIndex:target];body=[@{@"action":@"reorder",@"ids":ids} mutableCopy];}__weak typeof(self) weak=self;[self requestMethod:@"PATCH" path:[self threadPath:@"queue"] body:body done:^(id data,NSError *error){if(error){UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"队列未修改" message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];[alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleCancel handler:nil]];[weak presentViewController:alert animated:YES completion:nil];}else [weak loadTab];}];}
- (void)editQueue:(NSDictionary *)entry {LCForm *form=[[LCForm alloc]initWithStyle:UITableViewStyleGrouped];form.heading=@"编辑排队指令";form.values=[@{@"text":str(entry[@"text"]),@"action":@"edit"} mutableCopy];form.fields=@[@{@"key":@"text",@"label":@"指令内容",@"multiline":@YES},@{@"key":@"action",@"label":@"操作",@"options":@[@{@"label":@"保存修改",@"value":@"edit"},@{@"label":@"上移",@"value":@"up"},@{@"label":@"下移",@"value":@"down"},@{@"label":@"移除指令",@"value":@"delete"}]}];__weak typeof(self) weak=self;form.commit=^(NSDictionary *values,void(^done)(NSError *)){NSMutableDictionary *body=[@{@"id":entry[@"id"],@"action":values[@"action"],@"text":values[@"text"]} mutableCopy];if([@[@"up",@"down"] containsObject:values[@"action"]]){NSMutableArray *ids=[NSMutableArray array];for(NSDictionary *item in weak.queue)[ids addObject:item[@"id"]];NSUInteger index=[ids indexOfObject:entry[@"id"]];NSInteger target=(NSInteger)index+([values[@"action"] isEqual:@"up"]?-1:1);if(index==NSNotFound||target<0||target>=(NSInteger)ids.count){done([NSError errorWithDomain:@"NativeCodex" code:1 userInfo:@{NSLocalizedDescriptionKey:@"此指令已在队列边界"}]);return;}[ids exchangeObjectAtIndex:index withObjectAtIndex:target];body=[@{@"action":@"reorder",@"ids":ids} mutableCopy];}[weak requestMethod:@"PATCH" path:[weak threadPath:@"queue"] body:body done:^(id data,NSError *error){done(error);}];};form.save=^(NSDictionary *values){[weak loadTab];};UINavigationController *nav=[[UINavigationController alloc]initWithRootViewController:form];nav.modalPresentationStyle=UIModalPresentationOverFullScreen;[self presentViewController:nav animated:YES completion:nil];}
- (void)close {[self dismissViewControllerAnimated:YES completion:nil];}
@end
