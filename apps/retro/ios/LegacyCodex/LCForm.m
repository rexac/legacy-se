#import "LCForm.h"
#import "LCIcon.h"
#import "LCDirectoryView.h"
@interface LCFormCell : UITableViewCell
@end
@implementation LCFormCell
- (void)layoutSubviews {[super layoutSubviews];UIView *label=[self.contentView viewWithTag:802],*choice=[self.contentView viewWithTag:803];if(label){CGFloat w=self.contentView.bounds.size.width,h=self.contentView.bounds.size.height;
 label.frame=CGRectMake(0,0,MIN(80,w*.30),h);choice.frame=CGRectMake(CGRectGetMaxX(label.frame)+8,5,MAX(40,w-CGRectGetMaxX(label.frame)-8),h-10);
 [self.contentView viewWithTag:804].frame=CGRectMake(w-18,0,18,h);
 [self.contentView viewWithTag:805].frame=CGRectMake(22,0,72,h);
 [self.contentView viewWithTag:806].frame=CGRectMake(98,0,MAX(0,w-120),h);
 [self.contentView viewWithTag:807].frame=CGRectMake(0,0,17,h);
 [self.contentView viewWithTag:808].frame=CGRectMake(0,4,w,h-8);
 }
 UIView *embedded=[self.contentView viewWithTag:801];if(embedded){CGFloat padding=[embedded isKindOfClass:LCDirectoryView.class]?0:6;embedded.frame=CGRectInset(self.contentView.bounds,padding,[embedded isKindOfClass:UITextField.class]?0:4);}}
