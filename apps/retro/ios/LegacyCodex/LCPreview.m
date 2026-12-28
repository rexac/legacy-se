#import "LCPreview.h"
#import "LCRichText.h"
#import "LCIcon.h"
#import <QuartzCore/QuartzCore.h>
#import <QuickLook/QuickLook.h>
#import <AVKit/AVKit.h>
#import <AVFoundation/AVFoundation.h>
@interface LCPDFPage : UIView
@property(nonatomic) CGPDFDocumentRef document;
@property(nonatomic) NSUInteger pageNumber;
@property(nonatomic) BOOL dark;
@end

@implementation LCPDFPage
+ (Class)layerClass {return CATiledLayer.class;}

- (instancetype)initWithDocument:(CGPDFDocumentRef)document number:(NSUInteger)number dark:(BOOL)dark {
 if((self=[super initWithFrame:CGRectZero])){
  self.document=CGPDFDocumentRetain(document);
  self.pageNumber=number;
  self.dark=dark;
  CATiledLayer *layer=(CATiledLayer *)self.layer;
  layer.levelsOfDetail=4;
  layer.levelsOfDetailBias=3;
  layer.tileSize=CGSizeMake(512,512);
  self.backgroundColor=dark?[UIColor colorWithWhite:.056 alpha:1]:UIColor.whiteColor;
 }
 return self;
}

- (void)drawRect:(CGRect)rect {
 CGContextRef context=UIGraphicsGetCurrentContext();
 CGRect bounds=self.bounds;
 CGContextSetGrayFillColor(context,1,1);
 CGContextFillRect(context,rect);

 CGPDFPageRef page=CGPDFDocumentGetPage(self.document,self.pageNumber);
 if(page){
  CGContextSaveGState(context);
  CGContextTranslateCTM(context,0,CGRectGetHeight(bounds));
  CGContextScaleCTM(context,1,-1);
  CGContextConcatCTM(context,CGPDFPageGetDrawingTransform(page,kCGPDFMediaBox,bounds,0,true));
  CGContextDrawPDFPage(context,page);
  CGContextRestoreGState(context);
 }

 if(self.dark){
  // Invert the finished tile so scanned pages and vector text use the same palette.
  CGContextSaveGState(context);
  CGContextSetBlendMode(context,kCGBlendModeDifference);
  CGContextSetGrayFillColor(context,1,1);
  CGContextFillRect(context,rect);
  CGContextSetBlendMode(context,kCGBlendModeNormal);
  CGContextSetGrayFillColor(context,.40,.14);
  CGContextFillRect(context,rect);
  CGContextRestoreGState(context);
 }
}

- (void)dealloc {if(self.document)CGPDFDocumentRelease(self.document);}
@end

