#import "LCCompatibility.h"
#import "LCViewController.h"
#include <stdatomic.h>
#import "LCIcon.h"
#import "LCRichText.h"
#import "LCForm.h"
#import "LCFolderPicker.h"
#import "LCThreadDrawer.h"
#import "LCLayout.h"
#import "LCMenu.h"
#import "LCState.h"
#import "LCTerminal.h"
#import "LCPreview.h"
#import "LCLogin.h"
#import "LCDiagram.h"
#import "LCGoalPanel.h"
#import "LCContextPanel.h"
#import "LCDocumentImport.h"
#import "LCSettingsPanel.h"
#import "LCWallpaper.h"
#import "LCApprovalBanner.h"
#import "LCBranchSheet.h"
#import <UIKit/UIKit.h>
#import "SRWebSocket.h"
#import <QuickLook/QuickLook.h>
#import <MobileCoreServices/MobileCoreServices.h>

static NSString *S(id v){return [v isKindOfClass:NSString.class]?v:@"";}
static NSString *E(NSString *v){return [v stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"]];}
static NSString *LCMessageTimestamp(NSString *date) {
 if(date.length<19)return @"";
 static NSDateFormatter *withFraction,*withoutFraction,*local;
 static NSCache *formatted;
 static dispatch_once_t once;
 dispatch_once(&once,^{
  NSLocale *locale=[[NSLocale alloc]initWithLocaleIdentifier:@"en_US_POSIX"];
  withFraction=[NSDateFormatter new];withFraction.locale=locale;withFraction.dateFormat=@"yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX";
  withoutFraction=[NSDateFormatter new];withoutFraction.locale=locale;withoutFraction.dateFormat=@"yyyy-MM-dd'T'HH:mm:ssXXXXX";
  local=[NSDateFormatter new];local.locale=locale;local.dateFormat=@"yy-MM-dd-HH-mm-ss";
  formatted=[NSCache new];formatted.countLimit=512;
 });
 NSString *stamp=[formatted objectForKey:date];
 if(!stamp){
  NSDate *time=[withFraction dateFromString:date]?:[withoutFraction dateFromString:date];
  stamp=time?[local stringFromDate:time]:[[[date substringWithRange:NSMakeRange(2,17)] stringByReplacingOccurrencesOfString:@"T" withString:@"-"] stringByReplacingOccurrencesOfString:@":" withString:@"-"];
  if(stamp)[formatted setObject:stamp forKey:date];
 }
 return stamp;
}
static UIColor *LCInk(BOOL dark) {return dark?[UIColor colorWithRed:.69 green:.74 blue:.81 alpha:1]:[UIColor colorWithRed:.29 green:.35 blue:.42 alpha:1];}
static UIColor *LCLine(BOOL dark) {return dark?[UIColor colorWithRed:.22 green:.27 blue:.34 alpha:1]:[UIColor colorWithRed:.79 green:.83 blue:.88 alpha:1];}
static UIColor *LCGroupFill(BOOL dark) {return dark?[UIColor colorWithRed:.085 green:.103 blue:.13 alpha:1]:[UIColor colorWithRed:.953 green:.961 blue:.971 alpha:1];}

typedef NS_OPTIONS(NSUInteger, LCProcessEdges) {
 LCProcessTop = 1, LCProcessBottom = 2, LCProcessDivider = 4
};

// Paint each reusable table row as a slice of a single bordered section.
@interface LCProcessSlice : UIView
@property BOOL dark;
@property LCProcessEdges edges;
@end
@implementation LCProcessSlice
- (void)drawRect:(CGRect)rect {
 CGFloat pixel = 1 / UIScreen.mainScreen.scale;
 CGRect box = CGRectInset(self.bounds,pixel/2,0);
 BOOL top = (self.edges & LCProcessTop) != 0, bottom = (self.edges & LCProcessBottom) != 0;
 box.origin.y += top ? pixel/2 : -2;
 box.size.height += (top ? -pixel/2 : 2) + (bottom ? -pixel/2 : 2);
 UIRectCorner corners = 0;
 if (top) corners |= UIRectCornerTopLeft | UIRectCornerTopRight;
 if (bottom) corners |= UIRectCornerBottomLeft | UIRectCornerBottomRight;
 UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:box byRoundingCorners:corners cornerRadii:CGSizeMake(7,7)];
 [LCGroupFill(self.dark) setFill]; [path fill];
 [LCLine(self.dark) setStroke]; path.lineWidth = pixel; [path stroke];
 if (self.edges & LCProcessDivider) {
  [LCLine(self.dark) setFill];
  UIRectFill(CGRectMake(pixel,self.bounds.size.height-pixel,self.bounds.size.width-2*pixel,pixel));
 }
}
@end

static LCProcessSlice *LCAddSlice(UIView *content, CGFloat top, CGFloat bottom) {
 LCProcessSlice *slice = [LCProcessSlice new];
 slice.opaque = NO; slice.contentMode = UIViewContentModeRedraw;
 slice.userInteractionEnabled = NO; slice.tag = 300;
 slice.translatesAutoresizingMaskIntoConstraints = NO; [content insertSubview:slice atIndex:0];
 [NSLayoutConstraint activateConstraints:@[
  [slice.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:47],
  [slice.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-13],
  [slice.topAnchor constraintEqualToAnchor:content.topAnchor constant:top],
  [slice.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-bottom]
 ]];
 return slice;
}

// Capture only timing and the active phase during startup; no thread or connection data.
enum { LCLaunchWaiting, LCLaunchCachedLayout, LCLaunchLiveLayout };
static _Atomic(unsigned int) LCLaunchPhase;
static void LCWatchStartupMainQueue(void) {
 static dispatch_once_t once;
 dispatch_once(&once,^{
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
   NSTimeInterval end=NSProcessInfo.processInfo.systemUptime+24;
   while(NSProcessInfo.processInfo.systemUptime<end){
    NSTimeInterval probe=NSProcessInfo.processInfo.systemUptime;
    unsigned int phase=atomic_load_explicit(&LCLaunchPhase,memory_order_relaxed);
    dispatch_semaphore_t answered=dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(),^{dispatch_semaphore_signal(answered);});
    if(dispatch_semaphore_wait(answered,dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC))){
     NSLog(@"NativeStartup: main queue did not respond in 250 ms; phase=%u",phase);
     if(dispatch_semaphore_wait(answered,dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC)))continue;
     NSLog(@"NativeStartup: main queue recovered after %.0f ms",(NSProcessInfo.processInfo.systemUptime-probe)*1000);
    }
    [NSThread sleepForTimeInterval:.45];
   }
  });
 });
}
@interface LCFilePreviewNotice : UIViewController
@property(nonatomic) BOOL dark;
@property(nonatomic) BOOL loading;
@property(nonatomic,copy) NSString *message;
@property(nonatomic,copy) dispatch_block_t cancelDownload;
@end

@implementation LCFilePreviewNotice
- (instancetype)init {
 if((self=[super initWithNibName:nil bundle:nil])){
  self.modalPresentationStyle=UIModalPresentationOverFullScreen;
  self.modalTransitionStyle=UIModalTransitionStyleCrossDissolve;
 }
 return self;
}
- (void)viewDidLoad {
 [super viewDidLoad];
 self.view.backgroundColor=[UIColor colorWithWhite:0 alpha:.44];
 self.view.accessibilityViewIsModal=YES;

 UIView *panel=[UIView new];
 panel.translatesAutoresizingMaskIntoConstraints=NO;
 panel.backgroundColor=self.dark?[UIColor colorWithRed:26/255. green:29/255. blue:35/255. alpha:1]:UIColor.whiteColor;
 panel.layer.cornerRadius=12;
 panel.layer.borderWidth=1;
 panel.layer.borderColor=LCLine(self.dark).CGColor;
 [self.view addSubview:panel];

 UILabel *title=[UILabel new];
 title.text=self.loading?@"正在打开文件…":@"文件预览";
 title.font=[UIFont boldSystemFontOfSize:16];
 title.textColor=self.dark?UIColor.whiteColor:UIColor.darkTextColor;
 title.textAlignment=NSTextAlignmentCenter;
 title.accessibilityTraits|=UIAccessibilityTraitHeader;
 title.numberOfLines=0;

 UILabel *details=[UILabel new];
 details.text=self.message;
 details.font=[UIFont systemFontOfSize:13];
 details.textColor=LCInk(self.dark);
 details.textAlignment=NSTextAlignmentCenter;
 details.numberOfLines=2;
 details.lineBreakMode=self.loading?NSLineBreakByTruncatingMiddle:NSLineBreakByTruncatingTail;

 UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];
 [button setTitle:self.loading?@"取消":@"好" forState:UIControlStateNormal];
 button.tintColor=self.dark?[UIColor colorWithRed:.56 green:.73 blue:.97 alpha:1]:
                            [UIColor colorWithRed:.12 green:.33 blue:.61 alpha:1];
 [button addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];

 UIStackView *content=[[UIStackView alloc] initWithArrangedSubviews:@[title,details,button]];
 content.axis=UILayoutConstraintAxisVertical;
 content.spacing=8;
 content.translatesAutoresizingMaskIntoConstraints=NO;
 [panel addSubview:content];
 NSLayoutConstraint *width=[panel.widthAnchor constraintEqualToConstant:272];
 width.priority=UILayoutPriorityDefaultHigh;
 [NSLayoutConstraint activateConstraints:@[
  width,
  [panel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
  [panel.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
  [panel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:20],
  [content.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:16],
  [content.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-16],
  [content.topAnchor constraintEqualToAnchor:panel.topAnchor constant:18],
  [content.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor constant:-4],
  [button.heightAnchor constraintGreaterThanOrEqualToConstant:44]
 ]];
}
- (void)close {
 if(self.cancelDownload)self.cancelDownload();
 [self dismissViewControllerAnimated:YES completion:nil];
}
@end

// Never replay a password POST to a destination chosen by an HTTP redirect.
@interface LCLoginTransport : NSObject <NSURLSessionTaskDelegate>
@end
@implementation LCLoginTransport
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler {
 completionHandler(nil);
}
@end

@interface LCViewController () <UITableViewDataSource,UITableViewDelegate,SRWebSocketDelegate,UITextViewDelegate,QLPreviewControllerDataSource,UIDocumentPickerDelegate,UIImagePickerControllerDelegate,UINavigationControllerDelegate,UIGestureRecognizerDelegate>
@property(nonatomic,strong) LCApprovalBanner *approvalBanner;
@property(nonatomic,strong) LCWallpaper *wallpaper;
@property(nonatomic,weak) LCContextPanel *contextPanel;
@property(nonatomic,strong) NSMutableDictionary *drafts;
@property(nonatomic,strong) NSMutableDictionary *executionPreferences;
@property(nonatomic,strong) NSMutableDictionary *draftAttachments;
@property(nonatomic) BOOL pendingStreamRender;
@property(nonatomic) BOOL restoredSelection;
@property(nonatomic) BOOL resumingThread;
@property(nonatomic,copy) NSString *detailInFlight;
@property(nonatomic) BOOL showingStartupPreview;
@property(nonatomic,copy) NSDictionary *sendAfterSync;
@property(nonatomic) BOOL sendingAfterSync;
@property(nonatomic,copy) NSArray *startupCachedItems;
@property(nonatomic,copy) NSDictionary *snapshotAfterScroll;
@property(nonatomic) BOOL snapshotScrollRetry;
@property(nonatomic) NSUInteger startupSnapshotRevision;
@property(nonatomic,strong) dispatch_queue_t socketCallbacks;
@property(nonatomic,strong) dispatch_queue_t socketWork;
@property(nonatomic) NSUInteger socketRevision;
@property(nonatomic) BOOL socketStarting;
@property(nonatomic) CGRect lastTimelineFrame;
@property(nonatomic,strong) NSCache *cachedRowHeights;
@property(nonatomic,copy) NSArray *allTimelineRows;
@property(nonatomic) NSUInteger timelineWindowLimit;
@property(nonatomic) NSUInteger timelineEarlierUserCount;
@property(nonatomic) NSUInteger timelineTotalUserCount;
@property(nonatomic) BOOL mergingStartupPreview;
@property(nonatomic) NSTimeInterval startupViewStarted;
@property(nonatomic) BOOL pauseCacheWrites;
@property(nonatomic) BOOL cacheAuthBlocked;
@property(nonatomic) BOOL loginWhenVisible;
@property(nonatomic) NSUInteger cacheRevision;
@property(nonatomic,copy) NSArray *cachedThreadIndex;
@property(nonatomic) NSUInteger detailReadTicket;
@property(nonatomic,strong) NSMutableOrderedSet *seenEvents;
@property(nonatomic) NSTimeInterval lastHTTPRead;
@property(nonatomic,strong) NSCache *imageCache;
@property(nonatomic,strong) NSCache<NSArray *, NSAttributedString *> *messageRenderCache;
@property(nonatomic) BOOL themeApplied;
@property(nonatomic) BOOL appliedDark;
@property(nonatomic,strong) NSMutableSet *imageLoading;
@property(nonatomic,strong) NSMutableSet *imageFailures;
@property(nonatomic,copy) NSString *editingItemID;
@property(nonatomic,strong) NSMutableDictionary *processPages;
@property(nonatomic,strong) NSMutableDictionary *drawerPages;
@property(nonatomic,strong) NSMutableDictionary *drawerRequests;
@property(nonatomic,weak) LCThreadDrawer *openDrawer;
@property(nonatomic,strong) NSMutableSet *processLoading;
@property(nonatomic,strong) UIButton *stopButton;
@property(nonatomic,strong) UIButton *attachmentChip;
@property(nonatomic,strong) UIButton *editingChip;
@property(nonatomic,strong) UIButton *profileButton;
@property(nonatomic,strong) UIView *metaBorder;
@property(nonatomic,strong) UIView *jumpPanel;
@property(nonatomic,strong) UILabel *jumpCount;
@property(nonatomic,strong) UIButton *jumpUpButton;
@property(nonatomic,strong) UIButton *jumpDownButton;
@property(nonatomic,strong) NSArray *rawItems;
@property(nonatomic,strong) NSMutableSet *expandedProcesses;
@property(nonatomic,strong) NSMutableSet *expandedDetails;
@property(nonatomic,strong) UIButton *latestButton;
@property(nonatomic,strong) UIImageView *workspaceIcon;
@property(nonatomic,strong) UIView *headerBorder;
@property(nonatomic,strong) UIView *goalBorder;
@property(nonatomic,strong) NSDictionary *lastSnapshot;
@property(nonatomic,strong) NSDictionary *goalState;
@property(nonatomic,strong) UIButton *goalBanner;
@property(nonatomic,copy) NSString *searchTerm;
@property(nonatomic,copy) NSString *nextCursor;
@property(nonatomic,strong) UIView *header;
@property(nonatomic,strong) UILabel *heading;
@property(nonatomic,strong) UIButton *menuButton;
@property(nonatomic,strong) UISwipeGestureRecognizer *drawerSwipe;
@property(nonatomic,strong) UIButton *themeButton;
@property(nonatomic,strong) UIButton *moreButton;
@property(nonatomic,strong) UIButton *attachButton;
@property(nonatomic,strong) UIButton *settingsButton;
@property(nonatomic,strong) UIButton *modelButton;
@property(nonatomic,strong) UILabel *placeholder;
@property(nonatomic,strong) NSURL *previewURL;
@property(nonatomic,strong) NSURLSessionDownloadTask *previewDownload;
@property(nonatomic,strong) NSMutableArray *attachments;
@property(nonatomic) NSUInteger uploadsInFlight;
@property(nonatomic,copy) NSString *uploadProgress;
@property(nonatomic,strong) UITableView *table;
@property(nonatomic,strong) UITextView *input;
@property(nonatomic,strong) UIView *composer;
@property(nonatomic,strong) UILabel *status;
@property(nonatomic,strong) UILabel *workspacePath;
@property(nonatomic) BOOL preserveTimelinePosition;
@property(nonatomic) BOOL jumpUpdatePending;
@property(nonatomic,strong) NSArray<NSNumber *> *timelineUserRows;
@property(nonatomic,strong) UIButton *sendButton;
@property(nonatomic,strong) NSArray *rows;
@property(nonatomic,strong) NSDictionary *thread;
@property(nonatomic,copy) NSString *mode;
@property(nonatomic,copy) NSString *directory;
@property(nonatomic,strong) NSURLSession *session;
@property(nonatomic,strong) SRWebSocket *socket;
@property(nonatomic,strong) NSTimer *timer;
@property CGFloat keyboardTop;
@property BOOL dark;
@property BOOL archived;
@property BOOL loading;
@property NSInteger generation;
@property(nonatomic,copy) NSString *model;
@property(nonatomic,copy) NSString *pendingText;
@property(nonatomic,strong) NSSet *pendingItemIDs;
@property(nonatomic) BOOL awaitingAcknowledgement;
@property(nonatomic,copy) NSString *effort;
@property(nonatomic,copy) NSString *serviceTier;
@property(nonatomic,copy) NSString *executionMode;
@property(nonatomic,copy) NSString *profile;
@end
@implementation LCViewController
- (void)viewDidLoad {
 LCWatchStartupMainQueue();
 self.startupViewStarted=NSProcessInfo.processInfo.systemUptime;[super viewDidLoad];self.automaticallyAdjustsScrollViewInsets=NO;self.profile=@"api"; self.rows=@[];self.expandedProcesses=[NSMutableSet set];self.expandedDetails=[NSMutableSet set];self.attachments=[NSMutableArray array];self.mode=@"threads";self.directory=@"/mnt/HDD";self.keyboardTop=CGFLOAT_MAX;self.dark=[NSUserDefaults.standardUserDefaults boolForKey:@"nativeDarkTheme"];
 self.executionPreferences=[[NSUserDefaults.standardUserDefaults dictionaryForKey:@"nativeExecutionPreferences"] mutableCopy]?:[NSMutableDictionary dictionary];self.seenEvents=[NSMutableOrderedSet orderedSet];self.cachedRowHeights=[NSCache new];self.cachedRowHeights.countLimit=160;self.imageCache=[NSCache new];self.imageCache.totalCostLimit=24*1024*1024;self.messageRenderCache=[NSCache new];self.messageRenderCache.countLimit=96;self.messageRenderCache.totalCostLimit=2*1024*1024;self.imageLoading=[NSMutableSet set];self.imageFailures=[NSMutableSet set];self.processPages=[NSMutableDictionary dictionary];self.drawerPages=[NSMutableDictionary dictionary];self.drawerRequests=[NSMutableDictionary dictionary];self.processLoading=[NSMutableSet set];self.drafts=[NSMutableDictionary dictionary];self.draftAttachments=[NSMutableDictionary dictionary];NSDictionary *stored=[NSDictionary dictionaryWithContentsOfURL:[self draftURL]];if([stored[@"text"] isKindOfClass:NSDictionary.class])self.drafts=[stored[@"text"] mutableCopy];if([stored[@"attachments"] isKindOfClass:NSDictionary.class])self.draftAttachments=[stored[@"attachments"] mutableCopy];[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(persistDrafts) name:UIApplicationDidEnterBackgroundNotification object:nil];
 self.socketCallbacks=dispatch_queue_create("local.one.LegacyCodex.socket-callbacks",DISPATCH_QUEUE_SERIAL);self.socketWork=dispatch_queue_create("local.one.LegacyCodex.socket-connect",DISPATCH_QUEUE_SERIAL);
 self.session=[NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.defaultSessionConfiguration];self.wallpaper=[[LCWallpaper alloc]initWithFrame:self.view.bounds];self.wallpaper.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;__weak typeof(self) weakWallpaperSelf=self;self.wallpaper.changed=^{[weakWallpaperSelf theme];};[self.view addSubview:self.wallpaper];[self.wallpaper applyPreferences];
 self.table=[[UITableView alloc]initWithFrame:CGRectZero style:UITableViewStylePlain];self.table.dataSource=self;self.table.delegate=self;self.table.rowHeight=UITableViewAutomaticDimension;self.table.estimatedRowHeight=100;self.table.tableFooterView=[UIView new];self.table.keyboardDismissMode=UIScrollViewKeyboardDismissModeInteractive;UILongPressGestureRecognizer *hold=[[UILongPressGestureRecognizer alloc]initWithTarget:self action:@selector(messageHold:)];[self.table addGestureRecognizer:hold];[self.view addSubview:self.table];
 self.status=[UILabel new];self.status.font=[UIFont systemFontOfSize:10];self.status.text=@"连接中";[self.view addSubview:self.status];self.profileButton=[UIButton buttonWithType:UIButtonTypeSystem];self.profileButton.titleLabel.font=[UIFont systemFontOfSize:9];self.profileButton.layer.cornerRadius=15;self.profileButton.layer.borderWidth=.7;[self.profileButton addTarget:self action:@selector(continueThread) forControlEvents:UIControlEventTouchUpInside];[self.view addSubview:self.profileButton];self.metaBorder=[UIView new];[self.view addSubview:self.metaBorder];
 self.workspacePath = [UILabel new];
 self.workspacePath.font = self.status.font;
 self.workspacePath.lineBreakMode = NSLineBreakByTruncatingMiddle;
 [self.view addSubview:self.workspacePath];
 self.workspaceIcon=[UIImageView new];self.workspaceIcon.contentMode=UIViewContentModeCenter;[self.view addSubview:self.workspaceIcon];
 self.headerBorder=[UIView new];[self.view addSubview:self.headerBorder];
 self.goalBorder=[UIView new];[self.view addSubview:self.goalBorder];
 self.composer=[UIView new];[self.view addSubview:self.composer];self.input=[UITextView new];self.input.font=[UIFont systemFontOfSize:13];self.input.layer.cornerRadius=12;self.input.layer.borderWidth=1;self.input.layer.borderColor=[UIColor lightGrayColor].CGColor;self.input.accessibilityLabel=@"消息输入框";[self.composer addSubview:self.input];
 self.sendButton=[UIButton buttonWithType:UIButtonTypeSystem];[self.sendButton setTitle:@"发送 ↑" forState:UIControlStateNormal];[self.sendButton addTarget:self action:@selector(send) forControlEvents:UIControlEventTouchUpInside];[self.composer addSubview:self.sendButton];
 self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc]initWithTitle:@"线程" style:UIBarButtonItemStylePlain target:self action:@selector(threads)];
 self.navigationItem.rightBarButtonItems=@[[[UIBarButtonItem alloc]initWithTitle:@"更多" style:UIBarButtonItemStylePlain target:self action:@selector(menu)],[[UIBarButtonItem alloc]initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(create)]];
 [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];
 self.navigationController.navigationBarHidden=YES;
 self.approvalBanner=[LCApprovalBanner new];__weak typeof(self) weakApprovalSelf=self;self.approvalBanner.respond=^(BOOL accepted){[weakApprovalSelf respondToRequest:weakApprovalSelf.approvalBanner.request accepted:accepted];};self.approvalBanner.details=^{[weakApprovalSelf approval:weakApprovalSelf.approvalBanner.request];};[self.view addSubview:self.approvalBanner];self.goalBanner=[UIButton buttonWithType:UIButtonTypeSystem];self.goalBanner.titleLabel.font=[UIFont systemFontOfSize:10];self.goalBanner.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeft;[self.goalBanner addTarget:self action:@selector(goal) forControlEvents:UIControlEventTouchUpInside];[self.view addSubview:self.goalBanner];self.header=[UIView new];[self.view addSubview:self.header];self.heading=[UILabel new];self.heading.numberOfLines=2;[self.header addSubview:self.heading];
 self.drawerSwipe=[[UISwipeGestureRecognizer alloc]initWithTarget:self action:@selector(openDrawerFromSwipe:)];
 self.drawerSwipe.direction=UISwipeGestureRecognizerDirectionRight;
 self.drawerSwipe.delegate=self;
 [self.view addGestureRecognizer:self.drawerSwipe];
 self.menuButton=[self icon:@"menu" action:@selector(showDrawer) parent:self.header];self.themeButton=[self icon:@"moon" action:@selector(toggleTheme) parent:self.header];self.moreButton=[self icon:@"more" action:@selector(menu) parent:self.header];
 self.attachButton=[self icon:@"attachment" action:@selector(attach) parent:self.composer];
 [self.attachButton setImage:LCIcon(@"attachment",[UIColor colorWithRed:129/255. green:139/255. blue:153/255. alpha:1]) forState:UIControlStateNormal];self.settingsButton=[self icon:@"settings" action:@selector(executionSettings) parent:self.composer];self.modelButton=[UIButton buttonWithType:UIButtonTypeSystem];self.modelButton.titleLabel.font=[UIFont systemFontOfSize:10];self.modelButton.titleLabel.lineBreakMode=NSLineBreakByTruncatingTail;[self.modelButton setTitle:@"模型 ▾" forState:UIControlStateNormal];[self.modelButton addTarget:self action:@selector(selectModel) forControlEvents:UIControlEventTouchUpInside];[self.composer addSubview:self.modelButton];
 UILabel *settingsLabel=[UILabel new];settingsLabel.tag=201;settingsLabel.text=@"执行设置";settingsLabel.font=[UIFont systemFontOfSize:10];settingsLabel.textColor=[UIColor colorWithRed:.48 green:.53 blue:.60 alpha:1];[self.settingsButton addSubview:settingsLabel];
 self.placeholder=[UILabel new];self.placeholder.text=@"描述你想让 Codex 完成的工作…";self.placeholder.textColor=[UIColor colorWithRed:.48 green:.52 blue:.58 alpha:1];self.placeholder.font=[UIFont systemFontOfSize:13];[self.input addSubview:self.placeholder];self.input.delegate=self;
 [self.sendButton setTitle:@"" forState:UIControlStateNormal];[self.sendButton setImage:LCIcon(@"send",UIColor.whiteColor) forState:UIControlStateNormal];self.stopButton=[self icon:@"stop" action:@selector(stopTurn) parent:self.composer];self.editingChip=[UIButton buttonWithType:UIButtonTypeSystem];self.editingChip.titleLabel.font=[UIFont systemFontOfSize:10];self.editingChip.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeft;[self.editingChip setTitle:@"正在编辑最近消息 · 取消 ×" forState:UIControlStateNormal];[self.editingChip addTarget:self action:@selector(cancelEdit) forControlEvents:UIControlEventTouchUpInside];[self.composer addSubview:self.editingChip];self.attachmentChip=[UIButton buttonWithType:UIButtonTypeSystem];self.attachmentChip.titleLabel.font=[UIFont systemFontOfSize:10];self.attachmentChip.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeft;[self.attachmentChip addTarget:self action:@selector(attachmentMenu) forControlEvents:UIControlEventTouchUpInside];[self.composer addSubview:self.attachmentChip];self.sendButton.layer.cornerRadius=5;self.stopButton.layer.cornerRadius=5;
 self.jumpPanel=[UIView new];self.jumpPanel.backgroundColor=[UIColor colorWithRed:.13 green:.15 blue:.18 alpha:.94];self.jumpPanel.layer.cornerRadius=8;[self.view addSubview:self.jumpPanel];self.jumpUpButton=[self icon:@"up" action:@selector(jumpUp) parent:self.jumpPanel];self.jumpDownButton=[self icon:@"down" action:@selector(jumpDown) parent:self.jumpPanel];self.jumpCount=[UILabel new];self.jumpCount.textAlignment=NSTextAlignmentCenter;self.jumpCount.font=[UIFont systemFontOfSize:10];self.jumpCount.textColor=UIColor.lightGrayColor;[self.jumpPanel addSubview:self.jumpCount];
 self.latestButton=[self icon:@"down" action:@selector(returnToLatest) parent:self.view];
 self.latestButton.backgroundColor=self.jumpPanel.backgroundColor;
 self.latestButton.layer.cornerRadius=6;
 self.latestButton.titleLabel.font=[UIFont systemFontOfSize:10];
 [self.latestButton setTitle:@"回到最新" forState:UIControlStateNormal];
 [self.latestButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
 [self.latestButton setImage:LCIcon(@"down",UIColor.whiteColor) forState:UIControlStateNormal];
 self.latestButton.titleEdgeInsets=UIEdgeInsetsMake(0,3,0,0);
 [self theme];[self resumeLastThread];self.timer=[NSTimer scheduledTimerWithTimeInterval:4 target:self selector:@selector(refresh) userInfo:nil repeats:YES];
}
- (UIButton *)icon:(NSString *)name action:(SEL)action parent:(UIView *)parent {UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];[b setImage:LCIcon(name,[UIColor colorWithRed:.48 green:.53 blue:.60 alpha:1]) forState:UIControlStateNormal];[b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];b.tintColor=[UIColor colorWithRed:.48 green:.53 blue:.60 alpha:1];b.accessibilityLabel=name;[parent addSubview:b];return b;}
- (void)toggleTheme {self.dark=!self.dark;[NSUserDefaults.standardUserDefaults setBool:self.dark forKey:@"nativeDarkTheme"];[self theme];}
- (void)textViewDidChange:(UITextView *)textView {if(self.sendAfterSync)self.status.text=@"正在同步…";self.sendAfterSync=nil;self.placeholder.hidden=textView.text.length>0;[self saveDraft];[self.view setNeedsLayout];}
- (void)dealloc{[NSObject cancelPreviousPerformRequestsWithTarget:self];[self.timer invalidate];[self.previewDownload cancel];[self.socket close];[NSNotificationCenter.defaultCenter removeObserver:self];}
- (NSURL *)url:(NSString *)path {NSString *base=[[NSUserDefaults.standardUserDefaults stringForKey:@"serverURL"] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/"]];return [NSURL URLWithString:[base stringByAppendingString:path]];}
- (void)request:(NSString *)verb path:(NSString *)path body:(id)body done:(void(^)(id,NSError *))done {
 [self request:verb path:path URL:[self url:path] body:body authentication:NO done:done];
}
- (void)request:(NSString *)verb path:(NSString *)path URL:(NSURL *)url body:(id)body authentication:(BOOL)authentication done:(void(^)(id,NSError *))done {
 NSURLSession *shared=self.session;
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
  NSURLSession *session=authentication?[NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.defaultSessionConfiguration delegate:[LCLoginTransport new] delegateQueue:nil]:shared;
  NSMutableURLRequest *r=[NSMutableURLRequest requestWithURL:url];r.HTTPMethod=verb;r.timeoutInterval=authentication?12:[path isEqual:@"/api/commands"]?130:30;
  if(body){r.HTTPBody=[NSJSONSerialization dataWithJSONObject:body options:0 error:nil];[r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];}
  [[session dataTaskWithRequest:r completionHandler:^(NSData *data,NSURLResponse *response,NSError *error){
   id parsed=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;NSDictionary *json=[parsed isKindOfClass:NSDictionary.class]?parsed:nil;NSDictionary *serverError=[json[@"error"] isKindOfClass:NSDictionary.class]?json[@"error"]:nil;
   NSInteger code=[(NSHTTPURLResponse *)response statusCode];
   if(!error&&(code<200||code>=300||![json isKindOfClass:NSDictionary.class]||[json[@"ok"] isEqual:@NO]))error=[NSError errorWithDomain:@"NativeCodex" code:code userInfo:@{NSLocalizedDescriptionKey:S(serverError[@"message"]).length?S(serverError[@"message"]):@"服务器响应无效"}];
   dispatch_async(dispatch_get_main_queue(),^{if(!authentication&&error.code==401&&[url isEqual:[self url:path]]){self.cacheAuthBlocked=YES;self.sendAfterSync=nil;[self clearStartupPreview];[self login];}done(json[@"data"],error);});
  }]resume];
  if(authentication)[session finishTasksAndInvalidate];
 });
}
- (void)alert:(NSString *)text {if(self.presentedViewController)return;UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Codex" message:text preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:a animated:YES completion:nil];}
- (void)ask:(NSString *)title value:(NSString *)value secure:(BOOL)secure done:(void(^)(NSString *))done {
 if(self.presentedViewController)return;UIAlertController *a=[UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];[a addTextFieldWithConfigurationHandler:^(UITextField *f){f.text=value;f.secureTextEntry=secure;f.autocorrectionType=UITextAutocorrectionTypeNo;f.autocapitalizationType=UITextAutocapitalizationTypeNone;}];[a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){NSString *v=a.textFields.firstObject.text;a.textFields.firstObject.text=@"";done(v);}]];[self presentViewController:a animated:YES completion:nil];
}
- (void)viewDidAppear:(BOOL)animated {
 [super viewDidAppear:animated];
 if(self.loginWhenVisible){self.loginWhenVisible=NO;[self login];}
}
- (void)login {
 if(self.presentedViewController)return;
 if(!self.view.window){self.loginWhenVisible=YES;return;}
 self.cacheAuthBlocked=YES;[self disconnect];
 LCLogin *login=[LCLogin new];login.modalPresentationStyle=UIModalPresentationFullScreen;login.modalPresentationCapturesStatusBarAppearance=YES;
 login.serverAddress=[NSUserDefaults.standardUserDefaults stringForKey:@"serverURL"];
 __weak typeof(self) weak=self;
 login.authenticate=^(NSString *server,NSString *password,void(^done)(NSError *)){
  NSString *path=@"/api/auth/login";
  [weak request:@"POST" path:path URL:[NSURL URLWithString:[server stringByAppendingString:path]] body:@{@"password":password} authentication:YES done:^(id data,NSError *error){done(error);}];
 };
 login.completed=^(NSString *server){
  LCViewController *owner=weak;if(!owner)return;
  NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
  if(![server isEqual:LCServerOrigin([defaults stringForKey:@"serverURL"])]){
   [owner clearStartupPreview];[defaults removeObjectForKey:@"nativeLastThread"];[defaults removeObjectForKey:@"nativeLastThreadServer"];owner.restoredSelection=YES;
  }
  [defaults setObject:server forKey:@"serverURL"];
  owner.cacheAuthBlocked=NO;owner.pauseCacheWrites=NO;[owner connect];[owner threads];
 };
 [self presentViewController:login animated:YES completion:nil];
}

