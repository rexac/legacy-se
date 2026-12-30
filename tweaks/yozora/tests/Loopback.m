// SPDX-License-Identifier: GPL-3.0-only
#import "Loopback.h"
#import <arpa/inet.h>
#import <fcntl.h>
#import <sys/socket.h>
#import <unistd.h>

@interface SELoopback ()
@property(atomic, readwrite) BOOL rejectedRequestArrived;
@property(atomic, readwrite) BOOL responseRequested;
@property(atomic, readwrite) BOOL cookieReturned;
@property(atomic, copy, readwrite) NSString *initialUserAgent;
@property(atomic, copy, readwrite) NSString *redirectUserAgent;
@property(atomic, copy, readwrite) NSString *initialLanguage;
@property(atomic, copy, readwrite) NSString *redirectLanguage;
@property(atomic, copy, readwrite) NSString *reportedEngine;
@property(atomic, readwrite) NSUInteger submissions;
@property(atomic, readwrite) NSUInteger returnRequests;
@end

static NSString *Response(NSString *request, NSDictionary *fields, NSData *body, SELoopback *fixture) {
    NSString *state = fixture.state;
    NSString *path = [@"/" stringByAppendingString:state];
    if ([request hasPrefix:[NSString stringWithFormat:@"GET %@/reject-action HTTP/", path]])
        fixture.rejectedRequestArrived = YES;
    if ([request hasPrefix:[NSString stringWithFormat:@"GET %@/reject-response HTTP/", path]]) {
        fixture.responseRequested = YES;
        return @"HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\n\r\n<title>Unexpected commit</title>";
    }
    NSString *cookie = [@"se_" stringByAppendingFormat:@"%@=present", state];
    NSString *headers = @"Cache-Control: no-store\r\nConnection: close\r\n";
    BOOL received = NO;
    for (NSString *line in [request componentsSeparatedByString:@"\r\n"]) {
        if (![line.lowercaseString hasPrefix:@"cookie:"]) continue;
        for (NSString *pair in [[line substringFromIndex:7] componentsSeparatedByString:@";"]) {
            if ([[pair stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] isEqual:cookie])
                received = YES;
        }
    }
    if (fixture.cookieReturned && received) {
        for (NSString *engine in @[@"modern", @"legacy"]) {
            if ([request hasPrefix:[NSString stringWithFormat:@"GET %@/runtime/%@ HTTP/", path, engine]]) {
                fixture.reportedEngine = engine;
                return @"HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n";
            }
        }
    }
    BOOL get = [request hasPrefix:[NSString stringWithFormat:@"GET %@/start HTTP/", path]];
    BOOL post = [request hasPrefix:[NSString stringWithFormat:@"POST %@/submit HTTP/", path]];
    if (post) {
        fixture.submissions++;
        post = [fields[@"x-se-check"] isEqual:state] &&
               [fields[@"content-type"] isEqual:@"application/octet-stream"] &&
               [body isEqualToData:fixture.submission.HTTPBody];
    }
    if (!received && (get || post)) {
        fixture.initialUserAgent = fields[@"user-agent"];
        fixture.initialLanguage = fields[@"accept-language"];
        return [NSString stringWithFormat:@"HTTP/1.1 302 Found\r\n%@Location: %@/return\r\n"
                "Set-Cookie: %@; Path=%@/; HttpOnly; Max-Age=60\r\nContent-Length: 0\r\n\r\n",
                headers, path, cookie, path];
    }
    if (![request hasPrefix:[NSString stringWithFormat:@"GET %@/return HTTP/", path]])
        return @"HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 0\r\n\r\n";

    fixture.cookieReturned = received;
    fixture.returnRequests++;
    fixture.redirectUserAgent = fields[@"user-agent"];
    fixture.redirectLanguage = fields[@"accept-language"];
    NSString *html = received ? [NSString stringWithFormat:
        @"<meta name=viewport content='width=device-width'><title>Cookie OK</title>"
        "<a style='display:block;padding:20px' href='legacy-se-test://signin/return?state=%@'>Return to app</a>"
        "<script>document.write(typeof BigInt==='function'?'BigInt':'Legacy JS')</script>", state]
        : @"<title>Missing cookie</title>Missing cookie";
    if (received && NSProcessInfo.processInfo.environment[@"SE_SAFARI"]) {
        html = [html stringByAppendingString:
            @"<script>requestAnimationFrame(function(){"
            "var beacon=new Image();window.runtimeBeacon=beacon;"
            "beacon.src='runtime/'+(typeof BigInt==='function'?'modern':'legacy');"
            "})</script>"];
    }
    return [NSString stringWithFormat:@"HTTP/1.1 200 OK\r\n%@Content-Type: text/html; charset=utf-8\r\n"
            "Content-Length: %lu\r\n\r\n%@", headers, (unsigned long)[html lengthOfBytesUsingEncoding:NSUTF8StringEncoding], html];
}

static void ServeRequest(int listener, SELoopback *fixture) {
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
        NSRange boundary = [request rangeOfString:@"\r\n\r\n"];
        if (boundary.location == NSNotFound) continue;
        NSString *head = [request substringToIndex:boundary.location];
        NSMutableDictionary *fields = [NSMutableDictionary dictionary];
        for (NSString *line in [head componentsSeparatedByString:@"\r\n"]) {
            NSRange colon = [line rangeOfString:@":"];
            if (colon.location == NSNotFound) continue;
            NSString *key = [line substringToIndex:colon.location].lowercaseString;
            fields[key] = [[line substringFromIndex:NSMaxRange(colon)]
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        }
        size_t offset = NSMaxRange(boundary);
        size_t size = [fields[@"content-length"] integerValue];
        if (size > count - offset) continue;
        NSData *body = [NSData dataWithBytes:bytes + offset length:size];
        NSData *response = [Response(head, fields, body, fixture) dataUsingEncoding:NSUTF8StringEncoding];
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

@implementation SELoopback {
    dispatch_source_t _listener;
}

- (void)dealloc {
    if (_listener) dispatch_source_cancel(_listener);
}

- (NSURLRequest *)submission {
    NSURL *url = [_start.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"submit"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    [request setValue:_state forHTTPHeaderField:@"X-SE-Check"];
    [request setValue:@"application/octet-stream" forHTTPHeaderField:@"Content-Type"];
    NSMutableData *data = [[_state dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    const uint8_t suffix[] = {0, 0xff, 13, 10};
    [data appendBytes:suffix length:sizeof(suffix)];
    request.HTTPBody = data;
    return request;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return nil;
    struct sockaddr_in address = { .sin_len = sizeof(address), .sin_family = AF_INET,
                                   .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    socklen_t length = sizeof(address);
    if (bind(fd, (struct sockaddr *)&address, length) || getsockname(fd, (struct sockaddr *)&address, &length) ||
        listen(fd, 4) || fcntl(fd, F_SETFL, O_NONBLOCK) < 0) {
        close(fd);
        return nil;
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
        return nil;
    }
    __weak SELoopback *weakSelf = self;
    dispatch_source_set_event_handler(_listener, ^{ @autoreleasepool { ServeRequest(fd, weakSelf); } });
    dispatch_source_set_cancel_handler(_listener, ^{ close(fd); });
    dispatch_resume(_listener);
    return self;
}

@end
