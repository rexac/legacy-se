#import <UIKit/UIKit.h>

@interface XCTestExpectation : NSObject
- (void)fulfill;
@end

@interface XCTestCase : NSObject
- (void)recordFailureWithDescription:(NSString *)description inFile:(NSString *)file atLine:(NSUInteger)line expected:(BOOL)expected;
- (XCTestExpectation *)expectationWithDescription:(NSString *)description;
- (void)waitForExpectationsWithTimeout:(NSTimeInterval)timeout handler:(void (^)(NSError *))handler;
@end

typedef void (^LegacyEventCompletion)(id event, NSError *error);

@interface XCEventGenerator : NSObject
+ (instancetype)sharedGenerator;
- (NSTimeInterval)tapAtPoint:(CGPoint)point orientation:(UIInterfaceOrientation)orientation
                       handler:(LegacyEventCompletion)handler;
- (NSTimeInterval)tapAtTouchLocations:(NSArray<NSValue *> *)locations numberOfTaps:(NSUInteger)count
                          orientation:(UIInterfaceOrientation)orientation handler:(LegacyEventCompletion)handler;
- (NSTimeInterval)pressAtPoint:(CGPoint)start forDuration:(NSTimeInterval)duration liftAtPoint:(CGPoint)end
                      velocity:(CGFloat)velocity orientation:(UIInterfaceOrientation)orientation
                          name:(NSString *)name handler:(LegacyEventCompletion)handler;
@end

@interface XCUIApplication : NSObject
@property (nonatomic) pid_t processID;
@property (nonatomic) NSUInteger state;
@property (nonatomic, readonly) NSString *bundleID;
@property (nonatomic, readonly) UIInterfaceOrientation interfaceOrientation;
@end

@interface XCElementSnapshot : NSObject
@property (nonatomic, readonly) CGRect frame;
@end

@interface XCAccessibilityElement : NSObject
@property (nonatomic, readonly) pid_t processIdentifier;
@end

@interface XCAXClient_iOS : NSObject
+ (instancetype)sharedClient;
- (NSArray<XCAccessibilityElement *> *)activeApplications;
- (XCElementSnapshot *)snapshotForApplication:(XCUIApplication *)app attributeList:(NSArray *)attributes
                                  parameters:(NSDictionary *)parameters;
@end

@interface LegacyInteraction : XCTestCase
@property (nonatomic, strong) XCUIApplication *target;
@end

@implementation LegacyInteraction
- (void)testInteraction
{
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    NSString *session = env[@"XCTestSessionIdentifier"];
    NSURL *directory = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *commandURL = [directory URLByAppendingPathComponent:[session stringByAppendingString:@".plist"]];
    while (YES) {
        NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:180];
        NSData *data = nil;
        while (limit.timeIntervalSinceNow > 0 && !(data = [NSData dataWithContentsOfURL:commandURL]))
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
        id command = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
        if (![command isKindOfClass:NSDictionary.class] || ![env[@"LegacyTargetID"] isEqualToString:command[@"target"]]) {
            [self recordFailureWithDescription:@"Missing USB test command" inFile:@"Interaction.m" atLine:__LINE__ expected:YES];
            return;
        }
        BOOL finish = [command[@"finish"] isEqual:@YES];
        if (!finish && ![self performCommand:command])
            return;
        if (![NSFileManager.defaultManager removeItemAtURL:commandURL error:NULL]) {
            [self recordFailureWithDescription:@"Command acknowledgement failed" inFile:@"Interaction.m" atLine:__LINE__ expected:YES];
            return;
        }
        if (finish)
            return;
    }
}

