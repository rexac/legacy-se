#import "LCLogin.h"
#import "LCIcon.h"
#import "LCState.h"

static UIColor *LCLoginColor(CGFloat r,CGFloat g,CGFloat b){return [UIColor colorWithRed:r green:g blue:b alpha:1];}
static UIColor *LCLoginInk(void){return LCLoginColor(.94,.96,.99);}
static UIColor *LCLoginMuted(void){return LCLoginColor(.64,.70,.78);}
static UIColor *LCLoginAccent(void){return LCLoginColor(.60,.88,.80);}

@interface LCLogin ()
@property(nonatomic,strong) CAGradientLayer *backdrop;
@property(nonatomic,strong) UIScrollView *scroll;
@property(nonatomic,strong) UIView *panel;
@property(nonatomic,strong) UIView *mark;
@property(nonatomic,strong) UILabel *eyebrow;
@property(nonatomic,strong) UILabel *heading;
@property(nonatomic,strong) UILabel *subtitle;
@property(nonatomic,strong) UILabel *cardTitle;
@property(nonatomic,strong) UILabel *serverLabel;
@property(nonatomic,strong) UILabel *passwordLabel;
@property(nonatomic,strong) UILabel *footer;
@property(nonatomic,strong) UITextField *server;
@property(nonatomic,strong) UITextField *password;
@property(nonatomic,strong) UIButton *submit;
@property(nonatomic,strong) UIActivityIndicatorView *spinner;
@property(nonatomic,strong) UILabel *error;
@property(nonatomic) CGFloat keyboardTop;
@property(nonatomic) BOOL submitting;
@end