- (void)disconnect {
 self.socketRevision++;self.socketStarting=NO;
 SRWebSocket *socket=self.socket;self.socket=nil;
 if(socket)dispatch_async(self.socketWork,^{[socket close];});
}
- (void)connect {
 if(self.cacheAuthBlocked||self.socketStarting||(self.socket&&(self.socket.readyState==SR_OPEN||self.socket.readyState==SR_CONNECTING)))return;
 NSURL *server=[self url:@"/"],*endpoint=[self url:@"/ws"];
 if(!server||!endpoint)return;
 NSUInteger revision=++self.socketRevision;self.socketStarting=YES;
 dispatch_async(self.socketWork,^{
  NSURLComponents *parts=[NSURLComponents componentsWithURL:endpoint resolvingAgainstBaseURL:NO];parts.scheme=[parts.scheme isEqual:@"https"]?@"wss":@"ws";
  NSMutableURLRequest *r=[NSMutableURLRequest requestWithURL:parts.URL];r.timeoutInterval=15;
  NSDictionary *cookies=[NSHTTPCookie requestHeaderFieldsWithCookies:[NSHTTPCookieStorage.sharedHTTPCookieStorage cookiesForURL:server]];
  for(NSString *key in cookies)[r setValue:cookies[key] forHTTPHeaderField:key];
  [r setValue:[server.absoluteString stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/"]] forHTTPHeaderField:@"Origin"];
  SRWebSocket *socket=[[SRWebSocket alloc]initWithURLRequest:r];socket.delegateDispatchQueue=self.socketCallbacks;
  dispatch_async(dispatch_get_main_queue(),^{
   if(revision!=self.socketRevision)return;
   self.socketStarting=NO;self.socket=socket;socket.delegate=self;
   // SocketRocket resolves system proxy/PAC and opens CFStreams synchronously.
   dispatch_async(self.socketWork,^{
#if NATIVE_CODEX_PREVIEW
    if([NSProcessInfo.processInfo.arguments containsObject:@"--slow-socket-open"])[NSThread sleepForTimeInterval:3];
#endif
    [socket open];
   });
  });
 });
}
- (void)webSocketDidOpen:(SRWebSocket *)socket {if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{[self webSocketDidOpen:socket];});return;}if(socket!=self.socket)return;if(!self.lastSnapshot&&[self.mode isEqual:@"chat"])self.status.text=self.showingStartupPreview?@"正在同步…":@"正在读取会话…";else self.status.text=@"● 已连接";[self.view setNeedsLayout];if(self.thread)[self action:@{@"type":@"subscribe_thread",@"threadId":self.thread[@"id"]}];
 [self deliverSendAfterSync];}
