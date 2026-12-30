// SPDX-License-Identifier: GPL-3.0-only
#import "EditingCheck.h"
#import "CheckResult.h"

NSString *SEEditingHTML(void) {
    return @"<meta name=viewport content='width=device-width'>"
        "<style>body{margin:0}input{display:block;width:100%;height:48px;font-size:18px;box-sizing:border-box}</style>"
        "<input value='Harbor'>"
        "<iframe style='border:0;width:100%;height:48px;display:block' srcdoc=\""
        "<body style='margin:0'><input style='width:100%;height:48px;font-size:18px;box-sizing:border-box' "
        "placeholder='Username' oninput='parent.check()'>\"></iframe>"
        "<input type=password placeholder='Password' oninput='check()'>"
        "<p id=result>Editing</p><script>"
        "function check(){var user=frames[0].document.querySelector('input');"
        "if(user.value==='Harbor' && document.querySelector('input[type=password]').value==='Harbor')"
        "document.getElementById('result').textContent='Both fields OK'}</script>";
}

// Drive only this test page's recognizer callback. UIKit owns the first
// responder and the edit menu, WebCore owns the field values and selection.
@interface SEPress : UILongPressGestureRecognizer
@property(nonatomic) CGPoint point;
@property(nonatomic) UIGestureRecognizerState phase;
@end
@implementation SEPress
- (UIGestureRecognizerState)state { return _phase; }
- (CGPoint)locationInView:(UIView *)view { return _point; }
@end

static void CheckField(UIView *host, UIView *view, UILabel *result, NSUInteger index, NSArray *saved) {
    NSString *stage = @[@"copy", @"username", @"password"][index];
    SEReport(stage, @"running");
    SEPress *press = [SEPress new];
    press.point = CGPointMake(26, 24 + 48 * index);
    UIApplication *app = UIApplication.sharedApplication;
    press.phase = UIGestureRecognizerStateBegan;
    [app sendAction:@selector(longPress:) to:view from:press forEvent:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 600 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        press.phase = UIGestureRecognizerStateEnded;
        [app sendAction:@selector(longPress:) to:view from:press forEvent:nil];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        UIPasteboard *board = UIPasteboard.generalPasteboard;
        UIMenuController *menu = UIMenuController.sharedMenuController;
        SEL action = index ? @selector(paste:) : @selector(copy:);
        BOOL ready = view.window && view.isFirstResponder && menu.menuVisible &&
            [view canPerformAction:action withSender:menu];
        if (index) ready = ready && [board.string isEqual:@"Harbor"];
        if (index == 2) ready = ready && ![view canPerformAction:@selector(copy:) withSender:menu];
        NSInteger previous = board.changeCount;
        if (ready) {
            [menu setMenuVisible:NO animated:NO];
            ready = [app sendAction:action to:nil from:menu forEvent:nil];
        }
        if (ready && !index) {
            // WebCore copies on its own thread and the writer posts back to UIKit.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                if (board.changeCount == previous || ![board.string isEqual:@"Harbor"]) {
                    result.text = @"Check clipboard";
                    SEReport(stage, @"failed");
                    return;
                }
                CheckField(host, view, result, 1, saved);
            });
            return;
        }
        if (ready && index == 1) {
            CheckField(host, view, result, 2, saved);
            return;
        }
        if ([board.string isEqual:@"Harbor"]) board.items = saved;
        result.text = ready ? @"Edit menus OK" :
            [NSString stringWithFormat:@"Check menu %lu", (unsigned long)index + 1];
        if (!ready) {
            SEReport(stage, @"failed");
            return;
        }
        // The paste command runs on the engine thread. Require both input events as well.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            SEReadPage(host, @"document.getElementById('result').textContent", ^(NSString *value) {
                SEReport(@"editing", [value isEqual:@"Both fields OK"] ? @"passed" : @"failed");
            });
        });
    });
}

void SECheckEditing(UIView *host, UILabel *result) {
    UIView *input = SEInputView(host);
    if (!input) {
        result.text = @"Page input unavailable";
        SEReport(@"input", @"failed");
        return;
    }
    CheckField(host, input, result, 0, UIPasteboard.generalPasteboard.items);
}
