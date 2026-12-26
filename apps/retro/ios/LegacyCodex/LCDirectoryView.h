#import <UIKit/UIKit.h>
@interface LCDirectoryView : UIView <UITableViewDataSource,UITableViewDelegate,UITextFieldDelegate>
@property(nonatomic,copy) NSString *path;
@property(nonatomic) BOOL includesFiles;
@property(nonatomic,copy) void(^openFile)(NSDictionary *);
@property(nonatomic,copy) void(^load)(NSString *,void(^)(id,NSError *));
@property(nonatomic,copy) void(^changed)(NSString *);
- (void)refresh;
@end