- (void)webSocket:(SRWebSocket *)socket didFailWithError:(NSError *)error {if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{[self webSocket:socket didFailWithError:error];});return;}if(socket!=self.socket)return;self.status.text=@"连接中断，草稿已保留";[self.view setNeedsLayout];self.awaitingAcknowledgement=NO;self.socket=nil;}
- (void)webSocket:(SRWebSocket *)socket didCloseWithCode:(NSInteger)code reason:(NSString *)reason wasClean:(BOOL)clean{if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{[self webSocket:socket didCloseWithCode:code reason:reason wasClean:clean];});return;}if(socket!=self.socket)return;self.socket=nil;self.awaitingAcknowledgement=NO;self.status.text=@"连接已断开，草稿已保留";[self.view setNeedsLayout];}
- (void)webSocket:(SRWebSocket *)socket didReceiveMessage:(id)message {
 NSData *bytes=[message isKindOfClass:NSData.class]?message:[message dataUsingEncoding:NSUTF8StringEncoding];NSDictionary *v=[NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];if(![v isKindOfClass:NSDictionary.class])return;
 dispatch_async(dispatch_get_main_queue(),^{[self handleSocketMessage:v fromSocket:socket];});
}
- (void)handleSocketMessage:(NSDictionary *)v fromSocket:(SRWebSocket *)socket {
 if(socket!=self.socket)return;
 NSString *eventID=S(v[@"eventId"]);if(eventID.length){if([self.seenEvents containsObject:eventID])return;[self.seenEvents addObject:eventID];if(self.seenEvents.count>1500)[self.seenEvents removeObjectAtIndex:0];}
 if(!self.lastSnapshot&&[@[@"server_request",@"thread_activity",@"thread_event"] containsObject:v[@"type"]])return;
 if([v[@"type"] isEqual:@"thread_event"]&&[v[@"threadId"] isEqual:self.thread[@"id"]]){self.lastSnapshot=LCReduceThreadEvent(self.lastSnapshot,v[@"event"]);if(!self.pendingStreamRender){self.pendingStreamRender=YES;[self performSelector:@selector(flushStream) withObject:nil afterDelay:.05];}}
 else if([v[@"type"] isEqual:@"server_request"]&&[v[@"threadId"] isEqual:self.thread[@"id"]]){NSMutableDictionary *snapshot=[self.lastSnapshot mutableCopy];NSMutableArray *requests=[snapshot[@"pendingRequests"] mutableCopy]?:[NSMutableArray array];NSDictionary *request=v[@"request"];if([request isKindOfClass:NSDictionary.class]){BOOL exists=NO;for(NSDictionary *old in requests)if([old[@"id"] isEqual:request[@"id"]])exists=YES;if(!exists)[requests addObject:request];snapshot[@"pendingRequests"]=requests;[self snapshot:snapshot];}}
 else if([v[@"type"] isEqual:@"thread_activity"]&&[v[@"activity"][@"threadId"] isEqual:self.thread[@"id"]]){NSMutableDictionary *snapshot=[self.lastSnapshot mutableCopy],*thread=[self.thread mutableCopy];[thread addEntriesFromDictionary:v[@"activity"]];snapshot[@"thread"]=thread;[self snapshot:snapshot];}
 else if([v[@"type"] isEqual:@"thread_snapshot"]&&[v[@"replacesThreadId"] isEqual:self.thread[@"id"]]){self.thread=v[@"snapshot"][@"thread"];[self acceptThreadSnapshot:v[@"snapshot"]];}
 else if([v[@"type"] isEqual:@"thread_snapshot"]&&[self.mode isEqual:@"chat"]&&[v[@"snapshot"][@"thread"][@"id"] isEqual:self.thread[@"id"]]){
  NSDictionary *data=v[@"snapshot"];
  if(![data[@"items"] isKindOfClass:NSArray.class])return;
  BOOL resumed=self.resumingThread;
  if(resumed){
   self.resumingThread=NO;self.detailReadTicket++;self.detailInFlight=nil;self.lastHTTPRead=NSDate.date.timeIntervalSince1970;
   if([data[@"thread"][@"profile"] isEqual:@"official"]&&!self.executionPreferences[self.thread[@"id"]])self.model=@"";
  }
  [self acceptThreadSnapshot:data];
  if(resumed){[self readGoal];}
 }
 else if([v[@"type"] isEqual:@"goal_state"]&&[v[@"threadId"] isEqual:self.thread[@"id"]]){self.goalState=v[@"state"];[self.view setNeedsLayout];}
 else if(LCQueueAcknowledgement(v,self.thread[@"id"],self.pendingText,self.pendingItemIDs)&&self.awaitingAcknowledgement){if([self.input.text isEqual:self.pendingText])self.input.text=@"";self.pendingText=nil;self.awaitingAcknowledgement=NO;[self.attachments removeAllObjects];[self saveDraft];[self.view setNeedsLayout];}
 else if([v[@"type"] isEqual:@"error"]){self.pendingText=nil;self.awaitingAcknowledgement=NO;[self alert:S(v[@"message"]).length?v[@"message"]:S(v[@"error"][@"message"])];}
}
- (void)flushStream {self.pendingStreamRender=NO;if([self.mode isEqual:@"chat"]&&[self.lastSnapshot[@"thread"][@"id"] isEqual:self.thread[@"id"]])[self snapshot:self.lastSnapshot];}
- (void)action:(NSDictionary *)data {if(self.socket.readyState!=SR_OPEN){if([data[@"type"] isEqual:@"subscribe_thread"]){[self connect];return;}[self alert:@"实时连接未就绪，请稍后重试"];return;}[self.socket send:[[NSString alloc]initWithData:[NSJSONSerialization dataWithJSONObject:data options:0 error:nil] encoding:NSUTF8StringEncoding]];}
- (void)refresh {if(UIApplication.sharedApplication.applicationState!=UIApplicationStateActive||self.presentedViewController)return;if(!self.socket)[self connect];if([self.mode isEqual:@"chat"]&&!self.resumingThread&&!self.detailInFlight.length&&NSDate.date.timeIntervalSince1970-self.lastHTTPRead>(self.socket.readyState==SR_OPEN?30:8))[self readThreadDetail:self.thread[@"id"]];}
- (NSString *)drawerCacheKey:(BOOL)archived {
 return [NSString stringWithFormat:@"%@/%d",[NSUserDefaults.standardUserDefaults stringForKey:@"serverURL"]?:@"",archived];
}
- (void)drawerThreads:(NSString *)search cursor:(NSString *)cursor archived:(BOOL)archived done:(void(^)(id,NSError *))done {
 NSString *path=[NSString stringWithFormat:@"/api/threads?page=true&archived=%@&search=%@&cursor=%@",archived?@"true":@"false",E(search),E(cursor)];
 if(search.length||cursor.length){[self request:@"GET" path:path body:nil done:done];return;}
 NSString *key=[self drawerCacheKey:archived];
 NSDictionary *entry=self.drawerPages[key];
 NSTimeInterval age=NSDate.date.timeIntervalSince1970-[entry[@"readAt"] doubleValue];
 if(entry&&age<12){done(entry[@"page"],nil);return;}
 NSMutableArray *waiting=self.drawerRequests[key];
 if(waiting){[waiting addObject:[done copy]];return;}
 self.drawerRequests[key]=[NSMutableArray arrayWithObject:[done copy]];
 [self request:@"GET" path:path body:nil done:^(id page,NSError *error){
  NSArray *callbacks=[self.drawerRequests[key] copy];[self.drawerRequests removeObjectForKey:key];
  if(!error&&page)self.drawerPages[key]=@{@"page":page,@"readAt":@(NSDate.date.timeIntervalSince1970)};
  for(void(^callback)(id,NSError *) in callbacks)callback(page,error);
 }];
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
 if(gesture!=self.drawerSwipe)return YES;
 if(self.openDrawer||self.presentedViewController||self.cacheAuthBlocked)return NO;
 for(UIView *view=touch.view;view&&view!=self.view;view=view.superview){
  if(view==self.composer||[view isKindOfClass:UIControl.class])return NO;
  if([view isKindOfClass:UITextView.class]&&view.isFirstResponder)return NO;
 }
 return YES;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
 // Let the list handle vertical scrolling without waiting on the right-swipe recognizer.
 return gesture==self.drawerSwipe&&other==self.table.panGestureRecognizer;
}
- (void)openDrawerFromSwipe:(UISwipeGestureRecognizer *)gesture {
 if(gesture.state==UIGestureRecognizerStateRecognized&&!self.presentedViewController&&!self.cacheAuthBlocked)[self showDrawer];
}
- (void)showDrawer {
 if(self.openDrawer)return;
 LCThreadDrawer *drawer=[LCThreadDrawer new];self.openDrawer=drawer;
 drawer.dark=self.dark;drawer.archived=self.archived;drawer.selectedThreadID=self.thread[@"id"];
 NSString *key=[self drawerCacheKey:self.archived];
 drawer.initialPage=self.drawerPages[key][@"page"];
 if(!drawer.initialPage&&!self.archived&&self.cachedThreadIndex.count)drawer.initialPage=@{@"threads":self.cachedThreadIndex};
 __weak typeof(self) weakSelf=self;
 drawer.load=^(NSString *search,NSString *cursor,BOOL archived,void(^done)(id,NSError *)){
  [weakSelf drawerThreads:search cursor:cursor archived:archived done:done];
 };
 drawer.choose=^(NSDictionary *thread){weakSelf.pauseCacheWrites=NO;[weakSelf open:thread];[weakSelf action:@{@"type":@"subscribe_thread",@"threadId":thread[@"id"]}];};
 drawer.createThread=^{[weakSelf create];};drawer.settings=^{[weakSelf appSettings];};
 drawer.refreshIndex=^(BOOL archived,void(^done)(NSError *)){
  [weakSelf request:@"POST" path:@"/api/threads/refresh" body:@{@"archived":@(archived)} done:^(id data,NSError *error){
   if(!error)[weakSelf.drawerPages removeObjectForKey:[weakSelf drawerCacheKey:archived]];done(error);
  }];
 };
 drawer.closed=^{weakSelf.openDrawer=nil;};
 [self addChildViewController:drawer];drawer.view.frame=self.view.bounds;drawer.view.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;[self.view addSubview:drawer.view];[drawer didMoveToParentViewController:self];
 if(self.input.isFirstResponder)[self.input resignFirstResponder];
}
- (void)setRows:(NSArray *)rows {
 _rows=rows;
 if(![self.mode isEqual:@"chat"]){self.timelineUserRows=nil;return;}
 NSMutableArray *indexes=[NSMutableArray array];
 for(NSUInteger i=0;i<rows.count;i++)if([rows[i][@"kind"] isEqual:@"user"])[indexes addObject:@(i)];
 self.timelineUserRows=indexes;
}
- (NSInteger)currentUserIndex:(NSArray<NSNumber *> *)indexes {
 // Inspect the visible row once, outside UIKit's synchronous scroll callback.
 NSInteger row=[[self.table indexPathForRowAtPoint:CGPointMake(1,MAX(0,self.table.contentOffset.y)+1)] row];
 NSInteger result=0;
 for(NSInteger i=0;i<indexes.count&&indexes[i].integerValue<=row;i++)result=i;
 return result;
}
- (void)jump:(NSInteger)direction {
 NSArray *indexes=self.timelineUserRows;if(!indexes.count)return;
 NSInteger target=MAX(0,MIN((NSInteger)indexes.count-1,[self currentUserIndex:indexes]+direction));
 NSInteger row=[indexes[target] integerValue];
 if(row<self.rows.count)[self.table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:YES];
}
- (void)jumpUp {
 if([self hasEarlierTimelineRows]&&[self currentUserIndex:self.timelineUserRows]<=0){[self expandTimelineHistory];return;}
 [self jump:-1];
}
- (void)jumpDown {[self jump:1];}
- (void)returnToLatest {
 if(self.rows.count)[self.table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:self.rows.count-1 inSection:0] atScrollPosition:UITableViewScrollPositionBottom animated:YES];
}
- (BOOL)hasEarlierTimelineRows {
 return (self.showingStartupPreview?self.startupCachedItems:self.allTimelineRows).count>self.rows.count;
}
- (void)expandTimelineHistory {
 if(self.showingStartupPreview){[self expandCachedHistory];return;}
 if(![self hasEarlierTimelineRows]||!self.lastSnapshot)return;
 NSIndexPath *top=[[self.table.indexPathsForVisibleRows sortedArrayUsingSelector:@selector(compare:)] firstObject];
 self.timelineWindowLimit=MIN(self.allTimelineRows.count,self.rows.count+16);
 [self snapshot:self.lastSnapshot anchor:top prepared:@{@"raw":self.rawItems,@"rows":self.allTimelineRows}];
}
- (void)expandCachedHistory {
 if(!self.showingStartupPreview||self.startupCachedItems.count<=self.rows.count)return;
 NSUInteger added=MIN(12,self.startupCachedItems.count-self.rows.count),count=self.rows.count+added;
 NSIndexPath *top=[[self.table.indexPathsForVisibleRows sortedArrayUsingSelector:@selector(compare:)] firstObject];
 CGFloat offset=top?self.table.contentOffset.y-CGRectGetMinY([self.table rectForRowAtIndexPath:top]):0;
 self.rows=[self.startupCachedItems subarrayWithRange:NSMakeRange(self.startupCachedItems.count-count,count)];
 [self.table reloadData];[self.table layoutIfNeeded];
 if(top){NSIndexPath *newTop=[NSIndexPath indexPathForRow:top.row+added inSection:0];CGRect frame=[self.table rectForRowAtIndexPath:newTop];self.table.contentOffset=CGPointMake(0,MAX(0,CGRectGetMinY(frame)+offset));}
}
- (void)scrollViewDidScroll:(UIScrollView *)view {
 if(view!=self.table||![self.mode isEqual:@"chat"]||self.jumpUpdatePending)return;
 self.jumpUpdatePending=YES;
 dispatch_async(dispatch_get_main_queue(),^{
  // Keep the guard raised while querying visible rows: older UIKit can call
  // scrollViewDidScroll again as estimated row heights settle.
  if([self.mode isEqual:@"chat"]){
   NSArray *indexes=self.timelineUserRows;
   NSInteger current=indexes.count?[self currentUserIndex:indexes]+1:0;
   NSUInteger earlier=self.showingStartupPreview?0:self.timelineEarlierUserCount;
   NSUInteger total=self.showingStartupPreview?indexes.count:self.timelineTotalUserCount;
   self.jumpCount.text=[NSString stringWithFormat:@"%lu/%lu",(unsigned long)(earlier+current),(unsigned long)total];
   self.jumpUpButton.enabled=current>1||[self hasEarlierTimelineRows];
   self.jumpDownButton.enabled=current<indexes.count;
   self.jumpUpButton.alpha=self.jumpUpButton.enabled?1:.38;
   self.jumpDownButton.alpha=self.jumpDownButton.enabled?1:.38;
   self.latestButton.hidden=self.jumpPanel.hidden||!self.rows.count||self.table.contentSize.height-CGRectGetMaxY(self.table.bounds)<72;
  }
  self.jumpUpdatePending=NO;
 });
}
- (void)scrollViewDidEndDragging:(UIScrollView *)scroll willDecelerate:(BOOL)decelerate {
 if(!decelerate)[self browseCachedHistoryAfterGesture:scroll];
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scroll {
 [self browseCachedHistoryAfterGesture:scroll];
}
- (void)browseCachedHistoryAfterGesture:(UIScrollView *)scroll {
 if(scroll==self.table&&[self.mode isEqual:@"chat"]&&scroll.contentOffset.y<36)[self expandTimelineHistory];
}
- (NSURL *)draftURL {NSURL *folder=[[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];[NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:@{NSFileProtectionKey:NSFileProtectionComplete} error:nil];[folder setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];return [folder URLByAppendingPathComponent:@"native-drafts.plist"];}
- (void)saveExecutionPreferences {if(!self.thread[@"id"])return;self.executionPreferences[self.thread[@"id"]]=@{@"model":self.model?:@"",@"effort":self.effort?:@"",@"serviceTier":self.serviceTier?:@"",@"mode":self.executionMode?:@""};[NSUserDefaults.standardUserDefaults setObject:self.executionPreferences forKey:@"nativeExecutionPreferences"];}
- (void)persistDrafts {NSDictionary *state=@{@"text":self.drafts?:[NSDictionary dictionary],@"attachments":self.draftAttachments?:[NSDictionary dictionary]};NSData *data=[NSPropertyListSerialization dataWithPropertyList:state format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];[data writeToURL:[self draftURL] options:NSDataWritingAtomic|NSDataWritingFileProtectionComplete error:nil];}
- (void)saveDraft {if(self.thread[@"id"]){self.drafts[self.thread[@"id"]]=self.input.text?:@"";self.draftAttachments[self.thread[@"id"]]=[self.attachments copy];}[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(persistDrafts) object:nil];[self performSelector:@selector(persistDrafts) withObject:nil afterDelay:.4];}

static dispatch_queue_t LCStartupCacheQueue(void) {
 static dispatch_queue_t queue;static dispatch_once_t once;
 dispatch_once(&once,^{queue=dispatch_queue_create("local.one.LegacyCodex.startup-preview",DISPATCH_QUEUE_SERIAL);});
 return queue;
}
- (NSURL *)startupCacheURL {
 NSURL *folder=[[NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask] firstObject];
 return [folder URLByAppendingPathComponent:@"active-chats-v2.plist"];
}
- (void)discardStartupRows {
 if(!self.showingStartupPreview)return;
 self.startupSnapshotRevision++;self.showingStartupPreview=NO;self.startupCachedItems=nil;self.snapshotAfterScroll=nil;self.table.alwaysBounceVertical=NO;self.table.estimatedRowHeight=100;self.table.userInteractionEnabled=YES;
 self.rawItems=@[];self.rows=@[];[self.table reloadData];
 self.thread=@{@"id":S(self.thread[@"id"])};self.title=@"会话";
 [self.view setNeedsLayout];
}
static BOOL LCConversationCacheHasSession(NSURL *url) {
 return [NSHTTPCookieStorage.sharedHTTPCookieStorage cookiesForURL:url].count>0;
}
static NSData *LCConversationCacheData(NSString *server,NSMutableArray *entries,NSUInteger mib) {
 NSUInteger maxEntries=MIN(64,mib*4),limit=mib*1024*1024;
 while(entries.count>maxEntries)[entries removeLastObject];
 while(entries.count){
  NSData *bytes=[NSPropertyListSerialization dataWithPropertyList:@{@"server":server?:@"",@"entries":entries} format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
  if(bytes.length&&bytes.length<=limit)return bytes;
  [entries removeLastObject];
 }
 return [NSPropertyListSerialization dataWithPropertyList:@{@"server":server?:@"",@"entries":@[]} format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
}
- (NSUInteger)conversationCacheLimit {
 NSInteger mib=[NSUserDefaults.standardUserDefaults integerForKey:@"nativeCacheLimitMiB"];
 return (NSUInteger)(mib>=1&&mib<=32?mib:4);
}
- (void)setConversationCacheLimit:(NSUInteger)mib done:(void(^)(NSError *))done {
 [NSUserDefaults.standardUserDefaults setInteger:mib forKey:@"nativeCacheLimitMiB"];
 NSURL *file=[self startupCacheURL];
 dispatch_async(LCStartupCacheQueue(),^{
  NSDictionary *stored=[NSDictionary dictionaryWithContentsOfURL:file];
  NSMutableArray *entries=[stored[@"entries"] mutableCopy];
  NSError *error=nil;
  if(entries.count){
   NSData *bytes=LCConversationCacheData(stored[@"server"],entries,mib);
   [bytes writeToURL:file options:NSDataWritingAtomic|NSDataWritingFileProtectionComplete error:&error];
  }
  dispatch_async(dispatch_get_main_queue(),^{done(error);});
 });
}
- (void)conversationCacheSize:(void(^)(NSUInteger))done {
 NSURL *file=[self startupCacheURL];
 dispatch_async(LCStartupCacheQueue(),^{
  NSUInteger size=[[[NSFileManager.defaultManager attributesOfItemAtPath:file.path error:nil] objectForKey:NSFileSize] unsignedIntegerValue];
  dispatch_async(dispatch_get_main_queue(),^{done(size);});
 });
}
- (void)clearConversationCache:(void(^)(NSError *))done {
 self.cacheRevision++;self.cachedThreadIndex=nil;
 NSURL *file=[self startupCacheURL],*legacy=[file.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"recent-chat-v1.plist"];
 dispatch_async(LCStartupCacheQueue(),^{
  NSError *failure=nil;
  for(NSURL *url in @[file,legacy]){
   NSError *error=nil;
   if(![NSFileManager.defaultManager removeItemAtURL:url error:&error]&&!(error.code==NSFileNoSuchFileError||error.code==NSFileReadNoSuchFileError))failure=error;
  }
  if(done)dispatch_async(dispatch_get_main_queue(),^{done(failure);});
 });
 [self discardStartupRows];
}
- (void)clearStartupPreview {[self clearConversationCache:nil];}
- (BOOL)timelineGestureActive {
 return self.table.tracking||self.table.dragging||self.table.decelerating;
}
- (void)applySnapshotAfterScroll {
 self.snapshotScrollRetry=NO;
 NSDictionary *data=self.snapshotAfterScroll;
 if(!data)return;
 self.snapshotAfterScroll=nil;
 if([self.mode isEqual:@"chat"]&&[data[@"snapshot"][@"thread"][@"id"] isEqual:self.thread[@"id"]])[self applyPreparedSnapshot:data];
}
- (void)acceptThreadSnapshot:(NSDictionary *)data {
 NSDictionary *thread=data[@"thread"];
 if(![thread isKindOfClass:NSDictionary.class]||!S(thread[@"id"]).length||![data[@"items"] isKindOfClass:NSArray.class])return;
 if(self.showingStartupPreview){
  NSUInteger revision=++self.startupSnapshotRevision;
  self.snapshotAfterScroll=nil;
  NSDictionary *pages=[self.processPages copy];NSSet *expanded=[self.expandedProcesses copy];NSString *identifier=thread[@"id"];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
   NSArray *raw=LCTimelineItemsWithDeferredProcess(data[@"items"],pages,identifier);
   NSArray *rows=LCSegmentItems(raw,expanded);
   dispatch_async(dispatch_get_main_queue(),^{
    if(revision!=self.startupSnapshotRevision||self.cacheAuthBlocked||![self.mode isEqual:@"chat"]||![self.thread[@"id"] isEqual:identifier])return;
    [self applyPreparedSnapshot:@{@"snapshot":data,@"raw":raw,@"rows":rows}];
   });
  });
 }else [self applyPreparedSnapshot:@{@"snapshot":data}];
}
- (void)applyPreparedSnapshot:(NSDictionary *)prepared {
 NSDictionary *data=prepared[@"snapshot"],*thread=data[@"thread"];
 if(self.showingStartupPreview&&[self timelineGestureActive]){
  self.snapshotAfterScroll=prepared;
  if(!self.snapshotScrollRetry){
   self.snapshotScrollRetry=YES;
   dispatch_after(dispatch_time(DISPATCH_TIME_NOW,100*NSEC_PER_MSEC),dispatch_get_main_queue(),^{[self applySnapshotAfterScroll];});
  }
  return;
 }
 self.snapshotAfterScroll=nil;
 self.mergingStartupPreview=self.showingStartupPreview;
 self.showingStartupPreview=NO;self.startupCachedItems=nil;self.table.alwaysBounceVertical=NO;self.table.estimatedRowHeight=100;
 if(S(thread[@"title"]).length)self.title=thread[@"title"];
 BOOL cold=self.mergingStartupPreview||!self.lastSnapshot;
 NSTimeInterval renderStart=NSProcessInfo.processInfo.systemUptime;
 if(cold)atomic_store_explicit(&LCLaunchPhase,LCLaunchLiveLayout,memory_order_relaxed);
 [self snapshot:data anchor:nil prepared:prepared];self.mergingStartupPreview=NO;
 if(cold){
  atomic_store_explicit(&LCLaunchPhase,LCLaunchWaiting,memory_order_relaxed);
  NSLog(@"NativeStartup: applied first snapshot in %.0f ms, mounted rows=%lu",(NSProcessInfo.processInfo.systemUptime-renderStart)*1000,(unsigned long)self.rows.count);
 }
 [self deliverSendAfterSync];
 if(self.pauseCacheWrites||self.cacheAuthBlocked)return;
 NSURL *file=[self startupCacheURL];NSString *server=[self url:@"/"].absoluteString;
 NSArray *items=data[@"items"];NSUInteger mib=[self conversationCacheLimit];NSURL *authURL=[self url:@"/api/threads"];
 dispatch_async(LCStartupCacheQueue(),^{
  if(!LCConversationCacheHasSession(authURL))return;
  NSMutableArray *recent=[NSMutableArray array];NSUInteger textBudget=180000;
  for(NSDictionary *item in items.reverseObjectEnumerator){
   if(recent.count>=80||textBudget<1000)break;
   if(![item isKindOfClass:NSDictionary.class])continue;
   NSString *kind=S(item[@"kind"]),*text=S(item[@"text"]);
   if(!text.length||(![kind isEqual:@"user"]&&!([kind isEqual:@"agent"]&&[@[@"final",@"final_answer"] containsObject:S(item[@"status"])])))continue;
   NSUInteger limit=MIN(18000,textBudget-1);
   if(text.length>limit)text=[[text substringToIndex:[text rangeOfComposedCharacterSequenceAtIndex:limit].location] stringByAppendingString:@"…"];
   textBudget-=text.length;
   [recent addObject:@{@"id":S(item[@"id"]),@"kind":kind,@"text":text,@"status":S(item[@"status"]),@"createdAt":S(item[@"createdAt"])}];
  }
  NSDictionary *metadata=@{@"id":S(thread[@"id"]),@"title":S(thread[@"title"]),@"cwd":S(thread[@"cwd"]),@"profile":S(thread[@"profile"]),@"status":@"idle"};
  NSDictionary *stored=[NSDictionary dictionaryWithContentsOfURL:file];
  NSMutableArray *entries=[NSMutableArray arrayWithObject:@{@"thread":metadata,@"items":recent.reverseObjectEnumerator.allObjects}];
  if([stored[@"server"] isEqual:server])for(NSDictionary *old in stored[@"entries"]){
   if(entries.count>=MIN(64,mib*4))break;
   if(![old[@"thread"][@"id"] isEqual:metadata[@"id"]])[entries addObject:old];
  }
  NSData *bytes=LCConversationCacheData(server,entries,mib);
  [bytes writeToURL:file options:NSDataWritingAtomic|NSDataWritingFileProtectionComplete error:nil];
  [NSFileManager.defaultManager removeItemAtURL:[file.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"recent-chat-v1.plist"] error:nil];
 });
}
- (void)restoreStartupPreview:(NSString *)identifier {
 if(self.cacheAuthBlocked)return;
 NSURL *authURL=[self url:@"/api/threads"];
 NSURL *file=[self startupCacheURL];NSString *server=[self url:@"/"].absoluteString;NSUInteger revision=self.cacheRevision;NSTimeInterval readStart=NSProcessInfo.processInfo.systemUptime;BOOL cold=self.resumingThread;
 dispatch_async(LCStartupCacheQueue(),^{
  NSTimeInterval diskStart=NSProcessInfo.processInfo.systemUptime;
  if(!LCConversationCacheHasSession(authURL))return;
  NSDictionary *stored=[NSDictionary dictionaryWithContentsOfURL:file];
  NSTimeInterval diskEnd=NSProcessInfo.processInfo.systemUptime;
  if(![stored[@"server"] isEqual:server])return;
  NSMutableArray *threads=[NSMutableArray array];NSDictionary *selected=nil;
  for(NSDictionary *entry in stored[@"entries"]){
   NSDictionary *thread=entry[@"thread"];if(!thread)continue;
   [threads addObject:thread];
   if([thread[@"id"] isEqual:identifier])selected=entry;
  }
  dispatch_async(dispatch_get_main_queue(),^{
   if(revision!=self.cacheRevision||self.cacheAuthBlocked||![server isEqual:[self url:@"/"].absoluteString])return;
   self.cachedThreadIndex=threads;
   NSArray *items=selected[@"items"];NSDictionary *thread=selected[@"thread"];
   if(!items.count||self.lastSnapshot||![self.mode isEqual:@"chat"]||![self.thread[@"id"] isEqual:identifier]||[self.presentedViewController isKindOfClass:LCLogin.class])return;
   atomic_store_explicit(&LCLaunchPhase,LCLaunchCachedLayout,memory_order_relaxed);
   NSTimeInterval renderStart=NSProcessInfo.processInfo.systemUptime;
   self.showingStartupPreview=YES;self.thread=thread;self.title=S(thread[@"title"]);self.startupCachedItems=items;self.rawItems=items;
   NSUInteger visible=MIN(4,items.count);
   self.rows=[items subarrayWithRange:NSMakeRange(items.count-visible,visible)];
   self.status.text=@"正在同步…";self.table.userInteractionEnabled=YES;self.table.alwaysBounceVertical=YES;self.table.estimatedRowHeight=0;
   self.preserveTimelinePosition=YES;
   [self.table reloadData];[self.view setNeedsLayout];[self.view layoutIfNeeded];
   if([self.table numberOfRowsInSection:0]==visible)[self.table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:visible-1 inSection:0] atScrollPosition:UITableViewScrollPositionBottom animated:NO];
   atomic_store_explicit(&LCLaunchPhase,LCLaunchWaiting,memory_order_relaxed);
   if(cold){
    NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
    [NSUserDefaults.standardUserDefaults setObject:@{@"diskMs":@((diskEnd-diskStart)*1000),@"renderMs":@((now-renderStart)*1000),@"readMs":@((now-readStart)*1000),@"launchMs":@((now-self.startupViewStarted)*1000)} forKey:@"nativeCacheLoadTiming"];
   }
  });
 });
}
- (void)resumeLastThread {
 NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
 NSString *identifier=[defaults stringForKey:@"nativeLastThread"],*savedServer=[defaults stringForKey:@"nativeLastThreadServer"];
 NSString *server=[defaults stringForKey:@"serverURL"];
 BOOL sameServer=savedServer.length && [savedServer isEqual:server];
 if(!identifier.length||!sameServer){
  NSURL *authURL=[self url:@"/api/threads"];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
   BOOL hasSession=LCConversationCacheHasSession(authURL);
   dispatch_async(dispatch_get_main_queue(),^{
    if(hasSession){[self restoreStartupPreview:nil];[self threads];}else [self login];
   });
  });
  return;
 }
 self.restoredSelection=YES;self.resumingThread=YES;
 [self prepareThread:@{@"id":identifier}];
 self.timelineWindowLimit=20;
 [self restoreStartupPreview:identifier];
 [self connect];
 // Give the socket a short head start to return the server's cached snapshot.
 // A slow handshake or unavailable snapshot must not block an HTTP read.
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,650*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
  if(self.resumingThread&&[self.mode isEqual:@"chat"]&&[self.thread[@"id"] isEqual:identifier])[self readThreadDetail:identifier];
 });
}
- (void)threads {
 [self discardStartupRows];self.sendAfterSync=nil;[self saveDraft];[self.drawerPages removeAllObjects];self.resumingThread=NO;self.detailReadTicket++;self.detailInFlight=nil;self.generation++;self.pendingText=nil;self.awaitingAcknowledgement=NO;self.thread=nil;self.mode=@"threads";self.title=self.archived?@"已归档":@"Retro";[self.view endEditing:YES];[self.view setNeedsLayout];NSInteger generation=self.generation;
 [self request:@"GET" path:[NSString stringWithFormat:@"/api/threads?page=true&archived=%@&search=%@",self.archived?@"true":@"false",E(self.searchTerm?:@"")] body:nil done:^(id data,NSError *e){if(generation!=self.generation)return;if(e){self.status.text=e.localizedDescription;return;}if(!self.searchTerm.length&&data)self.drawerPages[[self drawerCacheKey:self.archived]]=@{@"page":data,@"readAt":@(NSDate.date.timeIntervalSince1970)};
 self.nextCursor=[data isKindOfClass:NSDictionary.class]?S(data[@"nextCursor"]):@"";self.rows=[data isKindOfClass:NSArray.class]?data:data[@"threads"];[self.table reloadData];[self connect];if(!self.restoredSelection){self.restoredSelection=YES;NSString *selected=[NSUserDefaults.standardUserDefaults stringForKey:@"nativeLastThread"];for(NSDictionary *thread in self.rows)if([thread[@"id"] isEqual:selected]){[self open:thread];break;}}}];
}
- (BOOL)prepareThread:(NSDictionary *)thread {
 NSString *identifier=S(thread[@"id"]);if(!identifier.length)return NO;
 BOOL changing=![identifier isEqual:self.thread[@"id"]]||![self.mode isEqual:@"chat"];
 if(changing){
  [self discardStartupRows];self.sendAfterSync=nil;if(self.thread)self.resumingThread=NO;
  self.detailReadTicket++;self.detailInFlight=nil;
  [self.expandedProcesses removeAllObjects];[self.expandedDetails removeAllObjects];[self saveExecutionPreferences];
  NSDictionary *preference=self.executionPreferences[identifier];
  self.model=preference?S(preference[@"model"]):[thread[@"profile"] isEqual:@"official"]?@"":[NSUserDefaults.standardUserDefaults stringForKey:@"nativeDefaultModel"]?:@"";
  self.effort=S(preference[@"effort"]);self.serviceTier=S(preference[@"serviceTier"]);self.executionMode=S(preference[@"mode"]);
  [self.imageFailures removeAllObjects];[self saveDraft];self.input.text=self.drafts[identifier]?:@"";
  self.attachments=[self.draftAttachments[identifier] mutableCopy]?:[NSMutableArray array];
  self.awaitingAcknowledgement=NO;self.pendingText=nil;self.editingItemID=nil;self.goalState=nil;self.lastSnapshot=nil;
  self.allTimelineRows=nil;self.timelineWindowLimit=0;self.timelineEarlierUserCount=0;self.timelineTotalUserCount=0;
  self.rows=@[];[self.table reloadData];self.table.contentOffset=CGPointZero;
 }
 self.mode=@"chat";self.thread=thread;self.title=S(thread[@"title"]).length?thread[@"title"]:@"会话";
 if(changing)self.status.text=@"正在读取会话…";
 [self.view setNeedsLayout];
 return changing;
}
- (void)open:(NSDictionary *)thread {
 NSString *identifier=S(thread[@"id"]);if(!identifier.length)return;
 BOOL changing=[self prepareThread:thread];
 [self readThreadDetail:identifier];
 if(changing){[self restoreStartupPreview:identifier];[self readGoal];}
}
- (void)readThreadDetail:(NSString *)identifier {
 if([identifier isEqual:self.detailInFlight])return;
 self.detailInFlight=identifier;NSUInteger ticket=++self.detailReadTicket;
 self.lastHTTPRead=NSDate.date.timeIntervalSince1970;
 [self request:@"GET" path:[@"/api/threads/" stringByAppendingString:E(identifier)] body:nil done:^(id data,NSError *error){
  if(ticket!=self.detailReadTicket)return;
  self.detailInFlight=nil;self.lastHTTPRead=NSDate.date.timeIntervalSince1970;
  if(![self.mode isEqual:@"chat"]||![identifier isEqual:self.thread[@"id"]])return;
  BOOL resumed=self.resumingThread;self.resumingThread=NO;
  if(error){
   if((resumed||self.showingStartupPreview)&&(error.code==404||error.code==410)){
    [self clearStartupPreview];[NSUserDefaults.standardUserDefaults removeObjectForKey:@"nativeLastThread"];[self threads];return;
   }
   self.status.text=error.localizedDescription;[self.view setNeedsLayout];

   return;
  }
  if(resumed&&[data[@"thread"][@"profile"] isEqual:@"official"]&&!self.executionPreferences[identifier])self.model=@"";
  [self acceptThreadSnapshot:data];
  self.title=S(self.thread[@"title"]).length?self.thread[@"title"]:@"会话";
  NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
  [defaults setObject:identifier forKey:@"nativeLastThread"];
  [defaults setObject:[defaults stringForKey:@"serverURL"] forKey:@"nativeLastThreadServer"];
  if(resumed)[self readGoal];
 }];
}
- (void)snapshot:(NSDictionary *)value {
 [self snapshot:value anchor:nil];
}
- (void)snapshot:(NSDictionary *)value anchor:(NSIndexPath *)anchor {
 [self snapshot:value anchor:anchor prepared:nil];
}
- (void)snapshot:(NSDictionary *)value anchor:(NSIndexPath *)anchor prepared:(NSDictionary *)prepared {
 if(self.awaitingAcknowledgement&&LCNewUserAcknowledges(value[@"items"],self.pendingItemIDs,self.pendingText)){if([[self.input.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] isEqual:self.pendingText])self.input.text=@"";self.pendingText=nil;self.editingItemID=nil;self.awaitingAcknowledgement=NO;self.pendingItemIDs=nil;[self.attachments removeAllObjects];[self saveDraft];[self.view setNeedsLayout];}
 BOOL firstSnapshot=!self.lastSnapshot;
 BOOL bottom=(!self.mergingStartupPreview&&firstSnapshot)||self.table.contentSize.height-self.table.contentOffset.y-self.table.bounds.size.height<45;
 if(self.mergingStartupPreview&&!bottom&&!anchor)anchor=[[self.table.indexPathsForVisibleRows sortedArrayUsingSelector:@selector(compare:)] firstObject];
 NSDictionary *oldThread=self.thread;
 self.thread=value[@"thread"];
 self.lastSnapshot = value;
 if (self.contextPanel) self.contextPanel.snapshot = value;
 self.rawItems = prepared[@"raw"] ?: LCTimelineItemsWithDeferredProcess(value[@"items"], self.processPages, self.thread[@"id"]);
 self.allTimelineRows=prepared[@"rows"] ?: LCSegmentItems(self.rawItems,self.expandedProcesses);
 NSArray *all=self.allTimelineRows;
 NSUInteger start=self.timelineWindowLimit&&all.count>self.timelineWindowLimit?all.count-self.timelineWindowLimit:0;
 if(self.mergingStartupPreview&&anchor&&anchor.row<self.rows.count){
  NSString *anchorID=S(self.rows[anchor.row][@"id"]);
  if(anchorID.length){
   NSUInteger row=[all indexOfObjectPassingTest:^BOOL(NSDictionary *item,NSUInteger idx,BOOL *stop){return [item[@"id"] isEqual:anchorID];}];
   if(row!=NSNotFound&&row<start){start=row;self.timelineWindowLimit=all.count-start;}
  }
 }
 // Keep a process section contiguous even when the first visible window bisects it.
 if(start&&self.rows.count&&!self.mergingStartupPreview){
  NSString *firstID=S(self.rows.firstObject[@"id"]);
  if(firstID.length){
   NSUInteger first=[all indexOfObjectPassingTest:^BOOL(NSDictionary *item,NSUInteger idx,BOOL *stop){return [item[@"id"] isEqual:firstID];}];
   if(first!=NSNotFound)start=MIN(start,first);
  }
 }
 while(start&&(all[start][@"nativeProcessGroup"]||all[start][@"nativeProcessFooter"]))start--;
 self.timelineEarlierUserCount=0;self.timelineTotalUserCount=0;
 for(NSUInteger i=0;i<all.count;i++)if([all[i][@"kind"] isEqual:@"user"]){self.timelineTotalUserCount++;if(i<start)self.timelineEarlierUserCount++;}
 NSArray *a=start?[all subarrayWithRange:NSMakeRange(start,all.count-start)]:all;
 self.approvalBanner.request = [value[@"pendingRequests"] firstObject];
 self.approvalBanner.dark = self.dark;
 [self.approvalBanner render];

 if (self.mergingStartupPreview||![self.rows isEqual:a]) {
  CGRect oldAnchor=anchor?[self.table rectForRowAtIndexPath:anchor]:CGRectZero;
  CGFloat screenY=CGRectGetMinY(oldAnchor)-self.table.contentOffset.y;
  BOOL wasVisible=anchor&&CGRectIntersectsRect(oldAnchor,self.table.bounds);
  NSArray *old=self.rows;
  NSString *anchorID=anchor.row<old.count?S(old[anchor.row][@"id"]):@"";
  if(anchor&&old.count&&a.count&&!self.mergingStartupPreview&&old.count+a.count<180){
   NSUInteger prefix=0,suffix=0,limit=MIN(old.count,a.count);
   while(prefix<limit&&[old[prefix] isEqual:a[prefix]])prefix++;
   while(suffix<limit-prefix&&[old[old.count-1-suffix] isEqual:a[a.count-1-suffix]])suffix++;
   NSMutableArray *remove=[NSMutableArray array],*insert=[NSMutableArray array];
   for(NSUInteger i=prefix;i<old.count-suffix;i++)[remove addObject:[NSIndexPath indexPathForRow:i inSection:0]];
   for(NSUInteger i=prefix;i<a.count-suffix;i++)[insert addObject:[NSIndexPath indexPathForRow:i inSection:0]];
   [UIView performWithoutAnimation:^{
    [self.table beginUpdates];
    self.rows=a;
    [self.table deleteRowsAtIndexPaths:remove withRowAnimation:UITableViewRowAnimationNone];
    [self.table insertRowsAtIndexPaths:insert withRowAnimation:UITableViewRowAnimationNone];
    [self.table endUpdates];
   }];
  }else{
   self.rows=a;
   [self.table reloadData];
  }
  if(anchor&&a.count){
   self.preserveTimelinePosition=YES;[self.table layoutIfNeeded];
   NSUInteger row=anchorID.length?[a indexOfObjectPassingTest:^BOOL(NSDictionary *item,NSUInteger index,BOOL *stop){return [item[@"id"] isEqual:anchorID];}]:NSNotFound;
   if(row!=NSNotFound){
    NSIndexPath *path=[NSIndexPath indexPathForRow:row inSection:0];
    if(wasVisible){
     CGFloat y=CGRectGetMinY([self.table rectForRowAtIndexPath:path])-screenY;
     self.table.contentOffset=CGPointMake(0,MAX(0,MIN(y,self.table.contentSize.height-self.table.bounds.size.height)));
    }else if(![self.table.indexPathsForVisibleRows containsObject:path]){
     [self.table scrollToRowAtIndexPath:path atScrollPosition:UITableViewScrollPositionTop animated:NO];
    }
   }
  } else if (bottom && a.count) {
   if(firstSnapshot){[self.view setNeedsLayout];[self.view layoutIfNeeded];}
   [self.table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:a.count-1 inSection:0] atScrollPosition:UITableViewScrollPositionBottom animated:NO];
  }
 }
 if([self.rows isEqual:a]&&(![oldThread[@"status"] isEqual:self.thread[@"status"]]||[oldThread[@"canRetry"] boolValue]!=[self.thread[@"canRetry"] boolValue])){
  for(NSIndexPath *index in self.table.indexPathsForVisibleRows)if(index.row<self.rows.count){
   UIButton *edit=[[self.table cellForRowAtIndexPath:index].contentView viewWithTag:108];
   edit.hidden=![self canEditMessage:self.rows[index.row]];
  }
 }
 NSString *status = S(self.thread[@"status"]);
 self.status.text = @{@"idle":@"● 待命", @"running":@"● 运行中", @"waiting_approval":@"● 待审批",
                      @"waiting_input":@"● 待输入", @"failed":@"● 失败"}[status] ?: status;
 [self.view setNeedsLayout];
}
- (void)deliverSendAfterSync {
 if(!self.sendAfterSync||!self.lastSnapshot||self.socket.readyState!=SR_OPEN||self.uploadsInFlight)return;
 NSDictionary *pending=self.sendAfterSync;self.sendAfterSync=nil;
 if(![self.mode isEqual:@"chat"]||![pending[@"thread"] isEqual:self.thread[@"id"]]||![pending[@"draft"] isEqual:self.input.text?:@""]||![pending[@"attachments"] isEqual:self.attachments?:@[]]){[self.view setNeedsLayout];return;}
 self.sendingAfterSync=YES;[self send];self.sendingAfterSync=NO;
}
- (void)send {NSString *text=[self.input.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(self.sendAfterSync&&!self.sendingAfterSync){self.sendAfterSync=nil;self.status.text=@"正在同步…";[self.view setNeedsLayout];return;}
 if((!text.length&&!self.attachments.count)||!self.thread)return;
 if(!self.lastSnapshot){
  if(self.cacheAuthBlocked||self.uploadsInFlight)return;
  self.sendAfterSync=@{@"thread":self.thread[@"id"],@"draft":self.input.text?:@"",@"attachments":[self.attachments copy]?:@[]};
  [self saveDraft];[self.view setNeedsLayout];[self connect];return;
 }if(self.uploadsInFlight){[self alert:@"附件仍在上传，请稍候"];return;}if(self.socket.readyState!=SR_OPEN){[self connect];[self alert:@"连接恢复后请重试，输入内容已保留"];return;}BOOL active=[@[@"running",@"waiting_approval",@"waiting_input"] containsObject:self.thread[@"status"]?:@""];NSString *actionType=self.editingItemID?@"retry_last_turn":active?(!self.sendingAfterSync&&[self.thread[@"status"] isEqual:@"running"]&&![self.thread[@"activitySource"] isEqual:@"external"]?@"steer_turn":@"queue_turn"):@"start_turn";if([actionType isEqual:@"steer_turn"]&&!S(self.thread[@"activeTurnId"]).length){[self alert:@"当前任务尚未报告 Turn ID，请稍后重试"];return;}NSMutableDictionary *d=[@{@"type":actionType,@"threadId":self.thread[@"id"],@"text":text} mutableCopy];if(self.awaitingAcknowledgement){[self alert:@"正在等待服务器确认上一条消息，输入内容已保留"];return;}if(S(self.thread[@"activeTurnId"]).length)d[@"turnId"]=self.thread[@"activeTurnId"];if(self.model.length)d[@"model"]=self.model;if(self.effort.length)d[@"effort"]=self.effort;if(self.serviceTier.length)d[@"serviceTier"]=self.serviceTier;if(self.executionMode.length)d[@"mode"]=self.executionMode;if(self.attachments.count)d[@"attachments"]=[self.attachments copy];self.pendingText=text;NSMutableSet *ids=[NSMutableSet set];for(NSDictionary *item in self.rawItems)if(item[@"id"])[ids addObject:item[@"id"]];self.pendingItemIDs=ids;self.awaitingAcknowledgement=YES;[self action:d];}
- (void)stopTurn {[self action:@{@"type":@"interrupt_turn",@"threadId":self.thread[@"id"],@"turnId":self.thread[@"activeTurnId"]?:@""}];}
- (void)attachmentMenu {NSMutableArray *entries=[NSMutableArray array];for(NSDictionary *file in self.attachments){__weak typeof(self) weak=self;[entries addObject:@{@"title":[@"移除 " stringByAppendingString:S(file[@"name"])],@"action":^{[weak.attachments removeObject:file];[weak saveDraft];[weak.view setNeedsLayout];}}];}if(!entries.count)[self attach];else [self showMenu:entries];}
- (void)renderProcessForItem:(NSDictionary *)item {
 if(![self.mode isEqual:@"chat"])return;
 NSString *identifier=[@"process-" stringByAppendingString:S(item[@"nativeProcessGroup"])];
 NSUInteger row=[self.rows indexOfObjectPassingTest:^BOOL(NSDictionary *candidate, NSUInteger i, BOOL *stop){
  return [candidate[@"id"] isEqual:identifier];
 }];
 NSIndexPath *index=row!=NSNotFound?[NSIndexPath indexPathForRow:row inSection:0]:nil;
 if(!index||![self.table.indexPathsForVisibleRows containsObject:index])
  index=[[self.table.indexPathsForVisibleRows sortedArrayUsingSelector:@selector(compare:)] firstObject];
 [self snapshot:self.lastSnapshot anchor:index];
}

- (void)loadProcess:(NSDictionary *)item {
 NSString *threadID=S(self.thread[@"id"]),*turnID=S(item[@"turnId"]);
 if(!threadID.length||!turnID.length)return;
 NSString *key=[NSString stringWithFormat:@"%@/%@",threadID,turnID];
 NSDictionary *cached=self.processPages[key];
 if([self.processLoading containsObject:key]||cached[@"nextCursor"]==NSNull.null||[item[@"nativeProcessState"] isEqual:@"loading"])return;
 NSString *cursor=S(cached[@"nextCursor"]);
 if(!cached[@"items"])cursor=S(item[@"deferredProcessCursor"]);
 NSMutableDictionary *pending=[cached mutableCopy]?:[NSMutableDictionary dictionary];
 pending[@"state"]=@"loading"; self.processPages[key]=pending;
 [self.processLoading addObject:key];
 [self renderProcessForItem:item];
 [self request:@"GET" path:LCProcessPath(threadID,turnID,cursor) body:nil done:^(id data,NSError *error){
  [self.processLoading removeObject:key];
  NSArray *items=[data isKindOfClass:NSDictionary.class]&&[data[@"items"] isKindOfClass:NSArray.class]?data[@"items"]:nil;
  if(error||!items){
   NSMutableDictionary *failed=[cached mutableCopy]?:[NSMutableDictionary dictionary];
   failed[@"state"]=@"failed"; self.processPages[key]=failed;
  }else{
   NSString *next=S(data[@"nextCursor"]);
   self.processPages[key]=@{@"items":[items arrayByAddingObjectsFromArray:cached[@"items"]?:@[]],
                            @"nextCursor":next.length&&![next isEqual:cursor]?next:NSNull.null};
  }
  if([threadID isEqual:self.thread[@"id"]])[self renderProcessForItem:item];
 }];
}
- (void)messageHold:(UILongPressGestureRecognizer *)gesture {if(gesture.state!=UIGestureRecognizerStateBegan||![self.mode isEqual:@"chat"])return;NSIndexPath *index=[self.table indexPathForRowAtPoint:[gesture locationInView:self.table]];if(!index||index.row>=self.rows.count)return;[self messageMenu:self.rows[index.row]];}
- (BOOL)canEditMessage:(NSDictionary *)item {
 if(![item[@"kind"] isEqual:@"user"]||![self.thread[@"canRetry"] boolValue]||[@[@"running",@"waiting_approval",@"waiting_input"] containsObject:self.thread[@"status"]?:@""])return NO;
 for(NSDictionary *row in self.rawItems.reverseObjectEnumerator)if([row[@"kind"] isEqual:@"user"])return [item[@"id"] isEqual:row[@"id"]];
 return NO;
}
- (void)beginEditingMessage:(NSDictionary *)item {
 if(![self canEditMessage:item])return;
 self.editingItemID=item[@"id"];self.input.text=S(item[@"text"]);[self.attachments removeAllObjects];[self.input becomeFirstResponder];[self.view setNeedsLayout];
}
- (void)editMessageButton:(UIButton *)button {
 NSIndexPath *index=[self.table indexPathForRowAtPoint:[button convertPoint:CGPointMake(1,1) toView:self.table]];
 if(index&&index.row<self.rows.count)[self beginEditingMessage:self.rows[index.row]];
}
- (void)messageMenu:(NSDictionary *)item {NSMutableArray *entries=[NSMutableArray array];__weak typeof(self) weak=self;if(S(item[@"text"]).length)[entries addObject:@{@"title":@"复制消息",@"action":^{UIPasteboard.generalPasteboard.string=item[@"text"];}}];if(S(item[@"turnId"]).length)[entries addObject:@{@"title":@"从这里创建分支",@"icon":@"branch",@"action":^{[weak branchAt:item];}}];if([self canEditMessage:item])[entries addObject:@{@"title":@"编辑最近消息",@"icon":@"edit",@"action":^{[weak beginEditingMessage:item];}}];if(entries.count)[self showMenu:entries];}
- (NSString *)branchUnavailableReason {
 if([@[@"running",@"waiting_approval",@"waiting_input"] containsObject:self.thread[@"status"]?:@""]||[self.lastSnapshot[@"compaction"] isEqual:@"running"]||[self.thread[@"archived"] boolValue])
  return @"请先结束当前任务、完成压缩并恢复归档线程，再创建分支";
 return nil;
}
- (void)branchAt:(NSDictionary *)item {
 NSString *reason=[self branchUnavailableReason];
 if(reason){[self alert:reason];return;}
 if(!S(item[@"turnId"]).length||self.presentedViewController)return;
 [self presentBranchAt:item];
}
- (void)presentBranchAt:(NSDictionary *)item {
 NSString *threadID=S(self.thread[@"id"]),*turnID=S(item[@"turnId"]),*prompt=@"";
 for(NSDictionary *candidate in self.rawItems)if([candidate[@"kind"] isEqual:@"user"]&&[candidate[@"turnId"] isEqual:turnID]){prompt=S(candidate[@"text"]);break;}
 [self.view endEditing:YES];
 LCBranchSheet *sheet=[LCBranchSheet new];sheet.dark=self.dark;sheet.keepTurn=![item[@"kind"] isEqual:@"user"];
 NSString *quote=S(item[@"text"]);if(!quote.length)quote=prompt;
 sheet.excerpt=quote.length>350?[quote substringToIndex:NSMaxRange([quote rangeOfComposedCharacterSequenceAtIndex:349])]:quote;
 sheet.modalPresentationStyle=UIModalPresentationOverFullScreen;
 sheet.modalTransitionStyle=UIModalTransitionStyleCrossDissolve;
 __weak typeof(self) weak=self;__weak LCBranchSheet *weakSheet=sheet;
 sheet.submit=^(BOOL keepTurn,void(^done)(NSString *)){
  LCViewController *owner=weak;if(!owner)return;
  NSString *reason=[owner branchUnavailableReason];
  if(reason||![threadID isEqual:owner.thread[@"id"]]){done(reason?:@"当前线程已切换，请重新打开分支面板");return;}
  [owner request:@"GET" path:[owner threadPath:@"queue"] body:nil done:^(id queue,NSError *error){
   if(error){done(error.localizedDescription);return;}
   if([queue count]){done(@"请先处理排队指令，再创建分支");return;}
   NSString *reason=[owner branchUnavailableReason];
   if(reason||![threadID isEqual:owner.thread[@"id"]]){done(reason?:@"当前线程已切换，请重新打开分支面板");return;}
   [owner request:@"POST" path:[owner threadPath:@"fork"] body:@{(keepTurn?@"lastTurnId":@"beforeTurnId"):turnID} done:^(id data,NSError *error){
    if(error){done(error.localizedDescription);return;}
    NSDictionary *thread=data[@"thread"];NSString *next=S(thread[@"id"]);
    if(!next.length){done(@"服务端未返回分支线程");return;}
    [owner.drawerPages removeAllObjects];
    if(!keepTurn&&prompt.length)owner.drafts[next]=prompt;
    [weakSheet dismissViewControllerAnimated:YES completion:^{[owner open:thread];[owner action:@{@"type":@"subscribe_thread",@"threadId":next}];}];
   }];
  }];
 };
 [self presentViewController:sheet animated:YES completion:nil];
}
- (void)create {
 [self request:@"GET" path:[@"/api/models?profile=" stringByAppendingString:E(self.profile)] body:nil done:^(id data,NSError *error){if(error){[self alert:error.localizedDescription];return;}NSMutableArray *models=[NSMutableArray arrayWithObject:@{@"label":@"Codex 默认模型",@"value":@""}];for(NSDictionary *model in data)if([model[@"model"] isKindOfClass:NSString.class])[models addObject:@{@"label":S(model[@"displayName"]).length?model[@"displayName"]:model[@"model"],@"value":model[@"model"]}];
 LCForm *form=[self form:@"在项目中开启会话" fields:@[@{@"key":@"profile",@"label":@"Codex 账号",@"options":@[@{@"label":@"API 账号",@"value":@"api"},@{@"label":@"官方账号",@"value":@"official"}]},@{@"key":@"cwd",@"label":@"工作区目录",@"directory":@YES},@{@"key":@"model",@"label":@"模型（可选）",@"options":models},@{@"key":@"sandbox",@"label":@"沙箱",@"options":@[@{@"label":@"只读",@"value":@"read-only"},@{@"label":@"工作区可写",@"value":@"workspace-write"},@{@"label":@"完全访问",@"value":@"danger-full-access"}]},@{@"key":@"approvalPolicy",@"label":@"审批策略",@"options":@[@{@"label":@"按需审批",@"value":@"on-request"},@{@"label":@"不可信命令审批",@"value":@"untrusted"},@{@"label":@"不审批",@"value":@"never"}]}] values:@{@"cwd":@"/mnt/HDD",@"profile":self.profile,@"model":[NSUserDefaults.standardUserDefaults stringForKey:@"nativeDefaultModel"]?:@"",@"sandbox":@"workspace-write",@"approvalPolicy":@"on-request"} save:^(NSDictionary *values){}];
 __block NSDictionary *created;form.commit=^(NSDictionary *values,void(^done)(NSError *)){NSMutableDictionary *body=[values mutableCopy];if(!S(body[@"model"]).length)[body removeObjectForKey:@"model"];[self request:@"POST" path:@"/api/threads" body:body done:^(id data,NSError *error){created=data[@"thread"];done(error);}];};form.save=^(NSDictionary *values){if(!created)return;self.profile=values[@"profile"];[self open:created];[self action:@{@"type":@"subscribe_thread",@"threadId":created[@"id"]}];};
 form.changed=^(LCForm *panel,NSString *key){if(![key isEqual:@"profile"])return;panel.values[@"model"]=@"";[self request:@"GET" path:[@"/api/models?profile=" stringByAppendingString:E(panel.values[@"profile"])] body:nil done:^(id data,NSError *error){if(error)return;NSMutableArray *choices=[NSMutableArray arrayWithObject:@{@"label":@"Codex 默认模型",@"value":@""}];for(NSDictionary *model in data)if([model[@"model"] isKindOfClass:NSString.class])[choices addObject:@{@"label":S(model[@"displayName"]),@"value":model[@"model"]}];NSMutableArray *fields=[panel.fields mutableCopy];NSMutableDictionary *field=[fields[2] mutableCopy];field[@"options"]=choices;fields[2]=field;panel.fields=fields;[panel.tableView reloadData];}];};}];
}

- (void)files:(NSString *)path {
 self.mode=@"files";self.directory=path;self.title=path;self.generation++;NSInteger generation=self.generation;[self.view endEditing:YES];[self.view setNeedsLayout];[self request:@"GET" path:[@"/api/fs/list?path=" stringByAppendingString:E(path)] body:nil done:^(id d,NSError *e){if(generation!=self.generation)return;if(e){[self alert:e.localizedDescription];return;}NSMutableArray *entries=[NSMutableArray array];if(![path isEqual:@"/"])[entries addObject:@{@"name":@".. 上级文件夹",@"path":path.stringByDeletingLastPathComponent,@"type":@"directory"}];[entries addObjectsFromArray:d[@"entries"]?:@[]];self.rows=entries;[self.table reloadData];}];
}
- (void)download:(NSDictionary *)file {
 if(self.previewDownload)return;
 UIViewController *presenter=self;
 while(presenter.presentedViewController)presenter=presenter.presentedViewController;
 if(!presenter.view.window||presenter.isBeingDismissed||
    [presenter isKindOfClass:UIAlertController.class]||[presenter isKindOfClass:LCFilePreviewNotice.class]||
    [presenter isKindOfClass:LCPreview.class])return;
 NSString *path=S(file[@"path"]);
 NSString *name=S(file[@"name"]).lastPathComponent;
 if(!name.length)name=path.lastPathComponent;
 if(!path.length||!name.length)return;
 NSString *extension=path.pathExtension.lowercaseString;
 NSString *route=[@[@"doc",@"docx",@"odt",@"rtf"] containsObject:extension]?@"/api/fs/word-preview?path=":
                 [@[@"ppt",@"pptx",@"odp"] containsObject:extension]?@"/api/fs/presentation-preview?path=":@"/api/fs/raw?path=";
 BOOL converted=![route hasPrefix:@"/api/fs/raw"];
 NSURL *url=[self url:[route stringByAppendingString:E(path)]];
 if(!url)return;

 LCFilePreviewNotice *loading=[LCFilePreviewNotice new];
 loading.dark=self.dark;
 loading.loading=YES;
 loading.message=name;
 __weak typeof(self) weakSelf=self;
 __weak LCFilePreviewNotice *weakLoading=loading;
 loading.cancelDownload=^{
  [weakSelf.previewDownload cancel];
  weakSelf.previewDownload=nil;
 };
 __block __weak NSURLSessionDownloadTask *download;
 self.previewDownload=[self.session downloadTaskWithURL:url completionHandler:^(NSURL *location,NSURLResponse *response,NSError *error){
  NSInteger status=[(NSHTTPURLResponse *)response statusCode];
  NSURL *dest=nil;
  if(!error&&status==200&&location){
   NSURL *folder=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
   NSString *filename=converted?[[name stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"]:name;
   NSFileManager *manager=NSFileManager.defaultManager;
   NSURL *target=[folder URLByAppendingPathComponent:filename];
   if([manager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil]&&
      [manager moveItemAtURL:location toURL:target error:nil])dest=target;
   else [manager removeItemAtURL:folder error:nil];
  }
  dispatch_async(dispatch_get_main_queue(),^{
   LCViewController *owner=weakSelf;
   LCFilePreviewNotice *loading=weakLoading;
   // UIKit may forward alert presentation to the navigation controller.
   UIViewController *presentationHost=loading.presentingViewController;
   if(!presentationHost||owner.previewDownload!=download||loading.isBeingDismissed){
    if(owner.previewDownload==download)owner.previewDownload=nil;
    if(dest)[NSFileManager.defaultManager removeItemAtURL:dest.URLByDeletingLastPathComponent error:nil];
    return;
   }
   [loading dismissViewControllerAnimated:NO completion:^{
    owner.previewDownload=nil;
    if(!dest){
     NSString *message=status==401?@"登录已过期，请重新登录后打开文件。":
                       error.code==NSURLErrorTimedOut?@"等待文件超时，请重试。":@"无法打开文件，请重试。";
     LCFilePreviewNotice *notice=[LCFilePreviewNotice new];
     notice.dark=owner.dark;
     notice.message=message;
     [presentationHost presentViewController:notice animated:YES completion:nil];
     return;
    }
    if(owner.previewURL)[NSFileManager.defaultManager removeItemAtURL:owner.previewURL.URLByDeletingLastPathComponent error:nil];
    owner.previewURL=dest;
    LCPreview *preview=[LCPreview new];
    preview.fileURL=dest;
    preview.remotePath=path;
    preview.displayName=name;
    preview.initialPage=[file[@"page"] unsignedIntegerValue];
    preview.initialLine=[file[@"line"] unsignedIntegerValue];
    __weak LCPreview *weakPreview=preview;
    preview.openLink=^(NSURL *url){[weakPreview dismissViewControllerAnimated:YES completion:^{[weakSelf handleTextLink:url];}];};
    preview.loadImage=^(NSString *path,void(^done)(UIImage *)){LCViewController *owner=weakSelf;if(!owner){done(nil);return;}NSURL *parsed=[NSURL URLWithString:path];BOOL remote=[@[@"http",@"https"] containsObject:parsed.scheme.lowercaseString];if(parsed.scheme.length&&!remote&&![@[@"sandbox",@"file"] containsObject:parsed.scheme.lowercaseString]){done(nil);return;}NSURL *url=remote?parsed:[owner url:[@"/api/fs/raw?path=" stringByAppendingString:E(parsed.path.length?parsed.path:path)]];NSURLSession *session=owner.session;if(remote){NSURLSessionConfiguration *config=NSURLSessionConfiguration.ephemeralSessionConfiguration;config.HTTPCookieStorage=nil;config.URLCredentialStorage=nil;config.timeoutIntervalForRequest=12;session=[NSURLSession sessionWithConfiguration:config];}[[session dataTaskWithURL:url completionHandler:^(NSData *bytes,NSURLResponse *response,NSError *error){UIImage *image=!error&&bytes.length<32*1024*1024&&[(NSHTTPURLResponse *)response statusCode]==200?[UIImage imageWithData:bytes]:nil;dispatch_async(dispatch_get_main_queue(),^{done(image);});}] resume];if(remote)[session finishTasksAndInvalidate];};
    [presentationHost presentViewController:preview animated:YES completion:nil];
   }];
  });
 }];
 download=self.previewDownload;
 [presenter presentViewController:loading animated:YES completion:^{[download resume];}];
}
- (void)viewWillAppear:(BOOL)animated {[super viewWillAppear:animated];self.navigationController.navigationBarHidden=YES;}
- (NSInteger)numberOfPreviewItemsInPreviewController:(QLPreviewController *)controller{return self.previewURL?1:0;}
- (id<QLPreviewItem>)previewController:(QLPreviewController *)controller previewItemAtIndex:(NSInteger)index{return self.previewURL;}
- (void)cancelEdit {self.editingItemID=nil;self.input.text=@"";[self saveDraft];[self.view setNeedsLayout];}
- (void)attach {if(self.editingItemID){[self alert:@"编辑最近消息时暂不支持添加附件"];return;}if(self.attachments.count+self.uploadsInFlight>=8){[self alert:@"每条消息最多添加 8 个附件"];return;}UIAlertController *menu=[UIAlertController alertControllerWithTitle:@"添加附件" message:nil preferredStyle:UIAlertControllerStyleActionSheet];__weak UIAlertController *fileMenu = menu;
 [menu addAction:[UIAlertAction actionWithTitle:@"选择文件" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
     void (^showFiles)(void) = ^{
         __weak typeof(self) weak = self;
         LCPresentDocumentImport(self, ^(NSURL *file) {
             [weak documentPicker:nil didPickDocumentAtURL:file];
         });
     };
     UIAlertController *presentedMenu = fileMenu;
     if (presentedMenu && self.presentedViewController == presentedMenu)
         [presentedMenu dismissViewControllerAnimated:NO completion:showFiles];
     else
         showFiles();
 }]];if([UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary])[menu addAction:[UIAlertAction actionWithTitle:@"从照片选择" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){UIImagePickerController *picker=[UIImagePickerController new];picker.sourceType=UIImagePickerControllerSourceTypePhotoLibrary;picker.delegate=self;[self presentViewController:picker animated:YES completion:nil];}]];[menu addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];menu.popoverPresentationController.sourceView=self.attachButton;menu.popoverPresentationController.sourceRect=self.attachButton.bounds;[self presentViewController:menu animated:YES completion:nil];}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {[picker dismissViewControllerAnimated:YES completion:nil];}
- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {UIImage *image=info[UIImagePickerControllerOriginalImage];[picker dismissViewControllerAnimated:YES completion:^{NSData *bytes=image?UIImagePNGRepresentation(image):nil;if(!bytes){[self alert:@"无法读取所选照片"];return;}NSURL *folder=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"native-upload" isDirectory:YES];[NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];NSURL *url=[folder URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"png"]];if(![bytes writeToURL:url atomically:YES]){[self alert:@"无法准备照片附件"];return;}[self documentPicker:nil didPickDocumentAtURL:url];}];}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url {
 if(self.attachments.count+self.uploadsInFlight>=8){[self alert:@"每条消息最多添加 8 个附件"];return;}NSString *threadID=S(self.thread[@"id"]),*server=[[self url:@"/"] absoluteString];if(!threadID.length)return;CFStringRef type=UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension,(__bridge CFStringRef)url.pathExtension,NULL);NSString *mime=type?CFBridgingRelease(UTTypeCopyPreferredTagWithClass(type,kUTTagClassMIMEType)):@"application/octet-stream";if(type)CFRelease(type);NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:[self url:[NSString stringWithFormat:@"/api/uploads?name=%@&mime=%@",E(url.lastPathComponent),E(mime?:@"application/octet-stream")]]];request.HTTPMethod=@"POST";request.timeoutInterval=300;[request setValue:@"application/octet-stream" forHTTPHeaderField:@"Content-Type"];self.uploadsInFlight++;self.uploadProgress=@"正在上传附件…";[self.view setNeedsLayout];
 __block NSTimer *progressTimer;__weak typeof(self) weak=self;NSURLSessionUploadTask *task=[self.session uploadTaskWithRequest:request fromFile:url completionHandler:^(NSData *bytes,NSURLResponse *response,NSError *error){id value=bytes?[NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil]:nil;NSDictionary *json=[value isKindOfClass:NSDictionary.class]?value:nil;if([url.path hasPrefix:[NSTemporaryDirectory() stringByAppendingPathComponent:@"native-upload/"]])[NSFileManager.defaultManager removeItemAtURL:url error:nil];dispatch_async(dispatch_get_main_queue(),^{[progressTimer invalidate];progressTimer=nil;LCViewController *strong=weak;if(!strong)return;strong.uploadsInFlight=strong.uploadsInFlight?strong.uploadsInFlight-1:0;strong.uploadProgress=strong.uploadsInFlight?@"正在上传附件…":nil;[strong.view setNeedsLayout];if(![server isEqual:[[strong url:@"/"] absoluteString]])return;if(error||([(NSHTTPURLResponse *)response statusCode]<200||[(NSHTTPURLResponse *)response statusCode]>=300)||![json[@"data"] isKindOfClass:NSDictionary.class]){[strong alert:@"附件上传失败，未发送消息"];return;}if([threadID isEqual:strong.thread[@"id"]]){[strong.attachments addObject:json[@"data"]];[strong saveDraft];}else{NSMutableArray *files=[strong.draftAttachments[threadID] mutableCopy]?:[NSMutableArray array];[files addObject:json[@"data"]];strong.draftAttachments[threadID]=files;[strong persistDrafts];}[strong.view setNeedsLayout];});}];
 __weak NSURLSessionUploadTask *weakTask=task;progressTimer=LCScheduleRepeatingTimer(.25, ^(NSTimer *timer){LCViewController *strong=weak;NSURLSessionUploadTask *current=weakTask;if(!strong||!current){[timer invalidate];return;}if([threadID isEqual:strong.thread[@"id"]]){strong.uploadProgress=current.countOfBytesExpectedToSend>0?[NSString stringWithFormat:@"上传中 %.0f%%",100.0*current.countOfBytesSent/current.countOfBytesExpectedToSend]:@"正在上传附件…";[strong.view setNeedsLayout];}});[task resume];
}

