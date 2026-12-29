// SPDX-License-Identifier: GPL-3.0-only
#import "FrameMessages.h"
#import "NavigationPolicy.h"

// Public Objective-C delegate properties backed by the WebCore policy event.
@interface LSAction : NSObject
@property(nonatomic, copy) NSURLRequest *request;
@property(nonatomic) WKNavigationType navigationType;
@property(nonatomic, strong) WKFrameInfo *sourceFrame;
@property(nonatomic, strong) WKFrameInfo *targetFrame;
@end
@implementation LSAction
@end

@interface LSResponse : NSObject
@property(nonatomic, getter=isForMainFrame) BOOL forMainFrame;
@property(nonatomic) BOOL canShowMIMEType;
@property(nonatomic, strong) NSURLResponse *response;
@end
@implementation LSResponse
@end

static void BindWK(WKWebView *view, LSEngineView *page) {
    __weak WKWebView *weakView = view;
    if ([view.navigationDelegate respondsToSelector:@selector(webView:decidePolicyForNavigationAction:decisionHandler:)]) {
        page.requestPolicy = ^(NSURLRequest *request, NSInteger type, BOOL main, NSURL *source,
                               NSURL *origin, BOOL sourceMain, LSPolicyReply reply) {
            WKWebView *host = weakView;
            id<WKNavigationDelegate> delegate = host.navigationDelegate;
            if (![delegate respondsToSelector:@selector(webView:decidePolicyForNavigationAction:decisionHandler:)]) {
                reply(host != nil);
                return;
            }
            LSAction *action = [LSAction new];
            action.request = request;
            action.navigationType = type;
            NSURLRequest *from = source ? [NSURLRequest requestWithURL:source] : nil;
            action.sourceFrame = LSFrameInfo(host, from, origin, sourceMain);
            action.targetFrame = LSFrameInfo(host, request, origin, main);
            NSLog(@"LegacySE: WK navigation policy requested");
            [delegate webView:host decidePolicyForNavigationAction:(id)action decisionHandler:^(WKNavigationActionPolicy policy) {
                reply(policy == WKNavigationActionPolicyAllow);
            }];
        };
    }
    if ([view.navigationDelegate respondsToSelector:@selector(webView:decidePolicyForNavigationResponse:decisionHandler:)]) {
        page.responsePolicy = ^(NSURLResponse *response, BOOL main, BOOL supported, LSPolicyReply reply) {
            WKWebView *host = weakView;
            id<WKNavigationDelegate> delegate = host.navigationDelegate;
            if (![delegate respondsToSelector:@selector(webView:decidePolicyForNavigationResponse:decisionHandler:)]) {
                reply(host != nil);
                return;
            }
            LSResponse *info = [LSResponse new];
            info.response = response;
            info.forMainFrame = main;
            info.canShowMIMEType = supported;
            NSLog(@"LegacySE: WK response policy requested");
            [delegate webView:host decidePolicyForNavigationResponse:(id)info decisionHandler:^(WKNavigationResponsePolicy policy) {
                reply(policy == WKNavigationResponsePolicyAllow);
            }];
        };
    }
}

void LSBindPolicy(UIView *host, LSEngineView *page) {
    page.requestPolicy = nil;
    page.responsePolicy = nil;
    if ([host isKindOfClass:WKWebView.class]) {
        BindWK((WKWebView *)host, page);
        return;
    }
    __weak UIWebView *weakView = (UIWebView *)host;
    if (![weakView.delegate respondsToSelector:@selector(webView:shouldStartLoadWithRequest:navigationType:)]) return;
    page.requestPolicy = ^(NSURLRequest *request, NSInteger type, BOOL main, NSURL *source,
                           NSURL *origin, BOOL sourceMain, LSPolicyReply reply) {
        UIWebView *view = weakView;
        id<UIWebViewDelegate> delegate = view.delegate;
        UIWebViewNavigationType kind = type < 0 ? UIWebViewNavigationTypeOther : type;
        BOOL needed = [delegate respondsToSelector:@selector(webView:shouldStartLoadWithRequest:navigationType:)];
        reply(view && (!needed || [delegate webView:view shouldStartLoadWithRequest:request navigationType:kind]));
    };
}
