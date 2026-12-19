// Exercise the production resolver-to-socket loop with deterministic time and no network traffic.
#import <Foundation/Foundation.h>
#import <arpa/inet.h>
#import <assert.h>
#import <errno.h>
#import <fcntl.h>
#import <netdb.h>
#import <netinet/tcp.h>
#import <poll.h>
#import <unistd.h>

static NSArray<NSString *> *responses;
static NSUInteger attempts;
// The fake resolver can change both while the owner waits on its deadline.
static _Atomic(BOOL) cancelled;
static _Atomic(double) elapsed;
static NSArray<NSString *> *lookups;
static NSUInteger lookupIndex;
static int pendingMilliseconds;

@interface DialClock : NSObject
+ (instancetype)processInfo;
- (NSTimeInterval)systemUptime;
@end
@implementation DialClock
+ (instancetype)processInfo { static DialClock *clock; if (!clock) clock = [DialClock new]; return clock; }
- (NSTimeInterval)systemUptime { return elapsed; }
@end

static int resolveTestHost(const char *host, const char *port, const struct addrinfo *hints, struct addrinfo **result) {
    static struct addrinfo answers[3];
    static struct sockaddr_in6 first;
    static struct sockaddr_in siblings[2];
    assert(strcmp(port, "22") == 0);
    NSString *lookup = nil;
    if (lookups) {
        assert(lookupIndex < lookups.count);
        lookup = lookups[lookupIndex++];
        if ([lookup isEqual:@"cancel"]) { cancelled = YES; return EAI_NONAME; }
        if ([lookup isEqual:@"missing"]) return EAI_NONAME;
        if ([lookup isEqual:@"temporary"]) return EAI_AGAIN;
        if ([lookup isEqual:@"lateMiss"]) { elapsed += 1.9; return EAI_NONAME; }
        if ([lookup isEqual:@"slowAnswer"]) elapsed += 3;
        if ([lookup isEqual:@"tooLate"]) elapsed += 5;
        if ([lookup isEqual:@"dualStack"]) responses = @[@"timeout", @"connected"];
        if ([lookup isEqual:@"slow"]) elapsed += 1.5;
    } else assert(strcmp(host, "synthetic.local") == 0);
    assert(responses.count > 0 && responses.count <= 3 && hints->ai_socktype == SOCK_STREAM);
    first = (struct sockaddr_in6){.sin6_family = AF_INET6, .sin6_len = sizeof(first)};
    inet_pton(AF_INET6, [lookup isEqual:@"public"] ? "2001:db8::1" : "fd00::1", &first.sin6_addr);
    answers[0] = (struct addrinfo){.ai_family = AF_INET6, .ai_addr = (void *)&first, .ai_addrlen = sizeof(first)};
    if ([lookup isEqual:@"delayedTCP"]) {
        siblings[0] = (struct sockaddr_in){.sin_family = AF_INET, .sin_len = sizeof(struct sockaddr_in)};
        inet_pton(AF_INET, "100.64.0.42", &siblings[0].sin_addr);
        answers[0] = (struct addrinfo){.ai_family = AF_INET, .ai_addr = (void *)&siblings[0], .ai_addrlen = sizeof(siblings[0])};
    }
    for (NSUInteger i = 1; i < responses.count; i++) {
        siblings[i - 1] = (struct sockaddr_in){.sin_family = AF_INET, .sin_len = sizeof(struct sockaddr_in),
                                              .sin_addr.s_addr = htonl(0x0a000000u + (uint32_t)i)};
        answers[i] = (struct addrinfo){.ai_family = AF_INET, .ai_addr = (void *)&siblings[i - 1], .ai_addrlen = sizeof(struct sockaddr_in)};
        answers[i - 1].ai_next = &answers[i];
    }
    *result = answers;
    return 0;
}

static void freeTestAnswers(struct addrinfo *result) { (void)result; }

static int connectTestSocket(int fd, const struct sockaddr *address, socklen_t length) {
    assert(fd >= 0 && length >= sizeof(struct sockaddr));
    pendingMilliseconds = 0;
    if (lookups) {
        NSString *response = lookups[lookupIndex - 1];
        if ([response isEqual:@"answer"] || [response isEqual:@"slowAnswer"]) return 0;
        if ([response isEqual:@"delayedTCP"]) {
            assert(address->sa_family == AF_INET);
            pendingMilliseconds = 2700;
            errno = EINPROGRESS;
            return -1;
        }
        if ([response isEqual:@"dualStack"]) {
            if (address->sa_family == AF_INET6) { errno = EINPROGRESS; return -1; }
            elapsed += 1.5;
            return 0;
        }
        if ([response isEqual:@"unreachable"]) { errno = EHOSTUNREACH; return -1; }
        if ([response isEqual:@"denied"]) { errno = EACCES; return -1; }
        assert([response isEqual:@"refused"] || [response isEqual:@"slow"]);
        errno = [response isEqual:@"refused"] ? ECONNREFUSED : EINPROGRESS;
        return -1;
    }
    assert(address->sa_family == (attempts == 0 ? AF_INET6 : AF_INET));
    NSString *response = responses[attempts++];
    if ([response isEqualToString:@"connected"]) return 0;
    if ([response isEqualToString:@"cancel"]) cancelled = YES;
    errno = [response isEqualToString:@"refused"] ? ECONNREFUSED : EINPROGRESS;
    return -1;
}

