#import "CompanionVNCDirectConnection.h"
#import "CompanionVNCDirectEndpoint.h"
#import <netdb.h>
#import <netinet/tcp.h>
#import <fcntl.h>
#import <poll.h>
#import <math.h>
#import <unistd.h>
#import <errno.h>

static NSArray<NSData *> *ResolveAddress(NSString *host, NSInteger port, double deadline,
    BOOL (^cancelled)(void), BOOL *retryable, CompanionVNCRouteResult *outcome) {
    *outcome = CompanionVNCRouteResultLookupTimeout;
    // getaddrinfo can block. Bound the owner's wait; resolver output has independent lifetime.
    dispatch_semaphore_t resolved = dispatch_semaphore_create(0);
    NSLock *resultLock = [NSLock new]; __block NSArray<NSData *> *addresses;
    __block int status;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        struct addrinfo hints = {.ai_family = AF_UNSPEC, .ai_socktype = SOCK_STREAM, .ai_protocol = IPPROTO_TCP};
        struct addrinfo *result = NULL; NSMutableArray *local = [NSMutableArray new];
        int code = getaddrinfo(host.UTF8String, [NSString stringWithFormat:@"%ld", (long)port].UTF8String, &hints, &result);
        if (code == 0) {
            for (struct addrinfo *p = result; p; p = p->ai_next) {
                if (CompanionVNCLocalEndpoint(p->ai_addr, p->ai_addrlen))
                    [local addObject:[NSData dataWithBytes:p->ai_addr length:p->ai_addrlen]];
            }
            freeaddrinfo(result);
        }
        [resultLock lock]; addresses = [local copy]; status = code; [resultLock unlock];
        dispatch_semaphore_signal(resolved);
    });
    while (!cancelled()) {
        double left = deadline - NSProcessInfo.processInfo.systemUptime;
        if (left <= 0) return nil;
        if (dispatch_semaphore_wait(resolved, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MIN(left, .1) * NSEC_PER_SEC)))) continue;
        [resultLock lock];
        NSArray *candidates = addresses;
        *retryable = status == EAI_AGAIN || status == EAI_NONAME;
        if (!candidates.count) {
            if (status == EAI_NONAME) *outcome = CompanionVNCRouteResultNotFound;
            else if (status == 0) *outcome = CompanionVNCRouteResultExcluded;
            else *outcome = CompanionVNCRouteResultLookupFailed;
        }
        [resultLock unlock];
        return candidates;
    }
    return nil;
}

static CompanionVNCRouteResult SocketFailure(int error) {
    switch (error) {
        case ECONNREFUSED: return CompanionVNCRouteResultRefused;
        case ENETDOWN: case ENETUNREACH: case EHOSTDOWN: case EHOSTUNREACH: return CompanionVNCRouteResultUnreachable;
        case EPERM: case EACCES: return CompanionVNCRouteResultDenied;
        case ETIMEDOUT: return CompanionVNCRouteResultTimedOut;
        default: return CompanionVNCRouteResultSocketFailed;
    }
}

static int ConnectAddress(NSString *host, NSInteger port, double lookupBudget, double tcpBudget, double totalDeadline,
    BOOL preferredLocal, BOOL (^cancelled)(void), BOOL (^registerSocket)(int), NSInteger *failure,
    CompanionVNCRouteResult *outcome) {
    double deadline = MIN(totalDeadline, NSProcessInfo.processInfo.systemUptime + lookupBudget);
    BOOL retryable = NO;
    NSArray *candidates = ResolveAddress(host, port, deadline, cancelled, &retryable, outcome);
    if (preferredLocal && retryable) {
        // Give a transient local miss one chance without consuming a fallback's time.
        // An answer set (even one with no permitted endpoints) is always final.
        if (NSProcessInfo.processInfo.systemUptime + .3 >= deadline) return -1;
        for (int tick = 0; tick < 6; ++tick) {
            if (cancelled() || NSProcessInfo.processInfo.systemUptime + .05 >= deadline) return -1;
            usleep(50000);
        }
        if (cancelled()) return -1;
        candidates = ResolveAddress(host, port, deadline, cancelled, &retryable, outcome);
    }
    if (!candidates.count || cancelled() || NSProcessInfo.processInfo.systemUptime >= deadline) return -1;
    deadline = MIN(totalDeadline, NSProcessInfo.processInfo.systemUptime + tcpBudget);
    // Keep a TCP failure even if a later name cannot be resolved.
    *failure = 11;
    for (NSUInteger i = 0; i < candidates.count; i++) {
        double now = NSProcessInfo.processInfo.systemUptime;
        if (cancelled() || now >= deadline) { *outcome = CompanionVNCRouteResultTimedOut; return -1; }
        // A timeout on one interface must leave time for its DNS siblings.
        double attemptDeadline = now + (deadline - now) / (candidates.count - i);
        NSData *data = candidates[i];
        const struct sockaddr *address = data.bytes;
        int fd = socket(address->sa_family, SOCK_STREAM, IPPROTO_TCP);
        if (fd < 0) { *outcome = SocketFailure(errno); continue; }
        int yes = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &yes, sizeof(yes));
        int flags = fcntl(fd, F_GETFL);
        if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
            *outcome = SocketFailure(errno); close(fd); continue;
        }
        if (!registerSocket(fd)) { close(fd); return -1; }
        BOOL connected = connect(fd, address, (socklen_t)data.length) == 0;
        int errorCode = connected ? 0 : errno;
        if (errorCode == EINPROGRESS) {
            errorCode = ETIMEDOUT;
            while (!cancelled()) {
                double remaining = attemptDeadline - NSProcessInfo.processInfo.systemUptime;
                if (remaining <= 0) break;
                struct pollfd p = {.fd = fd, .events = POLLOUT};
                int ready = poll(&p, 1, (int)ceil(MIN(remaining * 1000, 100.0)));
                if (ready < 0 && errno == EINTR) continue;
                if (ready != 0) {
                    socklen_t size = sizeof(errorCode);
                    if (ready < 0 || getsockopt(fd, SOL_SOCKET, SO_ERROR, &errorCode, &size) != 0) errorCode = errno;
                    connected = errorCode == 0;
                    break;
                }
            }
        }
        if (connected && !cancelled() && fcntl(fd, F_SETFL, flags) == 0) {
            *outcome = CompanionVNCRouteResultConnected;
            return fd;
        }
        *outcome = SocketFailure(connected ? errno : errorCode);
        registerSocket(-1); close(fd);
    }
    return -1;
}