@end
@interface LCForm ()
@property(nonatomic,strong) UIView *card;
@property(nonatomic,strong) UILabel *headingLabel;
@property(nonatomic,strong) UILabel *scopeBadge;
@property(nonatomic,strong) UIImageView *settingsIcon;
@property(nonatomic,strong) UIView *headerRule;
@property(nonatomic,strong) UIView *footerRule;
@property(nonatomic,strong) UILabel *errorLabel;
@property(nonatomic,strong) UIButton *closeButton;
@property(nonatomic,strong) UIButton *cancelButton;
@property(nonatomic,strong) UIButton *saveButton;
@property(nonatomic,strong) LCDirectoryView *directory;
@property(nonatomic,strong) UIButton *useDirectoryButton;
@property(nonatomic,copy) NSString *pendingDirectory;
@property(nonatomic) BOOL submitting;
@property(nonatomic) BOOL compact;
@property(nonatomic) BOOL dark;
@property(nonatomic) CGFloat keyboardTop;
@end
@implementation LCForm
- (instancetype)initWithStyle:(UITableViewStyle)style {return [super initWithNibName:nil bundle:nil];}
- (UIColor *)foreground {return self.dark?[UIColor colorWithWhite:.85 alpha:1]:[UIColor colorWithRed:.13 green:.15 blue:.18 alpha:1];}
- (void)viewDidLoad {
 [super viewDidLoad];self.view.tintColor=[UIColor colorWithRed:.45 green:.64 blue:.9 alpha:1];self.automaticallyAdjustsScrollViewInsets=NO;self.dark=[NSUserDefaults.standardUserDefaults boolForKey:@"nativeDarkTheme"];self.keyboardTop=CGFLOAT_MAX;self.title=self.heading;self.compact=[self.heading hasPrefix:@"执行设置"];self.view.backgroundColor=[UIColor colorWithWhite:0 alpha:.45];
 if(self.compact||self.floating){self.view.backgroundColor=UIColor.clearColor;UIButton *shade=[UIButton buttonWithType:UIButtonTypeCustom];shade.frame=self.view.bounds;shade.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;[shade addTarget:self action:@selector(cancel) forControlEvents:UIControlEventTouchUpInside];[self.view addSubview:shade];}
 self.card=[UIView new];self.card.backgroundColor=self.dark?[UIColor colorWithRed:.10 green:.114 blue:.14 alpha:1]:UIColor.whiteColor;self.card.layer.cornerRadius=12;self.card.clipsToBounds=YES;self.card.layer.borderWidth=.5;self.card.layer.borderColor=(self.dark?[UIColor colorWithWhite:.25 alpha:1]:[UIColor colorWithWhite:.82 alpha:1]).CGColor;[self.view addSubview:self.card];
 self.headingLabel=[UILabel new];self.headingLabel.text=self.heading;if(self.directoryLoad){NSMutableAttributedString *title=[[NSMutableAttributedString alloc]initWithString:[@"NEW THREAD\n" stringByAppendingString:self.heading] attributes:@{NSFontAttributeName:[UIFont boldSystemFontOfSize:16]}];[title addAttributes:@{NSFontAttributeName:[UIFont boldSystemFontOfSize:8],NSForegroundColorAttributeName:UIColor.grayColor,NSKernAttributeName:@1.5} range:NSMakeRange(0,10)];self.headingLabel.attributedText=title;self.headingLabel.numberOfLines=2;}if(!self.directoryLoad)self.headingLabel.font=[UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];self.headingLabel.textColor=[self foreground];[self.card addSubview:self.headingLabel];
 self.closeButton=[UIButton buttonWithType:UIButtonTypeSystem];[self.closeButton setImage:LCIcon(@"close",UIColor.grayColor) forState:UIControlStateNormal];self.closeButton.accessibilityLabel=@"关闭";[self.closeButton addTarget:self action:@selector(cancel) forControlEvents:UIControlEventTouchUpInside];[self.card addSubview:self.closeButton];
 self.tableView=[[UITableView alloc]initWithFrame:CGRectZero style:self.compact?UITableViewStylePlain:UITableViewStyleGrouped];self.tableView.dataSource=self;self.tableView.delegate=self;self.tableView.backgroundColor=UIColor.clearColor;self.tableView.separatorStyle=UITableViewCellSeparatorStyleNone;self.tableView.rowHeight=UITableViewAutomaticDimension;self.tableView.estimatedRowHeight=46;self.tableView.estimatedSectionHeaderHeight=0;self.tableView.estimatedSectionFooterHeight=0;self.tableView.sectionHeaderHeight=self.compact?.01:28;self.tableView.sectionFooterHeight=self.compact?.01:8;self.tableView.keyboardDismissMode=UIScrollViewKeyboardDismissModeInteractive;[self.card addSubview:self.tableView];
 if(self.directoryLoad){self.useDirectoryButton=[UIButton buttonWithType:UIButtonTypeSystem];[self.useDirectoryButton setTitle:@"使用此文件夹" forState:UIControlStateNormal];self.useDirectoryButton.titleLabel.font=[UIFont systemFontOfSize:11];self.useDirectoryButton.layer.cornerRadius=6;self.useDirectoryButton.layer.borderWidth=1;self.useDirectoryButton.layer.borderColor=(self.dark?[UIColor colorWithWhite:.3 alpha:1]:[UIColor colorWithWhite:.8 alpha:1]).CGColor;[self.useDirectoryButton setTitleColor:[self foreground] forState:UIControlStateNormal];[self.useDirectoryButton addTarget:self action:@selector(useDirectory) forControlEvents:UIControlEventTouchUpInside];[self.card addSubview:self.useDirectoryButton];}
 if(self.compact){
  self.card.clipsToBounds=NO;self.card.layer.cornerRadius=9;
  self.card.layer.shadowOffset=CGSizeMake(0,6);self.card.layer.shadowOpacity=.18;self.card.layer.shadowRadius=14;
  self.headingLabel.text=@"执行设置";self.headingLabel.font=[UIFont boldSystemFontOfSize:12];
  self.settingsIcon=[[UIImageView alloc]initWithImage:LCIcon(@"settings",[self foreground])];self.settingsIcon.contentMode=UIViewContentModeCenter;[self.card addSubview:self.settingsIcon];
  self.scopeBadge=[UILabel new];self.scopeBadge.text=@"仅下一轮";self.scopeBadge.font=[UIFont systemFontOfSize:10];self.scopeBadge.textAlignment=NSTextAlignmentCenter;
  self.scopeBadge.textColor=self.dark?[UIColor colorWithWhite:.75 alpha:1]:[UIColor colorWithRed:.37 green:.43 blue:.51 alpha:1];
  self.scopeBadge.backgroundColor=self.dark?[UIColor colorWithWhite:.21 alpha:1]:[UIColor colorWithRed:.95 green:.96 blue:.98 alpha:1];
  self.scopeBadge.layer.cornerRadius=4;self.scopeBadge.clipsToBounds=YES;[self.card addSubview:self.scopeBadge];
  self.headerRule=[UIView new];self.footerRule=[UIView new];
  for(UIView *rule in @[self.headerRule,self.footerRule]){rule.backgroundColor=[UIColor colorWithCGColor:self.card.layer.borderColor];[self.card addSubview:rule];}
 }
 self.errorLabel=[UILabel new];self.errorLabel.font=[UIFont systemFontOfSize:11];self.errorLabel.textColor=[UIColor colorWithRed:.87 green:.32 blue:.32 alpha:1];self.errorLabel.numberOfLines=2;[self.card addSubview:self.errorLabel];
 self.cancelButton=[UIButton buttonWithType:UIButtonTypeSystem];[self.cancelButton setTitle:@"取消" forState:UIControlStateNormal];self.cancelButton.titleLabel.font=[UIFont systemFontOfSize:13];[self.cancelButton setTitleColor:[self foreground] forState:UIControlStateNormal];self.cancelButton.layer.borderWidth=1;self.cancelButton.layer.borderColor=(self.dark?[UIColor colorWithWhite:.3 alpha:1]:[UIColor colorWithWhite:.8 alpha:1]).CGColor;self.cancelButton.layer.cornerRadius=6;[self.cancelButton addTarget:self action:@selector(cancel) forControlEvents:UIControlEventTouchUpInside];[self.card addSubview:self.cancelButton];
 self.saveButton=[UIButton buttonWithType:UIButtonTypeSystem];NSString *save=self.readOnly?@"关闭":[self.heading isEqual:@"在项目中开启会话"]?@"创建线程":@"保存";[self.saveButton setTitle:save forState:UIControlStateNormal];self.saveButton.titleLabel.font=[UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];self.saveButton.backgroundColor=self.dark?[UIColor colorWithWhite:.91 alpha:1]:[UIColor colorWithRed:.15 green:.17 blue:.20 alpha:1];[self.saveButton setTitleColor:self.dark?UIColor.blackColor:UIColor.whiteColor forState:UIControlStateNormal];self.saveButton.layer.cornerRadius=6;[self.saveButton addTarget:self action:self.readOnly?@selector(cancel):@selector(done) forControlEvents:UIControlEventTouchUpInside];[self.card addSubview:self.saveButton];self.cancelButton.hidden=self.readOnly;if(self.compact){[self.cancelButton setTitle:@"恢复默认" forState:UIControlStateNormal];[self.cancelButton removeTarget:self action:@selector(cancel) forControlEvents:UIControlEventTouchUpInside];[self.cancelButton addTarget:self action:@selector(resetValues) forControlEvents:UIControlEventTouchUpInside];[self.saveButton setTitle:@"完成" forState:UIControlStateNormal];
  [self.saveButton setImage:LCIcon(@"check",[self foreground]) forState:UIControlStateNormal];self.saveButton.titleEdgeInsets=UIEdgeInsetsMake(0,4,0,0);
  [self.saveButton setTitleColor:[self foreground] forState:UIControlStateNormal];
  self.saveButton.backgroundColor=self.dark?[UIColor colorWithRed:.22 green:.29 blue:.38 alpha:1]:[UIColor colorWithRed:.86 green:.90 blue:.95 alpha:1];
  self.cancelButton.layer.borderWidth=0;
  [self.cancelButton setTitleColor:[self foreground] forState:UIControlStateNormal];[self.cancelButton setTitleColor:self.scopeBadge.textColor forState:UIControlStateDisabled];
  self.cancelButton.titleLabel.font=[UIFont systemFontOfSize:11];self.saveButton.titleLabel.font=[UIFont systemFontOfSize:11];
  [self updateResetButton];
 }
 [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];
}
- (void)viewWillAppear:(BOOL)animated {[super viewWillAppear:animated];[self.navigationController setNavigationBarHidden:YES animated:NO];[self.tableView reloadData];}
- (void)viewWillDisappear:(BOOL)animated {[super viewWillDisappear:animated];if(!self.compact&&!self.floating)[self.navigationController setNavigationBarHidden:NO animated:NO];}
- (UIStatusBarStyle)preferredStatusBarStyle {return self.dark?UIStatusBarStyleLightContent:UIStatusBarStyleDefault;}
- (void)viewDidLayoutSubviews {
 [super viewDidLayoutSubviews];CGFloat w=self.view.bounds.size.width,h=MIN(self.view.bounds.size.height-self.bottomLayoutGuide.length,self.keyboardTop),top=self.topLayoutGuide.length;
 if(self.compact){
  [self layoutCompactWithWidth:w height:h top:top];
  return;
 }
 CGFloat width=MIN(520,w-24),error=self.errorLabel.text.length?32:0;
 CGFloat estimated=0;for(NSDictionary *field in self.fields){NSString *key=field[@"key"];BOOL multiline=[field[@"multiline"] boolValue]||[@[@"objective",@"text",@"content"] containsObject:key];estimated+=28+([field[@"directory"] boolValue]?286:multiline&&!self.readOnly?106:48)+(field[@"detail"]?34:8);}CGFloat height=MIN(MAX(160,h-top-20),MAX(190,estimated+112+error));
 if(self.directoryLoad){width=w<=720?w:MIN(760,w-32);height=MIN(h-top,MAX(190,estimated+112+error));}CGFloat y=w<=720?MAX(top,h-height-(self.directoryLoad?0:10)):MAX(top+12,(h-height)/2);self.card.frame=CGRectMake((w-width)/2,y,width,height);self.headingLabel.frame=CGRectMake(16,12,width-66,30);self.closeButton.frame=CGRectMake(width-48,6,42,42);self.tableView.frame=CGRectMake(16,50,width-32,MAX(0,height-112-error));self.errorLabel.frame=CGRectMake(16,height-62-error,width-32,error);self.saveButton.frame=CGRectMake(width-110,height-52,94,40);self.cancelButton.frame=CGRectMake(width-190,height-52,70,40);if(self.embedded){self.view.backgroundColor=UIColor.clearColor;self.card.frame=self.view.bounds;self.card.layer.borderWidth=0;self.card.layer.cornerRadius=0;self.card.backgroundColor=UIColor.clearColor;self.headingLabel.hidden=YES;self.closeButton.hidden=YES;self.saveButton.hidden=YES;self.cancelButton.hidden=YES;self.tableView.frame=CGRectInset(self.card.bounds,14,10);}if(self.directoryLoad){self.headingLabel.frame=CGRectMake(16,10,width-64,50);self.closeButton.frame=CGRectMake(width-48,14,42,42);self.tableView.frame=CGRectMake(13,76,width-26,MAX(0,height-138-error));self.saveButton.frame=CGRectMake(width-97,height-50,84,38);self.useDirectoryButton.frame=CGRectMake(width-201,height-50,96,38);self.cancelButton.frame=CGRectMake(width-259,height-50,50,38);}
}
- (void)layoutCompactWithWidth:(CGFloat)w height:(CGFloat)h top:(CGFloat)top {
 CGFloat width=MIN(342,MAX(MIN(266,w-20),w*.73));
 CGFloat bottom=self.anchorBottom>0?MIN(h-10,self.anchorBottom):h-100;
 CGFloat tableWidth=MAX(1,width-24);
 CGFloat tableHeight=0;
 for(NSDictionary *field in self.fields)
  tableHeight+=[self heightForCompactField:field width:tableWidth];
 CGFloat height=MIN(52+tableHeight+43,MAX(156,bottom-top-8));
 CGRect cardFrame=CGRectMake(w-width-11,MAX(top+8,bottom-height),width,height);
 CGSize previousSize=self.card.bounds.size;
 self.card.frame=cardFrame;
 if(!CGSizeEqualToSize(previousSize,cardFrame.size))
  self.card.layer.shadowPath=[UIBezierPath bezierPathWithRoundedRect:self.card.bounds cornerRadius:9].CGPath;
 self.settingsIcon.frame=CGRectMake(12,0,16,48);self.headingLabel.frame=CGRectMake(34,0,52,48);self.scopeBadge.frame=CGRectMake(88,15,48,18);
 self.closeButton.frame=CGRectMake(width-42,5,36,38);
 CGFloat pixel=1/UIScreen.mainScreen.scale;
 self.headerRule.frame=CGRectMake(0,48,width,pixel);self.footerRule.frame=CGRectMake(0,height-43,width,pixel);
 CGRect tableFrame=CGRectMake(12,52,tableWidth,MAX(0,height-95));
 if(!CGRectEqualToRect(self.tableView.frame,tableFrame))self.tableView.frame=tableFrame;
 self.cancelButton.frame=CGRectMake(11,height-39,72,32);self.saveButton.frame=CGRectMake(width-72,height-37,60,29);
}
- (void)updateResetButton {
 if(!self.compact)return;
 BOOL hasOverride=NO;for(NSString *key in @[@"effort",@"serviceTier",@"mode"])if([self.values[key] length]){hasOverride=YES;break;}
 self.cancelButton.enabled=hasOverride;self.cancelButton.alpha=hasOverride?1:.56;
}
- (void)resetValues {for(NSDictionary *field in self.fields)if(field[@"key"]&&!field[@"action"]&&![field[@"note"] boolValue])self.values[field[@"key"]]=@"";if(self.changed)self.changed(self,@"reset");[self updateResetButton];[self.tableView reloadData];}
- (void)useDirectory {if(!self.pendingDirectory.length)return;self.values[@"cwd"]=self.pendingDirectory;self.saveButton.enabled=YES;self.errorLabel.text=@"";}
- (void)keyboard:(NSNotification *)notification {CGRect frame=[self.view convertRect:[notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromCoordinateSpace:self.view.window.screen.coordinateSpace];self.keyboardTop=CGRectIntersectsRect(frame,self.view.bounds)?CGRectGetMinY(frame):CGFLOAT_MAX;[UIView animateWithDuration:[notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] delay:0 options:([notification.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue]<<16)|UIViewAnimationOptionBeginFromCurrentState animations:^{[self.view setNeedsLayout];[self.view layoutIfNeeded];} completion:nil];}
- (void)closeForm:(void(^)(void))completion {
 if(self.floating&&self.navigationController.viewControllers.count>1){[self.navigationController popViewControllerAnimated:NO];if(completion)completion();return;}
 [self dismissViewControllerAnimated:!self.floating completion:completion];
}
- (void)cancel {[self.view endEditing:YES];[self closeForm:nil];}
- (void)done {[self.view endEditing:YES];if(self.submitting)return;NSDictionary *result=[self.values copy];NSString *error=self.validate?self.validate(result):nil;if(error.length){self.errorLabel.text=error;[self.view setNeedsLayout];return;}if(self.commit){self.submitting=YES;self.saveButton.enabled=NO;self.cancelButton.enabled=NO;self.closeButton.enabled=NO;self.tableView.userInteractionEnabled=NO;self.commit(result,^(NSError *error){self.submitting=NO;self.saveButton.enabled=YES;self.cancelButton.enabled=YES;self.closeButton.enabled=YES;self.tableView.userInteractionEnabled=YES;if(error){self.errorLabel.text=error.localizedDescription;[self.view setNeedsLayout];}else{void(^saved)(NSDictionary *)=self.save;[self closeForm:^{if(saved)saved(result);}];}});return;}void(^save)(NSDictionary *)=self.save;[self closeForm:^{if(save)save(result);}];}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {return self.compact?1:self.fields.count;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return self.compact?self.fields.count:1;}
- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {return self.compact?.01:28;}
- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {return self.compact?.01:8;}
- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {if(self.compact)return nil;UIView *view=[UIView new];UILabel *label=[[UILabel alloc]initWithFrame:CGRectMake(0,0,table.bounds.size.width,28)];label.autoresizingMask=UIViewAutoresizingFlexibleWidth;label.text=self.fields[section][@"label"];label.font=[UIFont systemFontOfSize:11];label.textColor=self.dark?[UIColor colorWithWhite:.65 alpha:1]:[UIColor colorWithWhite:.4 alpha:1];[view addSubview:label];return view;}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {return self.fields[section][@"detail"];}

- (CGFloat)heightForCompactField:(NSDictionary *)field width:(CGFloat)width {
 if(![field[@"note"] boolValue])return field[@"action"]?37:44;
 CGRect measured=[field[@"label"] boundingRectWithSize:CGSizeMake(width,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:10]} context:nil];
 return MAX(34,ceil(measured.size.height)+12);
}
- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)index {NSDictionary *field=self.fields[self.compact?index.row:index.section];NSString *key=field[@"key"];if(self.compact)return [self heightForCompactField:field width:MAX(1,table.bounds.size.width)];if([field[@"directory"] boolValue])return 286;if(!self.readOnly&&([field[@"multiline"] boolValue]||[@[@"objective",@"text",@"content"] containsObject:key]))return 106;if(self.readOnly){NSString *value=[self.values[key] isKindOfClass:NSString.class]?self.values[key]:@"";CGRect bounds=[value boundingRectWithSize:CGSizeMake(MAX(1,table.bounds.size.width-32),CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingUsesFontLeading attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:13]} context:nil];return MAX(44,ceil(bounds.size.height)+24);}return 44;}
- (void)textFieldDidBeginEditing:(UITextField *)input {[self reveal:input];}
- (void)textViewDidBeginEditing:(UITextView *)input {[self reveal:input];}
- (void)reveal:(UIView *)input {CGRect rect=[input convertRect:input.bounds toView:self.tableView];[self.tableView scrollRectToVisible:CGRectInset(rect,0,-12) animated:YES];}
- (void)edited:(UITextField *)field {self.values[field.accessibilityIdentifier]=field.text?:@"";self.errorLabel.text=@"";if(self.changed)self.changed(self,field.accessibilityIdentifier);}
- (void)textViewDidChange:(UITextView *)textView {self.values[textView.accessibilityIdentifier]=textView.text?:@"";self.errorLabel.text=@"";}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
 NSDictionary *field=self.fields[self.compact?index.row:index.section];NSString *key=field[@"key"],*value=[self.values[key] isKindOfClass:NSString.class]?self.values[key]:@"";UITableViewCell *cell=[[LCFormCell alloc]initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];cell.selectionStyle=UITableViewCellSelectionStyleNone;cell.backgroundColor=self.dark?[UIColor colorWithRed:.075 green:.086 blue:.106 alpha:1]:[UIColor colorWithRed:.97 green:.977 blue:.984 alpha:1];cell.layer.cornerRadius=6;cell.layer.borderWidth=self.readOnly&&!field[@"action"]?0:1;cell.layer.borderColor=(self.dark?[UIColor colorWithWhite:.24 alpha:1]:[UIColor colorWithWhite:.8 alpha:1]).CGColor;cell.clipsToBounds=YES;
 if(self.compact){
  cell.backgroundColor=UIColor.clearColor;cell.layer.borderWidth=0;
  UIColor *ink=[self foreground],*muted=self.scopeBadge.textColor;
  UILabel *label=[UILabel new];label.tag=802;label.text=field[@"label"];label.font=[UIFont systemFontOfSize:12];label.textColor=ink;[cell.contentView addSubview:label];
  if([field[@"note"] boolValue]){
   label.hidden=YES;UILabel *note=[UILabel new];note.tag=808;note.text=field[@"label"];note.numberOfLines=0;note.textColor=muted;note.font=[UIFont systemFontOfSize:10];[cell.contentView addSubview:note];
  }else if(field[@"action"]){
   label.tag=805;label.font=[UIFont boldSystemFontOfSize:12];UIView *layoutMarker=[UIView new];layoutMarker.tag=802;layoutMarker.hidden=YES;[cell.contentView addSubview:layoutMarker];
   UIImageView *shield=[[UIImageView alloc]initWithImage:LCIcon(@"shield",ink)];shield.tag=807;shield.contentMode=UIViewContentModeCenter;[cell.contentView addSubview:shield];
   UILabel *summary=[UILabel new];summary.tag=806;summary.text=field[@"summary"];summary.textColor=muted;summary.textAlignment=NSTextAlignmentRight;summary.font=[UIFont systemFontOfSize:10];[cell.contentView addSubview:summary];
   UIImageView *arrow=[[UIImageView alloc]initWithImage:LCIcon(@"chevron-right",muted)];arrow.tag=804;arrow.contentMode=UIViewContentModeCenter;[cell.contentView addSubview:arrow];
  }else{
   NSString *title=value.length?value:@"沿用 Codex 设置";
   for(id option in field[@"options"])if([option isKindOfClass:NSDictionary.class]&&[option[@"value"] isEqual:value])title=option[@"label"];
   UIView *choice=[UIView new];choice.tag=803;choice.layer.cornerRadius=5;choice.layer.borderWidth=1/UIScreen.mainScreen.scale;choice.layer.borderColor=self.card.layer.borderColor;
   choice.backgroundColor=self.dark?[UIColor colorWithWhite:.16 alpha:1]:[UIColor colorWithRed:.953 green:.968 blue:.982 alpha:1];[cell.contentView addSubview:choice];
   UILabel *selection=[UILabel new];selection.text=title;selection.lineBreakMode=NSLineBreakByTruncatingTail;selection.font=[UIFont systemFontOfSize:12];selection.textColor=ink;
   UIImageView *arrow=[[UIImageView alloc]initWithImage:LCIcon(@"chevron-down",ink)];arrow.contentMode=UIViewContentModeCenter;
   for(UIView *v in @[selection,arrow]){v.translatesAutoresizingMaskIntoConstraints=NO;[choice addSubview:v];}
   [NSLayoutConstraint activateConstraints:@[[selection.leadingAnchor constraintEqualToAnchor:choice.leadingAnchor constant:9],[selection.centerYAnchor constraintEqualToAnchor:choice.centerYAnchor],[selection.trailingAnchor constraintLessThanOrEqualToAnchor:arrow.leadingAnchor constant:-2],[arrow.trailingAnchor constraintEqualToAnchor:choice.trailingAnchor constant:-4],[arrow.centerYAnchor constraintEqualToAnchor:choice.centerYAnchor],[arrow.widthAnchor constraintEqualToConstant:14],[arrow.heightAnchor constraintEqualToConstant:14]]];
  }
  return cell;
 }
 if([field[@"directory"] boolValue]){if(!self.directory){self.directory=[[LCDirectoryView alloc]initWithFrame:CGRectMake(0,0,table.bounds.size.width,286)];self.directory.path=value;self.directory.load=self.directoryLoad;__weak typeof(self) weak=self;self.directory.changed=^(NSString *path){LCForm *strong=weak;strong.pendingDirectory=path;strong.saveButton.enabled=[path isEqual:strong.values[@"cwd"]];};[self.directory refresh];}self.directory.frame=CGRectMake(0,0,table.bounds.size.width,286);self.directory.autoresizingMask=UIViewAutoresizingFlexibleWidth;self.directory.tag=801;[cell.contentView addSubview:self.directory];return cell;}
 BOOL multiline=[field[@"multiline"] boolValue]||[@[@"objective",@"text",@"content"] containsObject:key];
 if(!self.readOnly&&!field[@"action"]&&!field[@"options"]){if(multiline){UITextView *input=[[UITextView alloc]initWithFrame:CGRectMake(6,4,table.bounds.size.width-12,98)];input.autoresizingMask=UIViewAutoresizingFlexibleWidth;input.text=value;input.delegate=self;input.accessibilityIdentifier=key;input.backgroundColor=UIColor.clearColor;input.font=[UIFont systemFontOfSize:13];input.textColor=[self foreground];input.textContainerInset=UIEdgeInsetsMake(8,6,8,6);input.tag=801;[cell.contentView addSubview:input];}else{UITextField *input=[[UITextField alloc]initWithFrame:CGRectMake(12,0,table.bounds.size.width-24,44)];input.autoresizingMask=UIViewAutoresizingFlexibleWidth;input.text=value;input.placeholder=field[@"placeholder"]?:@"输入内容";input.secureTextEntry=[field[@"secret"] boolValue];input.font=[UIFont systemFontOfSize:13];input.textColor=[self foreground];input.autocorrectionType=UITextAutocorrectionTypeNo;input.autocapitalizationType=UITextAutocapitalizationTypeNone;input.accessibilityIdentifier=key;input.delegate=self;if([key isEqual:@"tokenBudget"])input.keyboardType=UIKeyboardTypeNumberPad;[input addTarget:self action:@selector(edited:) forControlEvents:UIControlEventEditingChanged];input.tag=801;[cell.contentView addSubview:input];}return cell;}
 cell.textLabel.text=[field[@"secret"] boolValue]&&value.length?@"••••••••":value.length?value:field[@"action"]?field[@"label"]:@"默认";for(id option in field[@"options"])if([option isKindOfClass:NSDictionary.class]&&[option[@"value"] isEqual:value])cell.textLabel.text=option[@"label"];cell.textLabel.numberOfLines=0;cell.textLabel.font=[UIFont systemFontOfSize:13];cell.textLabel.textColor=[self foreground];if(field[@"options"]||field[@"action"]){UIImageView *arrow=[[UIImageView alloc]initWithImage:LCIcon(@"chevron-down",UIColor.grayColor)];arrow.frame=CGRectMake(0,0,24,24);arrow.contentMode=UIViewContentModeCenter;cell.accessoryView=arrow;}return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
 NSDictionary *field=self.fields[self.compact?index.row:index.section];NSString *key=field[@"key"];if(field[@"action"]){void(^action)(LCForm *)=field[@"action"];action(self);return;}if(self.readOnly)return;NSArray *options=field[@"options"];if(!options)return;[self.view endEditing:YES];UIAlertController *a=[UIAlertController alertControllerWithTitle:field[@"label"] message:field[@"detail"] preferredStyle:UIAlertControllerStyleActionSheet];
 if([field[@"allowCustom"] boolValue]){[a addAction:[UIAlertAction actionWithTitle:@"输入其他回答…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){UIAlertController *custom=[UIAlertController alertControllerWithTitle:field[@"label"] message:field[@"detail"] preferredStyle:UIAlertControllerStyleAlert];[custom addTextFieldWithConfigurationHandler:^(UITextField *input){input.secureTextEntry=[field[@"secret"] boolValue];}];[custom addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];[custom addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){self.values[key]=custom.textFields.firstObject.text?:@"";if(self.changed)self.changed(self,key);[self updateResetButton];[self.tableView reloadData];}]];[self presentViewController:custom animated:YES completion:nil];}]];}
 for(id option in options){NSString *value=[option isKindOfClass:NSDictionary.class]?option[@"value"]:option,*label=[option isKindOfClass:NSDictionary.class]?option[@"label"]:option;[a addAction:[UIAlertAction actionWithTitle:label.length?label:@"默认" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){self.values[key]=value;if(self.changed)self.changed(self,key);[self updateResetButton];[self.tableView reloadData];}]];}[a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];a.popoverPresentationController.sourceView=[table cellForRowAtIndexPath:index];a.popoverPresentationController.sourceRect=[table cellForRowAtIndexPath:index].bounds;[self presentViewController:a animated:YES completion:nil];
}
- (void)dealloc {[NSNotificationCenter.defaultCenter removeObserver:self];}
@end
