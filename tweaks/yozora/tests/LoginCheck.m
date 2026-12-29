// SPDX-License-Identifier: GPL-3.0-only
#import "LoginCheck.h"
#import <WebKit/WebKit.h>
#import <arpa/inet.h>
#import <fcntl.h>
#import <sys/socket.h>
#import <unistd.h>

// A single loopback origin provides a 302 and a short-lived test cookie.
// Only the per-run URL, cookie and result are used. No request is logged.
static NSString *Response(NSString *request, NSString *state) {
    NSString *path = [@"/" stringByAppendingString:state];
    NSString *cookie = [@"se_" stringByAppendingFormat:@"%@=present", state];
    NSString *headers = @"Cache-Control: no-store\r\nConnection: close\r\n";
    if ([request hasPrefix:[NSString stringWithFormat:@"GET %@/start HTTP/", path]]) {
        return [NSString stringWithFormat:@"HTTP/1.1 302 Found\r\n%@Location: %@/return\r\n"
                "Set-Cookie: %@; Path=%@/; HttpOnly; Max-Age=60\r\nContent-Length: 0\r\n\r\n",
                headers, path, cookie, path];
    }
    if (![request hasPrefix:[NSString stringWithFormat:@"GET %@/return HTTP/", path]])
        return @"HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 0\r\n\r\n";

    BOOL received = NO;
    for (NSString *line in [request componentsSeparatedByString:@"\r\n"]) {
        if (![line.lowercaseString hasPrefix:@"cookie:"]) continue;
        for (NSString *pair in [[line substringFromIndex:7] componentsSeparatedByString:@";"]) {
            if ([[pair stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] isEqual:cookie])
                received = YES;
        }
    }
    NSString *html = received ? [NSString stringWithFormat:
        @"<meta name=viewport content='width=device-width'><title>Cookie OK</title>"
        "<a style='display:block;padding:20px' href='legacy-se-test://signin/return?state=%@'>Return to app</a>"
        "<script>document.write(typeof BigInt==='function'?'BigInt':'Legacy JS')</script>", state]
        : @"<title>Missing cookie</title>Missing cookie";
    return [NSString stringWithFormat:@"HTTP/1.1 200 OK\r\n%@Content-Type: text/html; charset=utf-8\r\n"
            "Content-Length: %lu\r\n\r\n%@", headers, (unsigned long)[html lengthOfBytesUsingEncoding:NSUTF8StringEncoding], html];
}

static void ServeRequest(int listener, NSString *state) {
    int client = accept(listener, NULL, NULL);
    if (client < 0) return;
    fcntl(client, F_SETFL, 0);
    int on = 1;
    struct timeval timeout = { 2, 0 };
    setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
    setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
    char bytes[16384];
    size_t count = 0;
    while (count < sizeof(bytes)) {
        ssize_t length = recv(client, bytes + count, sizeof(bytes) - count, 0);
        if (length <= 0) break;
        count += length;
        NSString *request = [[NSString alloc] initWithBytes:bytes length:count encoding:NSISOLatin1StringEncoding];
        if (![request containsString:@"\r\n\r\n"]) continue;
        NSData *response = [Response(request, state) dataUsingEncoding:NSUTF8StringEncoding];
        size_t sent = 0;
        while (sent < response.length) {
            ssize_t written = send(client, (const char *)response.bytes + sent, response.length - sent, 0);
            if (written <= 0) break;
            sent += written;
        }
        break;
    }
    close(client);
}

@interface LoginCheck () <WKNavigationDelegate, UIWebViewDelegate>
@end

@implementation LoginCheck {
    dispatch_source_t _listener;
    UILabel *_report;
    NSString *_state;
    NSURL *_start;
    NSURL *_destination;
    WKNavigation *_navigation;
    UIView *_host;
    NSMutableArray<NSString *> *_events;
    BOOL _ready;
}

- (void)dealloc {
    if (_listener) dispatch_source_cancel(_listener);
}

- (BOOL)listen {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return NO;
    struct sockaddr_in address = { .sin_len = sizeof(address), .sin_family = AF_INET,
                                   .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    socklen_t length = sizeof(address);
    if (bind(fd, (struct sockaddr *)&address, length) || getsockname(fd, (struct sockaddr *)&address, &length) ||
        listen(fd, 4) || fcntl(fd, F_SETFL, O_NONBLOCK) < 0) {
        close(fd);
        return NO;
    }
    NSString *state = NSUUID.UUID.UUIDString;
    _state = state;
    NSString *base = [NSString stringWithFormat:@"http://localhost:%u/%@/", ntohs(address.sin_port), state];
    _start = [NSURL URLWithString:[base stringByAppendingString:@"start"]];
    _destination = [NSURL URLWithString:[base stringByAppendingString:@"return"]];
    dispatch_queue_t queue = dispatch_queue_create("com.rexac.legacy-se.fixture", DISPATCH_QUEUE_SERIAL);
    _listener = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0, queue);
    if (!_listener) {
        close(fd);
        return NO;
    }
    dispatch_source_set_event_handler(_listener, ^{ @autoreleasepool { ServeRequest(fd, state); } });
    dispatch_source_set_cancel_handler(_listener, ^{ close(fd); });
    dispatch_resume(_listener);
    return YES;
}