@interface LCPreview () <QLPreviewControllerDataSource>
@property(nonatomic,strong) AVPlayerViewController *player;
@property(nonatomic,strong) UIView *header;
@property(nonatomic,strong) UILabel *titleLabel;
@property(nonatomic,strong) UILabel *pathLabel;
@property(nonatomic,strong) UIButton *closeButton;
@property(nonatomic,strong) UIButton *shareButton;
@property(nonatomic,strong) UIScrollView *scroll;
@property(nonatomic,strong) UIView *canvas;
@property(nonatomic,strong) UITextView *text;
@property(nonatomic,strong) UILabel *pageLabel;
@property(nonatomic,strong) UIButton *previous;
@property(nonatomic,strong) UIButton *next;
@property(nonatomic,strong) NSMutableArray *pages;
@property(nonatomic) CGPDFDocumentRef document;
@property(nonatomic) CGFloat lastWidth;
@property(nonatomic) BOOL dark;
@property(nonatomic) BOOL appliedInitialPosition;
@property(nonatomic) BOOL askedPDFPassword;
@property(nonatomic,copy) NSString *markdownSource;
@property(nonatomic,strong) NSMutableDictionary *markdownImages;
@property(nonatomic,strong) NSMutableSet *imageRequests;
@end
@implementation LCPreview
- (instancetype)init {
 if((self=[super initWithNibName:nil bundle:nil])){
  self.modalPresentationStyle=UIModalPresentationOverFullScreen;
  self.modalPresentationCapturesStatusBarAppearance=YES;
 }
 return self;
}
- (UIStatusBarStyle)preferredStatusBarStyle {return self.dark?UIStatusBarStyleLightContent:UIStatusBarStyleDefault;}
- (UIColor *)secondaryInk {return self.dark?[UIColor colorWithWhite:.65 alpha:1]:[UIColor colorWithWhite:.40 alpha:1];}
- (void)viewDidLoad {[super viewDidLoad];self.view.tintColor=[UIColor colorWithRed:.45 green:.64 blue:.9 alpha:1];self.dark=[NSUserDefaults.standardUserDefaults boolForKey:@"nativeDarkTheme"];self.view.backgroundColor=self.dark?[UIColor colorWithWhite:.065 alpha:1]:[UIColor colorWithRed:.933 green:.945 blue:.957 alpha:1];self.header=[UIView new];self.header.backgroundColor=self.dark?[UIColor colorWithWhite:.1 alpha:1]:UIColor.whiteColor;[self.view addSubview:self.header];self.titleLabel=[UILabel new];self.titleLabel.text=self.displayName?:self.fileURL.lastPathComponent;self.titleLabel.font=[UIFont boldSystemFontOfSize:13];self.titleLabel.textColor=self.dark?UIColor.whiteColor:UIColor.darkTextColor;[self.header addSubview:self.titleLabel];self.pathLabel=[UILabel new];self.pathLabel.text=self.remotePath;self.pathLabel.font=[UIFont systemFontOfSize:9];self.pathLabel.textColor=[self secondaryInk];[self.header addSubview:self.pathLabel];self.closeButton=[UIButton buttonWithType:UIButtonTypeSystem];[self.closeButton setImage:LCIcon(@"close",[self secondaryInk]) forState:UIControlStateNormal];[self.closeButton addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];[self.header addSubview:self.closeButton];self.shareButton=[UIButton buttonWithType:UIButtonTypeSystem];[self.shareButton setTitle:@"导出" forState:UIControlStateNormal];self.shareButton.titleLabel.font=[UIFont systemFontOfSize:11];[self.shareButton addTarget:self action:@selector(share) forControlEvents:UIControlEventTouchUpInside];[self.header addSubview:self.shareButton];if([@[@"mp4",@"mov",@"m4v",@"m4a",@"mp3",@"wav",@"aac",@"aiff"] containsObject:self.fileURL.pathExtension.lowercaseString]){self.player=[AVPlayerViewController new];self.player.player=[AVPlayer playerWithURL:self.fileURL];[self addChildViewController:self.player];[self.view addSubview:self.player.view];[self.player didMoveToParentViewController:self];return;}if([self.fileURL.pathExtension.lowercaseString isEqual:@"pdf"])self.document=CGPDFDocumentCreateWithURL((__bridge CFURLRef)self.fileURL);if(self.document&&CGPDFDocumentIsEncrypted(self.document)&&!CGPDFDocumentIsUnlocked(self.document)){[self showText:@"此 PDF 已加密。可输入密码打开，或导出到其他阅读器。" markdown:NO];return;}
 if(self.document){[self buildPDFPages];}
 else {NSData *bytes=self.fileURL?[NSData dataWithContentsOfURL:self.fileURL options:NSDataReadingMappedIfSafe error:nil]:nil;UIImage *image=self.image?:[UIImage imageWithData:bytes];if(image){self.scroll=[UIScrollView new];self.scroll.indicatorStyle=self.dark?UIScrollViewIndicatorStyleWhite:UIScrollViewIndicatorStyleDefault;self.scroll.delegate=self;self.scroll.minimumZoomScale=1;self.scroll.maximumZoomScale=4;UIImageView *view=[[UIImageView alloc]initWithImage:image];view.contentMode=UIViewContentModeScaleAspectFit;self.canvas=view;[self.scroll addSubview:view];[self.view addSubview:self.scroll];}else{NSString *text=self.sourceText?:[[NSString alloc]initWithData:bytes encoding:NSUTF8StringEncoding];if(text)[self showText:text markdown:[@[@"md",@"markdown"] containsObject:self.fileURL.pathExtension.lowercaseString]];else{[self showText:@"此格式可通过导出，在其他原生应用中打开。" markdown:NO];UIButton *open=[UIButton buttonWithType:UIButtonTypeSystem];[open setTitle:@"使用系统预览打开" forState:UIControlStateNormal];[open addTarget:self action:@selector(systemPreview) forControlEvents:UIControlEventTouchUpInside];open.frame=CGRectMake(20,140,220,44);[self.view addSubview:open];}}}}
