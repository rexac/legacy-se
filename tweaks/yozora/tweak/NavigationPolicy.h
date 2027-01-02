// SPDX-License-Identifier: GPL-3.0-only
#import "EngineView.h"
#import <WebKit/WebKit.h>

void LSBindPolicy(UIView *host, LSEngineView *page, NSURLRequest *request, BOOL authorized);
void LSCancelAuthorization(UIView *view);
BOOL LSAuthorizingReload(WKWebView *view);
NSMutableURLRequest *LSReloadRequest(LSEngineView *page, NSURL *url);
WKNavigation *LSLoadNativeRequest(WKWebView *view, NSURLRequest *request);
WKNavigation *LSAuthorizeNativeReload(WKWebView *view, NSURLRequest *request, WKNavigation *(^reload)(void),
                                     BOOL (^start)(WKWebView *, WKNavigation *));
WKNavigation *LSAuthorizeRequest(WKWebView *view, NSURLRequest *request, LSEngineView *reloadPage,
                                 BOOL (^start)(WKWebView *, WKNavigation *));
#if !LS_SYSTEM_WIDE
void LSObserveSystemNavigation(WKWebView *view, BOOL followRedirect);
void LSRecordPolicyRead(UIView *view, SEL selector);
#endif

typedef BOOL (^LSRestorePage)(WKWebView *, WKNavigation *, NSURLRequest *);
BOOL LSIsAlookRestore(NSURL *url);
WKNavigation *LSRestoreAlook(WKWebView *view, NSURLRequest *request, LSRestorePage restore);
