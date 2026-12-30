// SPDX-License-Identifier: GPL-3.0-only
#import <WebKit/WebKit.h>
#import "EngineView.h"

void LSAttachHistory(WKWebView *, LSEngineView *);
void LSDetachHistory(WKWebView *);
void LSInstallHistory(WKNavigation *(^visit)(WKWebView *, int));
