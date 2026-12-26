#import <UIKit/UIKit.h>
@interface LCPreview : UIViewController <UIScrollViewDelegate,UITextViewDelegate>
@property(nonatomic,strong) NSURL *fileURL;
@property(nonatomic,strong) UIImage *image;
@property(nonatomic,copy) NSString *sourceText;
@property(nonatomic,copy) NSString *displayName;
@property(nonatomic,copy) NSString *remotePath;
@property(nonatomic) NSUInteger initialPage;
@property(nonatomic) NSUInteger initialLine;
@property(nonatomic,copy) void(^loadImage)(NSString *,void(^)(UIImage *));
@property(nonatomic,copy) void(^openLink)(NSURL *);
@end
