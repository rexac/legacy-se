#import "LCAppDelegate.h"
#import "LCViewController.h"
#if NATIVE_CODEX_PREVIEW
#import "LCPreviewAudit.h"
@interface LCDesktopScene : UIResponder <UIWindowSceneDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation LCDesktopScene
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
 NSArray *arguments=NSProcessInfo.processInfo.arguments;
 if([arguments containsObject:@"--audit"]||[arguments containsObject:@"--audit-login"])[NSUserDefaults.standardUserDefaults removeObjectForKey:@"nativeLastThread"];
 if([arguments containsObject:@"--audit-login"])for(NSHTTPCookie *cookie in [NSHTTPCookieStorage.sharedHTTPCookieStorage cookiesForURL:[NSURL URLWithString:@"http://127.0.0.1:18889"]])[NSHTTPCookieStorage.sharedHTTPCookieStorage deleteCookie:cookie];
 if([arguments containsObject:@"--audit-resume"]||[arguments containsObject:@"--audit"]){
  NSHTTPCookie *cookie=[NSHTTPCookie cookieWithProperties:@{NSHTTPCookieName:@"preview_session",NSHTTPCookieValue:@"fixture",NSHTTPCookieDomain:@"127.0.0.1",NSHTTPCookiePath:@"/",NSHTTPCookieExpires:[NSDate dateWithTimeIntervalSinceNow:3600]}];
  if(cookie)[NSHTTPCookieStorage.sharedHTTPCookieStorage setCookie:cookie];
  if([arguments containsObject:@"--audit-resume"])[NSUserDefaults.standardUserDefaults setObject:@"preview-research" forKey:@"nativeLastThread"];
  [NSUserDefaults.standardUserDefaults setObject:@"http://127.0.0.1:18889" forKey:@"nativeLastThreadServer"];
 }UITableView.appearance.sectionHeaderTopPadding=0;UIWindowScene *windowScene=(UIWindowScene *)scene;windowScene.sizeRestrictions.minimumSize=CGSizeMake(320,568);windowScene.sizeRestrictions.maximumSize=CGSizeMake(320,568);self.window=[[UIWindow alloc]initWithWindowScene:windowScene];self.window.rootViewController=[[UINavigationController alloc]initWithRootViewController:[LCViewController new]];[self.window makeKeyAndVisible];LCStartPreviewAudit(self.window);
}
@end
#endif
@implementation LCAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{@"nativeWallpaperEnabled": @YES}];
    NSString *settingsPath = [NSBundle.mainBundle pathForResource:@"Root" ofType:@"plist" inDirectory:@"Settings.bundle"];
    for (NSDictionary *setting in [NSDictionary dictionaryWithContentsOfFile:settingsPath][@"PreferenceSpecifiers"]) {
        if ([setting[@"Key"] isEqual:@"serverURL"]) {
            [NSUserDefaults.standardUserDefaults registerDefaults:@{@"serverURL": setting[@"DefaultValue"]}];
            break;
        }
    }
#if NATIVE_CODEX_PREVIEW
    [[NSUserDefaults standardUserDefaults] setObject:@"http://127.0.0.1:18889" forKey:@"serverURL"];
    return YES;
#else
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[LCViewController new]];
    [self.window makeKeyAndVisible];
    return YES;
#endif
}
#if NATIVE_CODEX_PREVIEW
- (UISceneConfiguration *)application:(UIApplication *)app configurationForConnectingSceneSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {UISceneConfiguration *config=[[UISceneConfiguration alloc]initWithName:@"Preview" sessionRole:session.role];config.delegateClass=LCDesktopScene.class;return config;}
#endif
@end
