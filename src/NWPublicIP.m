#import "NWPublicIP.h"
#import <arpa/inet.h>

typedef void (^NWIPCompletion)(NWPublicIPResult *);
static const NSUInteger maxResponseBytes = 128;

@implementation NWPublicIPResult

- (instancetype)initWithStatus:(NWPublicIPStatus)status address:(NSString *)address provider:(NSString *)provider {
    self = [super init];
    if (self) {
        _status = status;
        _address = [address copy];
        _provider = [provider copy];
        _checkedAt = NSDate.date;
    }
    return self;
}

@end

static NSString *validatedAddress(NSData *data) {
    if (!data.length) return nil;
    NSString *body = [[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding];
    NSString *address = [body stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    const char *text = address.UTF8String;
    if (!text || strlen(text) != address.length) return nil;

    struct in_addr v4;
    struct in6_addr v6;
    if (inet_pton(AF_INET, text, &v4) == 1 || inet_pton(AF_INET6, text, &v6) == 1) return address;
    return nil;
}

@interface NWPublicIP () <NSURLSessionDataDelegate>
@end

@implementation NWPublicIP {
    NSURLSessionConfiguration *_configuration;
    NSURLSession *_session;
    NSURLSessionDataTask *_task;
    NWIPCompletion _completion;
    NSMutableData *_buffer;
    BOOL _fallback;
}

- (instancetype)init {
    return [self initWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
}

- (instancetype)initWithConfiguration:(NSURLSessionConfiguration *)configuration {
    self = [super init];
    if (self) {
        _configuration = [configuration copy];
        _configuration.URLCache = nil;
        _configuration.HTTPCookieStorage = nil;
        _configuration.HTTPShouldSetCookies = NO;
        _configuration.URLCredentialStorage = nil;
        _configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        _configuration.timeoutIntervalForRequest = 5;
        _configuration.timeoutIntervalForResource = 6;
        _configuration.waitsForConnectivity = NO;
    }
    return self;
}

- (void)cancel {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self cancel]; });
        return;
    }
    _completion = nil;
    _task = nil;
    _buffer = nil;
    [_session invalidateAndCancel];
    _session = nil;
}

- (void)refresh:(NWIPCompletion)completion {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self refresh:completion]; });
        return;
    }
    [self cancel];
    _completion = [completion copy];
    // One bounded session per refresh. Its serial main queue also serializes
    // cancellation, response validation, and callbacks with UI updates.
    _session = [NSURLSession sessionWithConfiguration:_configuration delegate:self delegateQueue:NSOperationQueue.mainQueue];
    [self startRequestUsingFallback:NO];
}

- (void)startRequestUsingFallback:(BOOL)fallback {
    _fallback = fallback;
    _buffer = nil;
    NSString *endpoint = fallback ? @"https://icanhazip.com/" : @"https://api64.ipify.org/";
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:endpoint]];
    request.timeoutInterval = _configuration.timeoutIntervalForRequest;
    [request setValue:@"no-store, no-cache" forHTTPHeaderField:@"Cache-Control"];
    [request setValue:@"text/plain" forHTTPHeaderField:@"Accept"];
    _task = [_session dataTaskWithRequest:request];
    [_task resume];
}

// Only the two configured destinations should learn the public address.
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
    BOOL accept = task == _task && http.statusCode == 200 && [http.URL isEqual:task.originalRequest.URL]
        && http.expectedContentLength <= (int64_t)maxResponseBytes;
    if (accept) _buffer = [NSMutableData dataWithCapacity:maxResponseBytes];
    completionHandler(accept ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if (task != _task || !_buffer) return;
    if (data.length > maxResponseBytes - _buffer.length) {
        _buffer = nil;
        [task cancel];
        return;
    }
    [_buffer appendData:data];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (task != _task) return;
    NSString *address = error ? nil : validatedAddress(_buffer);
    BOOL offline = [error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorNotConnectedToInternet;
    if (!address && !_fallback && !offline) {
        [self startRequestUsingFallback:YES];
        return;
    }

    NWPublicIPStatus status = offline ? NWPublicIPStatusOffline : NWPublicIPStatusFailed;
    NSString *provider = nil;
    if (address) {
        status = NWPublicIPStatusSuccess;
        provider = _fallback ? @"icanhazip" : @"ipify";
    }
    NWPublicIPResult *result = [[NWPublicIPResult alloc] initWithStatus:status address:address provider:provider];
    NWIPCompletion completion = _completion;
    _completion = nil;
    _task = nil;
    _buffer = nil;
    [_session finishTasksAndInvalidate];
    _session = nil;
    if (completion) completion(result);
}

@end
