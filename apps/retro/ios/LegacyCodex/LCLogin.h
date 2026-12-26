#import <UIKit/UIKit.h>
@interface LCLogin : UIViewController <UITextFieldDelegate>
@property(nonatomic,copy) NSString *serverAddress;
@property(nonatomic,copy) void(^authenticate)(NSString *server,NSString *password,void(^done)(NSError *));
@property(nonatomic,copy) void(^completed)(NSString *server);
@end
