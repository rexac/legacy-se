#import "LCRichText.h"
#import "MTMathUILabel.h"
#import "LCDiagram.h"
static void inlineStyle(NSMutableAttributedString *s,NSString *pattern,NSDictionary *attributes,BOOL link){
 NSRegularExpression *rx=[NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];NSArray *matches=[rx matchesInString:s.string options:0 range:NSMakeRange(0,s.length)];
 for(NSTextCheckingResult *m in matches.reverseObjectEnumerator){NSString *text=[s.string substringWithRange:[m rangeAtIndex:1]];NSMutableDictionary *a=[attributes mutableCopy];if(link){NSString *url=[s.string substringWithRange:[m rangeAtIndex:2]];a[NSLinkAttributeName]=url;}
  [s replaceCharactersInRange:m.range withString:text];[s addAttributes:a range:NSMakeRange(m.range.location,text.length)];
 }
}
static NSArray *LCTableCells(NSString *line){
 NSString *trim=[line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];if([trim hasPrefix:@"|"])trim=[trim substringFromIndex:1];if([trim hasSuffix:@"|"])trim=[trim substringToIndex:trim.length-1];NSMutableArray *cells=[NSMutableArray array];for(NSString *cell in [trim componentsSeparatedByString:@"|"])[cells addObject:[cell stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];return cells;
}
static NSAttributedString *LCTableRow(NSArray *cells,NSUInteger columns,BOOL header,BOOL dark,CGFloat width){
 CGFloat col=width/MAX(1,columns),height=30;NSMutableArray *strings=[NSMutableArray array];UIColor *fg=dark?[UIColor colorWithWhite:.86 alpha:1]:[UIColor colorWithRed:.13 green:.15 blue:.18 alpha:1];
 for(NSUInteger i=0;i<columns;i++){id value=i<cells.count?cells[i]:@"";NSString *text=[value isKindOfClass:NSAttributedString.class]?[value string]:value;NSMutableAttributedString *content=[value isKindOfClass:NSAttributedString.class]?[value mutableCopy]:[[NSMutableAttributedString alloc]initWithString:text attributes:@{NSFontAttributeName:header?[UIFont boldSystemFontOfSize:12]:[UIFont systemFontOfSize:12],NSForegroundColorAttributeName:fg}];inlineStyle(content,@"\\*\\*([^*]+)\\*\\*",@{NSFontAttributeName:[UIFont boldSystemFontOfSize:12]},NO);[strings addObject:content];CGRect bounds=[content boundingRectWithSize:CGSizeMake(MAX(1,col-12),CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingUsesFontLeading context:nil];height=MAX(height,ceil(bounds.size.height)+12);}
 if(height>8192)return [[NSAttributedString alloc]initWithString:[[cells componentsJoinedByString:@" | "] stringByAppendingString:@"\n"]];
 UIGraphicsBeginImageContextWithOptions(CGSizeMake(width,height),NO,0);[(header?(dark?[UIColor colorWithWhite:.16 alpha:1]:[UIColor colorWithWhite:.94 alpha:1]):(dark?[UIColor colorWithWhite:.08 alpha:1]:UIColor.whiteColor)) setFill];UIRectFill(CGRectMake(0,0,width,height));[(dark?[UIColor colorWithWhite:.25 alpha:1]:[UIColor colorWithWhite:.8 alpha:1]) setStroke];
 for(NSUInteger i=0;i<columns;i++){[strings[i] drawWithRect:CGRectMake(i*col+6,6,col-12,height-12) options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingUsesFontLeading context:nil];UIBezierPath *border=[UIBezierPath bezierPathWithRect:CGRectMake(i*col,.25,col,height-.5)];border.lineWidth=.5;[border stroke];}
 UIImage *image=UIGraphicsGetImageFromCurrentImageContext();UIGraphicsEndImageContext();NSTextAttachment *attachment=[NSTextAttachment new];attachment.image=image;attachment.bounds=CGRectMake(0,0,width,height);NSMutableAttributedString *row=[[NSAttributedString attributedStringWithAttachment:attachment] mutableCopy];[row appendAttributedString:[[NSAttributedString alloc]initWithString:@"\n" attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:1]}]];NSMutableParagraphStyle *paragraph=[NSMutableParagraphStyle new];paragraph.lineSpacing=0;paragraph.paragraphSpacing=0;[row addAttribute:NSParagraphStyleAttributeName value:paragraph range:NSMakeRange(0,row.length)];return row;
}
extern unsigned char *lc_markdown_json(const unsigned char *,size_t,size_t *);
extern void lc_diagram_free(unsigned char *,size_t);
static NSArray *LCMarkdownEvents(NSString *source) {
 static NSCache *cache;static dispatch_once_t once;dispatch_once(&once,^{cache=[NSCache new];cache.totalCostLimit=4*1024*1024;});NSArray *events=[cache objectForKey:source];if(events)return events;NSData *input=[source dataUsingEncoding:NSUTF8StringEncoding];size_t length=0;unsigned char *bytes=lc_markdown_json(input.bytes,input.length,&length);if(!bytes)return nil;NSData *data=[NSData dataWithBytes:bytes length:length];lc_diagram_free(bytes,length);id value=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];if([value isKindOfClass:NSArray.class]){events=value;[cache setObject:events forKey:source cost:MAX(input.length*3,512)];}return events;
}
NSArray *LCMarkdownImages(NSString *source) {
 NSData *utf8=[source dataUsingEncoding:NSUTF8StringEncoding];NSMutableArray *images=[NSMutableArray array];NSMutableDictionary *image=nil;NSMutableString *label=nil;NSUInteger depth=0;
 for(NSDictionary *event in LCMarkdownEvents(source)){
  if([event[@"type"] isEqual:@"start"]&&[event[@"kind"] isEqual:@"image"]){if(depth++>0)continue;NSUInteger start=[event[@"startByte"] unsignedIntegerValue],end=[event[@"endByte"] unsignedIntegerValue];if(start>end||end>utf8.length){image=nil;continue;}NSString *prefix=[[NSString alloc]initWithData:[utf8 subdataWithRange:NSMakeRange(0,start)] encoding:NSUTF8StringEncoding],*span=[[NSString alloc]initWithData:[utf8 subdataWithRange:NSMakeRange(start,end-start)] encoding:NSUTF8StringEncoding];if(!prefix||!span)continue;image=[@{@"target":event[@"url"]?:@"",@"range":[NSValue valueWithRange:NSMakeRange(prefix.length,span.length)]} mutableCopy];label=[NSMutableString string];}
  else if([event[@"type"] isEqual:@"end"]&&[event[@"kind"] isEqual:@"image"]){if(depth&&--depth==0&&image){image[@"label"]=[label copy];[images addObject:image];image=nil;}}
  else if(image&&[@[@"text",@"code"] containsObject:event[@"type"]])[label appendString:event[@"text"]?:@""];
 }return images;
}
static UIFont *LCStyledFont(UIFont *font,UIFontDescriptorSymbolicTraits trait){UIFontDescriptor *descriptor=[font.fontDescriptor fontDescriptorWithSymbolicTraits:font.fontDescriptor.symbolicTraits|trait];return descriptor?[UIFont fontWithDescriptor:descriptor size:font.pointSize]:font;}
static NSAttributedString *LCMath(NSString *latex,BOOL display,UIColor *color,CGFloat width){MTMathUILabel *label=[MTMathUILabel new];label.fontSize=14;label.labelMode=display?kMTMathUILabelModeDisplay:kMTMathUILabelModeText;label.textColor=color;label.latex=latex;if(label.error)return [[NSAttributedString alloc]initWithString:latex];CGSize size=[label sizeThatFits:CGSizeMake(CGFLOAT_MAX,CGFLOAT_MAX)];if(size.width<=0||size.height<=0||size.width>10000||size.height>10000)return [[NSAttributedString alloc]initWithString:latex];label.frame=(CGRect){CGPointZero,size};[label layoutIfNeeded];UIGraphicsBeginImageContextWithOptions(size,NO,0);[label.layer renderInContext:UIGraphicsGetCurrentContext()];UIImage *image=UIGraphicsGetImageFromCurrentImageContext();UIGraphicsEndImageContext();NSTextAttachment *attachment=[NSTextAttachment new];attachment.image=image;CGFloat scale=MIN(1,width/size.width);attachment.bounds=CGRectMake(0,-3,size.width*scale,size.height*scale);return [NSAttributedString attributedStringWithAttachment:attachment];}
static void LCAppendCode(NSMutableAttributedString *result,NSString *code,NSString *language,BOOL dark,UIColor *fg,CGFloat contentWidth,void(^ready)(void)){
 NSString *encoded=[[code dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0],*query=[encoded stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet];BOOL diagram=[language.lowercaseString isEqual:@"mermaid"];
 UIColor *background=dark?[UIColor colorWithRed:.043 green:.051 blue:.063 alpha:1]:[UIColor colorWithWhite:.95 alpha:1];NSMutableAttributedString *toolbar=[[NSMutableAttributedString alloc]initWithString:[NSString stringWithFormat:@"%@    %@复制\n",language.length?language:@"代码",diagram?@"查看源码    ":@""] attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:10],NSForegroundColorAttributeName:fg,NSBackgroundColorAttributeName:background}];[toolbar addAttribute:NSLinkAttributeName value:[@"native-copy-code://block?source=" stringByAppendingString:query] range:[toolbar.string rangeOfString:@"复制"]];if(diagram)[toolbar addAttribute:NSLinkAttributeName value:[@"native-show-code://block?source=" stringByAppendingString:query] range:[toolbar.string rangeOfString:@"查看源码"]];[result appendAttributedString:toolbar];
 if(diagram){UIImage *image=LCDiagramImage(code,dark,ready);if(image){CGFloat width=MIN(contentWidth,image.size.width);NSTextAttachment *attachment=[NSTextAttachment new];attachment.image=image;attachment.bounds=CGRectMake(0,0,width,width*image.size.height/MAX(1,image.size.width));NSMutableAttributedString *rendered=[[NSAttributedString attributedStringWithAttachment:attachment] mutableCopy];[rendered addAttribute:NSLinkAttributeName value:[@"native-diagram://image?source=" stringByAppendingString:query] range:NSMakeRange(0,rendered.length)];[result appendAttributedString:rendered];[result appendAttributedString:[[NSAttributedString alloc]initWithString:@"\n"]];}else[result appendAttributedString:[[NSAttributedString alloc]initWithString:LCDiagramFailed(code,dark)?@"无法渲染此 Mermaid 图表；可查看源码\n":@"正在渲染图表…\n" attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:11],NSForegroundColorAttributeName:UIColor.grayColor}]];return;}
 NSMutableParagraphStyle *paragraph=[NSMutableParagraphStyle new];paragraph.lineSpacing=3;paragraph.paragraphSpacing=10;paragraph.headIndent=8;paragraph.firstLineHeadIndent=8;paragraph.tailIndent=-8;[result appendAttributedString:[[NSAttributedString alloc]initWithString:[code hasSuffix:@"\n"]?code:[code stringByAppendingString:@"\n"] attributes:@{NSFontAttributeName:[UIFont fontWithName:@"Menlo" size:12],NSForegroundColorAttributeName:fg,NSBackgroundColorAttributeName:background,NSParagraphStyleAttributeName:paragraph}]];
}
static NSString *LCNormalizeMath(NSString *source) {
 NSMutableString *result=[NSMutableString string];NSUInteger cursor=0,codeTicks=0;unichar fence=0;NSUInteger fenceLength=0;BOOL lineStart=YES;
 while(cursor<source.length){unichar c=[source characterAtIndex:cursor];
  if(lineStart&&!codeTicks){NSUInteger marker=cursor,spaces=0;while(marker<source.length&&[source characterAtIndex:marker]==' '&&spaces<4){marker++;spaces++;}if(spaces<=3&&marker<source.length){unichar ch=[source characterAtIndex:marker];if(ch=='`'||ch=='~'){NSUInteger end=marker;while(end<source.length&&[source characterAtIndex:end]==ch)end++;NSUInteger count=end-marker;if(count>=3&&(!fence||ch==fence)){if(fence&&count>=fenceLength){fence=0;fenceLength=0;}else if(!fence){fence=ch;fenceLength=count;}NSUInteger newline=[source rangeOfString:@"\n" options:0 range:NSMakeRange(cursor,source.length-cursor)].location;NSUInteger through=newline==NSNotFound?source.length:newline+1;[result appendString:[source substringWithRange:NSMakeRange(cursor,through-cursor)]];cursor=through;lineStart=YES;continue;}}}}
  if(!fence&&c=='`'){NSUInteger end=cursor;while(end<source.length&&[source characterAtIndex:end]=='`')end++;NSUInteger count=end-cursor;if(!codeTicks)codeTicks=count;else if(codeTicks==count)codeTicks=0;[result appendString:[source substringWithRange:NSMakeRange(cursor,count)]];cursor=end;lineStart=NO;continue;}
  if(!fence&&!codeTicks&&c=='\\'&&cursor+1<source.length){unichar open=[source characterAtIndex:cursor+1];if(open=='('||open=='['){NSString *close=open=='('?@"\\)":@"\\]";NSRange range=[source rangeOfString:close options:0 range:NSMakeRange(cursor+2,source.length-cursor-2)];if(range.location!=NSNotFound){NSString *formula=[source substringWithRange:NSMakeRange(cursor+2,range.location-cursor-2)];if(open=='['||[formula rangeOfString:@"\n"].location==NSNotFound){[result appendString:open=='['?@"\n$$\n":@"$"];[result appendString:[formula stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];[result appendString:open=='['?@"\n$$\n":@"$"];cursor=NSMaxRange(range);lineStart=open=='[';continue;}}}}
  [result appendFormat:@"%C",c];lineStart=c=='\n';cursor++;
 }return result;
}
NSAttributedString *LCRichTextWithWidth(NSString *source,BOOL dark,CGFloat contentWidth,void(^ready)(void)){
 contentWidth=MAX(40,contentWidth);source=LCNormalizeMath(source);
 if(!source.length)return [[NSAttributedString alloc]initWithString:@""];
 UIColor *fg=dark?[UIColor colorWithRed:.835 green:.855 blue:.886 alpha:1]:[UIColor colorWithRed:.13 green:.15 blue:.18 alpha:1];NSMutableParagraphStyle *paragraph=[NSMutableParagraphStyle new];paragraph.minimumLineHeight=21.45;paragraph.paragraphSpacing=8.45;paragraph.lineBreakMode=NSLineBreakByWordWrapping;
 __block NSMutableDictionary *attributes=[@{NSFontAttributeName:[UIFont systemFontOfSize:13],NSForegroundColorAttributeName:fg,NSParagraphStyleAttributeName:paragraph} mutableCopy];NSMutableAttributedString *result=[NSMutableAttributedString new];NSArray *events=LCMarkdownEvents(source);if(!events)return [[NSAttributedString alloc]initWithString:source attributes:attributes];
 NSMutableArray *stack=[NSMutableArray array],*lists=[NSMutableArray array],*table=[NSMutableArray array];NSMutableArray *row=nil;NSMutableAttributedString *cell=nil;BOOL inTable=NO,head=NO;NSString *language=nil;NSMutableString *code=nil;
 void(^newline)(void)=^{if(result.length&&![result.string hasSuffix:@"\n"])[result appendAttributedString:[[NSAttributedString alloc]initWithString:@"\n" attributes:attributes]];};
 for(NSDictionary *event in events){NSString *type=event[@"type"],*kind=event[@"kind"];
  if([type isEqual:@"start"]){[stack addObject:[attributes copy]];
   if([kind isEqual:@"codeblock"]){newline();language=event[@"language"]?:@"";code=[NSMutableString string];}
   else if([kind isEqual:@"heading"]){newline();NSUInteger level=[event[@"level"] unsignedIntegerValue];attributes[NSFontAttributeName]=[UIFont boldSystemFontOfSize:level==1?20:level==2?17:15];}
   else if([kind isEqual:@"strong"])attributes[NSFontAttributeName]=LCStyledFont(attributes[NSFontAttributeName],UIFontDescriptorTraitBold);
   else if([kind isEqual:@"emphasis"])attributes[NSFontAttributeName]=LCStyledFont(attributes[NSFontAttributeName],UIFontDescriptorTraitItalic);
   else if([kind isEqual:@"strike"])attributes[NSStrikethroughStyleAttributeName]=@1;
   else if([kind isEqual:@"link"]||[kind isEqual:@"image"]){attributes[NSLinkAttributeName]=event[@"url"]?:@"";attributes[NSForegroundColorAttributeName]=[UIColor colorWithRed:.08 green:.40 blue:.75 alpha:1];attributes[NSUnderlineStyleAttributeName]=@1;}
   else if([kind isEqual:@"quote"]){newline();NSMutableParagraphStyle *style=[attributes[NSParagraphStyleAttributeName] mutableCopy];style.headIndent+=13;style.firstLineHeadIndent+=13;attributes[NSParagraphStyleAttributeName]=style;attributes[NSForegroundColorAttributeName]=dark?[UIColor colorWithWhite:.63 alpha:1]:[UIColor colorWithWhite:.45 alpha:1];}
   else if([kind isEqual:@"list"]){newline();BOOL ordered=[event[@"start"] isKindOfClass:NSNumber.class];[lists addObject:[@{@"ordered":@(ordered),@"counter":ordered?event[@"start"]:@0} mutableCopy]];}
   else if([kind isEqual:@"item"]){newline();NSMutableDictionary *list=lists.lastObject;NSMutableString *prefix=[NSMutableString string];for(NSUInteger i=1;i<lists.count;i++)[prefix appendString:@"   "];[prefix appendString:[list[@"ordered"] boolValue]?[NSString stringWithFormat:@"%@. ",list[@"counter"]]:@"•  "];[result appendAttributedString:[[NSAttributedString alloc]initWithString:prefix attributes:attributes]];if([list[@"ordered"] boolValue])list[@"counter"]=@([list[@"counter"] unsignedIntegerValue]+1);}
   else if([kind isEqual:@"table"]){newline();inTable=YES;[table removeAllObjects];}
   else if([kind isEqual:@"tablehead"]){head=YES;row=[NSMutableArray array];}
   else if([kind isEqual:@"tablerow"]){row=[NSMutableArray array];}
   else if([kind isEqual:@"tablecell"]){cell=[NSMutableAttributedString new];}
   else if([kind isEqual:@"footnote"]){newline();[result appendAttributedString:[[NSAttributedString alloc]initWithString:[NSString stringWithFormat:@"[%@] ",event[@"label"]?:@""] attributes:attributes]];}
   continue;
  }
  if([type isEqual:@"end"]){
   if([kind isEqual:@"codeblock"]){LCAppendCode(result,code?:@"",language?:@"",dark,fg,contentWidth,ready);code=nil;language=nil;}
   else if([kind isEqual:@"tablecell"]){if(cell)[row addObject:cell];cell=nil;}
   else if([kind isEqual:@"tablehead"]||[kind isEqual:@"tablerow"]){if(row)[table addObject:@{@"cells":[row copy],@"header":@(head)}];row=nil;head=NO;}
   else if([kind isEqual:@"table"]){NSUInteger columns=0;for(NSDictionary *entry in table)columns=MAX(columns,[entry[@"cells"] count]);for(NSDictionary *entry in table)[result appendAttributedString:LCTableRow(entry[@"cells"],columns,[entry[@"header"] boolValue],dark,contentWidth)];inTable=NO;}
   else if([kind isEqual:@"list"]){if(lists.count)[lists removeLastObject];newline();}
   else if([@[@"paragraph",@"heading",@"quote",@"item",@"footnote"] containsObject:kind])newline();
   if(stack.count){attributes=[stack.lastObject mutableCopy];[stack removeLastObject];}continue;
  }
  if(code){if([type isEqual:@"text"])[code appendString:event[@"text"]?:@""];continue;}
  NSMutableAttributedString *target=inTable&&cell?cell:result;
  if([type isEqual:@"math"]){BOOL display=[event[@"display"] boolValue];if(display)newline();[target appendAttributedString:LCMath(event[@"text"]?:@"",display,fg,contentWidth)];if(display)newline();}
  else if([type isEqual:@"code"]){NSMutableDictionary *style=[attributes mutableCopy];style[NSFontAttributeName]=[UIFont fontWithName:@"Menlo" size:12];style[NSBackgroundColorAttributeName]=dark?[UIColor colorWithWhite:.15 alpha:1]:[UIColor colorWithWhite:.91 alpha:1];[target appendAttributedString:[[NSAttributedString alloc]initWithString:event[@"text"]?:@"" attributes:style]];}
  else {NSString *text=[type isEqual:@"text"]?event[@"text"]:[type isEqual:@"softbreak"]?@" ":[type isEqual:@"break"]?@"\n":[type isEqual:@"task"]?([event[@"done"] boolValue]?@"☑ ":@"☐ "):[type isEqual:@"rule"]?@"──────────────\n":@"";if(text.length)[target appendAttributedString:[[NSAttributedString alloc]initWithString:text attributes:attributes]];}
 }
 return result;
}
NSAttributedString *LCRichTextWithInvalidation(NSString *source,BOOL dark,void(^ready)(void)){CGFloat width=UIApplication.sharedApplication.keyWindow.bounds.size.width;if(width<100)width=320;return LCRichTextWithWidth(source,dark,width-58,ready);}
NSAttributedString *LCRichText(NSString *source,BOOL dark){return LCRichTextWithInvalidation(source,dark,nil);}

@interface LCFileLinkTapDelegate : NSObject <UIGestureRecognizerDelegate>
@end

@interface LCFileLinkTextView ()
@property(nonatomic,strong) LCFileLinkTapDelegate *fileLinkTapDelegate;
- (NSURL *)fileLinkNearPoint:(CGPoint)point;
@end

@implementation LCFileLinkTapDelegate
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    LCFileLinkTextView *view = (LCFileLinkTextView *)gesture.view;
    return [view fileLinkNearPoint:[touch locationInView:view]] != nil;
}
@end