static NSString *LCCachedBody(NSDictionary *row){
 NSString *body=S(row[@"text"]);
 if(body.length>3500)body=[[body substringToIndex:[body rangeOfComposedCharacterSequenceAtIndex:3500].location] stringByAppendingString:@"…"];
 return body;
}
- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)index {
 if(!self.showingStartupPreview||index.row>=self.rows.count)return UITableViewAutomaticDimension;
 CGFloat width=MAX(1,CGRectGetWidth(table.bounds)-60);
 NSDictionary *row=self.rows[index.row];NSString *body=LCCachedBody(row);
 NSArray *key=@[body,@(width)];
 NSNumber *stored=[self.cachedRowHeights objectForKey:key];if(stored)return stored.doubleValue;
 CGRect rect=[body boundingRectWithSize:CGSizeMake(width,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingUsesFontLeading attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:13]} context:nil];
 CGFloat height=MAX(62,ceil(rect.size.height)+51);[self.cachedRowHeights setObject:@(height) forKey:key];return height;
}
- (UITableViewCell *)cachedMessageCell:(NSDictionary *)row table:(UITableView *)table {
 UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"cached-message"];
 if(!cell){
  cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"cached-message"];
  cell.backgroundColor=UIColor.clearColor;cell.selectionStyle=UITableViewCellSelectionStyleNone;
  for(NSNumber *tag in @[@101,@102,@103]){
   UILabel *label=[UILabel new];label.tag=tag.integerValue;label.userInteractionEnabled=NO;[cell.contentView addSubview:label];
  }
  UILabel *body=[cell.contentView viewWithTag:102];body.numberOfLines=0;body.lineBreakMode=NSLineBreakByWordWrapping;body.font=[UIFont systemFontOfSize:13];
  UILabel *avatar=[cell.contentView viewWithTag:103];avatar.textAlignment=NSTextAlignmentCenter;avatar.font=[UIFont systemFontOfSize:11];avatar.layer.cornerRadius=7;avatar.clipsToBounds=YES;
  ((UILabel *)[cell.contentView viewWithTag:101]).font=[UIFont boldSystemFontOfSize:11];
 }
 BOOL user=[row[@"kind"] isEqual:@"user"],final=[@[@"final",@"final_answer"] containsObject:S(row[@"status"])];
 CGFloat width=CGRectGetWidth(table.bounds);
 UILabel *role=[cell.contentView viewWithTag:101],*body=[cell.contentView viewWithTag:102],*avatar=[cell.contentView viewWithTag:103];
 role.frame=CGRectMake(44,10,MAX(0,width-57),17);role.text=user?@"你":final?@"Codex · 最终回复":@"Codex";role.textColor=LCInk(self.dark);
 avatar.frame=CGRectMake(10,9,26,26);avatar.text=user?@"你":@"</>";avatar.backgroundColor=user?[UIColor colorWithWhite:.25 alpha:1]:[UIColor colorWithWhite:.85 alpha:1];avatar.textColor=user?UIColor.whiteColor:UIColor.darkTextColor;
 body.text=LCCachedBody(row);body.textColor=LCInk(self.dark);
 CGSize size=[body sizeThatFits:CGSizeMake(MAX(1,width-60),CGFLOAT_MAX)];body.frame=CGRectMake(44,33,MAX(1,width-60),ceil(size.height));
 return cell;
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section{return self.rows.count;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
 NSDictionary *r=self.rows[index.row];if(self.showingStartupPreview)return [self cachedMessageCell:r table:table];BOOL chat=[self.mode isEqual:@"chat"];
 if (chat && (r[@"nativeProcessKey"] || [r[@"nativeDeferred"] boolValue])) return [self processControlCell:r table:table];
 if(chat&&![@[@"user",@"agent",@"system"] containsObject:S(r[@"kind"])])return [self processCell:r table:table];
 if(chat){BOOL nested=r[@"nativeProcessGroup"]!=nil;NSString *reuse=nested?@"process-message":@"message";
 UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:reuse];if(!cell){cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuse];cell.selectionStyle=UITableViewCellSelectionStyleNone;
 if(nested) LCAddSlice(cell.contentView,0,0);
 UILabel *avatar=[UILabel new];avatar.tag=103;avatar.font=[UIFont systemFontOfSize:11];avatar.textAlignment=NSTextAlignmentCenter;avatar.layer.cornerRadius=7;avatar.clipsToBounds=YES;avatar.translatesAutoresizingMaskIntoConstraints=NO;[cell.contentView addSubview:avatar];[NSLayoutConstraint activateConstraints:@[[avatar.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:nested?67:12],[avatar.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:nested?7:10],[avatar.widthAnchor constraintEqualToConstant:26],[avatar.heightAnchor constraintEqualToConstant:26]]];
 UIButton *rowAction=[UIButton buttonWithType:UIButtonTypeSystem];rowAction.tag=104;[rowAction setImage:LCIcon(@"branch",UIColor.grayColor) forState:UIControlStateNormal];[rowAction addTarget:self action:@selector(rowAction:) forControlEvents:UIControlEventTouchUpInside];rowAction.translatesAutoresizingMaskIntoConstraints=NO;[cell.contentView addSubview:rowAction];[NSLayoutConstraint activateConstraints:@[[rowAction.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-12],[rowAction.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:8],[rowAction.widthAnchor constraintEqualToConstant:28],[rowAction.heightAnchor constraintEqualToConstant:28]]];
 UIButton *edit=[UIButton buttonWithType:UIButtonTypeSystem];edit.tag=108;edit.translatesAutoresizingMaskIntoConstraints=NO;edit.accessibilityLabel=@"编辑最近消息";[edit addTarget:self action:@selector(editMessageButton:) forControlEvents:UIControlEventTouchUpInside];[cell.contentView addSubview:edit];
 [NSLayoutConstraint activateConstraints:@[[edit.trailingAnchor constraintEqualToAnchor:rowAction.leadingAnchor constant:-4],[edit.topAnchor constraintEqualToAnchor:rowAction.topAnchor],[edit.widthAnchor constraintEqualToConstant:28],[edit.heightAnchor constraintEqualToConstant:28]]];
 UILabel *role=[UILabel new];role.tag=101;role.font=[UIFont systemFontOfSize:11];role.textColor=[UIColor colorWithRed:.40 green:.46 blue:.53 alpha:1];role.translatesAutoresizingMaskIntoConstraints=NO;[cell.contentView addSubview:role];
 LCFileLinkTextView *body=[[LCFileLinkTextView alloc] initWithFrame:CGRectZero textContainer:nil];body.tag=102;
 __weak typeof(self) linkOwner=self;
 body.openFileLink=^(NSURL *url){[linkOwner handleTextLink:url];};body.editable=NO;body.scrollEnabled=NO;body.selectable=YES;body.delegate=self;body.textContainerInset=UIEdgeInsetsZero;body.textContainer.lineFragmentPadding=0;body.backgroundColor=UIColor.clearColor;body.translatesAutoresizingMaskIntoConstraints=NO;[cell.contentView addSubview:body];
 [NSLayoutConstraint activateConstraints:@[[role.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:nested?9:14],[role.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:nested?100:47],[role.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:nested?-24:-76],[body.topAnchor constraintEqualToAnchor:role.bottomAnchor constant:nested?6:10],[body.leadingAnchor constraintEqualToAnchor:role.leadingAnchor],[body.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:nested?-24:-13],[body.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:nested?-13:-12]]];
 if(nested){UIView *rail=[UIView new];rail.tag=307;rail.translatesAutoresizingMaskIntoConstraints=NO;[cell.contentView addSubview:rail];[NSLayoutConstraint activateConstraints:@[
  [rail.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:57],
  [rail.topAnchor constraintEqualToAnchor:avatar.topAnchor],
  [rail.bottomAnchor constraintEqualToAnchor:body.bottomAnchor],
  [rail.widthAnchor constraintEqualToConstant:2]
 ]];}
 }
 cell.backgroundColor=UIColor.clearColor;
 if(nested){LCProcessSlice *slice=[cell.contentView viewWithTag:300];slice.dark=self.dark;[slice setNeedsDisplay];[cell.contentView viewWithTag:307].backgroundColor=LCInk(self.dark);}
 UILabel *avatar=[cell.contentView viewWithTag:103];BOOL user=[r[@"kind"] isEqual:@"user"];avatar.text=user?@"你":@"</>";avatar.backgroundColor=user?[UIColor colorWithRed:.22 green:.26 blue:.31 alpha:1]:(self.dark?[UIColor colorWithRed:.52 green:.57 blue:.64 alpha:1]:[UIColor colorWithRed:.83 green:.86 blue:.89 alpha:1]);avatar.textColor=user?UIColor.whiteColor:UIColor.darkTextColor;avatar.hidden=[r[@"kind"] isEqual:@"native_process"];UIButton *rowAction=[cell.contentView viewWithTag:104];rowAction.hidden=nested||!S(r[@"turnId"]).length||![@[@"user",@"agent"] containsObject:r[@"kind"]?:@""];UIButton *edit=[cell.contentView viewWithTag:108];edit.hidden=nested||![self canEditMessage:r];
 [edit setImage:LCIcon(@"edit",LCInk(self.dark)) forState:UIControlStateNormal];
 rowAction.accessibilityLabel=@"从这里创建分支";
 UILabel *role=[cell.contentView viewWithTag:101];role.text=r[@"nativeApproval"]?@"等待审批 · 点按处理":[S(r[@"kind"]) isEqual:@"user"]?@"你":@"Codex";NSString *stamp=self.showingStartupPreview?@"":LCMessageTimestamp(S(r[@"createdAt"]));if(stamp.length)role.text=[NSString stringWithFormat:@"%@  %@",role.text,stamp];if(nested)role.text=[role.text stringByAppendingString:@" · 执行过程"];else if([r[@"kind"] isEqual:@"agent"]&&[@[@"final",@"final_answer"] containsObject:r[@"status"]?:@""])role.text=[role.text stringByAppendingString:@" · 最终回复"];NSMutableAttributedString *metadata=[[NSMutableAttributedString alloc]initWithString:role.text?:@"" attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:10],NSForegroundColorAttributeName:([r[@"kind"] isEqual:@"agent"]&&[@[@"final",@"final_answer"] containsObject:r[@"status"]?:@""])?(self.dark?[UIColor colorWithRed:.51 green:.85 blue:.64 alpha:1]:[UIColor colorWithRed:.094 green:.48 blue:.27 alpha:1]):[UIColor colorWithRed:.45 green:.5 blue:.56 alpha:1]}];NSUInteger nameLength=MIN(metadata.length,user?1:5);[metadata addAttributes:@{NSFontAttributeName:[UIFont boldSystemFontOfSize:11],NSForegroundColorAttributeName:self.dark?[UIColor colorWithWhite:.85 alpha:1]:[UIColor colorWithRed:.14 green:.16 blue:.2 alpha:1]} range:NSMakeRange(0,nameLength)];role.attributedText=metadata;UITextView *body=[cell.contentView viewWithTag:102];body.userInteractionEnabled=!r[@"nativeApproval"];NSMutableArray *parts=[NSMutableArray array];for(NSString *key in @[@"title",@"text",@"command",@"output",@"diff"]){if(S(r[key]).length)[parts addObject:r[key]];}NSString *message=[parts componentsJoinedByString:@"\n\n"];
 body.attributedText=[self richMessage:message item:r];return cell;
 }
 UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"row"];if(!cell)cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"row"];cell.backgroundColor=self.wallpaper.image&&!self.wallpaper.hidden?UIColor.clearColor:self.view.backgroundColor;cell.textLabel.font=[UIFont boldSystemFontOfSize:14];cell.textLabel.numberOfLines=2;cell.textLabel.text=S(r[@"title"]).length?r[@"title"]:S(r[@"name"]).length?r[@"name"]:S(r[@"text"]);cell.textLabel.textColor=self.dark?UIColor.whiteColor:UIColor.darkTextColor;cell.detailTextLabel.text=S(r[@"cwd"]).length?r[@"cwd"]:S(r[@"kind"]);cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return cell;
}
- (UIButton *)processButton {
 UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];
 button.tag=305;button.translatesAutoresizingMaskIntoConstraints=NO;
 button.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeft;
 button.contentEdgeInsets=UIEdgeInsetsMake(0,10,0,31);
 button.titleEdgeInsets=UIEdgeInsetsMake(0,6,0,0);
 button.titleLabel.font=[UIFont systemFontOfSize:12];
 button.titleLabel.lineBreakMode=NSLineBreakByTruncatingTail;
 [button addTarget:self action:@selector(processControlTapped:) forControlEvents:UIControlEventTouchUpInside];
 UIImageView *chevron=[UIImageView new];chevron.tag=306;chevron.contentMode=UIViewContentModeCenter;
 chevron.userInteractionEnabled=NO;chevron.translatesAutoresizingMaskIntoConstraints=NO;[button addSubview:chevron];
 [NSLayoutConstraint activateConstraints:@[
  [chevron.trailingAnchor constraintEqualToAnchor:button.trailingAnchor constant:-9],
  [chevron.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
  [chevron.widthAnchor constraintEqualToConstant:16],
  [chevron.heightAnchor constraintEqualToConstant:16]
 ]];
 return button;
}

