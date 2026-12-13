#import <Foundation/Foundation.h>
// One outcome per saved address. A successful socket still needs SSH verification.
typedef NS_ENUM(NSInteger, CompanionVNCRouteResult) {
    CompanionVNCRouteResultConnected,
    CompanionVNCRouteResultNotFound,
    CompanionVNCRouteResultLookupTimeout,
    CompanionVNCRouteResultLookupFailed,
    CompanionVNCRouteResultExcluded,
    CompanionVNCRouteResultRefused,
    CompanionVNCRouteResultUnreachable,
    CompanionVNCRouteResultDenied,
    CompanionVNCRouteResultTimedOut,
    CompanionVNCRouteResultSocketFailed,
    CompanionVNCRouteResultCancelled
};
typedef void (^CompanionVNCRouteReport)(NSUInteger number, CompanionVNCRouteResult result, NSInteger elapsedMS);
// Caller owns a successful descriptor. Registration synchronizes Stop with socket ownership.
int CompanionVNCConnectLocal(NSString *host, BOOL (^cancelled)(void), BOOL (^registerSocket)(int));
// connectedIndex is optional and receives the zero-based index only on success.
int CompanionVNCConnectAddresses(NSArray<NSString *> *hosts, NSInteger port,
    BOOL (^cancelled)(void), BOOL (^registerSocket)(int), void (^progress)(NSUInteger, NSUInteger),
    NSInteger *failure, NSInteger *connectedIndex);
int CompanionVNCConnectAddressesReporting(NSArray<NSString *> *hosts, NSInteger port,
    BOOL (^cancelled)(void), BOOL (^registerSocket)(int), void (^progress)(NSUInteger, NSUInteger),
    CompanionVNCRouteReport report, NSInteger *failure, NSInteger *connectedIndex);
