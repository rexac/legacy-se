#import <UIKit/UIKit.h>
@interface LCApprovalBanner : UIView
@property(nonatomic,strong) NSDictionary *request;
@property(nonatomic) BOOL dark;
@property(nonatomic,copy) void(^respond)(BOOL accepted);
@property(nonatomic,copy) void(^details)(void);
- (void)render;
@end
