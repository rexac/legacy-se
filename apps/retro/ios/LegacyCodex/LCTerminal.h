#import <UIKit/UIKit.h>
@interface LCTerminal : UIViewController
@property(nonatomic,copy) NSString *directory;
@property(nonatomic) BOOL embedded;
@property(nonatomic,copy) void(^request)(NSString *,NSString *,id,void(^)(id,NSError *));
@end