static int waitForTestSocket(struct pollfd *fds, nfds_t count, int timeout) {
    assert(count == 1 && fds->events == POLLOUT && timeout > 0 && timeout <= 100);
    if (pendingMilliseconds > 0) {
        int step = MIN(timeout, pendingMilliseconds);
        elapsed += step / 1000.0;
        pendingMilliseconds -= step;
        return pendingMilliseconds == 0;
    }
    elapsed += timeout / 1000.0;
    return 0;
}

static int testSocketError(int fd, int level, int option, void *value, socklen_t *length) {
    assert(fd >= 0 && level == SOL_SOCKET && option == SO_ERROR && *length == sizeof(int));
    assert([lookups[lookupIndex - 1] isEqual:@"delayedTCP"] && pendingMilliseconds == 0);
    *(int *)value = 0;
    return 0;
}

static int advanceTestClock(useconds_t delay) {
    elapsed += delay / 1000000.0;
    return 0;
}

#define usleep advanceTestClock
#define getaddrinfo resolveTestHost
#define freeaddrinfo freeTestAnswers
#define connect connectTestSocket
#define poll waitForTestSocket
#define getsockopt testSocketError
#define NSProcessInfo DialClock
#import "CompanionVNCDirectConnection.m"

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        assert(argc == 2);
        NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];
        NSDictionary *profile = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        NSArray *cases = profile[@"resolvedAddressFallbackCases"];
        assert(cases.count > 0);
        for (NSDictionary *test in cases) {
            responses = test[@"responses"]; attempts = 0; elapsed = 0; cancelled = NO;
            __block int registered = -1;
            NSInteger failure = 0, index = -1;
            int fd = CompanionVNCConnectAddresses(@[@"synthetic.local"], 22, ^{ return cancelled; }, ^BOOL(int socket) {
                assert(registered == -1 || socket == -1);
                registered = socket;
                return YES;
            }, nil, &failure, &index);
            BOOL connected = [test[@"connected"] boolValue];
            assert((fd >= 0) == connected && attempts == [test[@"attempts"] unsignedIntegerValue]);
            assert(index == (connected ? 0 : -1) && registered == fd && elapsed <= 8.002);
            if (fd >= 0) close(fd);
        }
        NSArray *routes = profile[@"savedRouteCases"];
        assert(routes.count >= 21);
        NSDictionary *labels = @{@(CompanionVNCRouteResultConnected):@"connected", @(CompanionVNCRouteResultRefused):@"refused",
            @(CompanionVNCRouteResultNotFound):@"notFound", @(CompanionVNCRouteResultTimedOut):@"tcpTimeout",
            @(CompanionVNCRouteResultDenied):@"denied", @(CompanionVNCRouteResultUnreachable):@"unreachable",
            @(CompanionVNCRouteResultLookupTimeout):@"lookupTimeout", @(CompanionVNCRouteResultExcluded):@"excluded"};
        for (NSDictionary *test in routes) {
            lookups = test[@"lookup"]; lookupIndex = 0; cancelled = NO; elapsed = 0;
            responses = @[@"connected"];
            NSMutableArray *names = [NSMutableArray new];
            for (NSUInteger i = 0; i < [test[@"hosts"] unsignedIntegerValue]; ++i)
                [names addObject:[NSString stringWithFormat:@"synthetic%lu.local", (unsigned long)i]];
            if (test[@"preferred"]) names[0] = test[@"preferred"];
            __block NSUInteger tried = 0;
            NSInteger failure = 0, index = -1;
            __block NSUInteger reports = 0;
            int fd = CompanionVNCConnectAddressesReporting(names, 22, ^{ return cancelled; },
                ^BOOL(int socket) { (void)socket; return YES; },
                ^(NSUInteger n, NSUInteger total) { ++tried; assert(n == tried && total == names.count && reports + 1 == n); },
                ^(NSUInteger n, CompanionVNCRouteResult outcome, NSInteger ms) {
                    reports++;
                    assert(reports == n && n == tried);
                    if (test[@"outcomes"]) assert([labels[@(outcome)] isEqual:test[@"outcomes"][n-1]]);
                    if (test[@"elapsedMS"]) assert(labs(ms - [test[@"elapsedMS"][n-1] integerValue]) <= 2);
                },
                &failure, &index);
            assert(reports == tried);
            assert(index == [test[@"index"] integerValue] && (fd >= 0) == (index >= 0));
            assert(tried == [test[@"tried"] unsignedIntegerValue] && lookupIndex == [test[@"lookups"] unsignedIntegerValue]);
            assert(elapsed <= 16.002);
            if (fd >= 0) close(fd);
            else assert(failure == [test[@"failure"] integerValue]);
        }
        puts("Saved routes, resolved address fallback, deadline and cancellation cases passed");
    }
    return 0;
}