- (UITableViewCell *)processControlCell:(NSDictionary *)item table:(UITableView *)table {
 BOOL nested=[item[@"nativeDeferred"] boolValue], footer=[item[@"nativeProcessFooter"] boolValue];
 BOOL open=[item[@"nativeProcessOpen"] boolValue];
 NSString *reuse=nested?@"process-more":footer?@"process-footer":open?@"process-open":@"process-closed";
 UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:reuse];
 if(!cell) {
  cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuse];
  cell.selectionStyle=UITableViewCellSelectionStyleNone;
  CGFloat top=nested?0:footer?0:4;
  CGFloat bottom=footer||(!nested&&!open)?8:0;
  LCAddSlice(cell.contentView,top,bottom);
  UIView *slice=[cell.contentView viewWithTag:300];
  UIButton *button=[self processButton];[cell.contentView addSubview:button];
  [NSLayoutConstraint activateConstraints:@[
   [button.leadingAnchor constraintEqualToAnchor:slice.leadingAnchor constant:nested?10:0],
   [button.trailingAnchor constraintEqualToAnchor:slice.trailingAnchor constant:nested?-10:0],
   [button.topAnchor constraintEqualToAnchor:slice.topAnchor constant:nested?7:0],
   [button.bottomAnchor constraintEqualToAnchor:slice.bottomAnchor constant:nested?-7:0],
   [button.heightAnchor constraintEqualToConstant:footer?32:40]
  ]];
 }
 cell.backgroundColor=UIColor.clearColor;
 LCProcessSlice *slice=[cell.contentView viewWithTag:300];
 slice.dark=self.dark;
 slice.edges=nested?([item[@"nativeProcessLast"] boolValue]?LCProcessBottom:0):footer?LCProcessBottom:LCProcessTop|(open?LCProcessDivider:LCProcessBottom);
 [slice setNeedsDisplay];
 UIButton *button=[cell.contentView viewWithTag:305];
 UIColor *ink=LCInk(self.dark);
 NSString *title=S(item[@"title"]);
 NSUInteger count=[item[@"nativeProcessCount"] unsignedIntegerValue];
 NSMutableAttributedString *label=[[NSMutableAttributedString alloc]initWithString:title attributes:@{NSForegroundColorAttributeName:ink,NSFontAttributeName:[UIFont systemFontOfSize:12 weight:UIFontWeightMedium]}];
 if(count)[label appendAttributedString:[[NSAttributedString alloc]initWithString:[NSString stringWithFormat:@"  %lu 项",(unsigned long)count] attributes:@{NSForegroundColorAttributeName:ink,NSFontAttributeName:[UIFont systemFontOfSize:10]}]];
 [button setAttributedTitle:label forState:UIControlStateNormal];
 button.enabled=!nested||(![item[@"nativeProcessLoaded"] boolValue]&&![item[@"nativeProcessState"] isEqual:@"loading"]);
 [button setImage:LCIcon(nested?@"down":@"activity",ink) forState:UIControlStateNormal];
 UIImageView *chevron=[button viewWithTag:306];
 chevron.hidden=nested;
 chevron.image=LCIcon(footer?@"chevron-up":open?@"chevrons-in":@"chevrons-out",ink);
 return cell;
}