int CompanionVNCConnectAddresses(NSArray<NSString *> *hosts, NSInteger port,
    BOOL (^cancelled)(void), BOOL (^registerSocket)(int), void (^progress)(NSUInteger, NSUInteger),
    NSInteger *failure, NSInteger *connectedIndex) {
    return CompanionVNCConnectAddressesReporting(hosts, port, cancelled, registerSocket, progress, nil, failure, connectedIndex);
}
int CompanionVNCConnectAddressesReporting(NSArray<NSString *> *hosts, NSInteger port,
    BOOL (^cancelled)(void), BOOL (^registerSocket)(int), void (^progress)(NSUInteger, NSUInteger),
    CompanionVNCRouteReport report, NSInteger *failure, NSInteger *connectedIndex) {
    if (!hosts.count || hosts.count > 8 || port < 1 || port > 65535) { *failure = 10; return -1; }
    double deadline = NSProcessInfo.processInfo.systemUptime + 16;
    *failure = 10;
    for (NSUInteger i = 0; i < hosts.count; i++) {
        double now = NSProcessInfo.processInfo.systemUptime;
        if (cancelled() || now >= deadline) break;
        // A slow resolver plus a silent socket must not exhaust the budget
        // for later saved routes. Unused time carries forward.
        BOOL preferredLocal = i == 0 && ([hosts[i].lowercaseString hasSuffix:@".local"]
                                        || [hosts[i].lowercaseString hasSuffix:@".local."]);
        BOOL extended = preferredLocal && hosts.count > 1;
        double hostDeadline = extended ? deadline - 2 * (hosts.count - 1)
                                       : now + (deadline - now) / (hosts.count - i);
        // Once there is no later address to protect, let a slow private
        // route use the single-address limits. Share the remaining time
        // with TCP, without shrinking the previous two-second lookup.
        BOOL last = i + 1 == hosts.count;
        double lookupBudget = last ? MIN(8, MAX(2, (deadline - now) / 2)) : (extended ? 5 : 2);
        double tcpBudget = last ? 8 : (extended ? 4 : 2);
        if (progress) progress(i + 1, hosts.count);
        CompanionVNCRouteResult result = CompanionVNCRouteResultSocketFailed;
        int socket = ConnectAddress(hosts[i], port, lookupBudget, tcpBudget,
                                    hostDeadline, preferredLocal, cancelled, registerSocket, failure, &result);
        if (report) report(i + 1, socket < 0 && cancelled() ? CompanionVNCRouteResultCancelled : result,
                           lround((NSProcessInfo.processInfo.systemUptime - now) * 1000));
        if (socket >= 0) {
            if (connectedIndex) *connectedIndex = (NSInteger)i;
            return socket;
        }
    }
    return -1;
}
int CompanionVNCConnectLocal(NSString *host, BOOL (^cancelled)(void), BOOL (^registerSocket)(int)) {
    NSInteger failure = 0;
    return CompanionVNCConnectAddresses(@[host], 5900, cancelled, registerSocket, nil, &failure, NULL);
}
