#import "../src/NWPublicIP.h"
#import <arpa/inet.h>

@interface NWPublicIP (Tests) <NSURLSessionDataDelegate>
- (instancetype)initWithConfiguration:(NSURLSessionConfiguration *)configuration;
@end

static void check(BOOL result, NSString *message) {
    if (!result) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        exit(1);
    }
}

static NSDictionary *primaryReply;
static NSDictionary *fallbackReply;
static NSUInteger requestCount;

static void prepare(NSDictionary *primary, NSDictionary *fallback) {
    @synchronized (NWPublicIP.class) {
        primaryReply = primary;
        fallbackReply = fallback;
        requestCount = 0;
    }
}

static NSUInteger countRequests(void) {
    @synchronized (NWPublicIP.class) {
        return requestCount;
    }
}

@interface MockIPProtocol : NSURLProtocol
@end

@implementation MockIPProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    check([self.request.URL.scheme isEqualToString:@"https"], @"HTTPS for every request");
    check(!self.request.HTTPBody.length && [self.request.HTTPMethod isEqualToString:@"GET"], @"no payload");
    check(self.request.timeoutInterval > 0 && self.request.timeoutInterval <= 6, @"bounded timeout");
    check([[self.request valueForHTTPHeaderField:@"Cache-Control"] containsString:@"no-store"], @"no-store request");
    NSString *host = self.request.URL.host;
    check([host isEqualToString:@"api64.ipify.org"] || [host isEqualToString:@"icanhazip.com"], @"allowed host");
    NSDictionary *reply;
    @synchronized (NWPublicIP.class) {
        ++requestCount;
        reply = [host isEqualToString:@"api64.ipify.org"] ? primaryReply : fallbackReply;
    }
    if (reply[@"pending"]) return;  // Completes only when the caller cancels.
    if (reply[@"error"]) {
        NSError *error = [NSError errorWithDomain:NSURLErrorDomain code:[reply[@"error"] integerValue] userInfo:nil];
        [self.client URLProtocol:self didFailWithError:error];
        return;
    }
    NSURL *url = reply[@"url"] ? [NSURL URLWithString:reply[@"url"]] : self.request.URL;
    NSInteger status = [reply[@"status"] integerValue] ?: 200;
    NSDictionary *headers = reply[@"headers"];
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:headers];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    for (NSString *chunk in reply[@"chunks"]) {
        [self.client URLProtocol:self didLoadData:[chunk dataUsingEncoding:NSUTF8StringEncoding]];
    }
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading {}
@end

// Only intercept the first host during the fallback integration test. The
// fallback then uses Apple's real HTTPS transport and normal system routing.
@interface SimulatedPrimaryTimeout : MockIPProtocol
@end
@implementation SimulatedPrimaryTimeout
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return [request.URL.host isEqualToString:@"api64.ipify.org"]; }
@end

static void waitFor(BOOL (^ready)(void), NSTimeInterval timeout, NSString *message) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!ready() && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    check(ready(), message);
}

static NWPublicIPResult *fetch(NWPublicIP *resolver) {
    __block NWPublicIPResult *answer;
    NSDate *started = NSDate.date;
    [resolver refresh:^(NWPublicIPResult *result) {
        check(NSThread.isMainThread, @"main callback");
        check(!answer, @"one callback");
        check([result.checkedAt timeIntervalSinceDate:started] >= 0, @"completion time");
        answer = result;
    }];
    waitFor(^BOOL { return answer != nil; }, 16, @"callback timeout");
    return answer;
}

