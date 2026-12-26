#import <UIKit/UIKit.h>
@interface LCTextEditor : UIViewController
@property(nonatomic,copy) NSString *initialText;
@property(nonatomic,copy) void(^save)(NSString *);
@end
