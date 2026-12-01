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
static BOOL cancelled;
static double elapsed;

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
    assert(strcmp(host, "synthetic.local") == 0 && strcmp(port, "22") == 0);
    assert(responses.count > 0 && responses.count <= 3 && hints->ai_socktype == SOCK_STREAM);
    first = (struct sockaddr_in6){.sin6_family = AF_INET6, .sin6_len = sizeof(first)};
    inet_pton(AF_INET6, "fd00::1", &first.sin6_addr);
    answers[0] = (struct addrinfo){.ai_family = AF_INET6, .ai_addr = (void *)&first, .ai_addrlen = sizeof(first)};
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
    assert(address->sa_family == (attempts == 0 ? AF_INET6 : AF_INET));
    NSString *response = responses[attempts++];
    if ([response isEqualToString:@"connected"]) return 0;
    if ([response isEqualToString:@"cancel"]) cancelled = YES;
    errno = [response isEqualToString:@"refused"] ? ECONNREFUSED : EINPROGRESS;
    return -1;
}

static int waitForTestSocket(struct pollfd *fds, nfds_t count, int timeout) {
    assert(count == 1 && fds->events == POLLOUT && timeout > 0 && timeout <= 100);
    elapsed += timeout / 1000.0;
    return 0;
}

#define getaddrinfo resolveTestHost
#define freeaddrinfo freeTestAnswers
#define connect connectTestSocket
#define poll waitForTestSocket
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
        puts("Resolved address fallback, deadline and cancellation cases passed");
    }
    return 0;
}
