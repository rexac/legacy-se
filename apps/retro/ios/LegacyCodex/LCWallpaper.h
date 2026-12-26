#import <UIKit/UIKit.h>
@interface LCWallpaper : UIImageView
@property(nonatomic,copy) void(^changed)(void);
@property(nonatomic,copy) NSString *status;
- (void)refresh;
- (void)applyPreferences;
@end