- (void)buildPDFPages {self.scroll=[UIScrollView new];self.scroll.indicatorStyle=self.dark?UIScrollViewIndicatorStyleWhite:UIScrollViewIndicatorStyleDefault;self.scroll.delegate=self;self.scroll.minimumZoomScale=1;self.scroll.maximumZoomScale=4;self.canvas=[UIView new];[self.scroll addSubview:self.canvas];[self.view addSubview:self.scroll];self.pages=[NSMutableArray array];NSUInteger count=CGPDFDocumentGetNumberOfPages(self.document);for(NSUInteger i=1;i<=count;i++){LCPDFPage *page=[[LCPDFPage alloc]initWithDocument:self.document number:i dark:self.dark];[self.canvas addSubview:page];[self.pages addObject:page];}self.pageLabel=[UILabel new];self.pageLabel.font=[UIFont systemFontOfSize:11];self.pageLabel.textColor=[self secondaryInk];self.pageLabel.textAlignment=NSTextAlignmentCenter;[self.view addSubview:self.pageLabel];self.previous=[UIButton buttonWithType:UIButtonTypeSystem];[self.previous setTitle:@"上一页" forState:UIControlStateNormal];self.previous.titleLabel.font=[UIFont systemFontOfSize:11];[self.previous addTarget:self action:@selector(previousPage) forControlEvents:UIControlEventTouchUpInside];[self.view addSubview:self.previous];self.next=[UIButton buttonWithType:UIButtonTypeSystem];[self.next setTitle:@"下一页" forState:UIControlStateNormal];self.next.titleLabel.font=[UIFont systemFontOfSize:11];[self.next addTarget:self action:@selector(nextPage) forControlEvents:UIControlEventTouchUpInside];[self.view addSubview:self.next];self.lastWidth=0;self.appliedInitialPosition=NO;[self.view setNeedsLayout];}
- (void)viewDidAppear:(BOOL)animated {[super viewDidAppear:animated];if(self.document&&CGPDFDocumentIsEncrypted(self.document)&&!CGPDFDocumentIsUnlocked(self.document)&&!self.askedPDFPassword){self.askedPDFPassword=YES;[self askPDFPassword:NO];}}
- (void)askPDFPassword:(BOOL)failed {UIAlertController *alert=[UIAlertController alertControllerWithTitle:failed?@"密码不正确":@"此 PDF 需要密码" message:@"密码仅用于打开当前文件。" preferredStyle:UIAlertControllerStyleAlert];[alert addTextFieldWithConfigurationHandler:^(UITextField *field){field.secureTextEntry=YES;field.placeholder=@"PDF 密码";}];[alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];[alert addAction:[UIAlertAction actionWithTitle:@"打开" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){NSString *password=alert.textFields.firstObject.text?:@"";BOOL opened=CGPDFDocumentUnlockWithPassword(self.document,password.UTF8String);alert.textFields.firstObject.text=@"";if(opened){[self.text removeFromSuperview];self.text=nil;[self buildPDFPages];}else [self askPDFPassword:YES];}]];[self presentViewController:alert animated:YES completion:nil];}
- (NSString *)resolvedImagePath:(NSString *)value {NSURL *url=[NSURL URLWithString:value];if(url.scheme.length)return value;return [url.path hasPrefix:@"/"]?url.path:[[self.remotePath stringByDeletingLastPathComponent] stringByAppendingPathComponent:url.path].stringByStandardizingPath;}
- (void)renderMarkdown {NSString *source=self.markdownSource;if(!source)return;if(!self.markdownImages)self.markdownImages=[NSMutableDictionary dictionary];if(!self.imageRequests)self.imageRequests=[NSMutableSet set];NSArray *images=LCMarkdownImages(source);NSMutableString *text=[source mutableCopy];for(NSInteger i=(NSInteger)images.count-1;i>=0;i--)[text replaceCharactersInRange:[images[i][@"range"] rangeValue] withString:[NSString stringWithFormat:@"⟦previewimage%ld⟧",(long)i]];__weak typeof(self) weak=self;CGFloat width=MAX(40,self.view.bounds.size.width-42);NSMutableAttributedString *rendered=[LCRichTextWithWidth(text,self.dark,width,^{[weak renderMarkdown];}) mutableCopy];for(NSUInteger i=0;i<images.count;i++){NSString *path=[self resolvedImagePath:images[i][@"target"]],*marker=[NSString stringWithFormat:@"⟦previewimage%lu⟧",(unsigned long)i];UIImage *image=self.markdownImages[path];if(!image&&[path hasPrefix:@"data:image/"]&&path.length<16*1024*1024){NSRange comma=[path rangeOfString:@","];if(comma.location!=NSNotFound){image=[UIImage imageWithData:[[NSData alloc]initWithBase64EncodedString:[path substringFromIndex:comma.location+1] options:NSDataBase64DecodingIgnoreUnknownCharacters]];if(image)self.markdownImages[path]=image;}}NSRange range=[rendered.string rangeOfString:marker];if(range.location==NSNotFound)continue;if(image){CGFloat w=MIN(width,image.size.width);NSTextAttachment *attachment=[NSTextAttachment new];attachment.image=image;attachment.bounds=CGRectMake(0,0,w,w*image.size.height/MAX(1,image.size.width));NSMutableAttributedString *linked=[[NSAttributedString attributedStringWithAttachment:attachment] mutableCopy];if(![path hasPrefix:@"data:"]){NSString *link=[path hasPrefix:@"/"]?[@"sandbox:" stringByAppendingString:[path stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet]]:path;[linked addAttribute:NSLinkAttributeName value:link range:NSMakeRange(0,linked.length)];}[rendered replaceCharactersInRange:range withAttributedString:linked];}else{[rendered replaceCharactersInRange:range withString:[NSString stringWithFormat:@"图片：%@",images[i][@"label"]?:@""]];if(self.loadImage&&![self.imageRequests containsObject:path]){[self.imageRequests addObject:path];self.loadImage(path,^(UIImage *loaded){if(loaded){weak.markdownImages[path]=loaded;[weak renderMarkdown];}});}}}self.text.attributedText=rendered;}
- (void)showText:(NSString *)source markdown:(BOOL)markdown {LCFileLinkTextView *textView=[[LCFileLinkTextView alloc] initWithFrame:CGRectZero textContainer:nil];
 __weak typeof(self) owner=self;
 textView.openFileLink=^(NSURL *url){[owner handleTextLink:url];};
 self.text=textView;self.text.indicatorStyle=self.dark?UIScrollViewIndicatorStyleWhite:UIScrollViewIndicatorStyleDefault;self.text.editable=NO;self.text.delegate=self;self.text.backgroundColor=UIColor.clearColor;self.text.textColor=self.dark?[UIColor colorWithWhite:.85 alpha:1]:UIColor.darkTextColor;self.text.textContainerInset=UIEdgeInsetsMake(18,16,40,16);[self.view addSubview:self.text];if(markdown){self.markdownSource=source;[self renderMarkdown];}else{self.text.font=[UIFont fontWithName:@"Menlo" size:11];self.text.text=source;}}
