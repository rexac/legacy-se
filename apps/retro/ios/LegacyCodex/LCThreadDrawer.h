#import <UIKit/UIKit.h>
@interface LCThreadDrawer : UIViewController <UITableViewDataSource,UITableViewDelegate,UISearchBarDelegate>
@property(nonatomic,strong) id initialPage;
@property(nonatomic,copy) void (^load)(NSString *,NSString *,BOOL,void(^)(id,NSError *));
@property(nonatomic,copy) void (^choose)(NSDictionary *);
@property(nonatomic,copy) void (^createThread)(void);
@property(nonatomic,copy) void (^closed)(void);
@property(nonatomic) BOOL dark;
@property(nonatomic,copy) NSString *selectedThreadID;
@property(nonatomic) BOOL archived;
@property(nonatomic,copy) void(^settings)(void);
@property(nonatomic,copy) void(^refreshIndex)(BOOL,void(^)(NSError *));
@end
