#import "LCThreadDrawer.h"
#import "LCIcon.h"
@interface LCThreadDrawer ()
@property(nonatomic,strong) UIView *panel;
@property(nonatomic,strong) UITableView *table;
@property(nonatomic,strong) UITextField *search;
@property(nonatomic,strong) NSArray *rows;
@property(nonatomic,copy) NSString *cursor;
@property(nonatomic) NSUInteger generation;
@property(nonatomic,strong) UILabel *titleLabel;
@property(nonatomic,strong) UIColor *ink;
@property(nonatomic,strong) UIColor *muted;
@property(nonatomic,strong) UIColor *border;
@property(nonatomic,strong) UILabel *countLabel;
@property(nonatomic,strong) UIImageView *brand;
@property(nonatomic,strong) UIView *headerLine;
@property(nonatomic,strong) UIView *footerLine;
@property(nonatomic,strong) UIButton *createButton;
@property(nonatomic,strong) UIButton *closeButton;
@property(nonatomic,strong) UILabel *sectionLabel;
@property(nonatomic,strong) UIButton *archiveButton;
@property(nonatomic,strong) UIButton *settingsButton;
@property(nonatomic,strong) UIButton *refreshButton;
@end
@implementation LCThreadDrawer
- (UIButton *)button:(NSString *)title icon:(NSString *)icon color:(UIColor *)color action:(SEL)action {
 UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];
 [button setImage:LCIcon(icon,color) forState:UIControlStateNormal];
 [button setTitle:title forState:UIControlStateNormal];[button setTitleColor:color forState:UIControlStateNormal];
 button.titleLabel.font=[UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
 if(title.length)button.titleEdgeInsets=UIEdgeInsetsMake(0,7,0,0);
 [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
 [self.panel addSubview:button];return button;
}
- (void)viewDidLoad {
 [super viewDidLoad];self.automaticallyAdjustsScrollViewInsets=NO;self.view.backgroundColor=UIColor.clearColor;
 UIButton *shade=[UIButton buttonWithType:UIButtonTypeCustom];shade.frame=self.view.bounds;
 shade.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
 shade.backgroundColor=[UIColor colorWithWhite:0 alpha:.12];[shade addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];[self.view addSubview:shade];
 self.ink=self.dark?[UIColor colorWithWhite:.91 alpha:1]:[UIColor colorWithRed:.13 green:.15 blue:.18 alpha:1];
 self.muted=self.dark?[UIColor colorWithRed:.62 green:.67 blue:.73 alpha:1]:[UIColor colorWithRed:.44 green:.49 blue:.56 alpha:1];
 self.border=self.dark?[UIColor colorWithRed:.25 green:.29 blue:.35 alpha:1]:[UIColor colorWithRed:.79 green:.82 blue:.86 alpha:1];
 self.panel=[UIView new];self.panel.backgroundColor=self.dark?[UIColor colorWithRed:.09 green:.10 blue:.12 alpha:1]:[UIColor colorWithRed:.96 green:.968 blue:.979 alpha:1];
 self.panel.layer.shadowColor=UIColor.blackColor.CGColor;self.panel.layer.shadowOpacity=.28;
 self.panel.layer.shadowOffset=CGSizeMake(5,0);self.panel.layer.shadowRadius=10;[self.view addSubview:self.panel];
 self.titleLabel=[UILabel new];self.titleLabel.text=@"Retro";self.titleLabel.font=[UIFont boldSystemFontOfSize:15];self.titleLabel.textColor=self.ink;[self.panel addSubview:self.titleLabel];
 self.brand=[UIImageView new];self.brand.image=LCIcon(@"code",UIColor.whiteColor);self.brand.backgroundColor=[UIColor colorWithRed:.13 green:.15 blue:.18 alpha:1];self.brand.contentMode=UIViewContentModeCenter;self.brand.layer.cornerRadius=7;[self.panel addSubview:self.brand];
 self.closeButton=[self button:nil icon:@"close" color:self.muted action:@selector(close)];self.closeButton.accessibilityLabel=@"关闭侧栏";
 UIColor *ctaInk=self.dark?UIColor.blackColor:UIColor.whiteColor;
 self.createButton=[self button:@"新建线程" icon:@"plus" color:ctaInk action:@selector(create)];
 self.createButton.titleLabel.font=[UIFont boldSystemFontOfSize:14];self.createButton.layer.cornerRadius=6;
 self.createButton.backgroundColor=self.dark?[UIColor colorWithWhite:.88 alpha:1]:[UIColor colorWithRed:.13 green:.15 blue:.18 alpha:1];
 self.search=[UITextField new];self.search.placeholder=@"搜索线程";self.search.accessibilityLabel=@"搜索线程";self.search.delegate=self;
 self.search.font=[UIFont systemFontOfSize:12];self.search.textColor=self.ink;
 self.search.attributedPlaceholder=[[NSAttributedString alloc]initWithString:@"搜索线程" attributes:@{NSForegroundColorAttributeName:self.muted}];self.search.clearButtonMode=UITextFieldViewModeWhileEditing;
 self.search.returnKeyType=UIReturnKeySearch;self.search.autocorrectionType=UITextAutocorrectionTypeNo;
 self.search.backgroundColor=self.dark?[UIColor colorWithWhite:.08 alpha:1]:UIColor.whiteColor;
 self.search.layer.cornerRadius=5;self.search.layer.borderWidth=1/UIScreen.mainScreen.scale;self.search.layer.borderColor=self.border.CGColor;
 UIImageView *glass=[[UIImageView alloc]initWithFrame:CGRectMake(0,0,32,32)];glass.image=LCIcon(@"search",self.ink);glass.contentMode=UIViewContentModeCenter;
 self.search.leftView=glass;self.search.leftViewMode=UITextFieldViewModeAlways;
 [self.search addTarget:self action:@selector(searchChanged) forControlEvents:UIControlEventEditingChanged];[self.panel addSubview:self.search];
 self.table=[[UITableView alloc]initWithFrame:CGRectZero style:UITableViewStylePlain];self.table.backgroundColor=UIColor.clearColor;
 self.table.separatorStyle=UITableViewCellSeparatorStyleNone;self.table.dataSource=self;self.table.delegate=self;self.table.rowHeight=52;
 self.table.keyboardDismissMode=UIScrollViewKeyboardDismissModeOnDrag;[self.panel addSubview:self.table];
 self.sectionLabel=[UILabel new];self.sectionLabel.font=[UIFont boldSystemFontOfSize:11];self.sectionLabel.textColor=self.muted;[self.panel addSubview:self.sectionLabel];
 self.countLabel=[UILabel new];self.countLabel.font=self.sectionLabel.font;self.countLabel.textColor=self.muted;self.countLabel.textAlignment=NSTextAlignmentRight;[self.panel addSubview:self.countLabel];
 self.archiveButton=[self button:@"归档" icon:@"archive" color:self.muted action:@selector(toggleArchive)];
 self.settingsButton=[self button:@"设置" icon:@"gear" color:self.muted action:@selector(openSettings)];
 self.refreshButton=[self button:nil icon:@"refresh" color:self.muted action:@selector(refresh)];self.refreshButton.accessibilityLabel=@"刷新线程";
 self.headerLine=[UIView new];self.footerLine=[UIView new];
 for(UIView *line in @[self.headerLine,self.footerLine]){line.backgroundColor=self.border;[self.panel addSubview:line];}
 if(self.initialPage){[self applyPage:self.initialPage append:NO];self.initialPage=nil;}
 __weak typeof(self) weak=self;dispatch_async(dispatch_get_main_queue(),^{LCThreadDrawer *drawer=weak;if(drawer.parentViewController)[drawer reload:NO];});
}

- (void)viewDidLayoutSubviews {
 [super viewDidLayoutSubviews];
 CGFloat width=self.view.bounds.size.width,w=MIN(310,MIN(width*.86,width-36)),h=self.view.bounds.size.height;
 CGFloat top=20; // The drawer is embedded in the root controller and starts below its status bar.
 if([self.parentViewController isKindOfClass:UIViewController.class])top=self.parentViewController.topLayoutGuide.length;
 self.panel.frame=CGRectMake(0,0,w,h);self.panel.layer.shadowPath=[UIBezierPath bezierPathWithRect:self.panel.bounds].CGPath;
 self.brand.frame=CGRectMake(16,top+14,28,28);self.titleLabel.frame=CGRectMake(54,top+12,w-101,32);
 self.closeButton.frame=CGRectMake(w-47,top+6,40,44);
 CGFloat pixel=1/UIScreen.mainScreen.scale;
 self.headerLine.frame=CGRectMake(0,top+56,w,pixel);
 self.createButton.frame=CGRectMake(14,top+70,w-28,40);
 self.search.frame=CGRectMake(14,top+122,w-28,34);
 self.sectionLabel.frame=CGRectMake(15,top+166,w-80,32);self.countLabel.frame=CGRectMake(w-76,top+166,23,32);
 self.refreshButton.frame=CGRectMake(w-48,top+163,34,38);
 CGFloat footerY=h-self.parentViewController.bottomLayoutGuide.length-52;
 self.table.frame=CGRectMake(0,top+200,w,MAX(0,footerY-top-200));
 self.footerLine.frame=CGRectMake(0,footerY,w,pixel);
 self.archiveButton.frame=CGRectMake(0,footerY+1,w/2,50);self.settingsButton.frame=CGRectMake(w/2,footerY+1,w/2,50);
 [self.archiveButton setTitle:self.archived?@"最近线程":@"归档" forState:UIControlStateNormal];
}
- (void)close {self.generation++;[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(searchNow) object:nil];[self willMoveToParentViewController:nil];[self.view removeFromSuperview];[self removeFromParentViewController];if(self.closed)self.closed();}
- (void)create {void(^create)(void)=self.createThread;[self close];if(create)create();}
- (void)applyPage:(id)data append:(BOOL)more {
 NSArray *rows=[data isKindOfClass:NSArray.class]?data:[data isKindOfClass:NSDictionary.class]?data[@"threads"]:nil;
 NSString *next=[data isKindOfClass:NSDictionary.class]&&[data[@"nextCursor"] isKindOfClass:NSString.class]?data[@"nextCursor"]:@"";
 BOOL changed=more||![self.rows isEqual:rows]||![self.cursor isEqual:next];
 self.rows=more?[self.rows arrayByAddingObjectsFromArray:rows?:@[]]:rows;
 self.cursor=next;self.titleLabel.text=@"Retro";
 self.sectionLabel.text=self.archived?@"归档线程":@"最近线程";self.countLabel.text=[NSString stringWithFormat:@"%lu",(unsigned long)self.rows.count];
 if(changed)[self.table reloadData];
}
- (void)reload:(BOOL)more {
 NSUInteger generation=++self.generation;NSString *cursor=more?self.cursor:@"";
 __weak typeof(self) weak=self;
 self.load(self.search.text?:@"",cursor?:@"",self.archived,^(id data,NSError *error){
  LCThreadDrawer *drawer=weak;if(!drawer||generation!=drawer.generation)return;
  if(error){if(!drawer.rows.count)drawer.titleLabel.text=@"连接失败，请重新搜索";return;}
  [drawer applyPage:data append:more];
 });
}
- (void)searchChanged {[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(searchNow) object:nil];[self performSelector:@selector(searchNow) withObject:nil afterDelay:.25];}
- (void)searchNow {[self reload:NO];}
- (BOOL)textFieldShouldReturn:(UITextField *)field {[field resignFirstResponder];[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(searchNow) object:nil];[self reload:NO];return YES;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return self.rows.count+(self.cursor.length?1:0);}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
 UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"thread"];
 if(!cell){
  cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"thread"];cell.selectionStyle=UITableViewCellSelectionStyleNone;cell.backgroundColor=UIColor.clearColor;
  UIView *card=[UIView new];card.tag=401;card.layer.cornerRadius=6;card.userInteractionEnabled=NO;[cell.contentView addSubview:card];
  card.translatesAutoresizingMaskIntoConstraints=NO;
  [NSLayoutConstraint activateConstraints:@[[card.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:9],[card.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-9],[card.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:1],[card.heightAnchor constraintEqualToConstant:48]]];
  UIImageView *icon=[UIImageView new];icon.tag=402;icon.contentMode=UIViewContentModeCenter;[card addSubview:icon];
  for(NSInteger tag=403;tag<=405;tag++){UILabel *label=[UILabel new];label.tag=tag;label.lineBreakMode=NSLineBreakByTruncatingTail;[card addSubview:label];}
 }
 UIView *card=[cell.contentView viewWithTag:401];CGFloat width=table.bounds.size.width-18;
 card.frame=CGRectMake(9,1,width,48);
 UILabel *title=[card viewWithTag:403],*meta=[card viewWithTag:404],*status=[card viewWithTag:405];
 UIImageView *icon=[card viewWithTag:402];
 BOOL more=index.row>=self.rows.count;NSDictionary *row=more?nil:self.rows[index.row];
 BOOL selected=row&&[row[@"id"] isEqual:self.selectedThreadID];
 card.layer.borderWidth=selected?1/UIScreen.mainScreen.scale:0;card.layer.borderColor=self.border.CGColor;
 card.backgroundColor=selected?(self.dark?[UIColor colorWithRed:.17 green:.20 blue:.24 alpha:1]:[UIColor colorWithRed:.89 green:.912 blue:.935 alpha:1]):UIColor.clearColor;
 icon.frame=CGRectMake(8,0,16,48);icon.image=LCIcon(more?@"down":@"message",self.ink);
 title.font=[UIFont boldSystemFontOfSize:12];title.textColor=self.ink;
 title.text=more?@"加载更多":[row[@"title"] isKindOfClass:NSString.class]?row[@"title"]:@"未命名线程";
 NSString *state=row[@"status"];
 NSString *caption=@{@"running":@"运行中",@"waiting_approval":@"待审批",@"waiting_input":@"待输入",@"failed":@"失败",@"idle":@"待命"}[[state isKindOfClass:NSString.class]?state:@""]?:@"";
 status.text=caption.length?[@"● " stringByAppendingString:caption]:@"";
 status.font=[UIFont systemFontOfSize:10];status.textColor=[@[@"running",@"waiting_approval",@"waiting_input"] containsObject:state?:@""]?(self.dark?[UIColor colorWithRed:.96 green:.70 blue:.35 alpha:1]:[UIColor colorWithRed:.64 green:.36 blue:.08 alpha:1]):self.muted;
 CGFloat sw=ceil([status sizeThatFits:CGSizeMake(CGFLOAT_MAX,48)].width);
 status.frame=CGRectMake(width-sw-8,0,sw,48);status.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin;
 title.frame=CGRectMake(33,more?15:8,MAX(0,width-45-sw),18);title.autoresizingMask=UIViewAutoresizingFlexibleWidth;
 meta.frame=CGRectMake(33,26,MAX(0,width-45-sw),15);meta.autoresizingMask=UIViewAutoresizingFlexibleWidth;
 NSString *profile=[row[@"profile"] isEqual:@"official"]?@"官方":@"API";
 NSString *folder=[row[@"cwd"] isKindOfClass:NSString.class]?[row[@"cwd"] lastPathComponent]:@"本机工作区";
 NSMutableAttributedString *detail=[[NSMutableAttributedString alloc]initWithString:more?@"":[NSString stringWithFormat:@"%@  %@",profile,folder] attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:10],NSForegroundColorAttributeName:self.muted}];
 if(!more)[detail addAttributes:@{NSFontAttributeName:[UIFont boldSystemFontOfSize:10],NSForegroundColorAttributeName:self.dark?[UIColor colorWithRed:.52 green:.72 blue:.94 alpha:1]:[UIColor colorWithRed:.13 green:.37 blue:.63 alpha:1]} range:NSMakeRange(0,profile.length)];
 meta.attributedText=detail;cell.accessibilityLabel=more?title.text:[NSString stringWithFormat:@"%@，%@，%@",title.text,detail.string,caption];return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {if(index.row>=self.rows.count){[self reload:YES];return;}NSDictionary *row=self.rows[index.row];void(^choose)(NSDictionary *)=self.choose;[self close];if(choose)choose(row);}
- (void)toggleArchive {self.archived=!self.archived;[self applyPage:@[] append:NO];self.cursor=nil;[self.view setNeedsLayout];[self reload:NO];}
- (void)openSettings {void(^action)(void)=self.settings;[self close];if(action)action();}
- (void)refresh {if(self.refreshIndex){self.refreshButton.enabled=NO;self.refreshIndex(self.archived,^(NSError *error){self.refreshButton.enabled=YES;if(!error)[self reload:NO];else self.sectionLabel.text=error.localizedDescription;});}else[self reload:NO];}
- (void)dealloc {[NSObject cancelPreviousPerformRequestsWithTarget:self];}
@end
