#import <UIKit/UIKit.h>
@interface LCFolderPicker : UITableViewController
@property(nonatomic,copy) NSString *path;
@property(nonatomic,copy) void(^load)(NSString *,void(^)(id,NSError *));
@property(nonatomic,copy) void(^choose)(NSString *);
@end
