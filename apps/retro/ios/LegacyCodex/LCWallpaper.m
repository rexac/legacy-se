#import "LCWallpaper.h"
#import <CoreImage/CoreImage.h>

// The same daily Unsplash selection used by Chaos.
static NSArray<NSString *> *LCUnsplashPhotos(void) {
    return @[@"1470770841072-f978cf4d019e", @"1464822759023-fed622ff2c3b",
             @"1500530855697-b586d89ba3ee", @"1441974231531-c6227db76b6e",
             @"1470252649378-9c29740c9fa8", @"1501785888041-af3ef285b470",
             @"1519681393784-d120267933ba"];
}

@interface LCWallpaper ()
@property(nonatomic,strong) UIImage *original;
@property(nonatomic,strong) NSURLSessionDataTask *task;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) NSUInteger filterGeneration;
@property(nonatomic) NSUInteger photoIndex;
@end

@implementation LCWallpaper

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.contentMode = UIViewContentModeScaleAspectFill;
        self.clipsToBounds = YES;
        self.userInteractionEnabled = NO;
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(preferencesChanged:)
                                                   name:@"NativeWallpaperChanged" object:nil];
    }
    return self;
}

- (void)preferencesChanged:(NSNotification *)notification {
    if ([notification.userInfo[@"refresh"] boolValue]) [self refresh];
    else [self applyPreferences];
}

- (void)applyPreferences {
    NSUserDefaults *preferences = NSUserDefaults.standardUserDefaults;
    BOOL enabled = [preferences boolForKey:@"nativeWallpaperEnabled"];
    self.hidden = !enabled;
    self.alpha = [preferences objectForKey:@"nativeWallpaperOpacity"]
        ? [preferences doubleForKey:@"nativeWallpaperOpacity"] : .34;
    NSUInteger generation = ++self.filterGeneration;
    if (!enabled) {
        [self.task cancel];
        self.task = nil;
        self.generation++;
        if (self.changed) self.changed();
        return;
    }
    UIImage *source = self.original;
    if (!source) {
        if (!self.task) [self refresh];
        return;
    }
    CGFloat blur = [preferences doubleForKey:@"nativeWallpaperBlur"];
    if (blur <= 0) {
        self.image = source;
        if (self.changed) self.changed();
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            CIImage *input = [[CIImage alloc] initWithImage:source];
            CIFilter *filter = [CIFilter filterWithName:@"CIGaussianBlur"];
            [filter setValue:[input imageByClampingToExtent] forKey:kCIInputImageKey];
            [filter setValue:@(blur * source.scale) forKey:kCIInputRadiusKey];
            CIContext *context = [CIContext contextWithOptions:@{kCIContextUseSoftwareRenderer:@NO}];
            CGImageRef rendered = [context createCGImage:filter.outputImage fromRect:input.extent];
            UIImage *image = rendered
                ? [UIImage imageWithCGImage:rendered scale:source.scale orientation:source.imageOrientation] : source;
            if (rendered) CGImageRelease(rendered);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation != self.filterGeneration) return;
                self.image = image;
                if (self.changed) self.changed();
            });
        }
    });
}

- (void)updateStatus:(NSString *)status {
    self.status = status;
    [NSNotificationCenter.defaultCenter postNotificationName:@"NativeWallpaperStatus" object:status];
}

- (void)refresh {
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"nativeWallpaperEnabled"]) {
        [self applyPreferences];
        return;
    }
    [self.task cancel];
    NSUInteger count = LCUnsplashPhotos().count;
    NSUInteger day = (NSUInteger)(NSDate.date.timeIntervalSince1970 / 86400);
    NSUInteger index = self.original ? (self.photoIndex + 1) % count : day % count;
    [self updateStatus:@"正在加载 Unsplash 风景…"];
    [self fetchPhoto:index remaining:3 generation:++self.generation];
}

- (void)fetchPhoto:(NSUInteger)index remaining:(NSUInteger)remaining generation:(NSUInteger)generation {
    CGSize size = self.bounds.size;
    if (size.width <= 0 || size.height <= 0) size = UIScreen.mainScreen.bounds.size;
    CGFloat scale = 1280 / MAX(size.width, size.height);
    NSString *address = [NSString stringWithFormat:
        @"https://images.unsplash.com/photo-%@?w=%.0f&h=%.0f&fm=jpg&fit=crop&crop=entropy&q=70",
        LCUnsplashPhotos()[index], size.width * scale, size.height * scale];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:address]
                                                            cachePolicy:NSURLRequestUseProtocolCachePolicy
                                                        timeoutInterval:4];
    request.HTTPShouldHandleCookies = NO;
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.HTTPCookieStorage = nil;
    config.URLCredentialStorage = nil;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config];
    __weak typeof(self) weak = self;
    self.task = [session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [(NSHTTPURLResponse *)response statusCode];
        UIImage *image = !error && status == 200 && data.length < 16 * 1024 * 1024 ? [UIImage imageWithData:data] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            LCWallpaper *wallpaper = weak;
            if (!wallpaper || generation != wallpaper.generation) return;
            wallpaper.task = nil;
            if (image) {
                wallpaper.photoIndex = index;
                wallpaper.original = image;
                [wallpaper applyPreferences];
                [wallpaper updateStatus:@"图片来自 Unsplash"];
            } else if (remaining > 1) {
                NSUInteger next = (index + 1) % LCUnsplashPhotos().count;
                if (wallpaper.original && next == wallpaper.photoIndex)
                    next = (next + 1) % LCUnsplashPhotos().count;
                [wallpaper fetchPhoto:next remaining:remaining - 1 generation:generation];
            } else {
                [wallpaper updateStatus:wallpaper.original ? @"已保留当前壁纸" : @"未加载壁纸，当前使用极简背景"];
            }
        });
    }];
    [self.task resume];
    [session finishTasksAndInvalidate];
}

- (void)dealloc {
    [self.task cancel];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

@end
