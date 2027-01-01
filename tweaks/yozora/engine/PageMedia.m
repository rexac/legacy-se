// SPDX-License-Identifier: GPL-3.0-only
#import "PageMedia.h"
#import "YZMediaPlayer.h"
#import <AVFoundation/AVFoundation.h>

// A MediaSource stream belongs to the page. Move its existing video layer
// between the document and the player without opening a second stream.
@implementation LSPageMedia {
    __weak YZPageView *_page;
    NSMutableDictionary<NSNumber *, YZMediaPlayer *> *_players;
    UIButton *_floatButton;
    YZMediaPlayer *_candidate;
    YZMediaPlayer *_presented;
    UIView *_stage;
    UIButton *_play;
    BOOL _fullscreen;
    BOOL _layersChanged;
    BOOL _trace;
    CFTimeInterval _nextSample;
}

- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    [button setTitle:title forState:UIControlStateNormal];
    button.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
    button.layer.cornerRadius = 6;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (instancetype)initWithPage:(YZPageView *)page allowFloating:(BOOL)floating {
    self = [super init];
    if (self) {
        _page = page;
        _players = [NSMutableDictionary dictionary];
        _trace = [NSProcessInfo.processInfo.environment[@"SE_MEDIA_TRACE"] boolValue];
        if (floating) _floatButton = [self button:@"悬窗" action:@selector(floatVideo)];
    }
    return self;
}

- (void)handleRequest:(const yozora_media_request *)request {
    NSNumber *key = @(request->id);
    if (_trace)
        NSLog(@"SEMedia: %u command %d %.2f", request->id, request->command, request->value);
    YZMediaPlayer *player = _players[key];
    if (request->command == YOZORA_MEDIA_OPEN || request->command == YOZORA_MEDIA_CLOSE) {
        if (player && player == _presented) [self dismiss];
        [player shutDown];
        [_players removeObjectForKey:key];
        if (request->command == YOZORA_MEDIA_OPEN)
            _players[key] = [[YZMediaPlayer alloc] initWithRequest:request core:_page.core];
        _layersChanged = YES;
    } else if (request->command == YOZORA_MEDIA_FULLSCREEN) {
        if (request->value > 0 && player.videoLayer && _page.window)
            [self present:player fullscreen:YES];
        else if (_fullscreen && _presented == player)
            [self dismiss];
        else if (request->value > 0)
            yozora_core_media_event(_page.core, request->id, YOZORA_MEDIA_FULLSCREEN_LEFT, 0, 0);
    } else {
        [player handleRequest:request];
    }
}

- (void)updateLayers {
    if (!_players.count && !_layersChanged) return;
    _layersChanged = NO;
    if (_presented.failed) [self dismiss];
    NSArray *players = _players.allValues;
    if (_trace && CACurrentMediaTime() >= _nextSample) {
        _nextSample = CACurrentMediaTime() + 2;
        for (YZMediaPlayer *player in players)
            NSLog(@"SEMedia: %u state %d %d %.2f %.2f", player.mediaID, player.playing,
                  player.buffering, player.position, player.bufferedEnd);
    }
    [_page showMediaPlayers:players excluding:_presented.mediaID];
    if (_presented) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _presented.videoLayer.frame = _stage.bounds;
        [CATransaction commit];
        _play.selected = _presented.playing;
        return;
    }
    if (!_floatButton) return;
    UIView *host = _page.superview;
    _candidate = nil;
    CGRect best = CGRectZero;
    for (YZMediaPlayer *player in players) {
        CALayer *layer = player.videoLayer;
        if ((!player.playing && !player.buffering) || !layer.superlayer) continue;
        CGRect rect = CGRectIntersection(host.bounds, [layer convertRect:layer.bounds toLayer:host.layer]);
        if (rect.size.width < 140 || rect.size.height < 80) continue;
        if (rect.size.width * rect.size.height > best.size.width * best.size.height) {
            best = rect;
            _candidate = player;
        }
    }
    if (!_candidate) {
        [_floatButton removeFromSuperview];
        return;
    }
    _floatButton.frame = CGRectMake(best.origin.x + 6, CGRectGetMidY(best) - 16, 48, 32);
    if (!_floatButton.superview) [host addSubview:_floatButton];
}

