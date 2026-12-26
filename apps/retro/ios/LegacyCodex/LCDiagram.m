#import "LCDiagram.h"
#import <CoreText/CoreText.h>
extern void lc_diagram_init_fonts(const unsigned char *,size_t,const unsigned char *,size_t);
extern unsigned char *lc_diagram_png(const unsigned char *,size_t,bool,size_t *);
extern void lc_diagram_free(unsigned char *,size_t);
static NSCache *images;
static NSMutableSet *pending;
static NSMutableSet *failed;
static NSMutableDictionary *callbacks;
static dispatch_queue_t rendererQueue;
static NSString *key(NSString *source,BOOL dark){return [(dark?@"dark:":@"light:") stringByAppendingString:source];}
static NSData *fontData(NSString *name){CTFontRef font=CTFontCreateWithName((__bridge CFStringRef)name,14,NULL);if(!font)return nil;CFTypeRef value=CTFontCopyAttribute(font,kCTFontURLAttribute);CFRelease(font);NSURL *url=CFBridgingRelease(value);return [url isKindOfClass:NSURL.class]?[NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:nil]:nil;}
static void setup(void){static dispatch_once_t once;dispatch_once(&once,^{images=[NSCache new];images.totalCostLimit=24*1024*1024;pending=[NSMutableSet set];failed=[NSMutableSet set];callbacks=[NSMutableDictionary dictionary];rendererQueue=dispatch_queue_create("local.one.NativeCodex.diagrams",DISPATCH_QUEUE_SERIAL);dispatch_async(rendererQueue,^{NSData *latin=fontData(@"ArialMT"),*cjk=fontData(@"PingFangSC-Regular")?:fontData(@"STHeitiSC-Light");lc_diagram_init_fonts(latin.bytes,latin.length,cjk.bytes,cjk.length);});});}
BOOL LCDiagramFailed(NSString *source,BOOL dark){setup();return [failed containsObject:key(source,dark)];}
UIImage *LCDiagramImage(NSString *source,BOOL dark,void(^ready)(void)) {
 setup();NSString *identifier=key(source,dark);UIImage *cached=[images objectForKey:identifier];if(cached)return cached;if([failed containsObject:identifier])return nil;if(ready)callbacks[identifier]=[ready copy];if([pending containsObject:identifier])return nil;[pending addObject:identifier];
 dispatch_async(rendererQueue,^{@autoreleasepool {
  NSString *clean=[source stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];NSRegularExpression *directives=[NSRegularExpression regularExpressionWithPattern:@"%%\\{[\\s\\S]*?(?:\\}%%|$)" options:0 error:nil];clean=[directives stringByReplacingMatchesInString:clean options:0 range:NSMakeRange(0,clean.length) withTemplate:@""];clean=[clean stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if([clean hasPrefix:@"---\n"]){NSRange end=[clean rangeOfString:@"\n---" options:0 range:NSMakeRange(4,clean.length-4)];if(end.location!=NSNotFound)clean=[clean substringFromIndex:NSMaxRange(end)];}
  NSData *input=[clean dataUsingEncoding:NSUTF8StringEncoding];size_t count=0;unsigned char *bytes=lc_diagram_png(input.bytes,input.length,dark,&count);NSData *data=bytes&&count?[NSData dataWithBytes:bytes length:count]:nil;lc_diagram_free(bytes,count);UIImage *image=data?[UIImage imageWithData:data scale:2]:nil;
  dispatch_async(dispatch_get_main_queue(),^{[pending removeObject:identifier];if(image)[images setObject:image forKey:identifier cost:image.size.width*image.size.height*16];else[failed addObject:identifier];void(^callback)(void)=callbacks[identifier];[callbacks removeObjectForKey:identifier];if(callback)callback();});
 }});return nil;
}
