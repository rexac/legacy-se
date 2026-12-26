#import "LCTerminal.h"
#import "LCIcon.h"

@interface LCTerminal () <UITextViewDelegate>
@property(nonatomic,strong) UITextField *cwd;
@property(nonatomic,strong) UITextView *command;
@property(nonatomic,strong) UITextView *output;
@property(nonatomic,strong) UIButton *run;
@property(nonatomic,strong) UIButton *clear;
@property(nonatomic,strong) UIView *directoryBar;
@property(nonatomic,strong) UIView *inputBar;
@property(nonatomic,strong) UIView *directoryLine;
@property(nonatomic,strong) UIView *inputLine;
@property(nonatomic,strong) UIImageView *directoryIcon;
@property(nonatomic,strong) UIImageView *idleIcon;
@property(nonatomic,strong) UILabel *idle;
@property(nonatomic,strong) UILabel *prompt;
@property(nonatomic,strong) UILabel *placeholder;
@property(nonatomic,strong) UIColor *ink;
@property(nonatomic,strong) UIColor *muted;
@property(nonatomic,strong) UIColor *border;
@property(nonatomic,copy) NSString *commandID;
@property(nonatomic) CGFloat keyboardTop;
@property(nonatomic) BOOL stopping;
@end

@implementation LCTerminal
- (UILabel *)label:(NSString *)text {
 UILabel *label=[UILabel new];label.text=text;label.textColor=self.muted;label.font=[UIFont fontWithName:@"Menlo" size:11];return label;
}
- (UIImageView *)icon:(NSString *)name {
 UIImageView *view=[[UIImageView alloc]initWithImage:LCIcon(name,self.muted)];view.contentMode=UIViewContentModeCenter;return view;
}
- (void)viewDidLoad {
 [super viewDidLoad];self.title=@"命令";self.keyboardTop=CGFLOAT_MAX;self.automaticallyAdjustsScrollViewInsets=NO;
 BOOL dark=[NSUserDefaults.standardUserDefaults boolForKey:@"nativeDarkTheme"];
 self.ink=dark?[UIColor colorWithRed:.85 green:.88 blue:.92 alpha:1]:[UIColor colorWithRed:.18 green:.23 blue:.29 alpha:1];
 self.muted=dark?[UIColor colorWithRed:.64 green:.70 blue:.77 alpha:1]:[UIColor colorWithRed:.39 green:.45 blue:.52 alpha:1];
 self.border=dark?[UIColor colorWithRed:.24 green:.29 blue:.35 alpha:1]:[UIColor colorWithRed:.80 green:.83 blue:.87 alpha:1];
 UIColor *panel=dark?[UIColor colorWithRed:.10 green:.12 blue:.15 alpha:1]:UIColor.whiteColor;
 self.view.backgroundColor=dark?[UIColor colorWithRed:.073 green:.087 blue:.105 alpha:1]:[UIColor colorWithRed:.952 green:.965 blue:.976 alpha:1];
 self.directoryBar=[UIView new];self.directoryBar.backgroundColor=panel;[self.view addSubview:self.directoryBar];
 self.inputBar=[UIView new];self.inputBar.backgroundColor=panel;[self.view addSubview:self.inputBar];
 self.directoryLine=[UIView new];self.directoryLine.backgroundColor=self.border;[self.directoryBar addSubview:self.directoryLine];
 self.inputLine=[UIView new];self.inputLine.backgroundColor=self.border;[self.inputBar addSubview:self.inputLine];
 self.directoryIcon=[self icon:@"terminal"];[self.directoryBar addSubview:self.directoryIcon];
 self.cwd=[UITextField new];self.cwd.text=self.directory;self.cwd.textColor=self.ink;self.cwd.font=[UIFont fontWithName:@"Menlo" size:11];
 self.cwd.autocapitalizationType=UITextAutocapitalizationTypeNone;self.cwd.autocorrectionType=UITextAutocorrectionTypeNo;
 self.cwd.leftView=[[UIView alloc]initWithFrame:CGRectMake(0,0,8,1)];self.cwd.leftViewMode=UITextFieldViewModeAlways;
 self.cwd.keyboardAppearance=dark?UIKeyboardAppearanceDark:UIKeyboardAppearanceDefault;
 self.cwd.accessibilityLabel=@"工作目录";self.cwd.backgroundColor=self.view.backgroundColor;self.cwd.layer.cornerRadius=5;
 self.cwd.layer.borderWidth=1/UIScreen.mainScreen.scale;self.cwd.layer.borderColor=self.border.CGColor;[self.directoryBar addSubview:self.cwd];
 self.clear=[UIButton buttonWithType:UIButtonTypeSystem];self.clear.accessibilityLabel=@"清空命令输出";
 [self.clear setImage:LCIcon(@"trash",self.muted) forState:UIControlStateNormal];
 [self.clear addTarget:self action:@selector(clearOutput) forControlEvents:UIControlEventTouchUpInside];[self.directoryBar addSubview:self.clear];

 self.output=[UITextView new];self.output.editable=NO;self.output.font=[UIFont fontWithName:@"Menlo" size:11];self.output.textColor=self.ink;
 self.output.backgroundColor=UIColor.clearColor;self.output.textContainerInset=UIEdgeInsetsMake(10,8,10,8);[self.view addSubview:self.output];
 self.idleIcon=[self icon:@"terminal"];[self.view addSubview:self.idleIcon];
 self.idle=[self label:@"等待命令"];self.idle.font=[UIFont systemFontOfSize:12];[self.view addSubview:self.idle];
 self.prompt=[self label:@"$"];[self.inputBar addSubview:self.prompt];
 self.command=[UITextView new];self.command.font=[UIFont fontWithName:@"Menlo" size:12];self.command.textColor=self.ink;
 self.command.tintColor=self.ink;self.command.backgroundColor=UIColor.clearColor;self.command.delegate=self;
 self.command.textContainerInset=UIEdgeInsetsMake(10,0,8,0);self.command.textContainer.lineFragmentPadding=0;
 self.command.autocapitalizationType=UITextAutocapitalizationTypeNone;self.command.autocorrectionType=UITextAutocorrectionTypeNo;
 self.command.keyboardAppearance=dark?UIKeyboardAppearanceDark:UIKeyboardAppearanceDefault;
 self.command.accessibilityLabel=@"输入 Shell 命令";[self.inputBar addSubview:self.command];
 self.placeholder=[self label:@"输入 Shell 命令"];self.placeholder.userInteractionEnabled=NO;[self.inputBar addSubview:self.placeholder];
 self.run=[UIButton buttonWithType:UIButtonTypeSystem];[self.run addTarget:self action:@selector(runOrStop) forControlEvents:UIControlEventTouchUpInside];[self.inputBar addSubview:self.run];
 self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc]initWithTitle:@"关闭" style:UIBarButtonItemStyleDone target:self action:@selector(close)];
 [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];
 [self updateControls];
}
- (void)updateControls {
 BOOL hasCommand=[self.command.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length>0;
 self.placeholder.hidden=self.command.text.length>0;
 self.run.enabled=self.commandID?!self.stopping:hasCommand;
 self.run.accessibilityLabel=self.commandID?@"停止命令":@"运行命令";
 [self.run setImage:LCIcon(self.commandID?@"stop-fill":@"run",self.run.enabled?self.ink:self.muted) forState:UIControlStateNormal];
 self.run.alpha=self.run.enabled?1:.48;
 self.clear.enabled=self.output.text.length>0;
 self.clear.alpha=self.clear.enabled?1:.48;
 self.idle.hidden=self.idleIcon.hidden=self.output.text.length>0;
}
- (void)textViewDidChange:(UITextView *)textView {[self updateControls];[self.view setNeedsLayout];}
- (void)keyboard:(NSNotification *)n {
 if(!self.view.window)return;
 CGRect frame=[self.view convertRect:[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromCoordinateSpace:self.view.window.screen.coordinateSpace];
 self.keyboardTop=CGRectIntersectsRect(frame,self.view.bounds)?CGRectGetMinY(frame):CGFLOAT_MAX;
 [UIView animateWithDuration:[n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] delay:0 options:([n.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue]<<16)|UIViewAnimationOptionBeginFromCurrentState animations:^{[self.view setNeedsLayout];[self.view layoutIfNeeded];} completion:nil];
}
- (void)viewDidLayoutSubviews {
 [super viewDidLayoutSubviews];
 CGFloat w=self.view.bounds.size.width,top=self.embedded?0:self.topLayoutGuide.length,bottom=MIN(self.view.bounds.size.height,self.keyboardTop),pixel=1/UIScreen.mainScreen.scale;
 self.directoryBar.frame=CGRectMake(0,top,w,42);
 self.directoryIcon.frame=CGRectMake(7,0,22,42);self.cwd.frame=CGRectMake(33,6,MAX(0,w-76),30);
 self.clear.frame=CGRectMake(w-41,1,39,39);self.directoryLine.frame=CGRectMake(0,42-pixel,w,pixel);
 CGFloat bottomHeight=MIN(90,MAX(44,ceil([self.command sizeThatFits:CGSizeMake(MAX(1,w-68),CGFLOAT_MAX)].height)+4));
 CGFloat inputTop=MAX(top+42,bottom-bottomHeight);
 self.inputBar.frame=CGRectMake(0,inputTop,w,MIN(bottomHeight,MAX(0,bottom-inputTop)));
 self.inputLine.frame=CGRectMake(0,0,w,pixel);
 self.prompt.frame=CGRectMake(10,2,14,35);self.command.frame=CGRectMake(26,3,MAX(0,w-68),MAX(0,bottomHeight-6));
 self.placeholder.frame=CGRectMake(26,2,MAX(0,w-68),35);self.run.frame=CGRectMake(w-42,MAX(0,bottomHeight-43),42,42);
 self.output.frame=CGRectMake(0,top+42,w,MAX(0,inputTop-top-42));
 self.idleIcon.frame=CGRectMake(7,top+59,22,24);self.idle.frame=CGRectMake(33,top+59,w-44,24);
 self.idle.hidden=self.idleIcon.hidden=self.output.text.length>0||CGRectGetMaxY(self.idle.frame)>inputTop;
}
- (void)clearOutput {self.output.text=@"";[self updateControls];}
- (void)runOrStop {if(self.commandID)[self interrupt];else [self execute];}
- (void)appendOutput:(NSString *)chunk {
 NSString *text=[self.output.text?:@"" stringByAppendingString:chunk];
 if(text.length>200000)text=[@"（更早的输出已省略）\n" stringByAppendingString:[text substringFromIndex:NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:text.length-200000])]];
 self.output.text=text;[self updateControls];if(text.length)[self.output scrollRangeToVisible:NSMakeRange(text.length-1,1)];
}
- (void)execute {
 NSString *text=[self.command.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
 if(!text.length||self.commandID||!self.request)return;
 self.commandID=NSUUID.UUID.UUIDString;self.command.text=@"";
 [self appendOutput:[NSString stringWithFormat:@"$ %@\n",text]];[self.view endEditing:YES];[self.view setNeedsLayout];
 self.request(@"POST",@"/api/commands",@{@"cwd":self.cwd.text.length?self.cwd.text:self.directory?:@"/mnt/HDD",@"command":text,@"commandId":self.commandID},^(id data,NSError *error){
  self.commandID=nil;self.stopping=NO;
  NSDictionary *result=[data isKindOfClass:NSDictionary.class]?data:nil;
  NSMutableString *output=[NSMutableString string];
  for(NSString *key in @[@"output",@"stdout",@"stderr"])if([result[key] isKindOfClass:NSString.class])[output appendString:result[key]];
  [self appendOutput:[NSString stringWithFormat:@"%@\n%@\n\n",output,error.localizedDescription?:[NSString stringWithFormat:@"退出码：%@",result[@"exitCode"]?:@"—"]]];
 });
}
- (void)interrupt {
 if(!self.commandID||self.stopping)return;self.stopping=YES;[self updateControls];
 NSString *identifier=self.commandID;
 self.request(@"DELETE",[@"/api/commands/" stringByAppendingString:identifier],nil,^(id data,NSError *error){
  if(error&&[self.commandID isEqual:identifier]){self.stopping=NO;[self appendOutput:[@"\n" stringByAppendingString:error.localizedDescription]];}
 });
}
- (void)close {
 if(self.commandID){UIAlertController *a=[UIAlertController alertControllerWithTitle:@"命令仍在运行" message:@"关闭页面不会中止命令。" preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"继续查看" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"关闭页面" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[self dismissViewControllerAnimated:YES completion:nil];}]];[self presentViewController:a animated:YES completion:nil];}else[self dismissViewControllerAnimated:YES completion:nil];
}
- (void)dealloc {[NSNotificationCenter.defaultCenter removeObserver:self];}
@end