static void expect(NWPublicIP *resolver, NWPublicIPStatus status, NSString *address, NSString *provider, NSUInteger count) {
    NWPublicIPResult *result = fetch(resolver);
    check(result.status == status, @"status");
    check((!address && !result.address) || [result.address isEqualToString:address], @"address");
    check((!provider && !result.provider) || [result.provider isEqualToString:provider], @"provider");
    check(countRequests() == count, @"request count");
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        if (argc > 1) {
            BOOL liveFallback = strcmp(argv[1], "--live-fallback") == 0;
            check(liveFallback || strcmp(argv[1], "--live") == 0, @"unexpected argument");
            if (liveFallback) {
                prepare(@{@"error": @(NSURLErrorTimedOut)}, nil);
                config.protocolClasses = @[SimulatedPrimaryTimeout.class];
            }
            NWPublicIP *resolver = [[NWPublicIP alloc] initWithConfiguration:config];
            NWPublicIPResult *result = fetch(resolver);
            check(result.status == NWPublicIPStatusSuccess, @"live HTTPS lookup failed");
            struct in_addr v4;
            struct in6_addr v6;
            BOOL ipv4 = inet_pton(AF_INET, result.address.UTF8String, &v4) == 1;
            check(ipv4 || inet_pton(AF_INET6, result.address.UTF8String, &v6) == 1, @"live IP validity");
            if (liveFallback) check([result.provider isEqualToString:@"icanhazip"], @"actual fallback");
            printf("Live %s query passed, returned %s.\n", result.provider.UTF8String, ipv4 ? "IPv4" : "IPv6");
            return 0;
        }
        config.protocolClasses = @[MockIPProtocol.class];
        NWPublicIP *resolver = [[NWPublicIP alloc] initWithConfiguration:config];
        NSDictionary *ipv4 = @{@"chunks": @[@"  203.0.", @"113.4\n"]};
        NSDictionary *ipv6 = @{@"chunks": @[@"2001:db8::1\n"]};
        prepare(ipv4, nil);
        expect(resolver, NWPublicIPStatusSuccess, @"203.0.113.4", @"ipify", 1);

        NSString *embeddedNul = [NSString stringWithCharacters:(unichar[]){'1','.', '1','.', '1','.', '1',0,'x'} length:9];
        NSString *padded = [@"" stringByPaddingToLength:124 withString:@" " startingAtIndex:0];
        NSArray *badPrimary = @[
            @{@"chunks": @[@"<html>login required</html>"]},
            @{@"chunks": @[embeddedNul]},
            @{@"chunks": @[@"invalid🙂"]},
            @{@"chunks": @[@"2001:db8::1", @"\n2001:db8::2"]},
            @{@"chunks": @[@""]},
            @{@"status": @503, @"chunks": ipv4[@"chunks"]},
            @{@"status": @307, @"chunks": ipv4[@"chunks"]},
            @{@"url": @"http://api64.ipify.org/", @"chunks": ipv4[@"chunks"]},
            @{@"url": @"https://unexpected.invalid/", @"chunks": ipv4[@"chunks"]},
            @{@"headers": @{@"Content-Length": @"9000"}, @"chunks": ipv4[@"chunks"]},
            @{@"chunks": @[padded, @"203.0.113.4"]},
            @{@"error": @(NSURLErrorTimedOut)},
            @{@"error": @(NSURLErrorNetworkConnectionLost)}
        ];
        for (NSDictionary *bad in badPrimary) {
            prepare(bad, ipv6);
            expect(resolver, NWPublicIPStatusSuccess, @"2001:db8::1", @"icanhazip", 2);
        }
        NSDictionary *timeout = @{@"error": @(NSURLErrorTimedOut)};
        NSDictionary *offline = @{@"error": @(NSURLErrorNotConnectedToInternet)};
        prepare(timeout, timeout);
        expect(resolver, NWPublicIPStatusFailed, nil, nil, 2);
        prepare(timeout, offline);
        expect(resolver, NWPublicIPStatusOffline, nil, nil, 2);
        prepare(offline, ipv6);
        expect(resolver, NWPublicIPStatusOffline, nil, nil, 1);
        prepare(ipv6, nil);
        expect(resolver, NWPublicIPStatusSuccess, @"2001:db8::1", @"ipify", 1);

        // Declining redirection prevents a request to the redirect destination.
        __block BOOL redirectCalled = NO;
        NSURLRequest *redirect = [NSURLRequest requestWithURL:[NSURL URLWithString:@"https://unexpected.invalid/"]];
        [resolver URLSession:(id)NSNull.null task:(id)NSNull.null willPerformHTTPRedirection:(id)NSNull.null
                  newRequest:redirect completionHandler:^(NSURLRequest *proposed) {
            redirectCalled = YES;
            check(proposed == nil, @"decline redirects");
        }];
        check(redirectCalled, @"redirection decision");

        __block BOOL stale = NO;
        for (NSNumber *explicitCancel in @[@YES, @NO]) {
            prepare(@{@"pending": @YES}, nil);
            [resolver refresh:^(__unused NWPublicIPResult *result) { stale = YES; }];
            waitFor(^BOOL { return countRequests() == 1; }, 2, @"in-flight request");
            if (explicitCancel.boolValue) [resolver cancel];
            prepare(ipv4, nil);
            expect(resolver, NWPublicIPStatusSuccess, @"203.0.113.4", @"ipify", 1);
            check(!stale, @"suppress cancelled and replaced callbacks");
        }
        puts("IP lookup checks passed: validation, transport errors, offline recovery, privacy, cancellation and replacement.");
    }
    return 0;
}
