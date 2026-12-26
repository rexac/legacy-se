#import <UIKit/UIKit.h>
@interface LCMenu : UIViewController <UITableViewDataSource,UITableViewDelegate>
@property(nonatomic,strong) NSArray *entries;
@property(nonatomic,copy) NSString *heading;
@property(nonatomic) CGRect anchor;
@property(nonatomic) BOOL dark;
@end
