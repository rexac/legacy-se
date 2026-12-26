#import <UIKit/UIKit.h>
@interface LCContextPanel : UIViewController
@property(nonatomic,strong) NSDictionary *snapshot;
@property(nonatomic,strong) NSDictionary *goalState;
@property(nonatomic,copy) NSString *selectedTab;
@property(nonatomic,copy) void(^request)(NSString *,NSString *,id,void(^)(id,NSError *));
@property(nonatomic,copy) void(^uploadFile)(NSURL *,NSString *,void(^)(NSError *));
@property(nonatomic,copy) void(^openFile)(NSDictionary *);
@property(nonatomic,copy) void(^goalChanged)(id);
@end
