#import <UIKit/UIKit.h>
@interface LCForm : UIViewController <UITableViewDataSource,UITableViewDelegate,UITextViewDelegate,UITextFieldDelegate>
@property(nonatomic,strong) UITableView *tableView;
@property(nonatomic,strong) NSArray<NSDictionary *> *fields;
@property(nonatomic,strong) NSMutableDictionary *values;
@property(nonatomic,copy) void(^save)(NSDictionary *values);
@property(nonatomic,copy) void(^commit)(NSDictionary *values,void(^done)(NSError *error));
@property(nonatomic,copy) NSString *heading;
@property(nonatomic) BOOL readOnly;
@property(nonatomic) BOOL embedded;
@property(nonatomic) BOOL floating;
@property(nonatomic) CGFloat anchorBottom;
@property(nonatomic,copy) NSString *(^validate)(NSDictionary *values);
@property(nonatomic,copy) void(^changed)(LCForm *form,NSString *key);
@property(nonatomic,copy) void(^directoryLoad)(NSString *,void(^)(id,NSError *));
- (instancetype)initWithStyle:(UITableViewStyle)style;
@end
