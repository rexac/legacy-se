// SPDX-License-Identifier: GPL-3.0-only
#import <UIKit/UIKit.h>
#import "HostNavigation.h"

static NSString *const LSPreferencesPath = @"/var/mobile/Library/Preferences/com.rexac.legacy-se.yozora.plist";

typedef void (^LSPolicyReply)(BOOL allow);
typedef void (^LSRequestPolicy)(NSURLRequest *, LSActionDetails, BOOL mainFrame,
                               NSURL *source, NSURL *origin, NSURL *originalURL, LSPolicyReply);
typedef void (^LSResponsePolicy)(NSURLResponse *, NSURLRequest *, BOOL mainFrame, BOOL supported, LSPolicyReply);

@interface LSEngineView : UIView
- (instancetype)initWithFrame:(CGRect)frame privateStore:(id)store;
- (void)resetUserScripts;
- (void)addUserScript:(NSString *)source atEnd:(BOOL)atEnd mainFrameOnly:(BOOL)mainOnly;
@property(nonatomic, readonly) NSURL *URL;
@property(nonatomic, readonly) NSURL *documentOrigin;
@property(nonatomic, readonly) NSString *title;
@property(nonatomic, readonly) BOOL canGoBack;
@property(nonatomic, readonly) BOOL canGoForward;
@property(nonatomic, readonly) BOOL loading;
@property(nonatomic, readonly) double progress;
@property(nonatomic, copy) void (^navigationEvent)(LSNavigationEvent event, NSError *error);
@property(nonatomic, copy) void (^stateChanged)(LSEngineView *page);
@property(nonatomic, copy) LSRequestPolicy requestPolicy;
@property(nonatomic, copy) LSResponsePolicy responsePolicy;
@property(nonatomic, copy) NSString *customUserAgent;
@property(nonatomic, copy) NSArray<NSString *> *handlerNames;
@property(nonatomic, copy) void (^scriptMessage)(NSString *name, id body, NSURL *address, NSURL *origin, BOOL mainFrame);
- (BOOL)loadRequest:(NSURLRequest *)request;
- (BOOL)loadHTML:(NSString *)html baseURL:(NSURL *)URL;
- (BOOL)loadData:(NSData *)bytes type:(NSString *)type encoding:(NSString *)encoding baseURL:(NSURL *)URL;
- (void)evaluateScript:(NSString *)script completion:(void (^)(id, NSError *))completion;
- (NSString *)evaluateString:(NSString *)script;
@property(nonatomic, copy) void (^historyCommitted)(NSUInteger index, NSUInteger count, BOOL traversal, NSURL *initial, NSURL *url);
@property(nonatomic, copy) void (^historyTitleChanged)(NSString *title);
- (BOOL)goToOffset:(int)offset;
- (BOOL)goBack;
- (BOOL)goForward;
- (BOOL)reload;
- (void)stopLoading;
@end