- (void)processControlTapped:(UIButton *)button {
 CGPoint point=[button convertPoint:CGPointMake(CGRectGetMidX(button.bounds),CGRectGetMidY(button.bounds)) toView:self.table];
 NSIndexPath *index=[self.table indexPathForRowAtPoint:point];
 if(index)[self activateProcessControlAtIndex:index];
}

- (void)activateProcessControlAtIndex:(NSIndexPath *)index {
 if(![self.mode isEqual:@"chat"]||index.row>=self.rows.count)return;
 NSDictionary *item=self.rows[index.row];
 if([item[@"nativeDeferred"] boolValue]){[self loadProcess:item];return;}
 if(item[@"nativeApproval"]){[self approval:item];return;}
 NSString *key=S(item[@"nativeProcessKey"]);
 if(!key.length) {
  NSString *detailID=S(item[@"id"]);
  if(!detailID.length||!item[@"nativeProcessGroup"])return;
  if([self.expandedDetails containsObject:detailID])[self.expandedDetails removeObject:detailID];
  else [self.expandedDetails addObject:detailID];
  // Recalculate only this row's height; the neighboring items retain their state.
  [UIView performWithoutAnimation:^{[self.table reloadRowsAtIndexPaths:@[index] withRowAnimation:UITableViewRowAnimationNone];[self.table layoutIfNeeded];}];
  return;
 }
 NSIndexPath *header=index;
 if([item[@"nativeProcessFooter"] boolValue]) {
  NSString *headerID=[@"process-" stringByAppendingString:key];
  NSUInteger row=[self.rows indexOfObjectPassingTest:^BOOL(NSDictionary *candidate, NSUInteger i, BOOL *stop){return [candidate[@"id"] isEqual:headerID];}];
  if(row!=NSNotFound)header=[NSIndexPath indexPathForRow:row inSection:0];
 }
 if([self.expandedProcesses containsObject:key])[self.expandedProcesses removeObject:key];
 else [self.expandedProcesses addObject:key];
 [self snapshot:self.lastSnapshot anchor:header];
 if([self.expandedProcesses containsObject:key]){
  for(NSDictionary *candidate in self.rows){
   if(![candidate[@"nativeDeferred"] boolValue]||![candidate[@"nativeProcessGroup"] isEqual:key])continue;
   NSString *pageKey=[NSString stringWithFormat:@"%@/%@",self.thread[@"id"],candidate[@"turnId"]];
   if(!self.processPages[pageKey][@"items"])[self loadProcess:candidate];
   break;
  }
 }
}

- (UITableViewCell *)processCell:(NSDictionary *)item table:(UITableView *)table {
 UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"process-card"];
 if(!cell){
  cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"process-card"];
  cell.selectionStyle=UITableViewCellSelectionStyleNone;
  UIView *slice=LCAddSlice(cell.contentView,0,0);
  UIStackView *card=[UIStackView new];card.tag=301;card.axis=UILayoutConstraintAxisVertical;
  card.translatesAutoresizingMaskIntoConstraints=NO;[cell.contentView addSubview:card];
  UIView *surface=[UIView new];surface.tag=302;surface.layer.cornerRadius=6;
  surface.layer.borderWidth=1/UIScreen.mainScreen.scale;surface.userInteractionEnabled=NO;
  surface.translatesAutoresizingMaskIntoConstraints=NO;[card insertSubview:surface atIndex:0];
  UIButton *toggle=[self processButton];[card addArrangedSubview:toggle];
  UIStackView *detail=[UIStackView new];detail.tag=303;detail.axis=UILayoutConstraintAxisVertical;
  detail.layoutMarginsRelativeArrangement=YES;detail.layoutMargins=UIEdgeInsetsMake(0,11,9,11);
  [card addArrangedSubview:detail];
  LCFileLinkTextView *body=[[LCFileLinkTextView alloc] initWithFrame:CGRectZero textContainer:nil];body.tag=304;
 __weak typeof(self) linkOwner=self;
 body.openFileLink=^(NSURL *url){[linkOwner handleTextLink:url];};body.editable=NO;body.scrollEnabled=NO;body.selectable=YES;body.delegate=self;
  body.backgroundColor=UIColor.clearColor;body.textContainerInset=UIEdgeInsetsZero;body.textContainer.lineFragmentPadding=0;[detail addArrangedSubview:body];
  [NSLayoutConstraint activateConstraints:@[
   [card.leadingAnchor constraintEqualToAnchor:slice.leadingAnchor constant:10],
   [card.trailingAnchor constraintEqualToAnchor:slice.trailingAnchor constant:-10],
   [card.topAnchor constraintEqualToAnchor:slice.topAnchor constant:6],
   [card.bottomAnchor constraintEqualToAnchor:slice.bottomAnchor constant:-5],
   [surface.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
   [surface.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
   [surface.topAnchor constraintEqualToAnchor:card.topAnchor],
   [surface.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
   [toggle.heightAnchor constraintEqualToConstant:38]
  ]];
 }
 cell.backgroundColor=UIColor.clearColor;
 LCProcessSlice *slice=[cell.contentView viewWithTag:300];slice.dark=self.dark;[slice setNeedsDisplay];
 UIView *surface=[cell.contentView viewWithTag:302];surface.layer.borderColor=LCLine(self.dark).CGColor;
 surface.backgroundColor=self.dark?[UIColor colorWithRed:.095 green:.12 blue:.155 alpha:1]:[UIColor colorWithRed:.944 green:.965 blue:.985 alpha:1];
 NSString *kind=S(item[@"kind"]);BOOL approval=[item[@"nativeApproval"] boolValue];
 NSDictionary *names=@{@"reasoning":@"Reasoning",@"command":@"Command",@"file_change":@"文件变更",@"plan":@"计划",@"search":@"网页搜索",@"agents":@"协作代理",@"image":@"图片",@"mcp":@"工具调用",@"compaction":@"上下文压缩",@"review":@"审查"};
 NSString *title=approval?@"等待处理 · 点按查看":names[kind]?:S(item[@"title"]);
 UIButton *toggle=[cell.contentView viewWithTag:305];
 BOOL open=[self.expandedDetails containsObject:S(item[@"id"])]&&!approval;
 [toggle setTitle:title forState:UIControlStateNormal];
 [toggle setTitleColor:LCInk(self.dark) forState:UIControlStateNormal];
 [toggle setImage:LCIcon([kind isEqual:@"command"]?@"terminal":[kind isEqual:@"file_change"]?@"edit":@"activity",LCInk(self.dark)) forState:UIControlStateNormal];
 ((UIImageView *)[toggle viewWithTag:306]).image=LCIcon(open?@"chevron-up":@"chevron-down",LCInk(self.dark));
 UIView *detail=[cell.contentView viewWithTag:303];detail.hidden=!open;
 UITextView *body=[cell.contentView viewWithTag:304];
 if(!open){body.attributedText=nil;return cell;}
 NSMutableArray *parts=[NSMutableArray array];if(open){if(S(item[@"text"]).length)[parts addObject:item[@"text"]];if(S(item[@"detail"]).length)[parts addObject:item[@"detail"]];if(S(item[@"command"]).length)[parts addObject:[NSString stringWithFormat:@"```sh\n%@\n```",item[@"command"]]];if(S(item[@"output"]).length)[parts addObject:[NSString stringWithFormat:@"```text\n%@\n```",item[@"output"]]];if(S(item[@"diff"]).length)[parts addObject:[NSString stringWithFormat:@"```diff\n%@\n```",item[@"diff"]]];for(NSDictionary *step in item[@"items"])if(S(step[@"text"]).length)[parts addObject:[NSString stringWithFormat:@"%@ %@",[step[@"completed"] boolValue]?@"☑":@"☐",step[@"text"]]];for(NSDictionary *link in item[@"links"])if(S(link[@"url"]).length)[parts addObject:[NSString stringWithFormat:@"[%@](%@)\n%@",S(link[@"title"]),link[@"url"],S(link[@"snippet"])]];for(NSDictionary *agent in item[@"agentThreads"])if(S(agent[@"id"]).length)[parts addObject:[NSString stringWithFormat:@"[%@](native-thread://open?id=%@) · %@\n%@",S(agent[@"name"]).length?agent[@"name"]:agent[@"id"],E(agent[@"id"]),S(agent[@"status"]),S(agent[@"message"])]];if(item[@"exitCode"])[parts addObject:[NSString stringWithFormat:@"退出码：%@",item[@"exitCode"]]];}
 if(!parts.count&&![kind isEqual:@"image"])[parts addObject:@"暂无详细内容"];
 body.attributedText=[self richMessage:[parts componentsJoinedByString:@"\n\n"] item:item];return cell;
}
- (NSAttributedString *)richMessage:(NSString *)source item:(NSDictionary *)item {
 CGFloat width=MAX(1,self.view.bounds.size.width-(item[@"nativeProcessGroup"]?124:60));
 // Cache ordinary text per palette and width, but never pin attachments or
 // cache placeholders for diagrams/images that finish rendering asynchronously.
 BOOL cacheable=source.length>0&&source.length<=32000&&![source containsString:@"mermaid"]&&
  ![source containsString:@"!["]&&![source containsString:@"|"]&&![source containsString:@"$"]&&
  ![source containsString:@"\\("]&&![source containsString:@"\\["]&&
  !S(item[@"imageData"]).length&&![item[@"kind"] isEqual:@"image"];
 NSArray *cacheKey=cacheable?@[@(self.dark),@(width),source]:nil;
 NSAttributedString *cached=cacheKey?[self.messageRenderCache objectForKey:cacheKey]:nil;
 if(cached)return cached;
 NSArray *matches=LCMarkdownImages(source);
 NSMutableArray *targets=[NSMutableArray array];NSMutableString *text=[source mutableCopy];
 for(NSDictionary *match in matches)[targets addObject:match];
 for(NSInteger i=(NSInteger)matches.count-1;i>=0;i--)[text replaceCharactersInRange:[matches[i][@"range"] rangeValue] withString:[NSString stringWithFormat:@"\n⟦nativeimage%ld⟧\n",(long)i]];
 for(NSString *key in @[@"path",@"imageData"]){NSString *target=S(item[key]);if(!target.length||([key isEqual:@"path"]&&![item[@"kind"] isEqual:@"image"]))continue;BOOL exists=NO;for(NSDictionary *old in targets)if([old[@"target"] isEqual:target])exists=YES;if(!exists){[text appendFormat:@"\n⟦nativeimage%lu⟧\n",(unsigned long)targets.count];[targets addObject:@{@"target":target,@"label":@"图片"}];}}
 __weak typeof(self) weak=self;NSMutableAttributedString *result=[LCRichTextWithWidth(text,self.dark,width,^{[weak.table reloadData];}) mutableCopy];
 for(NSUInteger i=0;i<targets.count;i++){
  NSString *target=targets[i][@"target"],*label=targets[i][@"label"],*marker=[NSString stringWithFormat:@"⟦nativeimage%lu⟧",(unsigned long)i];
  NSURL *parsed=[NSURL URLWithString:target];BOOL dataImage=[target hasPrefix:@"data:image/"];BOOL local=!parsed.scheme.length||[@[@"file",@"sandbox"] containsObject:parsed.scheme];NSString *path=parsed.path.length?parsed.path:target;
  if(local&&![path hasPrefix:@"/"])path=[S(self.thread[@"cwd"]) stringByAppendingPathComponent:path];
  NSString *cacheKey=local?[[[self url:@"/"] absoluteString] stringByAppendingString:path]:target;UIImage *image=[self.imageCache objectForKey:cacheKey];
  if(!image&&dataImage&&target.length<16*1024*1024){NSRange comma=[target rangeOfString:@","];if(comma.location!=NSNotFound){NSData *bytes=[[NSData alloc]initWithBase64EncodedString:[target substringFromIndex:comma.location+1] options:NSDataBase64DecodingIgnoreUnknownCharacters];image=[UIImage imageWithData:bytes];if(image)[self.imageCache setObject:image forKey:cacheKey cost:image.size.width*image.size.height*4];}}
  NSAttributedString *replacement;
  if(image){CGFloat width=MIN(MAX(1,self.table.bounds.size.width-(item[@"nativeProcessGroup"]?124:60)),image.size.width),height=width*image.size.height/MAX(1,image.size.width);if(height>420){width*=420/height;height=420;}NSTextAttachment *attachment=[NSTextAttachment new];attachment.image=image;attachment.bounds=CGRectMake(0,0,width,height);NSMutableAttributedString *linked=[[NSAttributedString attributedStringWithAttachment:attachment] mutableCopy];NSString *link=local?[@"sandbox:" stringByAppendingString:[path stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet]]:target;[linked addAttribute:NSLinkAttributeName value:link range:NSMakeRange(0,linked.length)];replacement=linked;}
  else {NSString *url=local?[@"sandbox:" stringByAppendingString:[path stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet]]:target;NSMutableDictionary *attrs=[@{NSFontAttributeName:[UIFont systemFontOfSize:13],NSForegroundColorAttributeName:[UIColor colorWithRed:.08 green:.40 blue:.75 alpha:1]} mutableCopy];if(!dataImage)attrs[NSLinkAttributeName]=url;replacement=[[NSAttributedString alloc]initWithString:[NSString stringWithFormat:@"图片：%@",label.length?label:@"点击查看"] attributes:attrs];
   if((local||[@[@"http",@"https"] containsObject:parsed.scheme.lowercaseString])&&![self.imageLoading containsObject:cacheKey]&&![self.imageFailures containsObject:cacheKey]){[self.imageLoading addObject:cacheKey];NSURL *url=local?[self url:[@"/api/fs/raw?path=" stringByAppendingString:E(path)]]:parsed;NSURLSession *imageSession=self.session;if(!local){NSURLSessionConfiguration *config=NSURLSessionConfiguration.ephemeralSessionConfiguration;config.HTTPCookieStorage=nil;config.URLCredentialStorage=nil;config.timeoutIntervalForRequest=12;imageSession=[NSURLSession sessionWithConfiguration:config];}[[imageSession dataTaskWithURL:url completionHandler:^(NSData *data,NSURLResponse *response,NSError *error){UIImage *download=!error&&data.length<32*1024*1024&&[(NSHTTPURLResponse *)response statusCode]==200?[UIImage imageWithData:data]:nil;dispatch_async(dispatch_get_main_queue(),^{[self.imageLoading removeObject:cacheKey];if(download){[self.imageCache setObject:download forKey:cacheKey cost:download.size.width*download.size.height*4];[self.table reloadData];}else[self.imageFailures addObject:cacheKey];});if(!local)[imageSession finishTasksAndInvalidate];}]resume];}
  }
  NSRange range=[result.string rangeOfString:marker];if(range.location!=NSNotFound)[result replaceCharactersInRange:range withAttributedString:replacement];
 }
 // The markdown renderer terminates blocks with a newline; UIKit treats
 // a trailing newline as another visible line inside the message bubble.
 while(result.length&&[result.string hasSuffix:@"\n"])[result deleteCharactersInRange:NSMakeRange(result.length-1,1)];
 if(cacheKey&&!targets.count&&![result.string containsString:@"￼"]){
  NSAttributedString *finished=[result copy];
  [self.messageRenderCache setObject:finished forKey:cacheKey cost:256+4*(source.length+finished.length)];
  return finished;
 }
 return result;
}
- (void)rowAction:(UIButton *)button {CGPoint point=[button convertPoint:CGPointMake(1,1) toView:self.table];NSIndexPath *index=[self.table indexPathForRowAtPoint:point];if(index&&index.row<self.rows.count)[self branchAt:self.rows[index.row]];}
- (BOOL)textView:(UITextView *)textView shouldInteractWithURL:(NSURL *)URL inRange:(NSRange)range {
 return [self handleTextLink:URL];
}

- (BOOL)textView:(UITextView *)textView shouldInteractWithURL:(NSURL *)URL inRange:(NSRange)range interaction:(UITextItemInteraction)interaction API_AVAILABLE(ios(10.0)) {
 return [self handleTextLink:URL];
}

- (BOOL)handleTextLink:(NSURL *)URL {
 if([@[@"native-show-code",@"native-diagram"] containsObject:URL.scheme]){NSURLComponents *parts=[NSURLComponents componentsWithURL:URL resolvingAgainstBaseURL:NO];NSString *source;for(NSURLQueryItem *query in parts.queryItems)if([query.name isEqual:@"source"])source=[[NSString alloc]initWithData:[[NSData alloc]initWithBase64EncodedString:query.value options:0] encoding:NSUTF8StringEncoding];if(source){LCPreview *preview=[LCPreview new];preview.displayName=@"Mermaid";if([URL.scheme isEqual:@"native-diagram"])preview.image=LCDiagramImage(source,self.dark,nil);else preview.sourceText=source;[self presentViewController:preview animated:YES completion:nil];}return NO;}
 if([URL.scheme isEqual:@"native-thread"]){NSURLComponents *parts=[NSURLComponents componentsWithURL:URL resolvingAgainstBaseURL:NO];for(NSURLQueryItem *query in parts.queryItems)if([query.name isEqual:@"id"]&&query.value.length){[self open:@{@"id":query.value}];[self action:@{@"type":@"subscribe_thread",@"threadId":query.value}];}return NO;}
 if([URL.scheme isEqual:@"native-copy-code"]){NSURLComponents *components=[NSURLComponents componentsWithURL:URL resolvingAgainstBaseURL:NO];for(NSURLQueryItem *query in components.queryItems)if([query.name isEqual:@"source"]){NSData *bytes=[[NSData alloc]initWithBase64EncodedString:query.value options:0];NSString *code=[[NSString alloc]initWithData:bytes encoding:NSUTF8StringEncoding];if(code)UIPasteboard.generalPasteboard.string=code;}return NO;}if([URL.scheme isEqual:@"data"]){if(URL.absoluteString.length<16*1024*1024){NSRange comma=[URL.absoluteString rangeOfString:@","];if(comma.location!=NSNotFound){NSData *bytes=[[NSData alloc]initWithBase64EncodedString:[URL.absoluteString substringFromIndex:comma.location+1] options:NSDataBase64DecodingIgnoreUnknownCharacters];UIImage *image=[UIImage imageWithData:bytes];if(image){LCPreview *preview=[LCPreview new];preview.image=image;preview.displayName=@"图片";[self presentViewController:preview animated:YES completion:nil];}}}return NO;}if(URL.scheme.length&&![@[@"http",@"https",@"file",@"sandbox"] containsObject:URL.scheme.lowercaseString])return NO;if(URL.host.length&&![@[@"http",@"https"] containsObject:URL.scheme.lowercaseString])return NO;if([URL.absoluteString hasPrefix:@"#"])return NO;NSString *path=URL.path;if([URL.scheme isEqual:@"http"]||[URL.scheme isEqual:@"https"]){LCOpenURL(URL);return NO;}
 if(![path hasPrefix:@"/"])path=[S(self.thread[@"cwd"]) stringByAppendingPathComponent:path];if(path.length){NSMutableDictionary *file=[@{@"path":path,@"name":path.lastPathComponent} mutableCopy];NSString *fragment=URL.fragment?:@"";NSTextCheckingResult *suffix=[[NSRegularExpression regularExpressionWithPattern:@":([0-9]+)(?::[0-9]+)?$" options:0 error:nil] firstMatchInString:path options:0 range:NSMakeRange(0,path.length)];if(suffix){file[@"line"]=@([[path substringWithRange:[suffix rangeAtIndex:1]] integerValue]);file[@"path"]=[path substringToIndex:suffix.range.location];file[@"name"]=[file[@"path"] lastPathComponent];}if([fragment hasPrefix:@"page="])file[@"page"]=@([[fragment substringFromIndex:5] integerValue]);else if([fragment hasPrefix:@"L"])file[@"line"]=@([[fragment substringFromIndex:1] integerValue]);[self download:file];}return NO;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
 NSDictionary *r=self.rows[index.row];if(r[@"nativeDeferred"] || r[@"nativeProcessKey"]){[self activateProcessControlAtIndex:index];return;}[table deselectRowAtIndexPath:index animated:YES];if([self.mode isEqual:@"queue"]){[self queueEntry:r];}else if([self.mode isEqual:@"threads"]){[self open:r];[self action:@{@"type":@"subscribe_thread",@"threadId":r[@"id"]}];}else if([self.mode isEqual:@"files"]){if([r[@"type"] isEqual:@"directory"])[self files:r[@"path"]];else [self download:r];}else if(r[@"nativeApproval"])[self approval:r];
}
- (void)approval:(NSDictionary *)request {
 NSString *kind=S(request[@"kind"]);if([kind isEqual:@"user_input"]){NSMutableArray *fields=[NSMutableArray array];for(NSDictionary *q in request[@"questions"]){NSMutableDictionary *f=[@{@"key":S(q[@"id"]),@"label":S(q[@"header"]),@"detail":S(q[@"question"]),@"secret":q[@"isSecret"]?:@NO} mutableCopy];if([q[@"options"] count]){NSMutableArray *options=[NSMutableArray array];for(NSDictionary *option in q[@"options"])[options addObject:@{@"label":S(option[@"label"]),@"value":S(option[@"label"])}];f[@"options"]=options;f[@"allowCustom"]=@YES;}[fields addObject:f];}[self form:S(request[@"title"]) fields:fields values:[NSDictionary dictionary] save:^(NSDictionary *v){NSMutableDictionary *answers=[NSMutableDictionary dictionary];for(NSString *key in v)if(S(v[key]).length)answers[key]=@{@"answers":@[v[key]]};[self action:@{@"type":@"respond_request",@"threadId":self.thread[@"id"],@"requestId":request[@"id"],@"response":@{@"answers":answers}}];}];return;}if([kind isEqual:@"elicitation"]){LCForm *elicitation=[self form:S(request[@"title"]) fields:@[@{@"key":@"decision",@"label":@"响应",@"options":@[@{@"label":@"接受",@"value":@"accept"},@{@"label":@"拒绝",@"value":@"decline"}]},@{@"key":@"content",@"label":@"JSON 回答"}] values:@{@"decision":@"decline",@"content":S(request[@"detail"])} save:^(NSDictionary *v){BOOL accept=[v[@"decision"] isEqual:@"accept"];id content=NSNull.null;if(accept){content=[NSJSONSerialization JSONObjectWithData:[S(v[@"content"]) dataUsingEncoding:NSUTF8StringEncoding] options:NSJSONReadingAllowFragments error:nil];if(!content){[self alert:@"请输入有效 JSON，尚未发送回答"];return;}}[self action:@{@"type":@"respond_request",@"threadId":self.thread[@"id"],@"requestId":request[@"id"],@"response":@{@"action":accept?@"accept":@"decline",@"content":content,@"_meta":NSNull.null}}];}];elicitation.validate=^NSString *(NSDictionary *values){if(![values[@"decision"] isEqual:@"accept"])return nil;id content=[NSJSONSerialization JSONObjectWithData:[S(values[@"content"]) dataUsingEncoding:NSUTF8StringEncoding] options:NSJSONReadingAllowFragments error:nil];return content?nil:@"请输入有效 JSON，回答尚未发送";};return;}if([kind isEqual:@"tool_call"]){[self confirm:S(request[@"title"]) message:@"该动态工具未在控制台中配置。是否报告不可用并让任务继续？" accept:@"报告不可用" done:^{NSString *message=@"该动态工具未在 Deck 中配置。请继续完成当前消息。";NSDictionary *response=[request[@"supportedResultFormat"] isEqual:@"structuredContent"]?@{@"success":@NO,@"errorMessage":message}:@{@"success":@NO,@"contentItems":@[@{@"type":@"inputText",@"text":message}]};[self action:@{@"type":@"respond_request",@"threadId":self.thread[@"id"],@"requestId":request[@"id"],@"response":response}];}];return;}
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"审批" message:S(request[@"command"]).length?request[@"command"]:S(request[@"title"]) preferredStyle:UIAlertControllerStyleAlert];for(NSNumber *accept in @[@YES,@NO]){[a addAction:[UIAlertAction actionWithTitle:accept.boolValue?@"允许本次":@"拒绝" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[self respondToRequest:request accepted:accept.boolValue];}]];}[a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:a animated:YES completion:nil];
}
- (void)respondToRequest:(NSDictionary *)request accepted:(BOOL)accepted {if(!request[@"id"]||!self.thread[@"id"])return;NSString *kind=S(request[@"kind"]);NSDictionary *response;if([kind isEqual:@"permissions"]){NSMutableDictionary *permissions=[NSMutableDictionary dictionary];if(accepted&&[request[@"permissions"] isKindOfClass:NSDictionary.class])for(NSString *key in request[@"permissions"])if(request[@"permissions"][key]!=NSNull.null)permissions[key]=request[@"permissions"][key];response=@{@"permissions":permissions,@"scope":@"turn"};}else if([kind isEqual:@"elicitation"])response=@{@"action":@"decline",@"content":NSNull.null,@"_meta":NSNull.null};else if([kind isEqual:@"user_input"])response=@{@"answers":[NSDictionary dictionary]};else response=@{@"decision":accepted?@"accept":@"decline"};[self action:@{@"type":@"respond_request",@"threadId":self.thread[@"id"],@"requestId":request[@"id"],@"response":response}];}
- (LCForm *)form:(NSString *)title fields:(NSArray *)fields values:(NSDictionary *)values save:(void(^)(NSDictionary *))save {
 LCForm *form=[[LCForm alloc]initWithStyle:UITableViewStyleGrouped];form.heading=title;form.fields=fields;form.values=[values mutableCopy];form.save=save;if([title hasPrefix:@"执行设置"])form.anchorBottom=CGRectGetMinY([self.composer convertRect:self.composer.bounds toView:self.view])-10;for(NSDictionary *field in fields)if([field[@"directory"] boolValue]){__weak typeof(self) weak=self;form.directoryLoad=^(NSString *path,void(^done)(id,NSError *)){[weak request:@"GET" path:[@"/api/fs/list?path=" stringByAppendingString:E(path)] body:nil done:done];};}form.validate=^NSString *(NSDictionary *v){if([title isEqual:@"持续目标"]){if(![S(v[@"objective"]) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length)return @"目标内容不能为空";NSString *budget=S(v[@"tokenBudget"]);long long number=0;NSScanner *scanner=[NSScanner scannerWithString:budget];if(budget.length&&(![scanner scanLongLong:&number]||!scanner.isAtEnd||number<=0))return @"预算必须为正整数";}if([title isEqual:@"添加自定义模型"]&&!S(v[@"model"]).length)return @"请输入模型 ID";if(v[@"cwd"]&&![S(v[@"cwd"]) hasPrefix:@"/"])return @"请输入绝对工作目录";return nil;};if([title isEqual:@"会话权限"]){form.floating=YES;form.modalPresentationStyle=UIModalPresentationOverFullScreen;UINavigationController *nav=(id)self.presentedViewController;if([nav isKindOfClass:UINavigationController.class]&&[nav.topViewController isKindOfClass:LCForm.class]&&[((LCForm *)nav.topViewController).heading hasPrefix:@"执行设置"]){[nav pushViewController:form animated:NO];}else{[self presentViewController:form animated:NO completion:nil];}return form;}UINavigationController *nav=[[UINavigationController alloc]initWithRootViewController:form];nav.modalPresentationStyle=UIModalPresentationOverFullScreen;nav.view.backgroundColor=UIColor.clearColor;[self presentViewController:nav animated:YES completion:nil];return form;
}
- (void)selectModel {
 [self request:@"GET" path:[@"/api/models?profile=" stringByAppendingString:E(self.thread[@"profile"]?:self.profile)] body:nil done:^(id data,NSError *error){if(error){[self alert:error.localizedDescription];return;}UIAlertController *menu=[UIAlertController alertControllerWithTitle:@"模型" message:nil preferredStyle:UIAlertControllerStyleActionSheet];NSMutableArray *models=[NSMutableArray arrayWithObject:@{@"model":@"",@"displayName":@"Codex 默认模型"}];[models addObjectsFromArray:data?:@[]];for(NSDictionary *model in models)[menu addAction:[UIAlertAction actionWithTitle:S(model[@"displayName"]).length?model[@"displayName"]:S(model[@"model"]) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){self.model=S(model[@"model"]);self.effort=@"";self.serviceTier=@"";self.executionMode=@"";[self saveExecutionPreferences];[self.view setNeedsLayout];}]];[menu addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];menu.popoverPresentationController.sourceView=self.modelButton;menu.popoverPresentationController.sourceRect=self.modelButton.bounds;[self presentViewController:menu animated:YES completion:nil];}];
}
- (void)executionSettings {
 [self.view endEditing:YES];[self request:@"GET" path:[@"/api/models?profile=" stringByAppendingString:E(self.thread[@"profile"]?:self.profile)] body:nil done:^(id data,NSError *error){if(error){[self alert:error.localizedDescription];return;}
 NSMutableArray *efforts=[NSMutableArray arrayWithObject:@{@"label":@"沿用 Codex 设置",@"value":@""}],*tiers=[NSMutableArray arrayWithObjects:@{@"label":@"沿用 Codex 设置",@"value":@""},@{@"label":@"标准",@"value":@"default"},nil];NSString *selected=self.model.length?self.model:S(self.thread[@"runtimeSettings"][@"model"]);
 for(NSDictionary *model in data)if([model[@"model"] isEqual:selected]){for(NSDictionary *entry in model[@"supportedReasoningEfforts"])[efforts addObject:entry[@"reasoningEffort"]];if([model[@"isCustom"] boolValue]&&efforts.count==1)[efforts addObjectsFromArray:@[@"none",@"minimal",@"low",@"medium",@"high",@"xhigh",@"max",@"ultra",@"persistent"]];for(NSDictionary *tier in model[@"serviceTiers"])if(![tier[@"id"] isEqual:@"default"])[tiers addObject:@{@"label":S(tier[@"name"]),@"value":S(tier[@"id"])}];}
 NSDictionary *runtime=self.thread[@"runtimeSettings"];
 NSString *sandbox=@{@"read-only":@"只读",@"workspace-write":@"工作区可写",@"danger-full-access":@"完全访问"}[S(runtime[@"sandbox"])]?:@"沿用 Codex 设置";
 NSString *approval=@{@"on-request":@"按需审批",@"untrusted":@"不可信命令审批",@"never":@"不审批"}[S(runtime[@"approvalPolicy"])];
 NSString *permissionSummary=approval?[NSString stringWithFormat:@"%@ · %@",sandbox,approval]:sandbox;
 LCForm *form=[self form:@"执行设置 · 仅下一轮" fields:@[@{@"key":@"effort",@"label":@"推理强度",@"options":efforts},@{@"key":@"serviceTier",@"label":@"服务速度",@"options":tiers},@{@"key":@"mode",@"label":@"执行模式",@"options":@[@{@"label":@"沿用 Codex 设置",@"value":@""},@{@"label":@"执行",@"value":@"default"},@{@"label":@"计划（先讨论方案）",@"value":@"plan"}]},@{@"key":@"nextTurnNote",@"label":@"作用于下一轮；运行中的引导消息不会切换设置。自定义提供商以实际响应为准。",@"note":@YES},@{@"key":@"permissions",@"label":@"会话权限",@"summary":permissionSummary,@"action":^(LCForm *panel){[self permissions];}}] values:@{@"effort":self.effort?:@"",@"serviceTier":self.serviceTier?:@"",@"mode":self.executionMode?:@""} save:^(NSDictionary *values){}];
 form.changed=^(LCForm *panel,NSString *key){if(S(panel.values[@"mode"]).length&&!selected.length){panel.values[@"mode"]=@"";[panel.tableView reloadData];return;}self.effort=panel.values[@"effort"];self.serviceTier=panel.values[@"serviceTier"];self.executionMode=panel.values[@"mode"];if(self.executionMode.length&&!self.model.length)self.model=selected;[self saveExecutionPreferences];[self.view setNeedsLayout];};}];
}

