#import <UIKit/UIKit.h>
NSAttributedString *LCRichText(NSString *source,BOOL dark);

NSAttributedString *LCRichTextWithInvalidation(NSString *source,BOOL dark,void(^ready)(void));

NSArray *LCMarkdownImages(NSString *source);

NSAttributedString *LCRichTextWithWidth(NSString *source,BOOL dark,CGFloat width,void(^ready)(void));

@interface LCFileLinkTextView : UITextView
@property(nonatomic,copy) void (^openFileLink)(NSURL *url);
@end