- (void)viewDidLayoutSubviews {[super viewDidLayoutSubviews];CGFloat w=self.view.bounds.size.width,h=self.view.bounds.size.height,top=self.topLayoutGuide.length;self.header.frame=CGRectMake(0,top,w,58);self.titleLabel.frame=CGRectMake(14,8,w-108,22);self.pathLabel.frame=CGRectMake(14,31,w-108,16);self.shareButton.frame=CGRectMake(w-90,7,42,44);self.closeButton.frame=CGRectMake(w-46,7,40,44);CGFloat footer=self.document?36:0;self.player.view.frame=CGRectMake(0,top+58,w,h-top-58);self.scroll.frame=CGRectMake(0,top+58,w,h-top-58-footer);self.text.frame=CGRectMake(0,top+58,w,h-top-58);self.previous.frame=CGRectMake(8,h-36,72,36);self.pageLabel.frame=CGRectMake(80,h-36,w-160,36);self.next.frame=CGRectMake(w-80,h-36,72,36);if(self.lastWidth!=w){self.lastWidth=w;if(self.markdownSource)[self renderMarkdown];self.scroll.zoomScale=1;CGFloat y=12;if(self.pages){for(LCPDFPage *page in self.pages){CGRect media=CGPDFPageGetBoxRect(CGPDFDocumentGetPage(self.document,page.pageNumber),kCGPDFMediaBox);CGFloat pageHeight=(w-24)*media.size.height/MAX(1,media.size.width);page.frame=CGRectMake(12,y,w-24,pageHeight);[page setNeedsDisplay];y+=pageHeight+12;}self.canvas.frame=CGRectMake(0,0,w,y);}else if([self.canvas isKindOfClass:UIImageView.class]){UIImage *image=((UIImageView *)self.canvas).image;self.canvas.frame=CGRectMake(0,0,w,w*image.size.height/MAX(1,image.size.width));}self.scroll.contentSize=self.canvas.bounds.size;}if(!self.appliedInitialPosition){self.appliedInitialPosition=YES;if(self.initialPage&&self.pages.count){NSUInteger page=MIN(self.pages.count-1,self.initialPage-1);[self.scroll setContentOffset:CGPointMake(0,MAX(0,CGRectGetMinY([self.pages[page] frame])-12)) animated:NO];}if(self.initialLine&&self.text.text.length){NSUInteger line=1,index=0;NSString *text=self.text.text;while(index<text.length&&line<self.initialLine)if([text characterAtIndex:index++]=='\n')line++;if(index<text.length)[self.text scrollRangeToVisible:NSMakeRange(index,1)];}}[self scrollViewDidScroll:self.scroll];}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scroll{return self.canvas;}
- (NSUInteger)currentPage {NSUInteger current=0;CGFloat y=self.scroll.contentOffset.y/MAX(1,self.scroll.zoomScale);for(NSUInteger i=0;i<self.pages.count;i++)if(CGRectGetMinY([self.pages[i] frame])<=y+20)current=i;return current;}
- (void)scrollViewDidScroll:(UIScrollView *)scroll {if(!self.document)return;NSUInteger current=[self currentPage];self.pageLabel.text=[NSString stringWithFormat:@"%lu / %lu",(unsigned long)current+1,(unsigned long)self.pages.count];self.previous.enabled=current>0;self.next.enabled=current+1<self.pages.count;}
- (void)go:(NSInteger)direction {NSInteger page=MAX(0,MIN((NSInteger)self.pages.count-1,(NSInteger)[self currentPage]+direction));if(!self.pages.count)return;CGRect frame=[self.pages[page] frame];[self.scroll setContentOffset:CGPointMake(0,MAX(0,frame.origin.y*self.scroll.zoomScale-12)) animated:YES];}
- (void)previousPage {[self go:-1];}- (void)nextPage {[self go:1];}
- (void)share {UIActivityViewController *activity=[[UIActivityViewController alloc]initWithActivityItems:self.fileURL?@[self.fileURL]:self.image?@[self.image]:@[self.sourceText?:@""] applicationActivities:nil];activity.popoverPresentationController.sourceView=self.shareButton;activity.popoverPresentationController.sourceRect=self.shareButton.bounds;[self presentViewController:activity animated:YES completion:nil];}
- (void)close {[self.player.player pause];[self dismissViewControllerAnimated:YES completion:nil];}
- (BOOL)textView:(UITextView *)textView shouldInteractWithURL:(NSURL *)URL inRange:(NSRange)range {
 return [self handleTextLink:URL];
}