@implementation LCFileLinkTextView

- (instancetype)initWithFrame:(CGRect)frame textContainer:(NSTextContainer *)container {
    if ((self = [super initWithFrame:frame textContainer:container])) {
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapFileLink:)];
        self.fileLinkTapDelegate = [LCFileLinkTapDelegate new];
        tap.delegate = self.fileLinkTapDelegate;
        [self addGestureRecognizer:tap];
    }
    return self;
}

- (NSURL *)fileLinkNearPoint:(CGPoint)point {
    if (!self.openFileLink || !self.textStorage.length) return nil;
    point.x -= self.textContainerInset.left;
    point.y -= self.textContainerInset.top;
    NSLayoutManager *layout = self.layoutManager;
    CGRect target = CGRectMake(point.x - 10, point.y - 8, 20, 16);
    NSRange glyphs = [layout glyphRangeForBoundingRect:target inTextContainer:self.textContainer];
    if (!glyphs.length) return nil;
    NSRange characters = [layout characterRangeForGlyphRange:glyphs actualGlyphRange:NULL];
    __block NSURL *closest = nil;
    __block CGFloat distance = CGFLOAT_MAX;
    [self.textStorage enumerateAttribute:NSLinkAttributeName inRange:characters options:0
                             usingBlock:^(id value, NSRange range, BOOL *stop) {
        NSURL *url = [value isKindOfClass:NSURL.class] ? value :
                     [value isKindOfClass:NSString.class] ? [NSURL URLWithString:value] : nil;
        if (!url) return;
        [self.textStorage attribute:NSLinkAttributeName atIndex:range.location effectiveRange:&range];
        NSRange linkGlyphs = [layout glyphRangeForCharacterRange:range actualCharacterRange:NULL];
        [layout enumerateEnclosingRectsForGlyphRange:linkGlyphs
                            withinSelectedGlyphRange:NSMakeRange(NSNotFound, 0)
                                      inTextContainer:self.textContainer
                                           usingBlock:^(CGRect rect, BOOL *done) {
            if (!CGRectContainsPoint(CGRectInset(rect, -10, -8), point)) return;
            CGFloat dx = MAX(0, MAX(CGRectGetMinX(rect) - point.x, point.x - CGRectGetMaxX(rect)));
            CGFloat dy = MAX(0, MAX(CGRectGetMinY(rect) - point.y, point.y - CGRectGetMaxY(rect)));
            CGFloat score = dx * dx + dy * dy;
            if (score < distance) {
                distance = score;
                closest = url;
            }
        }];
    }];
    NSString *scheme = closest.scheme.lowercaseString;
    if (!closest.path.length || (closest.host.length && ![scheme isEqual:@"file"])) return nil;
    return (!scheme.length || [@[@"file", @"sandbox"] containsObject:scheme]) ? closest : nil;
}

- (void)tapFileLink:(UITapGestureRecognizer *)gesture {
    NSURL *url = [self fileLinkNearPoint:[gesture locationInView:self]];
    if (url) self.openFileLink(url);
}

@end
