#import "CompanionVNCSession.h"

// These test doubles supply a frame without running the socket worker.
// Give the native admission checks the state the presentation callback
// would publish. Keep all reservation and interruption gates active.
static inline void PreparePresentedDesktop(CompanionVNCSession *session) {
    for (NSString *flag in @[@"running", @"inputReady", @"baselinePresented"]) {
        [session setValue:@YES forKey:flag];
    }
    [session setValue:@NO forKey:@"awaitingResumeFrame"];
}