- (BOOL)textView:(UITextView *)textView shouldInteractWithURL:(NSURL *)URL inRange:(NSRange)range interaction:(UITextItemInteraction)interaction API_AVAILABLE(ios(10.0)) {
 return [self handleTextLink:URL];
}

- (BOOL)handleTextLink:(NSURL *)URL {if(self.openLink){if(!URL.scheme.length&&![URL.path hasPrefix:@"/"]){NSURLComponents *parts=[NSURLComponents componentsWithURL:URL resolvingAgainstBaseURL:NO];parts.path=[[[self.remotePath stringByDeletingLastPathComponent] stringByAppendingPathComponent:URL.path] stringByStandardizingPath];URL=parts.URL;}self.openLink(URL);}return NO;}
- (void)systemPreview {QLPreviewController *preview=[QLPreviewController new];preview.dataSource=self;[self presentViewController:[[UINavigationController alloc]initWithRootViewController:preview] animated:YES completion:nil];}
- (NSInteger)numberOfPreviewItemsInPreviewController:(QLPreviewController *)controller{return 1;}- (id<QLPreviewItem>)previewController:(QLPreviewController *)controller previewItemAtIndex:(NSInteger)index{return self.fileURL;}
- (void)dealloc {[self.player.player pause];if(self.document)CGPDFDocumentRelease(self.document);}
@end
