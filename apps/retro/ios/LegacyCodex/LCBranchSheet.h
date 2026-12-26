#import <UIKit/UIKit.h>
@interface LCBranchSheet : UIViewController
@property BOOL dark;
@property BOOL keepTurn;
@property(nonatomic,copy) NSString *excerpt;
@property(nonatomic,copy) void (^submit)(BOOL keepTurn,void (^done)(NSString *error));
@end