- (BOOL)performCommand:(NSDictionary *)command
{
    NSNumber *pid = command[@"pid"];
    NSArray *points = command[@"points"];
    if (![pid isKindOfClass:NSNumber.class] || pid.intValue <= 0 || ![points isKindOfClass:NSArray.class] ||
        (points.count != 0 && points.count != 2 && points.count != 3 && points.count != 4)) {
        [self recordFailureWithDescription:@"Invalid USB test command" inFile:@"Interaction.m" atLine:__LINE__ expected:YES];
        return NO;
    }
    // Keep the configured application identity throughout the test. appWithPID:
    // synthesizes a local.pid.* bundle ID that loses foreground tracking after a tap.
    if (!self.target) {
        self.target = [XCUIApplication new];
        self.target.processID = pid.intValue;
        self.target.state = 2; // Running in the iOS 10 XCTest framework.
    }
    XCUIApplication *app = self.target;
    XCAXClient_iOS *client = [XCAXClient_iOS sharedClient];
    XCAccessibilityElement *front = client.activeApplications.firstObject;
    if (front.processIdentifier != pid.intValue || app.processID != pid.intValue ||
        ![app.bundleID isEqualToString:command[@"target"]]) {
        [self recordFailureWithDescription:@"Test target is unavailable" inFile:@"Interaction.m" atLine:__LINE__ expected:YES];
        return NO;
    }
    for (NSNumber *coordinate in points) {
        if (![coordinate isKindOfClass:NSNumber.class] || !(coordinate.doubleValue >= 0 && coordinate.doubleValue <= 1)) {
            [self recordFailureWithDescription:@"Point outside application" inFile:@"Interaction.m" atLine:__LINE__ expected:YES];
            return NO;
        }
    }
    UIInterfaceOrientation orientation = app.interfaceOrientation;
#if __IPHONE_OS_VERSION_MIN_REQUIRED < 100000
    // On iOS 9 a full accessibility tree can time out even for Settings. The SE
    // has one screen and each test target occupies it in the foreground.
    // The USB client checks the hardware model before starting the test. The
    // runner itself can be letterboxed, so its own window is not a reference.
    BOOL landscape = UIInterfaceOrientationIsLandscape(orientation);
    CGRect frame = landscape ? CGRectMake(0, 0, 568, 320) : CGRectMake(0, 0, 320, 568);
#else
    XCElementSnapshot *snapshot = [client snapshotForApplication:app attributeList:nil parameters:nil];
    CGRect frame = snapshot.frame;
#endif
    front = client.activeApplications.firstObject;
    if (front.processIdentifier != pid.intValue || CGRectIsEmpty(frame) || orientation == UIInterfaceOrientationUnknown) {
        [self recordFailureWithDescription:@"Target window changed" inFile:@"Interaction.m" atLine:__LINE__ expected:YES];
        return NO;
    }
    if (!points.count)
        return YES;
    CGPoint (^position)(NSUInteger) = ^CGPoint(NSUInteger index) {
        return CGPointMake(frame.origin.x + [points[index] doubleValue] * (frame.size.width - 1),
                           frame.origin.y + [points[index + 1] doubleValue] * (frame.size.height - 1));
    };
    // Use the verified foreground window for both endpoints. An iOS 10 coordinate
    // query can still refer to the previous snapshot after presenting a sheet.
    XCTestExpectation *sent = [self expectationWithDescription:@"Gesture delivered"];
    __block BOOL delivered = NO;
    LegacyEventCompletion completion = ^(id event, NSError *error) {
#if __IPHONE_OS_VERSION_MIN_REQUIRED < 100000
        // iOS 9 can acknowledge a delivered gesture without an event object.
        (void)event;
        delivered = error == nil;
#else
        delivered = event != nil && error == nil;
#endif
        [sent fulfill];
    };
    XCEventGenerator *generator = [XCEventGenerator sharedGenerator];
    if (points.count == 3)
        [generator pressAtPoint:position(0) forDuration:[points[2] doubleValue] liftAtPoint:position(0) velocity:480
                   orientation:orientation name:@"Hold" handler:completion];
    else if (points.count == 4)
        [generator pressAtPoint:position(0) forDuration:0.1 liftAtPoint:position(2) velocity:480
                   orientation:orientation name:@"Drag" handler:completion];
    else {
#if __IPHONE_OS_VERSION_MIN_REQUIRED < 100000
        [generator tapAtPoint:position(0) orientation:orientation handler:completion];
#else
        [generator tapAtTouchLocations:@[[NSValue valueWithCGPoint:position(0)]] numberOfTaps:1
                           orientation:orientation handler:completion];
#endif
    }
    [self waitForExpectationsWithTimeout:10 handler:nil];
    if (!delivered)
        [self recordFailureWithDescription:@"Gesture delivery failed" inFile:@"Interaction.m" atLine:__LINE__ expected:YES];
    return delivered;
}
@end
