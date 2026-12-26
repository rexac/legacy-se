#import <UIKit/UIKit.h>
@interface LCGoalPanel : UIViewController
@property(nonatomic) BOOL embedded;
@property(nonatomic,strong) NSDictionary *state;
@property(nonatomic,copy) void(^request)(NSString *,NSDictionary *,void(^)(id,NSError *));
@property(nonatomic,copy) void(^changed)(NSDictionary *);
@end