- (void)startWithWK:(BOOL)wk {
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _report = [[UILabel alloc] initWithFrame:CGRectMake(10, 0, self.bounds.size.width - 20, 84)];
    _report.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _report.numberOfLines = 0;
    _report.font = [UIFont systemFontOfSize:15];
    [self addSubview:_report];
    _events = [NSMutableArray array];
    if (![self listen]) {
        _report.text = @"Loopback unavailable";
        return;
    }
    _report.text = @"Opening sign-in page";
    CGRect frame = UIEdgeInsetsInsetRect(self.bounds, UIEdgeInsetsMake(84, 0, 0, 0));
    NSURLRequest *request = [NSURLRequest requestWithURL:_start];
    if (wk) {
        WKWebView *view = [[WKWebView alloc] initWithFrame:frame configuration:[WKWebViewConfiguration new]];
        _host = view;
        view.navigationDelegate = self;
        _navigation = [view loadRequest:request];
    } else {
        UIWebView *view = [[UIWebView alloc] initWithFrame:frame];
        _host = view;
        view.delegate = self;
        [view loadRequest:request];
    }
    _host.autoresizingMask = self.autoresizingMask;
    [self addSubview:_host];
}

- (void)record:(NSString *)event navigation:(WKNavigation *)navigation {
    if (navigation && navigation != _navigation) event = @"wrong navigation";
    [_events addObject:event];
    _report.text = [_events componentsJoinedByString:@" → "];
}

- (void)complete:(NSURL *)url title:(NSString *)title {
    BOOL wk = [_host isKindOfClass:WKWebView.class];
    NSArray *expected = wk ? @[@"start", @"302", @"commit", @"finish"] : @[@"start", @"finish"];
    _ready = [_events isEqual:expected] && [url isEqual:_destination] && [title isEqual:@"Cookie OK"];
    NSString *engine = @"System";
    for (UIView *child in _host.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"LSEngineView")]) engine = @"Yozora";
    }
    _report.text = [NSString stringWithFormat:@"%@ · %@\n%@", engine, _ready ? @"Cookie OK" : @"Check failed",
                    [_events componentsJoinedByString:@" → "]];
}

- (BOOL)receiveURL:(NSURL *)url {
    if (!_ready || !_state) return NO;
    NSString *expected = [@"legacy-se-test://signin/return?state=" stringByAppendingString:_state];
    if (![url.absoluteString isEqual:expected]) return NO;
    _state = nil;
    _report.text = [_report.text stringByAppendingString:@"\nApp return OK"];
    dispatch_source_cancel(_listener);
    return YES;
}

- (void)webView:(WKWebView *)view didStartProvisionalNavigation:(WKNavigation *)navigation {
    [self record:@"start" navigation:navigation];
}
- (void)webView:(WKWebView *)view didReceiveServerRedirectForProvisionalNavigation:(WKNavigation *)navigation {
    [self record:[view.URL isEqual:_destination] ? @"302" : @"wrong redirect" navigation:navigation];
}
- (void)webView:(WKWebView *)view didCommitNavigation:(WKNavigation *)navigation {
    [self record:@"commit" navigation:navigation];
}
- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation {
    [self record:@"finish" navigation:navigation];
    NSURL *url = view.URL;
    NSString *script = @"document.title";
    [view evaluateJavaScript:script completionHandler:^(id title, NSError *error) {
        [self complete:url title:title];
    }];
}
- (void)webView:(WKWebView *)view didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self record:[NSString stringWithFormat:@"failure %ld", (long)error.code] navigation:navigation];
}
- (void)webViewDidStartLoad:(UIWebView *)view { [self record:@"start" navigation:nil]; }
- (void)webViewDidFinishLoad:(UIWebView *)view {
    [self record:@"finish" navigation:nil];
    NSString *script = @"document.title";
    [self complete:view.request.URL title:[view stringByEvaluatingJavaScriptFromString:script]];
}
- (void)webView:(UIWebView *)view didFailLoadWithError:(NSError *)error {
    [self record:[NSString stringWithFormat:@"failure %ld", (long)error.code] navigation:nil];
}
@end
