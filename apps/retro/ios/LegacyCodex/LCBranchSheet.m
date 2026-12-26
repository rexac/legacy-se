#import "LCBranchSheet.h"
#import "LCIcon.h"

@interface LCBranchSheet ()
@property(nonatomic,strong) UIView *sheet;
@property(nonatomic,strong) UIScrollView *scroll;
@property(nonatomic,strong) UIStackView *content;
@property(nonatomic,strong) UIButton *before;
@property(nonatomic,strong) UIButton *after;
@property(nonatomic,strong) UIButton *confirm;
@property(nonatomic,strong) UIButton *cancel;
@property(nonatomic,strong) UIButton *closeButton;
@property(nonatomic,strong) UILabel *error;
@property(nonatomic,strong) UIView *line;
@property(nonatomic,strong) UIColor *ink;
@property(nonatomic,strong) UIColor *muted;
@property(nonatomic,strong) UIColor *border;
@property(nonatomic,strong) UIColor *accent;
@property BOOL busy;
@end

@implementation LCBranchSheet
- (UILabel *)label:(NSString *)title size:(CGFloat)size bold:(BOOL)bold color:(UIColor *)color {
 UILabel *label=[UILabel new];label.text=title;label.textColor=color;label.numberOfLines=0;
 label.font=bold?[UIFont boldSystemFontOfSize:size]:[UIFont systemFontOfSize:size];
 return label;
}
- (UIButton *)button:(NSString *)title action:(SEL)action {
 UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];
 [button setTitle:title forState:UIControlStateNormal];[button setTitleColor:self.ink forState:UIControlStateNormal];
 button.titleLabel.font=[UIFont boldSystemFontOfSize:13];button.layer.cornerRadius=6;
 [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
 [self.sheet addSubview:button];return button;
}
- (UIButton *)option:(NSString *)title detail:(NSString *)detail action:(SEL)action {
 UIButton *button=[UIButton buttonWithType:UIButtonTypeCustom];button.layer.cornerRadius=6;button.layer.borderWidth=1;
 [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
 button.accessibilityLabel=title;button.accessibilityHint=detail;
 UILabel *radio=[self label:@"○" size:17 bold:NO color:self.muted];radio.tag=51;
 UILabel *heading=[self label:title size:13 bold:YES color:self.ink];
 UILabel *description=[self label:detail size:12 bold:NO color:self.muted];
 for(UIView *v in @[radio,heading,description]){v.translatesAutoresizingMaskIntoConstraints=NO;[button addSubview:v];}
 [NSLayoutConstraint activateConstraints:@[
  [radio.leadingAnchor constraintEqualToAnchor:button.leadingAnchor constant:11],
  [radio.centerYAnchor constraintEqualToAnchor:heading.centerYAnchor],
  [radio.widthAnchor constraintEqualToConstant:17],
  [heading.leadingAnchor constraintEqualToAnchor:button.leadingAnchor constant:34],
  [heading.topAnchor constraintEqualToAnchor:button.topAnchor constant:11],
  [heading.trailingAnchor constraintEqualToAnchor:button.trailingAnchor constant:-11],
  [description.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
  [description.trailingAnchor constraintEqualToAnchor:heading.trailingAnchor],
  [description.topAnchor constraintEqualToAnchor:heading.bottomAnchor constant:6],
  [description.bottomAnchor constraintEqualToAnchor:button.bottomAnchor constant:-11]
 ]];
 return button;
}
- (void)viewDidLoad {
 [super viewDidLoad];
 self.automaticallyAdjustsScrollViewInsets=NO;
 self.ink=self.dark?[UIColor colorWithWhite:.90 alpha:1]:[UIColor colorWithRed:.24 green:.28 blue:.34 alpha:1];
 self.muted=self.dark?[UIColor colorWithRed:.66 green:.70 blue:.76 alpha:1]:[UIColor colorWithRed:.35 green:.40 blue:.46 alpha:1];
 self.border=self.dark?[UIColor colorWithRed:.27 green:.30 blue:.37 alpha:1]:[UIColor colorWithRed:.80 green:.83 blue:.87 alpha:1];
 self.accent=self.dark?[UIColor colorWithRed:.44 green:.69 blue:.98 alpha:1]:[UIColor colorWithRed:.12 green:.40 blue:.73 alpha:1];
 self.view.backgroundColor=UIColor.clearColor;
 UIButton *shade=[UIButton buttonWithType:UIButtonTypeCustom];shade.frame=self.view.bounds;
 shade.backgroundColor=[UIColor colorWithWhite:0 alpha:self.dark?.38:.26];shade.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
 [shade addTarget:self action:@selector(dismissSheet) forControlEvents:UIControlEventTouchUpInside];shade.isAccessibilityElement=NO;[self.view addSubview:shade];

 self.sheet=[UIView new];self.sheet.backgroundColor=self.dark?[UIColor colorWithRed:.11 green:.13 blue:.16 alpha:1]:UIColor.whiteColor;
 self.sheet.layer.cornerRadius=12;self.sheet.layer.borderWidth=1/UIScreen.mainScreen.scale;self.sheet.layer.borderColor=self.border.CGColor;
 self.sheet.clipsToBounds=YES;[self.view addSubview:self.sheet];self.sheet.accessibilityViewIsModal=YES;
 self.scroll=[UIScrollView new];self.scroll.alwaysBounceVertical=NO;[self.sheet addSubview:self.scroll];
 self.content=[UIStackView new];self.content.axis=UILayoutConstraintAxisVertical;self.content.spacing=12;[self.scroll addSubview:self.content];

 UIView *header=[UIView new];[header.heightAnchor constraintEqualToConstant:36].active=YES;
 UIImageView *branch=[UIImageView new];branch.image=LCIcon(@"branch",self.ink);branch.contentMode=UIViewContentModeCenter;[header addSubview:branch];
 branch.frame=CGRectMake(0,7,20,22);
 UILabel *title=[self label:@"从这里创建分支" size:16 bold:YES color:self.ink];title.accessibilityTraits|=UIAccessibilityTraitHeader;
 title.frame=CGRectMake(25,0,210,36);[header addSubview:title];
 [self.content addArrangedSubview:header];
 [self.content addArrangedSubview:[self label:@"选择这轮对话的复制范围，新分支会在创建后自动打开。" size:12 bold:NO color:self.muted]];
 if(self.excerpt.length){
  UIView *quote=[UIView new];quote.backgroundColor=self.dark?[UIColor colorWithWhite:.18 alpha:1]:[UIColor colorWithRed:.93 green:.945 blue:.96 alpha:1];
  UIView *rule=[UIView new];rule.backgroundColor=self.accent;UILabel *excerpt=[self label:self.excerpt size:12 bold:NO color:self.ink];excerpt.numberOfLines=3;
  for(UIView *v in @[rule,excerpt]){v.translatesAutoresizingMaskIntoConstraints=NO;[quote addSubview:v];}
  [NSLayoutConstraint activateConstraints:@[[rule.leadingAnchor constraintEqualToAnchor:quote.leadingAnchor],[rule.widthAnchor constraintEqualToConstant:2],[rule.topAnchor constraintEqualToAnchor:quote.topAnchor],[rule.bottomAnchor constraintEqualToAnchor:quote.bottomAnchor],[excerpt.leadingAnchor constraintEqualToAnchor:quote.leadingAnchor constant:11],[excerpt.trailingAnchor constraintEqualToAnchor:quote.trailingAnchor constant:-10],[excerpt.topAnchor constraintEqualToAnchor:quote.topAnchor constant:10],[excerpt.bottomAnchor constraintEqualToAnchor:quote.bottomAnchor constant:-10]]];
  [self.content addArrangedSubview:quote];
 }
 [self.content addArrangedSubview:[self label:@"分支位置" size:12 bold:NO color:self.muted]];
 self.before=[self option:@"从这轮之前重新提问" detail:@"复制之前的历史，将本轮第一条用户消息的文字填入输入框，等你编辑后发送。附件需重新添加。" action:@selector(selectBefore)];
 self.after=[self option:@"保留这轮并继续" detail:@"复制历史及本轮的完整提问、执行过程和回复，不包含之后的对话。" action:@selector(selectAfter)];
 [self.content addArrangedSubview:self.before];[self.content addArrangedSubview:self.after];
 [self.content addArrangedSubview:[self label:@"原对话保留。两个分支共用当前工作目录，文件不会复制或回退。复制的目标会等你发送消息后继续。" size:12 bold:NO color:self.muted]];
 self.error=[self label:@"" size:12 bold:NO color:[UIColor colorWithRed:.82 green:.30 blue:.29 alpha:1]];self.error.hidden=YES;[self.content addArrangedSubview:self.error];

 self.line=[UIView new];self.line.backgroundColor=self.border;[self.sheet addSubview:self.line];
 self.closeButton=[self button:@"" action:@selector(dismissSheet)];self.closeButton.accessibilityLabel=@"关闭";
 [self.closeButton setImage:LCIcon(@"close",self.muted) forState:UIControlStateNormal];
 self.cancel=[self button:@"取消" action:@selector(dismissSheet)];
 self.cancel.backgroundColor=self.dark?[UIColor colorWithWhite:.23 alpha:1]:[UIColor colorWithRed:.90 green:.92 blue:.94 alpha:1];
 self.confirm=[self button:@"创建并打开分支" action:@selector(create)];
 UIColor *cta=self.dark?UIColor.blackColor:UIColor.whiteColor;
 self.confirm.backgroundColor=self.dark?[UIColor colorWithWhite:.89 alpha:1]:[UIColor colorWithRed:.13 green:.15 blue:.18 alpha:1];
 [self.confirm setTitleColor:cta forState:UIControlStateNormal];[self.confirm setImage:LCIcon(@"branch",cta) forState:UIControlStateNormal];
 self.confirm.titleEdgeInsets=UIEdgeInsetsMake(0,6,0,0);
 [self updateSelection];
}
- (void)viewDidLayoutSubviews {
 [super viewDidLayoutSubviews];
 CGFloat w=MIN(520,self.view.bounds.size.width),h=self.view.bounds.size.height,pad=14, footer=58;
 CGFloat inner=w-2*pad;
 CGSize fitted=[self.content systemLayoutSizeFittingSize:CGSizeMake(inner,UILayoutFittingCompressedSize.height) withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
 CGFloat scrollH=MIN(ceil(fitted.height)+20,MAX(80,h-self.topLayoutGuide.length-footer-8));
 CGFloat sheetH=scrollH+footer;
 self.sheet.frame=CGRectMake((self.view.bounds.size.width-w)/2,h-sheetH,w,sheetH);
 self.scroll.frame=CGRectMake(0,0,w,scrollH);self.scroll.contentSize=CGSizeMake(w,ceil(fitted.height)+20);
 self.content.frame=CGRectMake(pad,10,inner,ceil(fitted.height));
 self.closeButton.frame=CGRectMake(w-49,8,39,39);
 self.line.frame=CGRectMake(pad,scrollH,inner,1/UIScreen.mainScreen.scale);
 self.confirm.frame=CGRectMake(w-pad-151,scrollH+11,151,36);
 self.cancel.frame=CGRectMake(CGRectGetMinX(self.confirm.frame)-62,scrollH+11,54,36);
}
- (void)updateSelection {
 for(UIButton *option in @[self.before,self.after]){
  BOOL selected=(option==self.after)==self.keepTurn;
  option.accessibilityTraits=UIAccessibilityTraitButton|(selected?UIAccessibilityTraitSelected:0);
  option.layer.borderColor=(selected?self.accent:self.border).CGColor;
  option.backgroundColor=selected?(self.dark?[UIColor colorWithRed:.15 green:.21 blue:.29 alpha:1]:[UIColor colorWithRed:.952 green:.968 blue:.984 alpha:1]):UIColor.clearColor;
  UILabel *radio=[option viewWithTag:51];radio.text=selected?@"◉":@"○";radio.textColor=selected?self.accent:self.muted;
 }
}
- (void)selectBefore {if(!self.busy){self.keepTurn=NO;[self updateSelection];}}
- (void)selectAfter {if(!self.busy){self.keepTurn=YES;[self updateSelection];}}
- (void)dismissSheet {if(!self.busy)[self dismissViewControllerAnimated:YES completion:nil];}
- (void)create {
 if(self.busy||!self.submit)return;
 self.busy=YES;self.confirm.enabled=NO;self.error.hidden=YES;[self.view setNeedsLayout];
 [self.confirm setTitle:@"正在创建…" forState:UIControlStateNormal];
 __weak typeof(self) weak=self;self.submit(self.keepTurn,^(NSString *error){
  LCBranchSheet *sheet=weak;if(!sheet||!error.length)return;
  sheet.busy=NO;sheet.confirm.enabled=YES;[sheet.confirm setTitle:@"创建并打开分支" forState:UIControlStateNormal];
  sheet.error.text=error;sheet.error.hidden=NO;[sheet.view setNeedsLayout];[sheet.view layoutIfNeeded];
  [sheet.scroll scrollRectToVisible:CGRectMake(0,MAX(0,sheet.scroll.contentSize.height-30),1,30) animated:YES];
 });
}
@end
