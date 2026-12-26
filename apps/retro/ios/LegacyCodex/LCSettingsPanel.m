#import "LCSettingsPanel.h"
#import "LCIcon.h"
#import "LCState.h"
static NSString *text(id value){return [value isKindOfClass:NSString.class]?value:@"";}
@interface LCSettingsPanel () <UITextFieldDelegate>
@property(nonatomic,strong) UIView *card;
@property(nonatomic,strong) UILabel *heading;
@property(nonatomic,strong) UIButton *closeButton;
@property(nonatomic,strong) UIScrollView *scroll;
@property(nonatomic,strong) UILabel *account;
@property(nonatomic,strong) UILabel *code;
@property(nonatomic,strong) UIButton *login;
@property(nonatomic,strong) UIButton *refresh;
@property(nonatomic,strong) UIButton *lightButton;
@property(nonatomic,strong) UIButton *darkButton;
@property(nonatomic,strong) UIButton *minimal;
@property(nonatomic,strong) UIButton *wallpaper;
@property(nonatomic,strong) UIButton *shuffle;
@property(nonatomic,strong) UISlider *opacity;
@property(nonatomic,strong) UISlider *blur;
@property(nonatomic,strong) UILabel *wallpaperStatus;
@property(nonatomic,strong) UILabel *opacityLabel;
@property(nonatomic,strong) UILabel *blurLabel;
@property(nonatomic,strong) UIButton *modelButton;
@property(nonatomic,strong) UITextField *modelID;
@property(nonatomic,strong) UITextField *modelName;
@property(nonatomic,strong) UIButton *add;
@property(nonatomic,strong) UITextField *server;
@property(nonatomic,strong) UIButton *saveServer;
@property(nonatomic,strong) UIButton *logoutButton;
@property(nonatomic,strong) UILabel *error;
@property(nonatomic,strong) UIView *accountCard,*themeTrack,*wallpaperTrack,*headerLine,*footerLine;
@property(nonatomic,strong) UIImageView *headerIcon;
@property(nonatomic,strong) UILabel *appearanceNote,*defaultNote,*customNote,*modelDescription;
@property(nonatomic,strong) NSArray *sectionIcons,*sectionLines;
@property(nonatomic,strong) UIButton *doneButton;
@property(nonatomic,strong) UILabel *cacheTiming;
@property(nonatomic,strong) UIButton *cacheLimitButton;
@property(nonatomic,strong) UILabel *cacheUsage;
@property(nonatomic,strong) UIButton *clearCacheButton;
@property(nonatomic,strong) NSArray *models;
@property(nonatomic,strong) NSMutableArray *modelRows;
@property(nonatomic,strong) NSArray *sectionLabels;
@property(nonatomic,strong) NSDictionary *deviceLogin;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic) BOOL dark;
@property(nonatomic) CGFloat keyboardTop;
@property(nonatomic) BOOL busy;
@end
@implementation LCSettingsPanel
- (UIColor *)foreground {return self.dark?[UIColor colorWithWhite:.86 alpha:1]:[UIColor colorWithRed:.14 green:.16 blue:.20 alpha:1];}
- (UILabel *)label:(NSString *)value size:(CGFloat)size {UILabel *label=[UILabel new];label.text=value;label.font=[UIFont systemFontOfSize:size];label.numberOfLines=0;[self.scroll addSubview:label];return label;}
- (UIButton *)button:(NSString *)title action:(SEL)action {UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];[button setTitle:title forState:UIControlStateNormal];button.titleLabel.font=[UIFont systemFontOfSize:12];button.layer.cornerRadius=6;button.layer.borderWidth=1;[button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];[self.scroll addSubview:button];return button;}
- (UITextField *)field:(NSString *)placeholder {UITextField *field=[UITextField new];field.delegate=self;field.placeholder=placeholder;field.font=[UIFont systemFontOfSize:12];field.autocorrectionType=UITextAutocorrectionTypeNo;field.autocapitalizationType=UITextAutocapitalizationTypeNone;field.layer.borderWidth=1;field.layer.cornerRadius=6;field.leftView=[[UIView alloc]initWithFrame:CGRectMake(0,0,10,36)];field.leftViewMode=UITextFieldViewModeAlways;[self.scroll addSubview:field];return field;}
- (UIView *)surface {
 UIView *view=[UIView new];view.layer.cornerRadius=6;view.layer.borderWidth=1;[self.scroll addSubview:view];[self.scroll sendSubviewToBack:view];return view;
}
- (void)setupSections {
 self.accountCard=[self surface];self.themeTrack=[self surface];self.wallpaperTrack=[self surface];
 self.headerIcon=[UIImageView new];[self.card addSubview:self.headerIcon];
 self.headerLine=[UIView new];self.footerLine=[UIView new];[self.card addSubview:self.headerLine];[self.card addSubview:self.footerLine];
 self.doneButton=[UIButton buttonWithType:UIButtonTypeSystem];[self.doneButton setTitle:@"完成" forState:UIControlStateNormal];self.doneButton.layer.cornerRadius=6;self.doneButton.titleLabel.font=[UIFont boldSystemFontOfSize:14];[self.doneButton addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];[self.card addSubview:self.doneButton];
 self.appearanceNote=[self label:@"页面主题" size:10];self.defaultNote=[self label:@"适用于 API 账号的新对话和未指定模型的对话" size:10];self.customNote=[self label:@"添加 API 提供商支持的模型名" size:10];self.modelDescription=[self label:@"" size:10];
 NSMutableArray *icons=[NSMutableArray array],*rules=[NSMutableArray array];
 for(UILabel *label in self.sectionLabels){label.font=[UIFont boldSystemFontOfSize:12];UIImageView *icon=[UIImageView new];[self.scroll addSubview:icon];[icons addObject:icon];UIView *rule=[UIView new];[self.scroll addSubview:rule];[rules addObject:rule];}
 self.sectionIcons=icons;self.sectionLines=rules;
 self.refresh.accessibilityLabel=@"刷新官方账号状态";[self.refresh setTitle:nil forState:UIControlStateNormal];
 self.modelButton.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeft;self.modelButton.contentEdgeInsets=UIEdgeInsetsMake(0,12,0,10);
}
- (void)viewDidLoad {[super viewDidLoad];self.view.tintColor=[UIColor colorWithRed:.45 green:.64 blue:.9 alpha:1];self.dark=[NSUserDefaults.standardUserDefaults boolForKey:@"nativeDarkTheme"];self.keyboardTop=CGFLOAT_MAX;self.view.backgroundColor=[UIColor colorWithWhite:0 alpha:.5];self.card=[UIView new];self.card.layer.cornerRadius=12;self.card.clipsToBounds=YES;[self.view addSubview:self.card];self.scroll=[UIScrollView new];self.scroll.keyboardDismissMode=UIScrollViewKeyboardDismissModeInteractive;[self.card addSubview:self.scroll];self.heading=[UILabel new];self.heading.numberOfLines=2;NSMutableAttributedString *title=[[NSMutableAttributedString alloc]initWithString:@"SETTINGS\n    设置" attributes:@{NSFontAttributeName:[UIFont boldSystemFontOfSize:18]}];[title addAttributes:@{NSFontAttributeName:[UIFont boldSystemFontOfSize:8],NSForegroundColorAttributeName:UIColor.grayColor,NSKernAttributeName:@1.5} range:NSMakeRange(0,8)];self.heading.attributedText=title;[self.card addSubview:self.heading];self.closeButton=[UIButton buttonWithType:UIButtonTypeSystem];[self.closeButton setImage:LCIcon(@"close",UIColor.grayColor) forState:UIControlStateNormal];[self.closeButton addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];[self.card addSubview:self.closeButton];self.account=[self label:@"正在读取官方账号…" size:12];self.login=[self button:@"登录官方账号" action:@selector(startLogin)];self.refresh=[self button:@"刷新状态" action:@selector(refreshProfile)];self.code=[self label:@"" size:12];self.lightButton=[self button:@"浅色" action:@selector(lightTheme)];self.darkButton=[self button:@"深色" action:@selector(darkTheme)];self.minimal=[self button:@"极简" action:@selector(minimalBackground)];self.wallpaper=[self button:@"二次元" action:@selector(wallpaperBackground)];self.shuffle=[self button:@"换一张" action:@selector(shuffleBackground)];self.opacity=[UISlider new];self.opacity.value=[NSUserDefaults.standardUserDefaults objectForKey:@"nativeWallpaperOpacity"]?[NSUserDefaults.standardUserDefaults doubleForKey:@"nativeWallpaperOpacity"]:.34;[self.opacity addTarget:self action:@selector(backgroundSlider:) forControlEvents:UIControlEventValueChanged];[self.scroll addSubview:self.opacity];self.blur=[UISlider new];self.blur.maximumValue=20;self.blur.value=[NSUserDefaults.standardUserDefaults doubleForKey:@"nativeWallpaperBlur"];[self.blur addTarget:self action:@selector(backgroundSlider:) forControlEvents:UIControlEventValueChanged];[self.scroll addSubview:self.blur];self.wallpaperStatus=[self label:@"图片由 LoliAPI、樱花提供" size:10];self.opacityLabel=[self label:@"不透明度" size:11];self.blurLabel=[self label:@"模糊" size:11];self.modelButton=[self button:@"Codex 默认模型  ⌄" action:@selector(selectDefault)];self.modelID=[self field:@"模型 ID"];self.modelName=[self field:@"显示名称（可选）"];self.add=[self button:@"＋ 添加自定义模型" action:@selector(addModel)];self.server=[self field:@"HTTP(S) 服务器根地址"];self.server.text=[NSUserDefaults.standardUserDefaults stringForKey:@"serverURL"];self.saveServer=[self button:@"保存服务器地址" action:@selector(updateServer)];self.logoutButton=[self button:@"退出控制台登录" action:@selector(logOut)];self.error=[self label:@"" size:11];self.cacheUsage=[self label:@"正在读取缓存大小…" size:12];self.cacheTiming=[self label:@"" size:11];self.cacheLimitButton=[self button:@"设置缓存上限" action:@selector(editCacheLimit)];self.clearCacheButton=[self button:@"清理会话缓存" action:@selector(confirmClearCache)];self.modelRows=[NSMutableArray array];NSMutableArray *labels=[NSMutableArray array];for(NSString *title in @[@"官方 ChatGPT 账号",@"外观",@"默认模型",@"自定义模型",@"连接设置",@"本机会话缓存"])[labels addObject:[self label:title size:13]];self.sectionLabels=labels;[self setupSections];[self applyTheme];[self refreshCacheUsage];[self refreshProfile];[self refreshModels];[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(wallpaperStatusChanged:) name:@"NativeWallpaperStatus" object:nil];}
- (void)applyTheme {UIColor *foreground=[self foreground],*border=self.dark?[UIColor colorWithWhite:.24 alpha:1]:[UIColor colorWithWhite:.8 alpha:1];self.card.backgroundColor=self.dark?[UIColor colorWithRed:.10 green:.114 blue:.14 alpha:1]:UIColor.whiteColor;self.heading.textColor=foreground;for(UIView *view in self.scroll.subviews){if([view isKindOfClass:UILabel.class])((UILabel *)view).textColor=foreground;if([view isKindOfClass:UIButton.class])[(UIButton *)view setTitleColor:foreground forState:UIControlStateNormal];if([view isKindOfClass:UITextField.class]){UITextField *field=(id)view;field.textColor=foreground;field.attributedPlaceholder=[[NSAttributedString alloc]initWithString:field.placeholder?:@"" attributes:@{NSForegroundColorAttributeName:UIColor.grayColor}];}view.layer.borderColor=border.CGColor;}self.error.textColor=[UIColor colorWithRed:.85 green:.3 blue:.3 alpha:1];UIColor *muted=self.dark?[UIColor colorWithRed:.64 green:.70 blue:.77 alpha:1]:[UIColor colorWithRed:.43 green:.49 blue:.57 alpha:1];
 UIColor *surface=self.dark?[UIColor colorWithRed:.14 green:.16 blue:.20 alpha:1]:[UIColor colorWithRed:.95 green:.963 blue:.977 alpha:1];
 UIColor *selected=self.dark?[UIColor colorWithWhite:.25 alpha:1]:UIColor.whiteColor;
 for(UIView *view in @[self.accountCard,self.themeTrack,self.wallpaperTrack,self.modelButton,self.modelID,self.modelName,self.server])view.backgroundColor=surface;
 for(UIView *view in [self.sectionLines arrayByAddingObjectsFromArray:@[self.headerLine,self.footerLine]])view.backgroundColor=border;
 for(UILabel *label in @[self.account,self.appearanceNote,self.defaultNote,self.customNote,self.modelDescription,self.cacheUsage,self.cacheTiming])label.textColor=muted;
 NSArray *names=@[@"key",@"palette",@"chip",@"chip",@"settings",@"archive"];
 for(NSUInteger i=0;i<names.count;i++)((UIImageView *)self.sectionIcons[i]).image=LCIcon(names[i],i?muted:foreground);
 self.headerIcon.image=LCIcon(@"gear",foreground);self.closeButton.accessibilityLabel=@"关闭设置";[self.refresh setImage:LCIcon(@"refresh",muted) forState:UIControlStateNormal];
 BOOL wallpaper=[NSUserDefaults.standardUserDefaults boolForKey:@"nativeWallpaperEnabled"];
 NSArray *buttons=@[self.lightButton,self.darkButton,self.minimal,self.wallpaper];
 NSArray *icons=@[@"sun",@"moon",@"",@"image"];
 BOOL active[4]={!self.dark,self.dark,!wallpaper,wallpaper};
 for(NSUInteger i=0;i<buttons.count;i++){UIButton *button=buttons[i];UIColor *ink=active[i]?foreground:muted;button.layer.borderWidth=0;button.backgroundColor=active[i]?selected:UIColor.clearColor;[button setTitleColor:ink forState:UIControlStateNormal];if([icons[i] length]){[button setImage:LCIcon(icons[i],ink) forState:UIControlStateNormal];button.titleEdgeInsets=UIEdgeInsetsMake(0,4,0,0);}}
 for(UIButton *button in @[self.login,self.refresh])button.layer.borderWidth=0;
 self.login.backgroundColor=self.dark?[UIColor colorWithWhite:.21 alpha:1]:[UIColor colorWithRed:.918 green:.932 blue:.951 alpha:1];
 [self.login setTitleColor:muted forState:UIControlStateDisabled];
 self.doneButton.backgroundColor=self.dark?UIColor.whiteColor:[UIColor colorWithRed:.13 green:.15 blue:.18 alpha:1];[self.doneButton setTitleColor:self.dark?UIColor.blackColor:UIColor.whiteColor forState:UIControlStateNormal];
 for(UIView *control in @[self.wallpaperStatus,self.shuffle,self.opacityLabel,self.opacity,self.blurLabel,self.blur])control.hidden=!wallpaper;
 [self.view setNeedsLayout];
}
- (void)layoutSection:(NSUInteger)i y:(CGFloat)y width:(CGFloat)width {
 [self.sectionLabels[i] setFrame:CGRectMake(38,y,width-72,22)];
 [self.sectionIcons[i] setFrame:CGRectMake(14,y+3,16,16)];
 [self.sectionLines[i] setFrame:i<2?CGRectZero:CGRectMake(12,y-11,width-24,.5)];
}
- (void)viewDidLayoutSubviews {
 [super viewDidLayoutSubviews];
 CGFloat w=self.view.bounds.size.width,h=MIN(self.view.bounds.size.height,self.keyboardTop),top=self.topLayoutGuide.length;
 CGFloat width=MIN(560,w),height=MAX(100,h-top-12),x=12,inner=width-24,y=14;
 self.card.frame=CGRectMake((w-width)/2,h-height,width,height);
 self.heading.frame=CGRectMake(14,10,width-68,42);self.headerIcon.frame=CGRectMake(14,33,16,16);self.closeButton.frame=CGRectMake(width-43,9,36,38);
 self.headerLine.frame=CGRectMake(0,60,width,.5);
 self.footerLine.frame=CGRectMake(0,height-49,width,.5);self.doneButton.frame=CGRectMake(width-70,height-41,58,34);
 self.scroll.frame=CGRectMake(0,61,width,MAX(0,height-110));
 CGFloat codeHeight=self.code.text.length?44:0;
 self.accountCard.frame=CGRectMake(x,y,inner,116+codeHeight);
 [self layoutSection:0 y:y+14 width:width];
 [self.sectionLabels[0] setFrame:CGRectMake(45,y+14,inner-74,22)];[self.sectionIcons[0] setFrame:CGRectMake(25,y+17,16,16)];
 self.refresh.frame=CGRectMake(width-48,y+7,32,34);self.account.frame=CGRectMake(25,y+44,inner-26,22);self.login.frame=CGRectMake(25,y+70,inner-26,34);self.code.frame=CGRectMake(25,y+106,inner-26,codeHeight);
 y+=130+codeHeight;[self layoutSection:1 y:y width:width];self.appearanceNote.frame=CGRectMake(38,y+20,inner-26,18);
 y+=44;CGFloat half=(inner-8)/2;self.themeTrack.frame=CGRectMake(x,y,inner,34);self.lightButton.frame=CGRectMake(x+3,y+3,half,28);self.darkButton.frame=CGRectMake(x+5+half,y+3,half,28);
 y+=43;self.wallpaperTrack.frame=CGRectMake(x,y,inner,34);self.minimal.frame=CGRectMake(x+3,y+3,half,28);self.wallpaper.frame=CGRectMake(x+5+half,y+3,half,28);
 y+=35;if(!self.opacity.hidden){self.wallpaperStatus.frame=CGRectMake(x,y+8,inner-78,30);self.shuffle.frame=CGRectMake(width-80,y+8,68,30);self.opacityLabel.frame=CGRectMake(x,y+46,64,26);self.opacity.frame=CGRectMake(x+70,y+46,inner-70,26);self.blurLabel.frame=CGRectMake(x,y+78,64,26);self.blur.frame=CGRectMake(x+70,y+78,inner-70,26);y+=108;}
 y+=25;[self layoutSection:2 y:y width:width];self.defaultNote.frame=CGRectMake(38,y+21,inner-26,19);self.modelButton.frame=CGRectMake(x,y+44,inner,34);self.modelDescription.frame=CGRectMake(x,y+80,inner,23);y+=self.modelDescription.text.length?116:98;
 [self layoutSection:3 y:y width:width];self.customNote.frame=CGRectMake(38,y+21,inner-26,19);self.modelID.frame=CGRectMake(x,y+44,inner,34);self.modelName.frame=CGRectMake(x,y+84,inner,34);self.add.frame=CGRectMake(x,y+124,inner,34);y+=171;
 for(UIView *view in self.modelRows){view.frame=CGRectMake(x,y,inner,34);y+=41;}y+=10;
 [self layoutSection:4 y:y width:width];self.server.frame=CGRectMake(x,y+29,inner,34);self.saveServer.frame=CGRectMake(x,y+70,inner,34);self.logoutButton.frame=CGRectMake(x,y+112,inner,34);y+=162;
 [self layoutSection:5 y:y width:width];self.cacheUsage.frame=CGRectMake(x,y+26,inner,22);self.cacheTiming.frame=CGRectMake(x,y+50,inner,34);self.cacheLimitButton.frame=CGRectMake(x,y+96,(inner-8)/2,34);self.clearCacheButton.frame=CGRectMake(x+(inner+8)/2,y+96,(inner-8)/2,34);
 self.error.frame=CGRectMake(x,y+136,inner,42);self.scroll.contentSize=CGSizeMake(width,y+(self.error.text.length?188:148));
}
- (NSUInteger)cacheLimit {
 NSInteger limit=[NSUserDefaults.standardUserDefaults integerForKey:@"nativeCacheLimitMiB"];
 return (NSUInteger)(limit>=1&&limit<=32?limit:4);
}
- (void)editCacheLimit {
 if(!self.cacheLimitChanged)return;
 UIAlertController *dialog=[UIAlertController alertControllerWithTitle:@"缓存上限（MiB）" message:@"输入 1 到 32 的整数。调低上限时优先保留最近打开的会话。" preferredStyle:UIAlertControllerStyleAlert];
 [dialog addTextFieldWithConfigurationHandler:^(UITextField *field){field.keyboardType=UIKeyboardTypeNumberPad;field.text=[NSString stringWithFormat:@"%lu",(unsigned long)[self cacheLimit]];}];
 [dialog addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
 [dialog addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
  NSScanner *scanner=[NSScanner scannerWithString:dialog.textFields.firstObject.text?:@""];NSInteger value=0;
  if(![scanner scanInteger:&value]||!scanner.isAtEnd||value<1||value>32){
   self.cacheTiming.text=@"请输入 1 到 32 的整数。";return;
  }
  self.cacheLimitChanged((NSUInteger)value,^(NSError *error){
   [self refreshCacheUsage];if(error)self.cacheTiming.text=@"缓存上限已保存，暂时无法整理现有缓存。";
  });
 }]];
 [self presentViewController:dialog animated:YES completion:nil];
}
- (void)refreshCacheUsage {
 if(!self.cacheSize)return;
 self.cacheSize(^(NSUInteger bytes){
  NSString *size=bytes?[NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile]:@"0 字节";
  self.cacheUsage.text=[NSString stringWithFormat:@"已用 %@ · 上限 %lu MiB",size,(unsigned long)[self cacheLimit]];
  NSDictionary *timing=[NSUserDefaults.standardUserDefaults dictionaryForKey:@"nativeCacheLoadTiming"];
  self.cacheTiming.text=timing[@"diskMs"]?[NSString stringWithFormat:@"上次冷启动：读盘及解码 %.0f ms · 首屏排版 %.0f ms · 总计 %.0f ms",[timing[@"diskMs"] doubleValue],[timing[@"renderMs"] doubleValue],[timing[@"launchMs"] doubleValue]]:timing?[NSString stringWithFormat:@"上次冷启动：缓存读取到首屏 %.0f ms，启动到首屏 %.0f ms",[timing[@"readMs"] doubleValue],[timing[@"launchMs"] doubleValue]]:@"尚无冷启动缓存耗时记录";
  self.clearCacheButton.enabled=bytes>0;
 });
}
- (void)confirmClearCache {
 if(!self.clearCache)return;
 UIAlertController *dialog=[UIAlertController alertControllerWithTitle:@"清理会话缓存？" message:@"只删除此设备上的缓存。服务器会话和本机草稿会保留。" preferredStyle:UIAlertControllerStyleAlert];
 [dialog addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
 [dialog addAction:[UIAlertAction actionWithTitle:@"清理" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
  self.clearCacheButton.enabled=NO;
  self.clearCache(^(NSError *error){
   if(error){self.cacheUsage.text=@"清理失败，请重试";self.clearCacheButton.enabled=YES;}
   else [self refreshCacheUsage];
  });
 }]];
 [self presentViewController:dialog animated:YES completion:nil];
}
- (void)refreshProfile {self.request(@"GET",@"/api/profiles",nil,^(id data,NSError *error){if(error){self.error.text=error.localizedDescription;[self.view setNeedsLayout];return;}NSDictionary *official=data[@"official"];BOOL signedIn=[official[@"signedIn"] boolValue],configured=official[@"proxyConfigured"]?[official[@"proxyConfigured"] boolValue]:YES;self.login.enabled=configured;self.account.text=!configured?@"尚未配置官方账号代理":signedIn?[@"已登录  " stringByAppendingString:text(official[@"email"])]:@"未登录 · API 账号可继续使用";if(signedIn){[self.timer invalidate];self.timer=nil;self.deviceLogin=nil;self.code.text=@"";}[self.view setNeedsLayout];});}
- (void)refreshModels {self.request(@"GET",@"/api/models?profile=api",nil,^(id data,NSError *error){if(error){self.error.text=error.localizedDescription;[self.view setNeedsLayout];return;}self.models=[data isKindOfClass:NSArray.class]?data:@[];for(UIView *view in self.modelRows)[view removeFromSuperview];[self.modelRows removeAllObjects];NSString *selected=[NSUserDefaults.standardUserDefaults stringForKey:@"nativeDefaultModel"]?:@"";NSString *name=selected.length?selected:@"Codex 默认模型";self.modelDescription.text=@"";for(NSUInteger i=0;i<self.models.count;i++){NSDictionary *model=self.models[i];if([model[@"model"] isEqual:selected]||(!selected.length&&[model[@"isDefault"] boolValue])){name=text(model[@"displayName"]);if(!name.length)name=text(model[@"model"]);self.modelDescription.text=text(model[@"description"]);}if([model[@"isCustom"] boolValue]){UIButton *row=[self button:[NSString stringWithFormat:@"%@    × 删除",text(model[@"displayName"]).length?model[@"displayName"]:text(model[@"model"])] action:@selector(deleteModel:)];row.tag=i;[self.modelRows addObject:row];}}[self.modelButton setTitle:[name stringByAppendingString:@"  ⌄"] forState:UIControlStateNormal];[self applyTheme];[self.view setNeedsLayout];});}
- (void)selectDefault {UIAlertController *menu=[UIAlertController alertControllerWithTitle:@"默认模型" message:nil preferredStyle:UIAlertControllerStyleActionSheet];NSMutableArray *models=[NSMutableArray arrayWithObject:@{@"model":@"",@"displayName":@"Codex 默认模型"}];[models addObjectsFromArray:self.models?:@[]];for(NSDictionary *model in models)[menu addAction:[UIAlertAction actionWithTitle:text(model[@"displayName"]).length?model[@"displayName"]:text(model[@"model"]) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[NSUserDefaults.standardUserDefaults setObject:text(model[@"model"]) forKey:@"nativeDefaultModel"];[self refreshModels];}]];[menu addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];menu.popoverPresentationController.sourceView=self.modelButton;menu.popoverPresentationController.sourceRect=self.modelButton.bounds;[self presentViewController:menu animated:YES completion:nil];}
- (void)addModel {NSString *model=[self.modelID.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(!model.length||self.busy)return;self.busy=YES;self.add.enabled=NO;self.error.text=@"";self.request(@"POST",@"/api/models/custom",@{@"model":model,@"displayName":[self.modelName.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]},^(id data,NSError *error){self.busy=NO;self.add.enabled=YES;if(error){self.error.text=error.localizedDescription;[self.view setNeedsLayout];return;}self.modelID.text=@"";self.modelName.text=@"";[self refreshModels];});}
- (void)deleteModel:(UIButton *)button {if(button.tag>=self.models.count||self.busy)return;NSDictionary *model=self.models[button.tag];UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"删除自定义模型？" message:text(model[@"displayName"]) preferredStyle:UIAlertControllerStyleAlert];[alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];[alert addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){self.busy=YES;self.request(@"DELETE",@"/api/models/custom",@{@"model":model[@"model"]},^(id data,NSError *error){self.busy=NO;if(error){self.error.text=error.localizedDescription;[self.view setNeedsLayout];return;}if([[NSUserDefaults.standardUserDefaults stringForKey:@"nativeDefaultModel"] isEqual:model[@"model"]])[NSUserDefaults.standardUserDefaults removeObjectForKey:@"nativeDefaultModel"];[self refreshModels];});}]];[self presentViewController:alert animated:YES completion:nil];}
- (void)startLogin {self.login.enabled=NO;self.request(@"POST",@"/api/profiles/official/login/start",[NSDictionary dictionary],^(id data,NSError *error){self.login.enabled=YES;if(error){self.error.text=error.localizedDescription;[self.view setNeedsLayout];return;}NSURL *url=[NSURL URLWithString:text(data[@"verificationUrl"])];if(![url.scheme isEqual:@"https"]||![url.host isEqual:@"auth.openai.com"]||url.user.length||url.password.length||!text(data[@"userCode"]).length){self.error.text=@"未收到有效的官方验证信息";return;}self.deviceLogin=data;self.code.text=[NSString stringWithFormat:@"验证码：%@\n在官方验证页完成后，返回即可更新状态。",data[@"userCode"]];[self.view setNeedsLayout];[UIApplication.sharedApplication openURL:url options:[NSDictionary dictionary] completionHandler:nil];[self.timer invalidate];__weak typeof(self) weak=self;self.timer=[NSTimer scheduledTimerWithTimeInterval:3 repeats:YES block:^(NSTimer *timer){if(!weak){[timer invalidate];return;}[weak refreshProfile];}];});}
- (void)wallpaperStatusChanged:(NSNotification *)notification {self.wallpaperStatus.text=notification.object;}
- (void)minimalBackground {[NSUserDefaults.standardUserDefaults setBool:NO forKey:@"nativeWallpaperEnabled"];[self backgroundSlider:nil];}
- (void)wallpaperBackground {[NSUserDefaults.standardUserDefaults setBool:YES forKey:@"nativeWallpaperEnabled"];[self backgroundSlider:nil];}
- (void)shuffleBackground {[NSUserDefaults.standardUserDefaults setBool:YES forKey:@"nativeWallpaperEnabled"];[NSNotificationCenter.defaultCenter postNotificationName:@"NativeWallpaperChanged" object:nil userInfo:@{@"refresh":@YES}];}
- (void)backgroundSlider:(UISlider *)slider {[self applyTheme];[NSUserDefaults.standardUserDefaults setDouble:self.opacity.value forKey:@"nativeWallpaperOpacity"];[NSUserDefaults.standardUserDefaults setDouble:round(self.blur.value) forKey:@"nativeWallpaperBlur"];self.opacityLabel.text=[NSString stringWithFormat:@"%.0f%%",self.opacity.value*100];self.blurLabel.text=[NSString stringWithFormat:@"%.0f px",self.blur.value];[NSNotificationCenter.defaultCenter postNotificationName:@"NativeWallpaperChanged" object:nil];}
- (void)lightTheme {self.dark=NO;[self changeTheme];}- (void)darkTheme {self.dark=YES;[self changeTheme];}
- (void)changeTheme {[NSUserDefaults.standardUserDefaults setBool:self.dark forKey:@"nativeDarkTheme"];if(self.themeChanged)self.themeChanged(self.dark);[self applyTheme];}
- (void)updateServer {NSString *value=LCServerOrigin(self.server.text);if(!value){self.error.text=@"请输入不含账号密码的 HTTP(S) 根地址";return;}[self dismissViewControllerAnimated:YES completion:^{if(self.serverChanged)self.serverChanged(value);}];}
- (void)logOut {[self dismissViewControllerAnimated:YES completion:^{if(self.logout)self.logout();}];}
- (void)keyboard:(NSNotification *)notification {CGRect frame=[self.view convertRect:[notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromCoordinateSpace:self.view.window.screen.coordinateSpace];self.keyboardTop=CGRectIntersectsRect(frame,self.view.bounds)?CGRectGetMinY(frame):CGFLOAT_MAX;[self.view setNeedsLayout];}
- (void)textFieldDidBeginEditing:(UITextField *)field {[self.scroll scrollRectToVisible:CGRectInset(field.frame,0,-12) animated:YES];}
- (void)close {[self.timer invalidate];self.timer=nil;[self dismissViewControllerAnimated:YES completion:nil];}
- (void)dealloc {[self.timer invalidate];[NSNotificationCenter.defaultCenter removeObserver:self];}
@end