- (void)permissions {if(!self.thread)return;NSDictionary *runtime=self.thread[@"runtimeSettings"];
 [self form:@"会话权限" fields:@[@{@"key":@"sandbox",@"label":@"沙箱",@"options":@[@{@"label":@"只读",@"value":@"read-only"},@{@"label":@"工作区可写",@"value":@"workspace-write"},@{@"label":@"完全访问",@"value":@"danger-full-access"}]},@{@"key":@"approvalPolicy",@"label":@"审批策略",@"options":@[@{@"label":@"按需审批",@"value":@"on-request"},@{@"label":@"不可信命令审批",@"value":@"untrusted"},@{@"label":@"不审批",@"value":@"never"}]}] values:@{@"sandbox":S(runtime[@"sandbox"]),@"approvalPolicy":S(runtime[@"approvalPolicy"])} save:^(NSDictionary *values){NSMutableDictionary *body=[NSMutableDictionary dictionary];for(NSString *key in @[@"sandbox",@"approvalPolicy"])if(S(values[key]).length)body[key]=values[key];[self request:@"PATCH" path:[NSString stringWithFormat:@"/api/threads/%@/permissions",E(self.thread[@"id"])] body:body done:^(id d,NSError *e){if(e)[self alert:e.localizedDescription];else[self open:self.thread];}];}];
}
- (NSString *)threadPath:(NSString *)suffix {return [NSString stringWithFormat:@"/api/threads/%@/%@",E(self.thread[@"id"]),suffix];}
- (void)readGoal {
 NSString *identifier=self.thread[@"id"];if(!identifier)return;[self request:@"GET" path:[self threadPath:@"goal"] body:nil done:^(id data,NSError *error){if(error||![identifier isEqual:self.thread[@"id"]])return;self.goalState=data;[self.view setNeedsLayout];}];
}
- (void)goal {[self openContext:@"goal"];}

- (void)queue {
 if(!self.thread)return;[self request:@"GET" path:[self threadPath:@"queue"] body:nil done:^(id data,NSError *error){if(error){[self alert:error.localizedDescription];return;}self.mode=@"queue";self.rows=data;self.title=@"排队指令";[self.table reloadData];[self.view setNeedsLayout];}];
}
- (void)queueEntry:(NSDictionary *)entry {
 [self form:@"编辑排队指令" fields:@[@{@"key":@"text",@"label":@"指令内容"},@{@"key":@"action",@"label":@"操作",@"options":@[@{@"label":@"保存修改",@"value":@"edit"},@{@"label":@"移除排队指令",@"value":@"delete"},@{@"label":@"上移",@"value":@"up"},@{@"label":@"下移",@"value":@"down"}]}] values:@{@"text":S(entry[@"text"]),@"action":@"edit"} save:^(NSDictionary *v){NSMutableDictionary *body=[@{@"action":v[@"action"],@"id":entry[@"id"],@"text":S(v[@"text"])} mutableCopy];if([@[@"up",@"down"] containsObject:v[@"action"]]){NSMutableArray *ids=[NSMutableArray array];for(NSDictionary *queued in self.rows)[ids addObject:queued[@"id"]];NSUInteger index=[ids indexOfObject:entry[@"id"]];NSInteger target=(NSInteger)index+([v[@"action"] isEqual:@"up"]?-1:1);if(index==NSNotFound||target<0||target>=(NSInteger)ids.count)return;[ids exchangeObjectAtIndex:index withObjectAtIndex:target];body=[@{@"action":@"reorder",@"ids":ids} mutableCopy];}[self request:@"PATCH" path:[self threadPath:@"queue"] body:body done:^(id data,NSError *error){if(error)[self alert:error.localizedDescription];else [self queue];}];}];
}
- (void)searchThreads {[self ask:@"搜索线程" value:self.searchTerm?:@"" secure:NO done:^(NSString *text){self.searchTerm=text;[self threads];}];}
- (void)newDirectory {[self ask:@"新建文件夹" value:@"" secure:NO done:^(NSString *name){[self request:@"POST" path:@"/api/fs/directories" body:@{@"parent":self.directory,@"name":name} done:^(id data,NSError *error){if(error)[self alert:error.localizedDescription];else [self files:self.directory];}];}];}
- (void)moreThreads {if(!self.nextCursor.length)return;NSString *cursor=self.nextCursor;[self request:@"GET" path:[NSString stringWithFormat:@"/api/threads?page=true&archived=%@&cursor=%@&search=%@",self.archived?@"true":@"false",E(cursor),E(self.searchTerm?:@"")] body:nil done:^(id data,NSError *error){if(error){[self alert:error.localizedDescription];return;}self.nextCursor=S(data[@"nextCursor"]);self.rows=[self.rows arrayByAddingObjectsFromArray:data[@"threads"]?:@[]];[self.table reloadData];}];}

- (void)continueThread {
 if(!self.thread)return;[self form:@"切换账号继续" fields:@[@{@"key":@"profile",@"label":@"目标账号",@"options":@[@{@"label":@"API 账号",@"value":@"api"},@{@"label":@"官方账号",@"value":@"official"}]},@{@"key":@"model",@"label":@"模型（留空使用默认）"},@{@"key":@"recentTurns",@"label":@"携带上下文",@"options":@[@{@"label":@"全部",@"value":@""},@{@"label":@"最近 30 轮",@"value":@"30"},@{@"label":@"最近 10 轮",@"value":@"10"},@{@"label":@"最近 1 轮",@"value":@"1"}]}] values:@{@"profile":self.thread[@"profile"]?:@"api",@"model":self.model?:@"",@"recentTurns":@""} save:^(NSDictionary *v){NSMutableDictionary *body=[@{@"profile":v[@"profile"]} mutableCopy];if(S(v[@"model"]).length)body[@"model"]=v[@"model"];if(S(v[@"recentTurns"]).length)body[@"recentTurns"]=@([v[@"recentTurns"] integerValue]);[self request:@"POST" path:[self threadPath:@"continue"] body:body done:^(id data,NSError *error){if(error){[self alert:error.localizedDescription];return;}[self open:data[@"thread"]];[self action:@{@"type":@"subscribe_thread",@"threadId":data[@"thread"][@"id"]}];}];}];
}
- (void)forkThread {[self request:@"POST" path:[self threadPath:@"fork"] body:[NSDictionary dictionary] done:^(id data,NSError *error){if(error)[self alert:error.localizedDescription];else{[self open:data[@"thread"]];[self action:@{@"type":@"subscribe_thread",@"threadId":data[@"thread"][@"id"]}];}}];}
- (void)threadOperation:(NSString *)operation {[self request:@"POST" path:[NSString stringWithFormat:@"/api/threads/%@/%@",E(self.thread[@"id"]),operation] body:[NSDictionary dictionary] done:^(id d,NSError *e){if(e)[self alert:e.localizedDescription];else [self threads];}];}
- (void)showMenu:(NSArray *)entries {if(self.childViewControllers.count)return;[self.view endEditing:YES];LCMenu *menu=[LCMenu new];menu.entries=entries;menu.dark=self.dark;menu.anchor=[self.moreButton convertRect:self.moreButton.bounds toView:self.view];[self addChildViewController:menu];menu.view.frame=self.view.bounds;menu.view.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;[self.view addSubview:menu.view];[menu didMoveToParentViewController:self];}
- (void)menu {NSMutableArray *entries=[NSMutableArray array];__weak typeof(self) weak=self;if(![self.mode isEqual:@"chat"]&&self.thread)[entries addObject:@{@"title":@"返回聊天",@"icon":@"message",@"action":^{[weak open:weak.thread];}}];if([self.mode isEqual:@"files"])[entries addObject:@{@"title":@"新建文件夹",@"icon":@"folder",@"action":^{[weak newDirectory];}}];
 if(self.thread&&self.lastSnapshot){[entries addObject:@{@"title":@"线程操作",@"icon":@"message",@"action":^{[weak threadMenu];}}];[entries addObject:@{@"title":@"目标控制",@"icon":@"target",@"action":^{[weak goal];}}];}
 [entries addObject:@{@"title":@"文件与上下文",@"icon":@"folder",@"action":^{[weak contextMenu];}}];[entries addObject:@{@"title":@"设置",@"icon":@"settings",@"action":^{[weak appSettings];}}];[self showMenu:entries];}
- (void)threadMenu {__weak typeof(self) weak=self;[self showMenu:@[@{@"title":@"重命名线程",@"action":^{[weak ask:@"线程名称" value:S(weak.thread[@"title"]) secure:NO done:^(NSString *name){[weak request:@"PATCH" path:[weak threadPath:@"name"] body:@{@"name":name} done:^(id d,NSError *e){if(e)[weak alert:e.localizedDescription];else [weak open:weak.thread];}];}];}},@{@"title":@"会话权限",@"action":^{[weak permissions];}},@{@"title":@"创建分支",@"action":^{[weak forkThread];}},@{@"title":@"切换账号续聊",@"action":^{[weak continueThread];}},@{@"title":@"归档 / 恢复",@"action":^{[weak threadOperation:[weak.thread[@"archived"] boolValue]?@"unarchive":@"archive"]; }},@{@"title":@"删除线程",@"destructive":@YES,@"action":^{[weak confirm:@"永久删除此线程？" message:@"此操作无法撤销" accept:@"删除" done:^{[weak threadOperation:@"delete"];}];}}]];}
- (void)confirm:(NSString *)title message:(NSString *)message accept:(NSString *)accept done:(void(^)(void))done {UIAlertController *a=[UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:accept style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){done();}]];[self presentViewController:a animated:YES completion:nil];}
- (void)contextMenu {[self openContext:@"plan"];}
- (void)openContext:(NSString *)tab {if(self.presentedViewController)return;[self.view endEditing:YES];LCContextPanel *panel=[LCContextPanel new];panel.snapshot=self.lastSnapshot?:@{@"thread":self.thread?:[NSDictionary dictionary]};panel.goalState=self.goalState;panel.selectedTab=tab;__weak typeof(self) weak=self;panel.request=^(NSString *method,NSString *path,id body,void(^done)(id,NSError *)){[weak request:method path:path body:body done:done];};panel.openFile=^(NSDictionary *file){[weak download:file];};panel.uploadFile=^(NSURL *file,NSString *directory,void(^done)(NSError *)){NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:[weak url:[NSString stringWithFormat:@"/api/fs/upload?path=%@&name=%@",E(directory),E(file.lastPathComponent)]]];request.HTTPMethod=@"POST";request.timeoutInterval=300;[request setValue:@"application/octet-stream" forHTTPHeaderField:@"Content-Type"];[[weak.session uploadTaskWithRequest:request fromFile:file completionHandler:^(NSData *data,NSURLResponse *response,NSError *error){NSInteger status=[(NSHTTPURLResponse *)response statusCode];if(!error&&(status<200||status>=300)){id json=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;NSString *message=[json isKindOfClass:NSDictionary.class]?S(json[@"error"][@"message"]):@"";error=[NSError errorWithDomain:@"NativeCodex" code:status userInfo:@{NSLocalizedDescriptionKey:message.length?message:@"文件上传失败"}];}dispatch_async(dispatch_get_main_queue(),^{done(error);});}] resume];};panel.goalChanged=^(id state){weak.goalState=state;[weak.view setNeedsLayout];};panel.modalPresentationStyle=UIModalPresentationOverFullScreen;self.contextPanel=panel;[self presentViewController:panel animated:YES completion:nil];}

- (void)appSettings {LCSettingsPanel *panel=[LCSettingsPanel new];__weak typeof(self) weak=self;panel.request=^(NSString *method,NSString *path,id body,void(^done)(id,NSError *)){[weak request:method path:path body:body done:done];};panel.themeChanged=^(BOOL dark){weak.dark=dark;[weak theme];};panel.serverChanged=^(NSString *server){[weak disconnect];weak.restoredSelection=YES;[weak clearStartupPreview];[NSUserDefaults.standardUserDefaults setObject:server forKey:@"serverURL"];[weak threads];};panel.cacheLimitChanged=^(NSUInteger mib,void(^done)(NSError *)){[weak setConversationCacheLimit:mib done:done];};panel.cacheSize=^(void(^done)(NSUInteger)){[weak conversationCacheSize:done];};panel.clearCache=^(void(^done)(NSError *)){weak.pauseCacheWrites=YES;[weak clearConversationCache:done];};panel.logout=^{weak.cacheAuthBlocked=YES;weak.sendAfterSync=nil;[weak clearStartupPreview];[weak request:@"POST" path:@"/api/auth/logout" body:[NSDictionary dictionary] done:^(id data,NSError *error){if(error){[weak alert:error.localizedDescription];return;}[weak disconnect];[weak clearStartupPreview];[NSUserDefaults.standardUserDefaults removeObjectForKey:@"nativeLastThread"];[NSUserDefaults.standardUserDefaults removeObjectForKey:@"nativeLastThreadServer"];[weak.drafts removeAllObjects];[weak.draftAttachments removeAllObjects];weak.input.text=@"";[weak.attachments removeAllObjects];[weak persistDrafts];[weak threads];}];};panel.modalPresentationStyle=UIModalPresentationOverFullScreen;[self presentViewController:panel animated:YES completion:nil];}

