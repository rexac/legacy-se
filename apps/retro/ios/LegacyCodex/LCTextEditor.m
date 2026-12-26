#import "LCTextEditor.h"
@interface LCTextEditor ()
@property(nonatomic,strong) UITextView *input;
@end
@implementation LCTextEditor
- (void)viewDidLoad {[super viewDidLoad];self.input=[[UITextView alloc]initWithFrame:self.view.bounds];self.input.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;self.input.font=[UIFont systemFontOfSize:15];self.input.text=self.initialText;self.input.textContainerInset=UIEdgeInsetsMake(16,12,24,12);BOOL dark=[NSUserDefaults.standardUserDefaults boolForKey:@"nativeDarkTheme"];self.input.backgroundColor=dark?[UIColor colorWithWhite:.08 alpha:1]:UIColor.whiteColor;self.input.textColor=dark?[UIColor colorWithWhite:.88 alpha:1]:UIColor.darkTextColor;[self.view addSubview:self.input];self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc]initWithTitle:@"完成" style:UIBarButtonItemStyleDone target:self action:@selector(done)];[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];}
- (void)keyboard:(NSNotification *)n {CGRect frame=[self.view convertRect:[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromCoordinateSpace:self.view.window.screen.coordinateSpace];CGFloat inset=CGRectIntersectsRect(frame,self.view.bounds)?MAX(0,self.view.bounds.size.height-CGRectGetMinY(frame)):0;self.input.contentInset=UIEdgeInsetsMake(0,0,inset,0);self.input.scrollIndicatorInsets=self.input.contentInset;[self.input scrollRangeToVisible:self.input.selectedRange];}
- (void)done {if(self.save)self.save(self.input.text?:@"");[self.navigationController popViewControllerAnimated:YES];}
- (void)dealloc {[NSNotificationCenter.defaultCenter removeObserver:self];}
@end