@implementation LCLogin
- (UIStatusBarStyle)preferredStatusBarStyle {return UIStatusBarStyleLightContent;}
- (void)viewDidLoad {
 [super viewDidLoad];self.keyboardTop=CGFLOAT_MAX;self.automaticallyAdjustsScrollViewInsets=NO;
 self.view.backgroundColor=LCLoginColor(.056,.070,.096);self.view.tintColor=LCLoginAccent();
 self.backdrop=[CAGradientLayer layer];
 self.backdrop.colors=@[(id)LCLoginColor(.106,.162,.178).CGColor,(id)self.view.backgroundColor.CGColor,(id)LCLoginColor(.067,.089,.124).CGColor];
 self.backdrop.locations=@[@0,@.55,@1];self.backdrop.startPoint=CGPointMake(0,0);self.backdrop.endPoint=CGPointMake(1,1);
 [self.view.layer insertSublayer:self.backdrop atIndex:0];
 self.scroll=[UIScrollView new];self.scroll.keyboardDismissMode=UIScrollViewKeyboardDismissModeInteractive;[self.view addSubview:self.scroll];
 self.mark=[UIView new];self.mark.backgroundColor=LCLoginColor(.11,.24,.24);self.mark.layer.cornerRadius=12;self.mark.layer.borderWidth=1;self.mark.layer.borderColor=LCLoginColor(.20,.38,.36).CGColor;
 [self.scroll addSubview:self.mark];
 UIImageView *logo=[[UIImageView alloc]initWithImage:LCIcon(@"terminal",LCLoginAccent())];logo.frame=CGRectMake(9,9,24,24);[self.mark addSubview:logo];
 self.eyebrow=[self label:@"PRIVATE WORKSPACE" size:9 weight:UIFontWeightSemibold in:self.scroll];
 self.eyebrow.attributedText=[[NSAttributedString alloc]initWithString:@"PRIVATE WORKSPACE" attributes:@{NSFontAttributeName:self.eyebrow.font,NSForegroundColorAttributeName:LCLoginAccent(),NSKernAttributeName:@1.7}];
 self.heading=[self label:@"Retro" size:39 weight:UIFontWeightSemibold in:self.scroll];
 self.heading.accessibilityTraits=UIAccessibilityTraitHeader;
 self.subtitle=[self label:@"连接你的 Codex 工作台" size:14 weight:UIFontWeightRegular in:self.scroll];self.subtitle.textColor=LCLoginMuted();
 self.panel=[UIView new];self.panel.backgroundColor=LCLoginColor(.093,.119,.158);
 self.panel.layer.cornerRadius=14;self.panel.layer.borderWidth=1;self.panel.layer.borderColor=LCLoginColor(.18,.23,.29).CGColor;[self.scroll addSubview:self.panel];
 self.cardTitle=[self label:@"登录控制台" size:17 weight:UIFontWeightSemibold in:self.panel];
 self.serverLabel=[self label:@"服务器地址" size:12 weight:UIFontWeightMedium in:self.panel];
 self.server=[self field:@"http://服务器地址:端口" icon:@"terminal"];self.server.accessibilityLabel=self.serverLabel.text;
 self.server.text=self.serverAddress;self.server.keyboardType=UIKeyboardTypeURL;self.server.returnKeyType=UIReturnKeyNext;
 self.server.font=[UIFont fontWithName:@"Menlo-Regular" size:13]?:[UIFont systemFontOfSize:13];
 self.passwordLabel=[self label:@"登录密码" size:12 weight:UIFontWeightMedium in:self.panel];
 self.password=[self field:@"输入控制台密码" icon:@"key"];self.password.accessibilityLabel=self.passwordLabel.text;
 self.password.secureTextEntry=YES;self.password.returnKeyType=UIReturnKeyGo;
 self.submit=[UIButton buttonWithType:UIButtonTypeSystem];self.submit.backgroundColor=LCLoginAccent();self.submit.layer.cornerRadius=8;
 self.submit.titleLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];[self.submit setTitleColor:LCLoginColor(.06,.18,.16) forState:UIControlStateNormal];
 [self.submit setTitle:@"连接并登录" forState:UIControlStateNormal];[self.submit addTarget:self action:@selector(login) forControlEvents:UIControlEventTouchUpInside];[self.panel addSubview:self.submit];
 self.spinner=[[UIActivityIndicatorView alloc]initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];self.spinner.color=LCLoginColor(.06,.18,.16);[self.submit addSubview:self.spinner];
 self.error=[self label:@"" size:12 weight:UIFontWeightMedium in:self.panel];self.error.textColor=LCLoginColor(1,.68,.66);self.error.numberOfLines=0;
 self.footer=[self label:@"连接其他设备时，请填写其局域网地址和端口。" size:11 weight:UIFontWeightRegular in:self.scroll];
 self.footer.textColor=LCLoginMuted();self.footer.textAlignment=NSTextAlignmentCenter;
 [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];
}
- (UILabel *)label:(NSString *)text size:(CGFloat)size weight:(CGFloat)weight in:(UIView *)parent {
 UILabel *label=[UILabel new];label.text=text;label.textColor=LCLoginInk();label.font=[UIFont systemFontOfSize:size weight:weight];[parent addSubview:label];return label;
}
- (UITextField *)field:(NSString *)placeholder icon:(NSString *)name {
 UITextField *field=[UITextField new];field.font=[UIFont systemFontOfSize:15];field.textColor=LCLoginInk();
 field.attributedPlaceholder=[[NSAttributedString alloc]initWithString:placeholder attributes:@{NSForegroundColorAttributeName:LCLoginMuted()}];
 field.backgroundColor=LCLoginColor(.062,.084,.119);field.layer.cornerRadius=8;field.layer.borderWidth=1;
 field.layer.borderColor=LCLoginColor(.22,.28,.35).CGColor;field.keyboardAppearance=UIKeyboardAppearanceDark;
 UIView *inset=[[UIView alloc]initWithFrame:CGRectMake(0,0,38,44)];
 UIImageView *icon=[[UIImageView alloc]initWithImage:LCIcon(name,LCLoginMuted())];icon.center=CGPointMake(19,22);[inset addSubview:icon];
 field.leftView=inset;field.leftViewMode=UITextFieldViewModeAlways;field.clearButtonMode=UITextFieldViewModeWhileEditing;
 field.autocapitalizationType=UITextAutocapitalizationTypeNone;field.autocorrectionType=UITextAutocorrectionTypeNo;field.spellCheckingType=UITextSpellCheckingTypeNo;
 field.delegate=self;[self.panel addSubview:field];return field;
}
- (void)keyboard:(NSNotification *)note {
 CGRect frame=[self.view convertRect:[note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
 self.keyboardTop=CGRectIntersectsRect(frame,self.view.bounds)?CGRectGetMinY(frame):CGFLOAT_MAX;
 [UIView animateWithDuration:[note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] delay:0 options:([note.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue]<<16)|UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction animations:^{
  [self.view setNeedsLayout];[self.view layoutIfNeeded];[self revealFocusedField];
 } completion:nil];
}
- (void)revealFocusedField {
 UITextField *field=self.server.isFirstResponder?self.server:self.password.isFirstResponder?self.password:nil;
 if(field&&self.keyboardTop<CGFLOAT_MAX){
  CGRect target=[field convertRect:field.bounds toView:self.scroll];
  [self.scroll scrollRectToVisible:CGRectInset(target,0,-12) animated:NO];
 }
}
- (void)viewDidLayoutSubviews {
 [super viewDidLayoutSubviews];
 CGFloat w=self.view.bounds.size.width,fullHeight=self.view.bounds.size.height,top=self.topLayoutGuide.length;
 CGFloat width=MIN(384,MAX(0,w-40)),x=floor((w-width)/2),inner=MAX(0,width-32);
 self.backdrop.frame=self.view.bounds;
 self.scroll.frame=CGRectMake(0,top,w,MAX(0,MIN(fullHeight,self.keyboardTop)-top));
 CGFloat errorHeight=self.error.text.length?ceil([self.error sizeThatFits:CGSizeMake(inner,CGFLOAT_MAX)].height)+10:0;
 CGFloat panelHeight=260+errorHeight,groupHeight=114+panelHeight+38;
 CGFloat y=MAX(16,floor((fullHeight-top-groupHeight)/2));
 self.mark.frame=CGRectMake(x,y,42,42);
 self.eyebrow.frame=CGRectMake(x+54,y,MAX(0,width-54),14);
 self.heading.frame=CGRectMake(x+52,y+11,MAX(0,width-52),49);
 self.subtitle.frame=CGRectMake(x,y+69,width,23);
 self.panel.frame=CGRectMake(x,y+114,width,panelHeight);
 self.cardTitle.frame=CGRectMake(16,15,inner,24);
 self.serverLabel.frame=CGRectMake(16,49,inner,16);self.server.frame=CGRectMake(16,71,inner,44);
 self.passwordLabel.frame=CGRectMake(16,126,inner,16);self.password.frame=CGRectMake(16,148,inner,44);
 self.error.frame=CGRectMake(16,197,inner,MAX(0,errorHeight-4));
 self.submit.frame=CGRectMake(16,202+errorHeight,inner,44);self.spinner.center=CGPointMake(20,22);
 self.footer.frame=CGRectMake(x,CGRectGetMaxY(self.panel.frame)+12,width,24);
 self.scroll.contentSize=CGSizeMake(w,CGRectGetMaxY(self.footer.frame)+18);
}
- (void)textFieldDidBeginEditing:(UITextField *)field {field.layer.borderColor=LCLoginAccent().CGColor;[self revealFocusedField];}
- (void)textFieldDidEndEditing:(UITextField *)field {field.layer.borderColor=LCLoginColor(.22,.28,.35).CGColor;}
- (BOOL)textFieldShouldReturn:(UITextField *)field {
 if(field==self.server)[self.password becomeFirstResponder];else [self login];return NO;
}
- (void)setBusy:(BOOL)busy {
 self.submitting=busy;self.server.enabled=!busy;self.password.enabled=!busy;self.submit.enabled=!busy;
 [self.submit setTitle:busy?@"正在连接…":@"连接并登录" forState:UIControlStateNormal];
 if(busy)[self.spinner startAnimating];else [self.spinner stopAnimating];
}
- (void)login {
 if(self.submitting||!self.authenticate)return;
 NSString *server=LCServerOrigin(self.server.text);NSString *password=self.password.text;
 if(!server||!password.length){
  self.error.text=server?@"请输入登录密码。":@"请输入 HTTP 或 HTTPS 服务器根地址。";
  [self.view setNeedsLayout];[(server?self.password:self.server) becomeFirstResponder];return;
 }
 self.server.text=server;self.error.text=@"";[self.view endEditing:YES];[self.view setNeedsLayout];[self setBusy:YES];
 self.authenticate(server,password,^(NSError *error){
  [self setBusy:NO];
  if(error){
   self.error.text=error.code==401||error.code==403?@"登录未通过，请核对密码。":[error.domain isEqual:NSURLErrorDomain]?@"连接失败，请检查服务器地址和网络。":@"服务器未接受登录，请核对地址后重试。";
   [self.view setNeedsLayout];return;
  }
  self.password.text=@"";void(^completed)(NSString *)=self.completed;
  [self dismissViewControllerAnimated:YES completion:^{if(completed)completed(server);}];
 });
}
- (void)dealloc {[NSNotificationCenter.defaultCenter removeObserver:self];}
@end