- (void)terminal {LCTerminal *terminal=[LCTerminal new];terminal.directory=S(self.thread[@"cwd"]).length?self.thread[@"cwd"]:self.directory;__weak typeof(self) weak=self;terminal.request=^(NSString *verb,NSString *path,id body,void(^done)(id,NSError *)){[weak request:verb path:path body:body done:done];};[self presentViewController:[[UINavigationController alloc]initWithRootViewController:terminal] animated:YES completion:nil];}
- (void)readOnlyPanel:(NSString *)title sections:(NSArray *)sections {LCForm *panel=[[LCForm alloc]initWithStyle:UITableViewStyleGrouped];panel.heading=title;panel.fields=sections;panel.values=[NSMutableDictionary dictionary];for(NSDictionary *entry in sections)panel.values[entry[@"key"]]=entry[@"value"]?:@"—";panel.readOnly=YES;UINavigationController *nav=[[UINavigationController alloc]initWithRootViewController:panel];nav.modalPresentationStyle=UIModalPresentationOverFullScreen;nav.view.backgroundColor=UIColor.clearColor;[self presentViewController:nav animated:YES completion:nil];}
- (void)changesPanel {NSMutableArray *sections=[NSMutableArray array];NSMutableArray *plan=[NSMutableArray array];for(NSDictionary *step in self.lastSnapshot[@"plan"])[plan addObject:[NSString stringWithFormat:@"%@ %@",[step[@"completed"] boolValue]?@"✓":@"○",S(step[@"text"])]];[sections addObject:@{@"key":@"plan",@"label":@"当前计划",@"value":plan.count?[plan componentsJoinedByString:@"\n"]:@"暂无计划"}];for(NSDictionary *file in self.lastSnapshot[@"changedFiles"]){NSString *path=S(file[@"path"]);__weak typeof(self) weak=self;[sections addObject:@{@"key":path,@"label":@"变更文件",@"value":[NSString stringWithFormat:@"%@  +%@ −%@",path,file[@"additions"]?:@0,file[@"deletions"]?:@0],@"action":^(LCForm *form){[form dismissViewControllerAnimated:YES completion:^{NSString *absolute=[path hasPrefix:@"/"]?path:[S(weak.thread[@"cwd"]) stringByAppendingPathComponent:path];[weak download:@{@"path":absolute,@"name":absolute.lastPathComponent}];}];}}];}if(S(self.lastSnapshot[@"diff"]).length)[sections addObject:@{@"key":@"diff",@"label":@"Diff",@"value":self.lastSnapshot[@"diff"]}];[self readOnlyPanel:@"计划与变更" sections:sections];}
- (void)usagePanel {NSMutableArray *sections=[NSMutableArray array];NSDictionary *usage=self.lastSnapshot[@"tokenUsage"];for(NSArray *entry in @[@[@"total",@"累计总量"],@[@"input",@"输入"],@[@"output",@"输出"],@[@"cachedInput",@"缓存输入"],@[@"reasoningOutput",@"推理输出"],@[@"modelContextWindow",@"模型容量"]]){id number=usage[entry[0]];[sections addObject:@{@"key":entry[0],@"label":entry[1],@"value":[number respondsToSelector:@selector(stringValue)]?[number stringValue]:@"未提供"}];}NSDictionary *runtime=self.thread[@"runtimeSettings"];for(NSArray *entry in @[@[@"model",@"当前模型"],@[@"modelProvider",@"提供商"],@[@"effort",@"推理强度"],@[@"serviceTier",@"速度"],@[@"mode",@"执行模式"],@[@"sandbox",@"沙箱"],@[@"approvalPolicy",@"审批策略"]])[sections addObject:@{@"key":[@"runtime-" stringByAppendingString:entry[0]],@"label":entry[1],@"value":S(runtime[entry[0]]).length?runtime[entry[0]]:@"未提供"}];__weak typeof(self) weak=self;[sections addObject:@{@"key":@"compact",@"label":@"压缩上下文",@"value":@"压缩上下文…",@"action":^(LCForm *form){[form dismissViewControllerAnimated:YES completion:^{[weak confirm:@"压缩上下文？" message:@"整理模型上下文，不撤销文件修改。" accept:@"压缩" done:^{[weak request:@"POST" path:[weak threadPath:@"compact"] body:[NSDictionary dictionary] done:^(id d,NSError *e){if(e)[weak alert:e.localizedDescription];else[weak open:weak.thread];}];}];}];}}];[self readOnlyPanel:@"上下文用量" sections:sections];}
- (void)runtimePanel {[self request:@"GET" path:[@"/api/runtime/status?threadId=" stringByAppendingString:E(S(self.thread[@"id"]))] body:nil done:^(id data,NSError *error){if(error){[self alert:error.localizedDescription];return;}NSMutableArray *sections=[NSMutableArray array];for(NSArray *entry in @[@[@"mcp",@"MCP 服务器"],@[@"skills",@"Skills"],@[@"plugins",@"已安装插件"],@[@"hooks",@"Hooks"]]){NSDictionary *section=data[entry[0]];NSMutableArray *lines=[NSMutableArray array];for(NSDictionary *item in section[@"entries"])[lines addObject:[NSString stringWithFormat:@"%@  %@\n%@",S(item[@"name"]),S(item[@"status"]),S(item[@"description"])]];[sections addObject:@{@"key":entry[0],@"label":entry[1],@"value":lines.count?[lines componentsJoinedByString:@"\n\n"]:S(section[@"error"]).length?section[@"error"]:@"当前没有条目"}];}for(NSDictionary *quota in data[@"quotas"][@"entries"]){NSMutableArray *lines=[NSMutableArray array];for(NSString *key in @[@"primary",@"secondary"]){NSDictionary *window=quota[key];if([window isKindOfClass:NSDictionary.class])[lines addObject:[NSString stringWithFormat:@"剩余 %.0f%% · 已用 %.0f%%",MAX(0,100-[window[@"usedPercent"] doubleValue]),[window[@"usedPercent"] doubleValue]]];}[sections addObject:@{@"key":[@"quota-" stringByAppendingString:S(quota[@"id"])],@"label":S(quota[@"name"]),@"value":[lines componentsJoinedByString:@"\n"]}];}[self readOnlyPanel:@"账户与能力状态" sections:sections];}];}
- (void)officialAccount {[self request:@"GET" path:@"/api/profiles" body:nil done:^(id data,NSError *error){if(error){[self alert:error.localizedDescription];return;}NSDictionary *official=data[@"official"];__weak typeof(self) weak=self;[self readOnlyPanel:@"官方账号" sections:@[@{@"key":@"status",@"label":@"登录状态",@"value":[official[@"signedIn"] boolValue]?@"已登录":@"未登录"},@{@"key":@"login",@"label":@"官方设备登录",@"value":@"在 Safari 登录…",@"action":^(LCForm *form){[form dismissViewControllerAnimated:YES completion:^{[weak request:@"POST" path:@"/api/profiles/official/login/start" body:[NSDictionary dictionary] done:^(id result,NSError *e){if(e){[weak alert:e.localizedDescription];return;}NSURL *url=[NSURL URLWithString:S(result[@"verificationUrl"])];if(![url.scheme isEqual:@"https"]||![url.host isEqual:@"auth.openai.com"]){[weak alert:@"服务器未返回有效的官方登录地址"];return;}[weak confirm:@"官方设备登录" message:[NSString stringWithFormat:@"验证码：%@",S(result[@"userCode"])] accept:@"打开 Safari" done:^{LCOpenURL(url);}];}];}];}}]];}];}
- (void)addCustomModel {
 [self form:@"添加自定义模型" fields:@[@{@"key":@"model",@"label":@"模型 ID"},@{@"key":@"displayName",@"label":@"显示名称"}] values:[NSDictionary dictionary] save:^(NSDictionary *v){[self request:@"POST" path:@"/api/models/custom" body:v done:^(id data,NSError *error){if(error)[self alert:error.localizedDescription];else{self.model=S(data[@"model"]);[self.view setNeedsLayout];}}];}];
}
- (void)customModel {
 [self request:@"GET" path:@"/api/models?profile=api" body:nil done:^(id models,NSError *error){if(error){[self alert:error.localizedDescription];return;}NSMutableArray *entries=[NSMutableArray array];__weak typeof(self) weak=self;
 [entries addObject:@{@"title":@"添加自定义模型",@"action":^{[weak addCustomModel];}}];
 for(NSDictionary *model in models)if([model[@"isCustom"] boolValue]){NSString *identifier=S(model[@"model"]);[entries addObject:@{@"title":[@"删除 · " stringByAppendingString:(S(model[@"displayName"]).length?model[@"displayName"]:identifier)],@"destructive":@YES,@"action":^{[weak confirm:@"删除自定义模型？" message:identifier accept:@"删除" done:^{[weak request:@"DELETE" path:@"/api/models/custom" body:@{@"model":identifier} done:^(id data,NSError *e){if(e)[weak alert:e.localizedDescription];else if([weak.model isEqual:identifier]){weak.model=nil;[weak.view setNeedsLayout];}}];}];}}];}
 [self showMenu:entries];}];
}

- (UIStatusBarStyle)preferredStatusBarStyle {return self.dark?UIStatusBarStyleLightContent:UIStatusBarStyleDefault;}
- (void)theme {BOOL themeChanged=!self.themeApplied||self.appliedDark!=self.dark;self.themeApplied=YES;self.appliedDark=self.dark;[self.themeButton setImage:LCIcon(self.dark?@"sun":@"moon",[UIColor colorWithRed:.48 green:.53 blue:.60 alpha:1]) forState:UIControlStateNormal];self.status.textColor=self.dark?[UIColor colorWithRed:.57 green:.60 blue:.65 alpha:1]:[UIColor colorWithRed:.41 green:.45 blue:.51 alpha:1];[self setNeedsStatusBarAppearanceUpdate];[self.view setNeedsLayout];self.view.backgroundColor=self.dark?[UIColor colorWithRed:16/255. green:17/255. blue:20/255. alpha:1]:[UIColor colorWithRed:238/255. green:241/255. blue:244/255. alpha:1];self.table.backgroundColor=self.wallpaper.image&&!self.wallpaper.hidden?UIColor.clearColor:self.view.backgroundColor;self.input.backgroundColor=self.dark?[UIColor colorWithRed:26/255. green:29/255. blue:35/255. alpha:1]:UIColor.whiteColor;self.input.textColor=self.dark?UIColor.whiteColor:UIColor.darkTextColor;self.navigationController.navigationBar.barStyle=self.dark?UIBarStyleBlack:UIBarStyleDefault;if(themeChanged&&self.table){
  NSArray<NSIndexPath *> *visible=[self.table.indexPathsForVisibleRows filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSIndexPath *path, NSDictionary *unused){return path.row < self.rows.count;}]];
  if(visible.count){
   NSIndexPath *anchor=[visible sortedArrayUsingSelector:@selector(compare:)].firstObject;
   CGFloat inset=self.table.contentOffset.y-CGRectGetMinY([self.table rectForRowAtIndexPath:anchor]);
   self.preserveTimelinePosition=YES;
   [UIView performWithoutAnimation:^{
    [self.table reloadRowsAtIndexPaths:visible withRowAnimation:UITableViewRowAnimationNone];
    [self.table layoutIfNeeded];
    CGFloat y=CGRectGetMinY([self.table rectForRowAtIndexPath:anchor])+inset;
    [self.table setContentOffset:CGPointMake(0,MAX(0,MIN(y,self.table.contentSize.height-self.table.bounds.size.height))) animated:NO];
   }];
  }
 }}
- (void)keyboard:(NSNotification *)n {CGRect screen=[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];CGRect r=[self.view convertRect:screen fromCoordinateSpace:self.view.window.screen.coordinateSpace];self.keyboardTop=CGRectIntersectsRect(self.view.bounds,r)?CGRectGetMinY(r):CGFLOAT_MAX;[UIView animateWithDuration:[n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] delay:0 options:([n.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue]<<16)|UIViewAnimationOptionBeginFromCurrentState animations:^{[self.view setNeedsLayout];[self.view layoutIfNeeded];} completion:nil];}
- (void)viewDidLayoutSubviews {
 [super viewDidLayoutSubviews];CGFloat w=self.view.bounds.size.width;CGFloat top=self.topLayoutGuide.length;BOOL chat=[self.mode isEqual:@"chat"];BOOL followBottom=!self.showingStartupPreview&&![self timelineGestureActive]&&!self.preserveTimelinePosition && self.table.contentSize.height-self.table.contentOffset.y-self.table.bounds.size.height<40;self.preserveTimelinePosition=NO;CGFloat headerHeight=56;NSDictionary *goal=[self.goalState[@"goal"] isKindOfClass:NSDictionary.class]?self.goalState[@"goal"]:nil;CGFloat goalHeight=chat&&goal?32:0;self.goalBanner.hidden=goalHeight==0;self.goalBanner.frame=CGRectMake(0,top+headerHeight+32,w,goalHeight);
 self.goalBanner.backgroundColor=self.dark?[UIColor colorWithRed:.10 green:.12 blue:.15 alpha:1]:[UIColor colorWithRed:.98 green:.986 blue:.993 alpha:1];
 self.goalBanner.contentEdgeInsets=UIEdgeInsetsMake(0,12,0,12);
 self.goalBanner.titleEdgeInsets=UIEdgeInsetsMake(0,6,0,0);
 [self.goalBanner setImage:LCIcon(@"target",LCInk(self.dark)) forState:UIControlStateNormal];
 self.goalBorder.hidden=self.goalBanner.hidden;self.goalBorder.backgroundColor=LCLine(self.dark);
 self.goalBorder.frame=CGRectMake(0,CGRectGetMaxY(self.goalBanner.frame)-.5,w,.5);
 self.goalBanner.titleLabel.lineBreakMode=NSLineBreakByTruncatingTail;[self.goalBanner setTitleColor:self.dark?[UIColor colorWithWhite:.7 alpha:1]:[UIColor colorWithRed:.38 green:.43 blue:.50 alpha:1] forState:UIControlStateNormal];[self.goalBanner setTitle:[NSString stringWithFormat:@"%@  %@",[goal[@"status"] isEqual:@"paused"]?@"已暂停":[goal[@"status"] isEqual:@"active"]?@"进行中":S(goal[@"status"]),S(goal[@"objective"])] forState:UIControlStateNormal];
 self.header.frame=CGRectMake(0,top,w,headerHeight);self.menuButton.frame=CGRectMake(8,6,42,44);self.heading.frame=CGRectMake(49,6,MAX(0,w-135),44);self.themeButton.frame=CGRectMake(w-86,6,40,44);self.moreButton.frame=CGRectMake(w-44,6,40,44);
 self.headerBorder.frame=CGRectMake(0,top+headerHeight-.5,w,.5);
 self.headerBorder.backgroundColor=LCLine(self.dark);
 NSString *title=self.title?:@"Retro";NSMutableAttributedString *heading=[[NSMutableAttributedString alloc]initWithString:[@"WORKSPACE\n" stringByAppendingString:title] attributes:@{NSFontAttributeName:[UIFont boldSystemFontOfSize:14],NSForegroundColorAttributeName:self.dark?UIColor.whiteColor:UIColor.darkTextColor}];[heading addAttributes:@{NSFontAttributeName:[UIFont boldSystemFontOfSize:8],NSForegroundColorAttributeName:UIColor.grayColor,NSKernAttributeName:@1.5} range:NSMakeRange(0,9)];self.heading.attributedText=heading;
 CGFloat editExtra=self.editingItemID?26:0;CGFloat extra=((self.attachments.count||self.uploadsInFlight)?24:0)+editExtra;LCLayout layout=LCComputeLayout(self.view.bounds.size.height,top,self.bottomLayoutGuide.length,self.keyboardTop,chat,goal!=nil);layout.composerY-=extra;layout.composerHeight+=extra;layout.timelineHeight=MAX(0,layout.timelineHeight-extra);CGFloat approvalHeight=chat&&self.approvalBanner.request?MIN(126,MAX(0,layout.timelineHeight-24)):0;layout.timelineHeight=MAX(0,layout.timelineHeight-approvalHeight-(approvalHeight?8:0));self.approvalBanner.hidden=approvalHeight==0;self.approvalBanner.dark=self.dark;[self.approvalBanner render];self.approvalBanner.frame=CGRectMake(8,layout.composerY-approvalHeight-8,w-16,approvalHeight);
 CGFloat metaY = top + headerHeight;
 CGFloat statusWidth = chat ? MIN(ceil([self.status sizeThatFits:CGSizeMake(CGFLOAT_MAX, 32)].width), floor(w * .30)) : MAX(0, w - 24);
 self.status.frame = CGRectMake(12, metaY, statusWidth, 32);
 UIColor *muted=LCInk(self.dark);
 BOOL running=[@[@"running",@"waiting_approval",@"waiting_input"] containsObject:self.thread[@"status"]?:@""];
 self.status.textColor=chat&&running?(self.dark?[UIColor colorWithRed:.96 green:.70 blue:.35 alpha:1]:[UIColor colorWithRed:.63 green:.34 blue:.07 alpha:1]):muted;
 self.status.lineBreakMode = NSLineBreakByTruncatingTail;
 self.profileButton.hidden = !chat;self.profileButton.enabled=self.lastSnapshot!=nil;
 [self.profileButton setTitle:[self.thread[@"profile"] isEqual:@"official"] ? @"官方账号 ⇄" : @"API 账号 ⇄" forState:UIControlStateNormal];
 CGFloat accountX = CGRectGetMaxX(self.status.frame) + 8;
 CGFloat accountWidth = MAX(64, ceil([self.profileButton.titleLabel sizeThatFits:CGSizeMake(CGFLOAT_MAX, 24)].width) + 20);
 self.profileButton.frame = CGRectMake(accountX, metaY + 4, accountWidth, 24);
 self.profileButton.layer.cornerRadius = 12;
 self.profileButton.layer.borderColor = [UIColor colorWithRed:.65 green:.73 blue:.83 alpha:1].CGColor;
 [self.profileButton setTitleColor:[UIColor colorWithRed:.25 green:.42 blue:.61 alpha:1] forState:UIControlStateNormal];
 self.workspacePath.hidden = !chat;
 self.workspacePath.textColor = muted;
 NSString *cwd = S(self.thread[@"cwd"]);
 self.workspacePath.text = cwd;
 CGFloat pathX = CGRectGetMaxX(self.profileButton.frame) + 8;
 self.workspaceIcon.hidden=!chat||!cwd.length;self.workspaceIcon.image=LCIcon(@"folder",muted);
 self.workspaceIcon.frame=CGRectMake(pathX,metaY,16,32);
 self.workspacePath.frame = CGRectMake(pathX+19, metaY, MAX(0, w - pathX - 31), 32);
 self.metaBorder.frame=CGRectMake(0,top+headerHeight+31.5,w,.5);self.metaBorder.backgroundColor=self.dark?[UIColor colorWithWhite:.2 alpha:1]:[UIColor colorWithWhite:.83 alpha:1];self.table.separatorStyle=chat?UITableViewCellSeparatorStyleNone:UITableViewCellSeparatorStyleSingleLine;self.table.frame=CGRectMake(0,layout.timelineY,w,layout.timelineHeight);
 self.jumpPanel.hidden=!chat||!self.rows.count||layout.timelineHeight<104;self.jumpPanel.frame=CGRectMake(w-46,MAX(layout.timelineY,layout.composerY-approvalHeight-104),34,92);self.jumpUpButton.frame=CGRectMake(0,0,34,34);self.jumpCount.frame=CGRectMake(0,34,34,24);self.jumpDownButton.frame=CGRectMake(0,58,34,34);self.latestButton.frame=CGRectMake(CGRectGetMinX(self.jumpPanel.frame)-74,CGRectGetMaxY(self.jumpPanel.frame)-30,64,28);
 self.latestButton.hidden=YES;[self scrollViewDidScroll:self.table];
 self.composer.hidden=!chat;self.composer.frame=CGRectMake(8,layout.composerY,w-16,layout.composerHeight);self.composer.layer.cornerRadius=10;self.composer.layer.borderWidth=1;self.composer.layer.borderColor=(self.dark?[UIColor colorWithRed:.20 green:.23 blue:.28 alpha:1]:[UIColor colorWithRed:.81 green:.84 blue:.88 alpha:1]).CGColor;self.composer.backgroundColor=self.input.backgroundColor;
 UILabel *settingsLabel=[self.settingsButton viewWithTag:201];NSMutableArray *summary=[NSMutableArray array];if(self.executionMode.length)[summary addObject:[self.executionMode isEqual:@"plan"]?@"计划":@"执行"];if(self.effort.length)[summary addObject:self.effort];if(self.serviceTier.length)[summary addObject:[self.serviceTier isEqual:@"default"]?@"标准":self.serviceTier];settingsLabel.text=summary.count?[summary componentsJoinedByString:@" · "]:@"执行设置";settingsLabel.lineBreakMode=NSLineBreakByTruncatingTail;
 self.input.layer.borderWidth=0;self.input.frame=CGRectMake(8,3+editExtra,w-48,48);self.editingChip.hidden=!self.editingItemID;self.editingChip.frame=CGRectMake(12,0,w-48,26);self.attachButton.enabled=!self.editingItemID;self.modelButton.enabled=!self.editingItemID;self.settingsButton.enabled=!self.editingItemID;self.placeholder.text=self.editingItemID?@"编辑最近一次消息并重新发送…":[self.thread[@"status"] isEqual:@"running"]?([self.thread[@"activitySource"] isEqual:@"external"]?@"另一个窗口正在运行，发送后排队…":@"追加指令，指导 Codex 继续工作…"):@"描述你想让 Codex 完成的工作…";self.placeholder.frame=CGRectMake(5,8,w-64,24);self.placeholder.hidden=self.input.text.length>0;
 self.attachmentChip.hidden=!self.attachments.count&&!self.uploadsInFlight;self.attachmentChip.frame=CGRectMake(12,48+editExtra,w-56,24);[self.attachmentChip setTitle:self.uploadsInFlight?self.uploadProgress:[NSString stringWithFormat:@"%@ ×  · 共 %lu 个附件",S([self.attachments firstObject][@"name"]),(unsigned long)self.attachments.count] forState:UIControlStateNormal];CGFloat cw=self.composer.bounds.size.width,y=51+extra;
 self.attachButton.frame=CGRectMake(5,y,26,32);
 self.sendButton.frame=CGRectMake(cw-37,y+2,29,29);
 self.stopButton.frame=CGRectMake(cw-70,y+2,29,29);
 self.stopButton.hidden=!running;
 self.stopButton.backgroundColor=[UIColor colorWithRed:74/255. green:41/255. blue:43/255. alpha:1];
 [self.stopButton setImage:LCIcon(@"stop-fill",[UIColor colorWithRed:239/255. green:157/255. blue:157/255. alpha:1]) forState:UIControlStateNormal];
 self.stopButton.accessibilityLabel=@"停止";
 self.sendButton.accessibilityLabel=self.sendAfterSync?@"取消待发送":@"发送";
 self.sendButton.backgroundColor=self.dark?[UIColor colorWithRed:232/255. green:237/255. blue:245/255. alpha:1]:
                                          [UIColor colorWithRed:37/255. green:42/255. blue:50/255. alpha:1];
 UIColor *sendInk=self.dark?[UIColor colorWithRed:17/255. green:19/255. blue:24/255. alpha:1]:UIColor.whiteColor;
 [self.sendButton setImage:LCIcon(self.sendAfterSync?@"close":@"send",sendInk) forState:UIControlStateNormal];
 if(self.sendAfterSync){self.status.text=@"同步后发送";self.status.accessibilityLabel=@"消息将在会话同步后发送，点输入框右侧可取消";}
 else self.status.accessibilityLabel=nil;
 self.sendButton.enabled=self.thread&&!self.cacheAuthBlocked&&!self.awaitingAcknowledgement&&!self.uploadsInFlight&&([self.input.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length||self.attachments.count);
 self.sendButton.alpha=self.sendButton.enabled?1:.5;
 NSString *selected=self.model.length?self.model:S(self.thread[@"runtimeSettings"][@"model"]);
 if([selected.lowercaseString isEqual:@"gpt-6.2-sol"])selected=@"GPT-6.2-Sol";
 NSString *modelTitle=[NSString stringWithFormat:@"%@  ⌄",selected.length?selected:@"模型"];
 CGFloat toolLimit=CGRectGetMinX(running?self.stopButton.frame:self.sendButton.frame)-7;
 CGFloat modelWidth=MIN(MAX(65,ceil([modelTitle sizeWithAttributes:@{NSFontAttributeName:self.modelButton.titleLabel.font}].width)+29),MAX(65,toolLimit-94));
 self.modelButton.frame=CGRectMake(32,y,modelWidth,32);
 self.modelButton.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeft;
 self.modelButton.contentEdgeInsets=UIEdgeInsetsMake(0,4,0,6);
 self.modelButton.titleEdgeInsets=UIEdgeInsetsMake(0,4,0,0);
 [self.modelButton setTitle:modelTitle forState:UIControlStateNormal];
 [self.modelButton setImage:LCIcon(@"chip",muted) forState:UIControlStateNormal];
 [self.modelButton setTitleColor:muted forState:UIControlStateNormal];
 CGFloat settingsX=CGRectGetMaxX(self.modelButton.frame)+2;
 self.settingsButton.frame=CGRectMake(settingsX,y,MAX(0,MIN(100,toolLimit-settingsX)),32);
 self.settingsButton.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeft;
 self.settingsButton.imageEdgeInsets=UIEdgeInsetsMake(0,4,0,0);
 settingsLabel.frame=CGRectMake(22,0,MAX(0,self.settingsButton.bounds.size.width-22),32);
 settingsLabel.hidden=settingsLabel.bounds.size.width<42;
 self.settingsButton.accessibilityLabel=@"执行设置";
 BOOL geometryChanged=!CGRectEqualToRect(self.lastTimelineFrame,self.table.frame);self.lastTimelineFrame=self.table.frame;
 if(followBottom&&chat&&geometryChanged){[self.table layoutIfNeeded];NSInteger rendered=[self.table numberOfRowsInSection:0];if(rendered>0&&rendered==self.rows.count)[self.table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:rendered-1 inSection:0] atScrollPosition:UITableViewScrollPositionBottom animated:NO];}
}
@end