- (void)floatVideo {
    YZMediaPlayer *player = _candidate;
    if (!player) return;
    AVPlayerLayer *layer = (AVPlayerLayer *)player.videoLayer;
    AVAsset *asset = layer.player.currentItem.asset;
    if (_openInHost && [asset isKindOfClass:AVURLAsset.class] &&
        _openInHost(((AVURLAsset *)asset).URL)) {
        [player pause];
        return;
    }
    [self present:player fullscreen:NO];
}

- (void)present:(YZMediaPlayer *)player fullscreen:(BOOL)fullscreen {
    [self dismiss];
    [_floatButton removeFromSuperview];
    _presented = player;
    _fullscreen = fullscreen;
    UIView *host = fullscreen ? _page.window : _page.superview;
    CGRect frame = host.bounds;
    if (!fullscreen) {
        CGFloat width = MIN(220, frame.size.width - 16);
        frame = CGRectMake(frame.size.width - width - 8, 8, width, width * 9 / 16);
    }
    _stage = [[UIView alloc] initWithFrame:frame];
    _stage.backgroundColor = UIColor.blackColor;
    _stage.clipsToBounds = YES;
    if (fullscreen) {
        _stage.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    } else {
        _stage.layer.cornerRadius = 8;
        [_stage addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]];
    }
    [host addSubview:_stage];
    AVPlayerLayer *layer = (AVPlayerLayer *)player.videoLayer;
    layer.videoGravity = AVLayerVideoGravityResizeAspect;
    [_stage.layer addSublayer:layer];
    _play = [self button:@"播放" action:@selector(togglePlayback)];
    [_play setTitle:@"暂停" forState:UIControlStateSelected];
    UIButton *back = [self button:@"返回" action:@selector(dismiss)];
    _play.frame = CGRectMake(6, frame.size.height - 40, 48, 34);
    _play.autoresizingMask = UIViewAutoresizingFlexibleTopMargin;
    back.frame = CGRectMake(frame.size.width - 54, frame.size.height - 40, 48, 34);
    back.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    [_stage addSubview:_play];
    [_stage addSubview:back];
}

- (void)drag:(UIPanGestureRecognizer *)gesture {
    UIView *host = _stage.superview;
    CGPoint delta = [gesture translationInView:host];
    [gesture setTranslation:CGPointZero inView:host];
    CGRect frame = _stage.frame;
    frame.origin.x = MAX(0, MIN(frame.origin.x + delta.x, host.bounds.size.width - frame.size.width));
    frame.origin.y = MAX(0, MIN(frame.origin.y + delta.y, host.bounds.size.height - frame.size.height));
    _stage.frame = frame;
}

- (void)togglePlayback {
    if (_presented.playing) [_presented pause];
    else [_presented play];
}

- (void)dismiss {
    [_presented.videoLayer removeFromSuperlayer];
    [_stage removeFromSuperview];
    if (_fullscreen)
        yozora_core_media_event(_page.core, _presented.mediaID, YOZORA_MEDIA_FULLSCREEN_LEFT, 0, 0);
    _fullscreen = NO;
    _presented = nil;
    _stage = nil;
    _play = nil;
}

- (void)detach {
    [self dismiss];
    [_floatButton removeFromSuperview];
    _candidate = nil;
    for (YZMediaPlayer *player in _players.allValues)
        if (player.playing) [player pause];
}

- (void)shutDown {
    [self detach];
    for (YZMediaPlayer *player in _players.allValues) [player shutDown];
    [_players removeAllObjects];
}
@end
