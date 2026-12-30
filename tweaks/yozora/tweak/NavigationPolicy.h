// SPDX-License-Identifier: GPL-3.0-only
#import "EngineView.h"
#import <WebKit/WebKit.h>

void LSBindPolicy(UIView *host, LSEngineView *page, NSURLRequest *request, BOOL authorized);
void LSCancelAuthorization(UIView *view);
BOOL LSAuthorizingReload(WKWebView *view);
WKNavigation *LSAuthorizeRequest(WKWebView *view, NSURLRequest *request, IMP load, LSEngineView *reloadPage,
                                 BOOL (^start)(WKWebView *, WKNavigation *));
#if !LS_SYSTEM_WIDE
void LSObserveSystemReload(WKWebView *view);
#endif
