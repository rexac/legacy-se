// SPDX-License-Identifier: GPL-3.0-only
#import <WebKit/WebKit.h>
#import "EngineView.h"

void LSWatchHandlers(void);
BOOL LSCanBridge(WKUserContentController *controller);
void LSBindHandlers(WKWebView *view, LSEngineView *page);
WKSecurityOrigin *LSSecurityOrigin(NSURL *origin);
WKFrameInfo *LSFrameInfo(WKWebView *, NSURLRequest *, NSURL *origin, BOOL mainFrame);
