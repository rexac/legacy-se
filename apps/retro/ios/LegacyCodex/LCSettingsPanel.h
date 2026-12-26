#import <UIKit/UIKit.h>
@interface LCSettingsPanel : UIViewController
@property(nonatomic,copy) void(^request)(NSString *,NSString *,id,void(^)(id,NSError *));
@property(nonatomic,copy) void(^themeChanged)(BOOL);
@property(nonatomic,copy) void(^serverChanged)(NSString *);
@property(nonatomic,copy) void(^logout)(void);
@property(nonatomic,copy) void(^cacheLimitChanged)(NSUInteger,void(^)(NSError *));
@property(nonatomic,copy) void(^cacheSize)(void(^)(NSUInteger));
@property(nonatomic,copy) void(^clearCache)(void(^)(NSError *));
@end
