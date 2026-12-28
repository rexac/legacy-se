#import <UIKit/UIKit.h>

// The iOS 10 developer disk provides a single XCTest framework.
@interface XCTestConfiguration : NSObject
@property (nonatomic, copy) NSUUID *sessionIdentifier;
@property (nonatomic, copy) NSURL *testBundleURL;
@property (nonatomic, copy) NSString *productModuleName;
@property (nonatomic, copy) NSString *targetApplicationBundleID;
@property (nonatomic, copy) NSString *targetApplicationPath;
@property (nonatomic) BOOL initializeForUITesting;
@property (nonatomic) BOOL testsMustRunOnMainThread;
@property (nonatomic) BOOL reportResultsToIDE;
+ (void)setActiveTestConfiguration:(XCTestConfiguration *)configuration;
@end

@interface XCTestDriver : NSObject
+ (instancetype)sharedTestDriver;
- (void)runTestConfiguration:(XCTestConfiguration *)configuration completionHandler:(void (^)(void))completion;
@end

@interface LegacyTestDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation LegacyTestDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options
{
    (void)application;
    (void)options;
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [UIViewController new];
    [self.window makeKeyAndVisible];

    NSDictionary *env = NSProcessInfo.processInfo.environment;
    if (!env[@"XCTestSessionIdentifier"] || !env[@"LegacyTargetID"] || !env[@"LegacyTargetPath"])
        return YES;
    NSUUID *session = [[NSUUID alloc] initWithUUIDString:env[@"XCTestSessionIdentifier"]];
    if (!session)
        return YES;
    XCTestConfiguration *config = [XCTestConfiguration new];
    config.sessionIdentifier = session;
    config.testBundleURL = [NSBundle.mainBundle.builtInPlugInsURL URLByAppendingPathComponent:@"LegacySE.xctest"];
    config.productModuleName = @"LegacySE";
    config.targetApplicationBundleID = env[@"LegacyTargetID"];
    config.targetApplicationPath = env[@"LegacyTargetPath"];
    config.initializeForUITesting = YES;
    config.testsMustRunOnMainThread = YES;
    config.reportResultsToIDE = YES;
    [XCTestConfiguration setActiveTestConfiguration:config];
    // The iOS 10 driver spins the main run loop waiting for Accessibility replies.
    // Start from a timer so that the main dispatch queue can still service them.
    [self performSelector:@selector(runPlan:) withObject:config afterDelay:0.1];
    return YES;
}


- (void)runPlan:(XCTestConfiguration *)config
{
    if (![[NSBundle bundleWithURL:config.testBundleURL] load]) {
        NSLog(@"[LegacySETests] Failed to load test bundle");
        return;
    }
    NSLog(@"[LegacySETests] Starting test plan");
    [[XCTestDriver sharedTestDriver] runTestConfiguration:config completionHandler:^{
        NSLog(@"[LegacySETests] Test plan finished");
    }];
}
@end

int main(int argc, char **argv)
{
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(LegacyTestDelegate.class));
    }
}
