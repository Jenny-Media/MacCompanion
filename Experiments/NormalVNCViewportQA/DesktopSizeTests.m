#import <XCTest/XCTest.h>
#import "CompanionVNCViewer.h"
#import "CompanionVNCDesktopSize.h"
#import "CompanionVNCControls.h"
#import "CompanionVNCMenu.h"
#import "CompanionVNCDisplayPicker.h"
#import "CompanionVNCViewport.h"
#import <rfb/rfbclient.h>
#import <arpa/inet.h>
#import <errno.h>
#import <sys/socket.h>
#import <unistd.h>
#import <fcntl.h>
static rfbBool RejectMetricRead(rfbClient *client) { (void)client; return FALSE; }
@protocol DesktopLoginRecoveryTesting <NSObject>
- (void)editWithUsername:(NSString *)username password:(NSString *)password remember:(BOOL)remember;
- (NSDictionary *)beginLogin;
- (NSDictionary *)loginForResume;
- (void)authenticated;
@end
@interface CompanionVNCSession (PrototypeTesting)
- (BOOL)requestDesktopSizeWidth:(double)width height:(double)height;
- (BOOL)requestDesktopDisplayID:(uint32_t)identifier;
- (void)configureClient:(rfbClient *)client;
- (BOOL)registerSocket:(int)socket;
- (BOOL)expireVirtualStartupIfNeededLocked:(double)now;
- (BOOL)allocate:(rfbClient *)client;
- (BOOL)resetBaseline:(rfbClient *)client continuingSizeCorrection:(BOOL)continuing;
- (BOOL)installDesktopReadService:(rfbClient *)client;
- (BOOL)servicePendingInput:(rfbClient *)client;
- (void)processConnectedClient:(rfbClient *)client;
- (BOOL)handleServerMessage:(rfbClient *)client;
- (BOOL)shouldYieldForDisplayHandoff:(rfbClient *)client;
- (BOOL)processDesktopSizeChange:(rfbClient *)client;
- (BOOL)matchesRequestedWidth:(int)width height:(int)height;
- (BOOL)configureDesktopUpdates:(rfbClient *)client;
- (BOOL)stopAutomaticUpdates:(rfbClient *)client;
- (BOOL)requestFullDesktop:(rfbClient *)client;
- (BOOL)maintainDesktopBaseline:(rfbClient *)client now:(double)now;
- (BOOL)resumeDesktopPull:(rfbClient *)client;
- (void)recordDesktopSwitchLocked:(double)now;
- (BOOL)requestPendingDesktopLayout:(rfbClient *)client;
- (rfbBool)displayLayout:(rfbClient *)client encoding:(int)encoding;
- (void)updatedX:(int)x y:(int)y width:(int)width height:(int)height;
- (void)publishFrame:(rfbClient *)client;
- (void)finish:(NSString *)state;
@end
// Exercise the real connection reset, then supply an authenticated socket
// pair in place of the asynchronous login.
@interface MirrorStartupSession : CompanionVNCSession
@property(nonatomic, copy) void (^beforeCoverageReset)(void);
@end
@implementation MirrorStartupSession
- (void)runSocket:(int)socket addresses:(NSArray<NSString *> *)addresses port:(NSInteger)port
             user:(NSString *)user password:(NSString *)password {}
- (BOOL)resetBaseline:(rfbClient *)client continuingSizeCorrection:(BOOL)continuing {
    if (self.beforeCoverageReset) self.beforeCoverageReset();
    return [super resetBaseline:client continuingSizeCorrection:continuing];
}
@end
@interface CompanionVNCControls (DesktopMenuTesting)
- (void)open;
@end
@interface DesktopMenuPan : UIPanGestureRecognizer
@property UIGestureRecognizerState sampleState;
@end
@implementation DesktopMenuPan
- (UIGestureRecognizerState)state { return self.sampleState; }
- (CGPoint)translationInView:(UIView *)view { return CGPointZero; }
- (CGPoint)velocityInView:(UIView *)view { return CGPointZero; }
@end
@interface CompanionVNCViewer (DesktopSizeTesting)
- (void)showViewMenu;
- (void)performControlAction:(NSDictionary *)action;
- (NSArray *)displayMenuSections;
- (NSArray *)inputMenuSections;
- (void)frame:(UIImage *)frame;
- (void)selectDisplay:(NSDictionary *)display;
- (void)applyViewportRatio:(CGFloat)ratio center:(CGPoint)center;
- (CGPoint)viewportCenter;
- (void)prepareConnection;
- (void)reportDiagnostics:(NSDictionary *)stats;
- (void)updateConnectionChrome;
- (CGRect)canvasViewportBounds;
- (CGRect)canvasViewportFrame;
- (NSInteger)devicePresetForSceneOrientation;
- (CGRect)activeDivision;
- (void)keyboard;
- (void)keyboardFrame:(NSNotification *)notification;
- (CGSize)deviceDesktopViewportPixelsForPreset:(NSInteger)preset;
- (BOOL)pointerForGesture:(UIGestureRecognizer *)gesture point:(CGPoint *)point;
- (NSDictionary *)cursorDiagnosticFlags;
- (void)presentMenu:(NSString *)title sections:(NSArray *)sections;
- (BOOL)applyDesktopSizePreset:(NSInteger)preset;
- (void)updateDesktopSizeState;
- (void)updateDisplayModeRestoration;
- (void)expireDisplayModeVerification:(CompanionVNCSession *)owner generation:(NSUInteger)generation;
- (void)checkVirtualDisplayHandoffDeadline:(CompanionVNCSession *)owner generation:(NSUInteger)generation;
- (BOOL)applyStreamDisplay:(NSNumber *)identifier;
- (BOOL)applyMirrorDisplay;
- (UIAlertController *)displayModeConfirmationForPreset:(NSInteger)preset;
- (BOOL)acceptDisplayModeConfirmation:(id)confirmation;
- (UIAlertController *)inputOnlyConfirmation;
- (void)cancelDisplayModeConfirmation;
- (BOOL)restartDisplayModePreset:(NSInteger)preset;
- (void)connectionAction;
- (void)loginEdited;
- (void)startResuming:(BOOL)resuming;
- (void)startAutomatically;
- (void)restoreSavedDisplay;
- (void)completeResumeReadiness;
- (void)completeDisplayModeVerified:(BOOL)verified;
- (void)finishDisplayModeAttemptWithFailure:(NSInteger)stage;
- (BOOL)deferDisplayFailureForFiles:(NSInteger)stage;
- (BOOL)desktopSizeMatchesPreset:(NSInteger)preset;
@end
@interface CompanionVNCViewer (DesktopSizeTestActions)
- (BOOL)acceptCurrentDisplayModeConfirmation;
@end
@implementation CompanionVNCViewer (DesktopSizeTestActions)
- (BOOL)acceptCurrentDisplayModeConfirmation {
    return [self acceptDisplayModeConfirmation:[self valueForKey:@"displayConfirmation"]];
}
@end
@interface DesktopSizeSession : CompanionVNCSession
@property BOOL usable, available;
@property BOOL awaitingFirstFrame;
@property BOOL ended;
@property NSInteger expiredStage;
@property NSInteger requests, lastPreset;
@property NSDictionary *snapshot;
@property NSDictionary *catalogue;
@property NSNumber *requestedDisplay;
@end
@implementation DesktopSizeSession
- (instancetype)init {
    if ((self=[super init])) { [self setValue:@3200 forKey:@"framebufferWidth"]; [self setValue:@1200 forKey:@"framebufferHeight"]; }
    return self;
}
- (BOOL)running { return !self.ended; }
- (BOOL)established { return self.usable; }
- (BOOL)connected { return self.usable; }
- (BOOL)desktopFrameReady { return self.usable && !self.awaitingFirstFrame; }
- (BOOL)desktopSizeAvailable { return self.available && !self.localPointerInteractionActive; }
- (NSDictionary *)diagnosticCounters { return self.snapshot ?: @{}; }
- (NSInteger)expiredVirtualDisplayHandoffStageAtTime:(NSTimeInterval)now { return self.expiredStage; }
- (BOOL)requestDesktopSizePreset:(NSInteger)preset { self.requests++; self.lastPreset=preset; return self.available; }
- (BOOL)requestDesktopSizePresetForHandoff:(NSInteger)preset { self.requests++; self.lastPreset=preset; return self.available && self.displayHandoffInputBlocked; }
- (NSDictionary *)desktopDisplayLayout { return self.catalogue ?: @{}; }
- (BOOL)requestDesktopDisplayID:(uint32_t)identifier { self.requestedDisplay=@(identifier); return self.available; }
@end
@interface InterruptingResizeSession : CompanionVNCSession
@end
@implementation InterruptingResizeSession
- (BOOL)stopAutomaticUpdates:(rfbClient *)client {
    BOOL stopped = [super stopAutomaticUpdates:client];
    if (stopped) [self suspendInputForInterruption];
    return stopped;
}
@end
@interface DesktopSizeViewer : CompanionVNCViewer
@property NSString *menuTitle;
@property NSArray *menuSections;
@property BOOL requestedResume;
@property NSUInteger startCount;
@property NSInteger simulatedOrientationPreset;
@property BOOL useSceneOrientation;
@property CGRect simulatedDivision;
@property CGSize simulatedLandscapePixels;
@property BOOL captureRotationSheet;
@property UIAlertController *rotationSheet;
@end
@implementation DesktopSizeViewer
- (CGRect)activeDivision {
    return CGRectEqualToRect(self.simulatedDivision, CGRectZero) ? [super activeDivision] : self.simulatedDivision;
}
- (void)presentMenu:(NSString *)title sections:(NSArray *)sections { self.menuTitle=title; self.menuSections=sections; }
- (void)startResuming:(BOOL)resuming { self.startCount++; self.requestedResume=resuming; [self setValue:@YES forKey:@"starting"]; }
- (NSInteger)devicePresetForSceneOrientation {
    return self.useSceneOrientation ? [super devicePresetForSceneOrientation] : self.simulatedOrientationPreset;
}
- (CGSize)deviceDesktopViewportPixelsForPreset:(NSInteger)preset {
    if (preset == CompanionVNCDesktopMatchDevice && self.simulatedLandscapePixels.width > 0) return self.simulatedLandscapePixels;
    return [super deviceDesktopViewportPixelsForPreset:preset];
}
- (void)presentViewController:(UIViewController *)controller animated:(BOOL)animated completion:(void (^)(void))completion {
    if (self.captureRotationSheet && [controller isKindOfClass:UIAlertController.class]) {
        self.rotationSheet = (UIAlertController *)controller;
        return;
    }
    [super presentViewController:controller animated:animated completion:completion];
}
@end
@interface DesktopSizeTests : XCTestCase
- (DesktopSizeViewer *)viewerWithSession:(DesktopSizeSession *)session;
@end
@implementation DesktopSizeTests
- (void)testAutomaticDeviceSizeWaitsForThePresentationScreen {
    DesktopSizeViewer *viewer = [DesktopSizeViewer new]; [viewer loadViewIfNeeded];
    viewer.restoredDesktopSizePreset = 2;
    viewer.requestedVirtualDesktopSizePreset = 4;
    XCTAssertNil(viewer.view.window);
    [viewer startAutomatically];
    XCTAssertTrue([[viewer valueForKey:@"waitingForAutomaticConnectionScene"] boolValue]);
    XCTAssertEqual(viewer.startCount, 0);

    UIWindowScene *scene = (id)UIApplication.sharedApplication.connectedScenes.anyObject;
    if (!scene) { XCTFail(@"The hosted test must have a window scene"); return; }
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
    window.rootViewController = viewer;
    window.hidden = NO;
    [viewer viewDidAppear:NO];
    XCTAssertEqual(viewer.startCount, 1);
    XCTAssertFalse([[viewer valueForKey:@"waitingForAutomaticConnectionScene"] boolValue]);
    window.hidden = YES; window.rootViewController = nil;
    [viewer stopViewer];
}

- (void)testPortraitRequiresPortraitGeometryAndFreshPixels {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return;
    DesktopSizeSession *session = [DesktopSizeSession new];
    session.deviceLandscapeViewportPixels = CGSizeMake(2528, 1248);
    session.devicePortraitViewportPixels = CGSizeMake(1320, 2376);
    DesktopSizeViewer *viewer = [self viewerWithSession:session];
    session.snapshot = @{@"layoutVirtual": @YES, @"layoutCount": @1, @"layoutWidth": @2528, @"layoutHeight": @1248,
                         @"framebufferWidth": @2528, @"framebufferHeight": @1248};
    XCTAssertTrue([viewer desktopSizeMatchesPreset:4]);
    XCTAssertFalse([viewer desktopSizeMatchesPreset:5]);
    session.snapshot = @{@"layoutVirtual": @YES, @"layoutCount": @1, @"layoutWidth": @1320, @"layoutHeight": @2376,
                         @"framebufferWidth": @1320, @"framebufferHeight": @2376};
    session.awaitingFirstFrame = YES;
    XCTAssertFalse([viewer desktopSizeMatchesPreset:5]);
    session.awaitingFirstFrame = NO;
    XCTAssertTrue([viewer desktopSizeMatchesPreset:5]);
    XCTAssertFalse([viewer desktopSizeMatchesPreset:4]);
    [viewer stopViewer];
}

- (void)testDesktopSizeMenuKeepsTheVerifiedPresetSelectedAfterViewportChanges {
    DesktopSizeSession *session = [DesktopSizeSession new];
    DesktopSizeViewer *viewer = [self viewerWithSession:session];
    session.catalogue = @{@"views": @[@{@"id": @1}]};
    session.snapshot = self.acceptedSnapshot; // Balanced also resolves to 2560 × 1600.
    viewer.verifiedVirtualDesktopSizePreset = CompanionVNCDesktopMatchDevice;
    viewer.verifiedVirtualDesktopPixels = CGSizeMake(2560, 1600);
    for (NSNumber *height in @[@1600, @1248]) {
        viewer.simulatedLandscapePixels = CGSizeMake(2560, height.doubleValue);
        [viewer showViewMenu];
        NSArray<NSDictionary *> *rows = viewer.menuSections.firstObject[@"items"][1][@"choices"];
        NSDictionary *landscape = rows[CompanionVNCDesktopMatchDevice - 1];
        XCTAssertEqualObjects(landscape[@"preset"], @(CompanionVNCDesktopMatchDevice));
        XCTAssertEqualObjects(landscape[@"selected"], @YES);
        XCTAssertEqualObjects(rows[CompanionVNCDesktopBalanced - 1][@"selected"], @NO);
        XCTAssertEqual([landscape[@"subtitle"] hasPrefix:@"Resize to "], height.intValue != 1600);
    }
    [viewer stopViewer];
}
- (void)testDeviceSizeMenuRefreshesAnOutdatedSizeBeforeApplyingIt {
    DesktopSizeSession *session = [DesktopSizeSession new];
    DesktopSizeViewer *viewer = [self viewerWithSession:session];
    session.catalogue = @{@"views": @[@{@"id": @1}]};
    session.snapshot = self.acceptedSnapshot;
    viewer.simulatedLandscapePixels = CGSizeMake(2528, 1248);
    [viewer showViewMenu];
    NSDictionary *stale = viewer.menuSections.firstObject[@"items"][1][@"choices"][CompanionVNCDesktopMatchDevice - 1];
    XCTAssertEqualObjects(stale[@"subtitle"], @"2528 × 1248 px");
    viewer.simulatedLandscapePixels = CGSizeMake(2400, 1200);
    [viewer performControlAction:stale];
    XCTAssertEqual(session.requests, 0);
    NSDictionary *current = viewer.menuSections.firstObject[@"items"][1][@"choices"][CompanionVNCDesktopMatchDevice - 1];
    XCTAssertEqualObjects(current[@"subtitle"], @"2400 × 1200 px");
    [viewer performControlAction:current];
    XCTAssertEqual(session.requests, 1);
    XCTAssertTrue(CGSizeEqualToSize(session.deviceLandscapeViewportPixels, CGSizeMake(2400,1200)));
    [viewer stopViewer];
}

- (void)testRejectedDeviceSizeRetriesLastVerifiedSizeAndPreservesTheSavedChoice {
    for (NSNumber *lastSize in @[@0, @3, @4]) {
        DesktopSizeSession *session = [DesktopSizeSession new];
        session.deviceLandscapeViewportPixels = CGSizeMake(2528, 1248);
        DesktopSizeViewer *viewer = [self viewerWithSession:session];
        viewer.restoredDesktopSizePreset = 4;
        viewer.verifiedVirtualDesktopSizePreset = lastSize.integerValue;
        [viewer setValue:@(CompanionVNCDisplayHandoffPhaseWaitingForResize) forKeyPath:@"displayHandoff.phase"];
        [viewer setValue:@4 forKeyPath:@"displayHandoff.targetPreset"];
        [viewer setValue:@4 forKeyPath:@"displayHandoff.previousPreset"];
        __block NSInteger saved = 0, verified = 0;
        viewer.desktopSizeSelectionHandler = ^(NSInteger preset) { saved = preset; };
        viewer.desktopSizeVerifiedHandler = ^(NSInteger preset, CGSize pixels) { verified = preset; };

        session.snapshot = @{@"probeRequestWritten": @YES};
        [viewer finishDisplayModeAttemptWithFailure:117];
        XCTAssertTrue(viewer.requestedResume);
        NSInteger fallback = lastSize.integerValue == 3 ? 3 : 2;
        XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.targetPreset"], @(fallback));
        XCTAssertEqual(saved, 0);
        XCTAssertEqual(verified, 0);
        NSInteger width = fallback == 3 ? 2880 : 2560, height = fallback == 3 ? 1800 : 1600;
        session.snapshot = @{@"layoutVirtual": @YES, @"layoutCount": @1, @"layoutWidth": @(width), @"layoutHeight": @(height),
                             @"framebufferWidth": @(width), @"framebufferHeight": @(height)};
        session.awaitingFirstFrame = YES;
        [viewer updateDisplayModeRestoration];
        XCTAssertEqual(verified, 0);
        session.awaitingFirstFrame = NO;
        [viewer updateDisplayModeRestoration];
        XCTAssertEqual(viewer.restoredDesktopSizePreset, 4);
        XCTAssertEqual(saved, 0);
        XCTAssertEqual(verified, fallback);
        NSString *dimensions = [NSString stringWithFormat:@"%ld × %ld", (long)width, (long)height];
        XCTAssertTrue([((UILabel *)[viewer valueForKey:@"status"]).text containsString:dimensions]);
        [viewer stopViewer];
    }
}

- (void)testUnwrittenDeviceSizeSurvivesStartupTimeoutAndLiveDisconnect {
    for (NSNumber *startup in @[@YES, @NO]) {
        DesktopSizeViewer *viewer = [self viewerWithSession:[DesktopSizeSession new]];
        [viewer prepareConnection];
        CompanionVNCSession *session = viewer.session;
        viewer.restoredDesktopSizePreset = 3;
        viewer.requestedVirtualDesktopSizePreset = 4;
        viewer.preferredVirtualDesktopSizePreset = 4;
        __block NSInteger rejected = 0;
        viewer.desktopSizeRejectedHandler = ^(NSInteger preset) { rejected = preset; };
        if (startup.boolValue) {
            [viewer setValue:@(CompanionVNCDisplayHandoffPhaseVerifying) forKeyPath:@"displayHandoff.phase"];
            [viewer setValue:@4 forKeyPath:@"displayHandoff.targetPreset"];
            [viewer setValue:@3 forKeyPath:@"displayHandoff.previousPreset"];
            [session setValue:@1 forKey:@"virtualStartupDeadline"];
            XCTAssertTrue([session expireVirtualStartupIfNeededLocked:1]);
        } else {
            [viewer setValue:@4 forKey:@"pendingDesktopSizePreset"];
            [session setValue:@YES forKey:@"desktopResizePending"];
            [session finish:@"Connection ended — reconnect"];
            XCTAssertEqualObjects(session.diagnosticCounters[@"probeOutcome"], @3);
        }
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequestWritten"], @NO);
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeVerificationFailed"], @NO);

        session.stateHandler(@"Connection ended — reconnect", session.diagnosticCounters);

        XCTAssertEqual(viewer.startCount, 0u);
        XCTAssertEqual(rejected, 0);
        XCTAssertEqual(viewer.requestedVirtualDesktopSizePreset, 4);
        if (startup.boolValue) {
            XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.failedPreset"], @4);
            XCTAssertEqualObjects([viewer valueForKey:@"lastConnectionFailure"][@"displayModeFailureStage"], @102);
        }
        [viewer stopViewer];
    }
}

- (void)testDeviceSizeFallbackReusesVerifiedPixelsAndAdoptsMatchingLayout {
    DesktopSizeSession *previous = [DesktopSizeSession new];
    DesktopSizeViewer *viewer = [self viewerWithSession:previous];
    BOOL phone = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
    NSInteger preset = phone ? CompanionVNCDesktopPortrait : CompanionVNCDesktopMatchDevice;
    NSDictionary *portrait = self.fixture[@"rotatedVirtualPresetLayout"];
    NSDictionary *landscape = self.fixture[@"layoutCases"][2];
    NSDictionary *layout = phone ? portrait : landscape;
    NSDictionary *stale = phone ? landscape : portrait;
    CGSize verified = CGSizeMake([layout[@"pixelWidth"] intValue], [layout[@"pixelHeight"] intValue]);
    viewer.verifiedVirtualDesktopSizePreset = preset;
    viewer.verifiedVirtualDesktopPixels = verified;
    previous.devicePortraitViewportPixels = CGSizeMake(1320, 2376);
    previous.deviceLandscapeViewportPixels = CGSizeMake(2528, 1248);
    previous.snapshot = @{@"probeRequestWritten": @YES};
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseWaitingForResize) forKeyPath:@"displayHandoff.phase"];
    [viewer setValue:@(preset) forKeyPath:@"displayHandoff.targetPreset"];
    [viewer finishDisplayModeAttemptWithFailure:120];
    XCTAssertTrue(viewer.requestedResume);
    [viewer prepareConnection];
    CompanionVNCSession *replacement = viewer.session;
    XCTAssertEqual(replacement.replacementVirtualDisplayPreset, preset);
    XCTAssertTrue(CGSizeEqualToSize(replacement.replacementVirtualDisplayPixels, verified));

    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    rfbClient *client = rfbGetClient(8, 3, 4);
    client->sock = pair[0]; client->width = [stale[@"pixelWidth"] intValue]; client->height = [stale[@"pixelHeight"] intValue];
    [replacement configureClient:client];
    XCTAssertTrue([replacement allocate:client]);
    for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer"])
        [replacement setValue:@YES forKey:key];
    [self deliverLayout:stale session:replacement client:client peer:pair[1]];
    XCTAssertTrue(replacement.waitingForVirtualStartupImage);
    [self deliverLayout:layout session:replacement client:client peer:pair[1]];
    XCTAssertEqual(client->width, (int)verified.width);
    XCTAssertEqual(client->height, (int)verified.height);
    XCTAssertFalse(replacement.waitingForVirtualStartupImage);
    XCTAssertTrue(replacement.waitingForReplacementVirtualImage);
    XCTAssertFalse(replacement.desktopFrameReady);
    replacement.stateHandler = nil;
    [replacement finish:@"Disconnected"];
    rfbClientCleanup(client); close(pair[1]);
    [viewer stopViewer];
}

- (void)testDeviceSizeFallbackRequestsTheVerifiedRotatedFixedGeometry {
    NSDictionary *rotated = self.fixture[@"rotatedVirtualPresetLayout"];
    NSInteger fixedPreset = [rotated[@"preset"] integerValue];
    int width = [rotated[@"pixelWidth"] intValue], height = [rotated[@"pixelHeight"] intValue];
    DesktopSizeSession *initial = [DesktopSizeSession new];
    initial.deviceLandscapeViewportPixels = CGSizeMake(2528, 1248);
    initial.snapshot = @{@"probeRequestWritten": @YES};
    DesktopSizeViewer *viewer = [self viewerWithSession:initial];
    viewer.verifiedVirtualDesktopSizePreset = fixedPreset;
    viewer.verifiedVirtualDesktopPixels = CGSizeMake(width, height);
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseWaitingForResize) forKeyPath:@"displayHandoff.phase"];
    [viewer setValue:@(CompanionVNCDesktopMatchDevice) forKeyPath:@"displayHandoff.targetPreset"];
    [viewer finishDisplayModeAttemptWithFailure:117];
    XCTAssertTrue(viewer.requestedResume);
    [viewer prepareConnection];
    CompanionVNCSession *replacement = viewer.session;
    XCTAssertEqual(replacement.replacementVirtualDisplayPreset, fixedPreset);
    XCTAssertTrue(CGSizeEqualToSize(replacement.replacementVirtualDisplayPixels, CGSizeMake(width, height)));

    int pair[2];
    XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    rfbClient *client = rfbGetClient(8, 3, 4);
    NSDictionary *physical = self.fixture[@"layoutCases"][0];
    client->sock = pair[0];
    client->width = [physical[@"pixelWidth"] intValue];
    client->height = [physical[@"pixelHeight"] intValue];
    [replacement configureClient:client];
    XCTAssertTrue([replacement allocate:client]);
    [self deliverLayout:physical session:replacement client:client peer:pair[1]];
    for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer", @"baselinePresented"]) {
        [replacement setValue:@YES forKey:key];
    }
    // The worker has finished the physical update before the viewer can request a resize.
    [replacement setValue:@YES forKey:@"physicalHandoffAtBoundary"];
    XCTAssertTrue([replacement requestDesktopSizePresetForHandoff:fixedPreset]);
    [replacement setValue:@NO forKey:@"releaseInputRequested"];
    XCTAssertTrue([replacement processDesktopSizeChange:client]);
    uint8_t packet[CompanionVNCDesktopPacketBytes] = {0};
    XCTAssertEqual(recv(pair[1], packet, sizeof(packet), MSG_DONTWAIT), sizeof(packet));
    XCTAssertEqual(packet[0], 29);
    // The descriptor remains valid across rotations. Its single mode must
    // still request the exact working size in the verified orientation.
    XCTAssertEqual(CompanionVNCBE32(packet + 150), CompanionVNCDesktopMaxAxis * 2u);
    XCTAssertEqual(CompanionVNCBE32(packet + 154), CompanionVNCDesktopMaxAxis * 2u);
    XCTAssertEqual((int)CompanionVNCBE32(packet + 168), width);
    XCTAssertEqual((int)CompanionVNCBE32(packet + 172), height);
    XCTAssertEqual((int)CompanionVNCBE32(packet + 176), width / 2);
    XCTAssertEqual((int)CompanionVNCBE32(packet + 180), height / 2);
    XCTAssertFalse([replacement matchesRequestedWidth:height height:width]);
    __block CGSize verifiedPixels = CGSizeZero;
    viewer.desktopSizeVerifiedHandler = ^(NSInteger preset, CGSize pixels) {
        XCTAssertEqual(preset, fixedPreset);
        verifiedPixels = pixels;
    };
    [self deliverLayout:rotated session:replacement client:client peer:pair[1]];
    [viewer updateDisplayModeRestoration];
    XCTAssertTrue(CGSizeEqualToSize(verifiedPixels, CGSizeZero));
    XCTestExpectation *presented = [self expectationWithDescription:@"Working portrait frame"];
    void (^presentFrame)(UIImage *) = replacement.frameHandler;
    replacement.frameHandler = ^(UIImage *image) {
        presentFrame(image);
        [presented fulfill];
    };
    [replacement updatedX:0 y:0 width:client->width height:client->height];
    [replacement publishFrame:client];
    [self waitForExpectations:@[presented] timeout:2];
    XCTAssertEqualObjects(replacement.diagnosticCounters[@"probeAccepted"], @1);
    [viewer updateDisplayModeRestoration];
    XCTAssertTrue(CGSizeEqualToSize(verifiedPixels, CGSizeMake(width, height)));
    replacement.stateHandler = nil;
    [replacement finish:@"Disconnected"];
    rfbClientCleanup(client);
    close(pair[1]);
    [viewer stopViewer];
}

- (void)testRejectedStagedSizeKeepsRememberedChoiceThroughMirrorRoundTrip {
    DesktopSizeSession *initial = [DesktopSizeSession new];
    initial.snapshot = self.physicalSnapshot;
    DesktopSizeViewer *viewer = [self viewerWithSession:initial];
    viewer.captureRotationSheet = YES;
    viewer.restoredDesktopSizePreset = 0;
    viewer.preferredVirtualDesktopSizePreset = CompanionVNCDesktopMoreSpace;
    viewer.requestedVirtualDesktopSizePreset = CompanionVNCDesktopMatchDevice;
    viewer.verifiedVirtualDesktopSizePreset = CompanionVNCDesktopBalanced;
    __block NSInteger remembered = CompanionVNCDesktopMoreSpace;
    viewer.desktopSizeSelectionHandler = ^(NSInteger preset) { if (preset > 0) remembered = preset; };
    [viewer performControlAction:@{@"kind": @"virtualDisplay"}];
    XCTAssertTrue([viewer acceptCurrentDisplayModeConfirmation]);
    XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.targetPreset"], @(CompanionVNCDesktopMatchDevice));
    initial.snapshot = @{@"probeRequestWritten": @YES};
    [viewer finishDisplayModeAttemptWithFailure:117];
    XCTAssertEqual(viewer.requestedVirtualDesktopSizePreset, 0);
    XCTAssertEqual(viewer.preferredVirtualDesktopSizePreset, CompanionVNCDesktopMoreSpace);
    DesktopSizeSession *fallback = [DesktopSizeSession new]; fallback.usable = YES; fallback.available = YES;
    fallback.snapshot = self.acceptedSnapshot;
    viewer.session = fallback;
    [viewer completeDisplayModeVerified:YES];
    XCTAssertEqual(remembered, CompanionVNCDesktopMoreSpace);
    [viewer performControlAction:@{@"kind": @"mirrorDisplay"}];
    XCTAssertTrue([viewer acceptCurrentDisplayModeConfirmation]);
    [viewer finishMirrorCleanup];
    DesktopSizeSession *mirror = [DesktopSizeSession new]; mirror.usable = YES; mirror.available = YES;
    mirror.snapshot = self.physicalSnapshot;
    viewer.session = mirror;
    [viewer completeDisplayModeVerified:YES];
    [viewer performControlAction:@{@"kind": @"virtualDisplay"}];
    XCTAssertTrue([viewer acceptCurrentDisplayModeConfirmation]);
    XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.targetPreset"], @(CompanionVNCDesktopMoreSpace));
    [viewer stopViewer];
}

- (DesktopSizeViewer *)viewerWithSession:(DesktopSizeSession *)session {
    DesktopSizeViewer *viewer=[DesktopSizeViewer new]; [viewer loadViewIfNeeded];
    [viewer setValue:session forKey:@"session"]; session.available=YES; session.usable=YES;
    id<DesktopLoginRecoveryTesting> login=[viewer valueForKey:@"credentialState"];
    [login editWithUsername:@"synthetic" password:@"transient" remember:NO]; [login beginLogin]; [login authenticated];
    return viewer;
}
- (NSDictionary *)physicalSnapshot {
    return @{@"appleDisplayProtocol":@YES,@"layoutVirtual":@NO,@"layoutCount":@2,
        @"layoutWidth":@3200,@"layoutHeight":@1200,@"framebufferWidth":@3200,@"framebufferHeight":@1200};
}
- (NSDictionary *)acceptedSnapshot {
    return @{@"probeOutcome":@2,@"layoutVirtual":@YES,@"layoutCount":@1,@"framebufferWidth":@2560,
        @"framebufferHeight":@1600,@"layoutWidth":@2560,@"layoutHeight":@1600};
}
- (void)testDesktopSizeIsDirectlyReachableAndLabelsDeviceOrientations {
    DesktopSizeSession *session=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:session];
    session.catalogue=@{@"views": @[@{@"id":@5}]}; session.snapshot=[self acceptedSnapshot];
    [viewer showViewMenu];
    NSArray *items=viewer.menuSections[0][@"items"];
    XCTAssertEqualObjects([items valueForKey:@"kind"],(@[@"virtualDisplay",@"desktopSizeMenu",@"mirrorDisplay"]));
    XCTAssertNil(items[1][@"push"]);
    XCTAssertEqualObjects(items[1][@"title"], @"Desktop Size");
    items=items[1][@"choices"]; XCTAssertEqual(items.count,3);
    XCTAssertEqualObjects([items valueForKey:@"title"],(@[@"Larger Text",@"Balanced",@"More Space"]));
    XCTAssertEqualObjects(items[1][@"subtitle"], @"2560 × 1600 px · Recommended");
    XCTAssertEqualObjects(items[0][@"subtitle"], @"2048 × 1280 px");
    XCTAssertEqualObjects(items[2][@"subtitle"], @"2880 × 1800 px");
    session.deviceLandscapeViewportPixels = CGSizeMake(2528, 1248);
    session.devicePortraitViewportPixels = CGSizeMake(1320, 2376);
    [viewer showViewMenu];
    items = viewer.menuSections[0][@"items"][1][@"choices"];
    XCTAssertEqualObjects(items[3][@"title"], @"Device Landscape");
    XCTAssertEqualObjects(items[3][@"subtitle"], @"2528 × 1248 px");
    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone) {
        XCTAssertEqual(items.count, 5);
        XCTAssertEqualObjects(items[4][@"title"], @"Device Portrait");
        XCTAssertEqualObjects(items[4][@"subtitle"], @"1320 × 2376 px");
    } else XCTAssertEqual(items.count, 4);
    XCTAssertEqual([NSSet setWithArray:[items valueForKey:@"symbol"]].count, items.count);
    for (NSDictionary *row in items) XCTAssertNotNil([UIImage systemImageNamed:row[@"symbol"]], @"%@", row);
    XCTAssertEqualObjects(viewer.menuSections[0][@"items"][1][@"disabled"], @NO);
    session.available=NO; [viewer showViewMenu];
    XCTAssertEqualObjects(viewer.menuSections[0][@"items"][1][@"disabled"], @YES);
    session.available=YES; session.snapshot=self.physicalSnapshot;
    [viewer performControlAction:items[2]];
    XCTAssertEqual(session.requests, 0, @"A choice from a retired virtual layout cannot resize a mirror");
    [viewer stopViewer];
}
- (void)testDesktopSizePickerShowsTheConfirmedValueAndSendsOneChoiceAfterDismissal {
    DesktopSizeSession *session = [DesktopSizeSession new];
    DesktopSizeViewer *viewer = [self viewerWithSession:session];
    session.catalogue = @{@"views": @[@{@"id": @5}]};
    session.snapshot = self.acceptedSnapshot;
    viewer.simulatedLandscapePixels = CGSizeMake(2528, 1248);
    session.devicePortraitViewportPixels = CGSizeMake(1320, 2376);
    UIWindowScene *scene = (id)UIApplication.sharedApplication.connectedScenes.anyObject;
    UIWindow *previous = scene.keyWindow;
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
    UIViewController *host = [UIViewController new];
    host.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    window.rootViewController = host;
    [window makeKeyAndVisible];
    UIButton *anchor = [[UIButton alloc] initWithFrame:CGRectMake(16, window.bounds.size.height - 80, 44, 44)];
    [host.view addSubview:anchor];
    CompanionVNCMenu *menu = [CompanionVNCMenu new];
    menu.title = @"Display";
    menu.sections = [viewer displayMenuSections];
    UINavigationController *navigation = [CompanionVNCMenu navigationControllerForMenu:menu sourceView:anchor];
    XCTestExpectation *opened = [self expectationWithDescription:@"Display opens"];
    [host presentViewController:navigation animated:NO completion:^{ [opened fulfill]; }];
    [self waitForExpectationsWithTimeout:2 handler:nil];
    [menu.tableView layoutIfNeeded];
    NSIndexPath *path = [NSIndexPath indexPathForRow:1 inSection:0];
    [menu.tableView scrollToRowAtIndexPath:path atScrollPosition:UITableViewScrollPositionNone animated:NO];
    [menu.tableView layoutIfNeeded];
    UITableViewCell *cell = [menu.tableView cellForRowAtIndexPath:path];
    UIButton *picker = cell.accessibilityElements.firstObject;
    XCTAssertTrue([picker isKindOfClass:UIButton.class]);
    XCTAssertTrue(picker.showsMenuAsPrimaryAction && picker.enabled);
    XCTAssertEqualObjects(picker.accessibilityLabel, @"Desktop Size");
    XCTAssertEqualObjects(picker.accessibilityValue, @"Balanced");
    NSArray<UIAction *> *actions = (id)picker.menu.children;
    XCTAssertEqual(actions.count, UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone ? 5 : 4);
    for (UIAction *action in actions) {
        XCTAssertNotNil(action.image);
        XCTAssertTrue(action.subtitle.length > 0);
        XCTAssertEqual(action.state, [action.title isEqual:@"Balanced"] ? UIMenuElementStateOn : UIMenuElementStateOff);
    }
    XCTAssertEqual(session.requests, 0);
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:window.bounds.size]
        imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [window drawViewHierarchyInRect:window.bounds afterScreenUpdates:YES];
        }];
    XCTAttachment *attachment = [XCTAttachment attachmentWithImage:image];
    attachment.name = @"connected-size-picker";
    attachment.lifetime = XCTAttachmentLifetimeKeepAlways;
    [self addAttachment:attachment];
    XCTestExpectation *selected = [self expectationWithDescription:@"One direct selection"];
    menu.selectionHandler = ^(NSDictionary *choice) {
        XCTAssertNil(host.presentedViewController);
        [viewer performControlAction:choice];
        [selected fulfill];
    };
    [picker sendAction:actions[2]];
    [self waitForExpectationsWithTimeout:3 handler:nil];
    XCTAssertEqual(session.requests, 1);
    XCTAssertEqual(session.lastPreset, CompanionVNCDesktopMoreSpace);
    [viewer stopViewer];
    window.hidden = YES;
    window.rootViewController = nil;
    [previous makeKeyAndVisible];
}
- (void)testDeviceSizingUsesTheUnobscuredCanvasAndExcludesTheSoftwareKeyboard {
    DesktopSizeSession *session = [DesktopSizeSession new];
    DesktopSizeViewer *viewer = [self viewerWithSession:session];
    UIWindowScene *scene = (id)UIApplication.sharedApplication.connectedScenes.anyObject;
    XCTAssertNotNil(scene);
    UIWindow *previous = nil;
    for (UIWindow *window in scene.windows) if (window.isKeyWindow) previous = window;
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
    window.rootViewController = viewer;
    [window makeKeyAndVisible];
    [(UIView *)[viewer valueForKey:@"login"] setHidden:YES];
    [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];

    CGFloat scale = scene.screen.nativeScale;
    CGSize bounds = viewer.view.bounds.size;
    NSInteger preset = bounds.height >= bounds.width ? CompanionVNCDesktopPortrait : CompanionVNCDesktopMatchDevice;
    CGSize fitted = [viewer canvasViewportBounds].size;
    CGSize pixels = [viewer deviceDesktopViewportPixelsForPreset:preset];
    XCTAssertEqualWithAccuracy(pixels.width, fitted.width * scale, 0.5);
    XCTAssertEqualWithAccuracy(pixels.height, fitted.height * scale, 0.5);
    XCTAssertLessThan(pixels.height, bounds.height * scale);

    CGRect keyboard = CGRectMake(0, bounds.height - 200, bounds.width, 200);
    NSNotification *notification = [NSNotification notificationWithName:UIKeyboardWillChangeFrameNotification object:nil
        userInfo:@{UIKeyboardFrameEndUserInfoKey: [NSValue valueWithCGRect:[viewer.view convertRect:keyboard toView:nil]]}];
    [viewer keyboardFrame:notification]; [viewer.view layoutIfNeeded];
    XCTAssertLessThan([viewer canvasViewportBounds].size.height, fitted.height);
    XCTAssertTrue(CGSizeEqualToSize([viewer deviceDesktopViewportPixelsForPreset:preset], pixels));
    XCTAssertEqual(session.requests, 0);
    [viewer stopViewer]; window.hidden = YES; window.rootViewController = nil; [previous makeKeyAndVisible];
}
- (void)testWideDeviceViewportUsesTheClosestSupportedAspectRatio {
    CompanionVNCDesktopSize size;
    XCTAssertTrue(CompanionVNCDesktopSizeForDeviceViewport(CompanionVNCDesktopMatchDevice, 2700, 750, &size));
    XCTAssertEqual(size.width, CompanionVNCDesktopMaxAxis);
    XCTAssertEqual(size.height, CompanionVNCDesktopMinAxis);
    XCTAssertTrue(CompanionVNCDesktopSizeForDeviceViewport(CompanionVNCDesktopPortrait, 750, 2700, &size));
    XCTAssertEqual(size.width, CompanionVNCDesktopMinAxis);
    XCTAssertEqual(size.height, CompanionVNCDesktopMaxAxis);
}
- (void)layoutViewer:(DesktopSizeViewer *)viewer inDeviceOrientation:(NSInteger)preset {
    viewer.simulatedOrientationPreset = preset;
    viewer.view.frame = preset == CompanionVNCDesktopPortrait ? CGRectMake(0, 0, 440, 956) : CGRectMake(0, 0, 956, 440);
    [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
}
- (DesktopSizeViewer *)viewerWithDeviceLandscape:(DesktopSizeSession *)session {
    DesktopSizeViewer *viewer = [self viewerWithSession:session];
    session.deviceLandscapeViewportPixels = CGSizeMake(2528, 1248);
    session.devicePortraitViewportPixels = CGSizeMake(1320, 2376);
    session.snapshot = @{@"layoutVirtual": @YES, @"layoutCount": @1, @"layoutWidth": @2528, @"layoutHeight": @1248,
        @"framebufferWidth": @2528, @"framebufferHeight": @1248};
    viewer.verifiedVirtualDesktopSizePreset = CompanionVNCDesktopMatchDevice;
    viewer.verifiedVirtualDesktopPixels = session.deviceLandscapeViewportPixels;
    [(UIView *)[viewer valueForKey:@"login"] setHidden:YES];
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(100, 50)];
    [viewer frame:[renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {}]];
    [viewer updateConnectionChrome];
    return viewer;
}
- (void)usePortraitDesktop:(BOOL)portrait viewer:(DesktopSizeViewer *)viewer session:(DesktopSizeSession *)session {
    NSInteger preset = portrait ? CompanionVNCDesktopPortrait : CompanionVNCDesktopMatchDevice;
    CGSize pixels = portrait ? CGSizeMake(1200, 2112) : CGSizeMake(2528, 1248);
    session.snapshot = @{@"layoutVirtual": @YES, @"layoutCount": @1, @"layoutWidth": @(pixels.width),
        @"layoutHeight": @(pixels.height), @"framebufferWidth": @(pixels.width), @"framebufferHeight": @(pixels.height)};
    viewer.verifiedVirtualDesktopSizePreset = preset;
    viewer.verifiedVirtualDesktopPixels = pixels;
}
- (void)layoutWorkspace:(DesktopSizeViewer *)viewer division:(CGRect)division {
    viewer.simulatedDivision = division;
    viewer.view.frame = CGRectMake(0, 0, 960, 820);
    [viewer.view setNeedsLayout];
    [viewer.view layoutIfNeeded];
}
- (void)testUnfoldOffersResizeWithoutTurningAndOnlyChangesSizeAfterConfirmation {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return;
    DesktopSizeSession *session = [DesktopSizeSession new];
    DesktopSizeViewer *viewer = [self viewerWithDeviceLandscape:session];
    viewer.captureRotationSheet = YES;
    viewer.connectHandler = ^(NSString *user, NSString *password, BOOL remember) {};
    viewer.simulatedLandscapePixels = session.deviceLandscapeViewportPixels;
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    UIButton *button = [viewer valueForKey:@"desktopRotationButton"];
    viewer.simulatedLandscapePixels = CGSizeMake(2304, 1888);
    [self layoutWorkspace:viewer division:CGRectNull];
    XCTAssertTrue(button.hidden);
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.65]];
    XCTAssertFalse(button.hidden);
    XCTAssertEqualObjects(button.configuration.title, @"Resize Desktop");
    XCTAssertEqual(session.requests, 0);
    [button sendActionsForControlEvents:UIControlEventTouchUpInside];
    XCTAssertEqualObjects(viewer.rotationSheet.title, @"Resize Desktop?");
    XCTAssertTrue([viewer acceptCurrentDisplayModeConfirmation]);
    XCTAssertEqual(session.requests, 1);
    XCTAssertEqual(session.lastPreset, CompanionVNCDesktopMatchDevice);
    XCTAssertEqual(viewer.session, session);
}
- (void)testFoldUsesDesktopPaneAndCancelsAStaleResize {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return;
    DesktopSizeSession *session = [DesktopSizeSession new];
    DesktopSizeViewer *viewer = [self viewerWithDeviceLandscape:session];
    viewer.captureRotationSheet = YES;
    viewer.connectHandler = ^(NSString *user, NSString *password, BOOL remember) {};
    viewer.simulatedOrientationPreset = CompanionVNCDesktopMatchDevice;
    viewer.simulatedLandscapePixels = session.deviceLandscapeViewportPixels;
    [self layoutWorkspace:viewer division:CGRectNull];
    UIButton *button = [viewer valueForKey:@"desktopRotationButton"];
    UIButton *dismiss = [viewer valueForKey:@"dismissRotationButton"];
    CGRect book = CGRectMake(465, 0, 30, 820);
    [self layoutWorkspace:viewer division:book];
    [self layoutWorkspace:viewer division:CGRectNull];
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.65]];
    XCTAssertTrue(button.hidden);
    [self layoutWorkspace:viewer division:book];
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.65]];
    XCTAssertFalse(button.hidden);
    XCTAssertEqual([[viewer valueForKey:@"desktopRotationPreset"] integerValue], CompanionVNCDesktopPortrait);
    [button sendActionsForControlEvents:UIControlEventTouchUpInside];
    XCTAssertNotNil(viewer.rotationSheet);
    viewer.simulatedLandscapePixels = CGSizeMake(2352, 1168);
    CGRect tabletop = CGRectMake(0, 390, 960, 30);
    [self layoutWorkspace:viewer division:tabletop];
    XCTAssertFalse([viewer acceptCurrentDisplayModeConfirmation]);
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.65]];
    XCTAssertFalse(button.hidden);
    XCTAssertEqual([[viewer valueForKey:@"desktopRotationPreset"] integerValue], CompanionVNCDesktopMatchDevice);
    [dismiss sendActionsForControlEvents:UIControlEventTouchUpInside];
    [self layoutWorkspace:viewer division:tabletop];
    XCTAssertTrue(button.hidden);
    XCTAssertEqual(session.requests, 0);
    XCTAssertEqual(viewer.session, session);
}
- (void)testFoldIgnoresTransientChangesFixedPresetsAndMirror {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return;
    NSMutableArray<DesktopSizeViewer *> *viewers = [NSMutableArray array];
    for (NSString *mode in @[@"transient", @"unchanged", @"fixed", @"mirror"]) {
        DesktopSizeSession *session = [DesktopSizeSession new];
        DesktopSizeViewer *viewer = [self viewerWithDeviceLandscape:session];
        [viewers addObject:viewer];
        viewer.simulatedLandscapePixels = session.deviceLandscapeViewportPixels;
        if ([mode isEqual:@"fixed"]) viewer.verifiedVirtualDesktopSizePreset = CompanionVNCDesktopBalanced;
        if ([mode isEqual:@"mirror"]) session.snapshot = [self physicalSnapshot];
        [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
        if (![mode isEqual:@"unchanged"]) viewer.simulatedLandscapePixels = CGSizeMake(2304, 1888);
        [self layoutWorkspace:viewer division:CGRectNull];
        // A cancelled unfold must not offer a different size even if the original
        // viewport and verified desktop no longer match exactly.
        if ([mode isEqual:@"transient"]) [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    }
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.65]];
    for (DesktopSizeViewer *viewer in viewers) {
        XCTAssertTrue([[viewer valueForKey:@"desktopRotationButton"] isHidden]);
        XCTAssertEqual(((DesktopSizeSession *)viewer.session).requests, 0);
        [viewer stopViewer];
    }
}
- (void)testNativeKeyboardRotationSuggestion {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return;
    UIWindowScene *scene = (id)UIApplication.sharedApplication.connectedScenes.anyObject;
    UIWindow *prior = scene.keyWindow;
    UIInterfaceOrientation original = scene.effectiveGeometry.interfaceOrientation;
    DesktopSizeSession *session = [DesktopSizeSession new];
    DesktopSizeViewer *viewer = [self viewerWithDeviceLandscape:session];
    viewer.useSceneOrientation = YES;
    viewer.preventsAutomaticConnection = YES;
    [self usePortraitDesktop:YES viewer:viewer session:session];
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
    window.rootViewController = viewer;
    [window makeKeyAndVisible];
    UIButton *shortcut = [viewer valueForKey:@"desktopRotationButton"];
    UIButton *dismiss = [viewer valueForKey:@"dismissRotationButton"];
    UITextView *input = [viewer valueForKey:@"input"];
    [self addTeardownBlock:^{
        [input resignFirstResponder];
        [viewer stopViewer];
        window.hidden = YES;
        window.rootViewController = nil;
        [prior makeKeyAndVisible];
        if (original != UIInterfaceOrientationUnknown && scene.effectiveGeometry.interfaceOrientation != original) {
            UIWindowSceneGeometryPreferencesIOS *geometry = [[UIWindowSceneGeometryPreferencesIOS alloc]
                initWithInterfaceOrientations:(UIInterfaceOrientationMask)(1 << original)];
            [scene requestGeometryUpdateWithPreferences:geometry errorHandler:nil];
        }
    }];
    void (^rotate)(BOOL) = ^(BOOL portrait) {
        UIInterfaceOrientationMask mask = portrait ? UIInterfaceOrientationMaskPortrait : UIInterfaceOrientationMaskLandscapeRight;
        [scene requestGeometryUpdateWithPreferences:[[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:mask]
            errorHandler:^(NSError *error){ XCTFail(@"Scene rotation failed %@", error); }];
        NSPredicate *settled = [NSPredicate predicateWithBlock:^BOOL(id object, NSDictionary *bindings) {
            return (portrait ? UIInterfaceOrientationIsPortrait(scene.effectiveGeometry.interfaceOrientation)
                             : UIInterfaceOrientationIsLandscape(scene.effectiveGeometry.interfaceOrientation))
                && !viewer.transitionCoordinator && (!input.isFirstResponder || !shortcut.hidden);
        }];
        XCTestExpectation *rotated = [self expectationForPredicate:settled evaluatedWithObject:viewer handler:nil];
        [self waitForExpectations:@[rotated] timeout:2.5];
    };
    rotate(YES);
    [viewer keyboard];
    XCTAssertTrue(input.isFirstResponder);
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:2];
    while (viewer.view.keyboardLayoutGuide.layoutFrame.size.height < 100 && limit.timeIntervalSinceNow > 0) {
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
    }
    if (viewer.view.keyboardLayoutGuide.layoutFrame.size.height < 100) {
        XCTSkip(@"This test requires the simulator software keyboard.");
        return;
    }
    for (NSNumber *target in @[@NO, @YES]) {
        BOOL portrait = target.boolValue;
        [self usePortraitDesktop:!portrait viewer:viewer session:session];
        rotate(portrait);
        CGRect viewport = [viewer canvasViewportFrame];
        XCTAssertTrue(input.isFirstResponder);
        XCTAssertGreaterThan([[viewer valueForKey:@"keyboardOverlap"] doubleValue], 100.0);
        XCTAssertEqual([viewer devicePresetForSceneOrientation], portrait ? CompanionVNCDesktopPortrait : CompanionVNCDesktopMatchDevice);
        XCTAssertFalse(shortcut.hidden || dismiss.hidden);
        XCTAssertEqualObjects(shortcut.configuration.title, portrait ? @"Switch to Portrait" : @"Switch to Landscape");
        UIImage *icon = shortcut.configuration.image;
        XCTAssertTrue(icon.isSymbolImage);
        XCTAssertEqual(icon.size.height > icon.size.width, portrait);
        XCTAssertTrue(CGRectContainsRect(viewport, shortcut.frame));
        XCTAssertTrue(CGRectContainsRect(viewport, dismiss.frame));
        XCTAssertLessThanOrEqual(CGRectGetMaxY(shortcut.frame), CGRectGetMinY(viewer.view.keyboardLayoutGuide.layoutFrame));
        CGPoint point = CGPointMake(CGRectGetMidX(shortcut.frame), CGRectGetMidY(shortcut.frame));
        XCTAssertEqual([viewer.view hitTest:point withEvent:nil], shortcut);
        XCTAssertEqual(session.requests, 0);
        [dismiss sendActionsForControlEvents:UIControlEventTouchUpInside];
    }
}
- (void)testRotationSuggestionSurvivesIntermediateKeyboardFrame {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return;
    DesktopSizeSession *session = [DesktopSizeSession new];
    DesktopSizeViewer *viewer = [self viewerWithDeviceLandscape:session];
    [self usePortraitDesktop:YES viewer:viewer session:session];
    UIButton *shortcut = [viewer valueForKey:@"desktopRotationButton"];
    UIButton *dismiss = [viewer valueForKey:@"dismissRotationButton"];
    NSLayoutConstraint *bottom = [viewer valueForKey:@"toolbarBottom"];
    CGFloat margin = bottom.constant;
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    // UIKit may rotate the scene with the old, taller keyboard still attached.
    CGFloat oldHeight = 440 - CGRectGetHeight([[viewer valueForKey:@"toolbar"] frame]) - 42;
    bottom.constant = margin - oldHeight;
    [viewer setValue:@(oldHeight) forKey:@"keyboardOverlap"];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    XCTAssertLessThan([viewer canvasViewportFrame].size.height, 44);
    XCTAssertTrue(shortcut.hidden && dismiss.hidden);
    bottom.constant = margin - 180;
    [viewer setValue:@180 forKey:@"keyboardOverlap"];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    XCTAssertFalse(shortcut.hidden || dismiss.hidden);
    XCTAssertEqualObjects(shortcut.configuration.title, @"Switch to Landscape");
    XCTAssertTrue(CGRectContainsRect([viewer canvasViewportFrame], shortcut.frame));
    XCTAssertTrue(CGRectContainsRect([viewer canvasViewportFrame], dismiss.frame));
    // A compact but usable height must keep full-size hit targets.
    bottom.constant = margin - oldHeight + 28;
    [viewer setValue:@(oldHeight - 28) forKey:@"keyboardOverlap"];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    XCTAssertFalse(shortcut.hidden || dismiss.hidden);
    XCTAssertGreaterThanOrEqual(CGRectGetHeight(shortcut.frame), 44);
    XCTAssertGreaterThanOrEqual(CGRectGetHeight(dismiss.frame), 44);
    XCTAssertTrue(CGRectContainsRect([viewer canvasViewportFrame], dismiss.frame));
    [dismiss sendActionsForControlEvents:UIControlEventTouchUpInside];
    bottom.constant = margin - 180;
    [viewer setValue:@180 forKey:@"keyboardOverlap"];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    XCTAssertTrue(shortcut.hidden && dismiss.hidden);
    // A touch while the keyboard is settling cancels the pending offer too.
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    bottom.constant = margin - oldHeight;
    [viewer setValue:@(oldHeight) forKey:@"keyboardOverlap"];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    UIGestureRecognizer *tap = [viewer valueForKey:@"click"];
    XCTAssertTrue([tap.delegate gestureRecognizer:tap shouldReceiveTouch:[UITouch new]]);
    bottom.constant = margin - 180;
    [viewer setValue:@180 forKey:@"keyboardOverlap"];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    XCTAssertTrue(shortcut.hidden && dismiss.hidden);
    XCTAssertEqual(session.requests, 0);
    [viewer stopViewer];
}
- (void)testDeviceSizeRotationShortcutRequiresRotationAndAnEligibleVirtualPreset {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return;
    DesktopSizeSession *session = [DesktopSizeSession new];
    DesktopSizeViewer *viewer = [self viewerWithDeviceLandscape:session];
    UIButton *shortcut = [viewer valueForKey:@"desktopRotationButton"];
    UIView *badge = [viewer valueForKey:@"desktopVisibilityBadge"];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    XCTAssertTrue(shortcut.hidden);
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    XCTAssertTrue(shortcut.hidden);

    viewer.verifiedVirtualDesktopSizePreset = CompanionVNCDesktopBalanced;
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    XCTAssertTrue(shortcut.hidden);
    viewer.verifiedVirtualDesktopSizePreset = CompanionVNCDesktopMatchDevice;
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    NSDictionary *virtualLayout = session.snapshot;
    session.snapshot = [self physicalSnapshot];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    XCTAssertTrue(shortcut.hidden);

    session.snapshot = virtualLayout;
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    XCTAssertTrue(shortcut.hidden);
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    XCTAssertFalse(shortcut.hidden);
    XCTAssertEqualObjects(shortcut.configuration.title, @"Switch to Portrait");
    XCTAssertNotNil(shortcut.configuration.image);
    XCTAssertFalse(badge.hidden);
    XCTAssertLessThan(CGRectGetMaxY(badge.frame), CGRectGetMinY(shortcut.frame));
    CGPoint center = [shortcut convertPoint:CGPointMake(CGRectGetMidX(shortcut.bounds), CGRectGetMidY(shortcut.bounds)) toView:viewer.view];
    XCTAssertEqual([viewer.view hitTest:center withEvent:nil], shortcut);
    XCTAssertEqual(session.requests, 0);

    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    XCTAssertTrue(shortcut.hidden);
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    viewer.captureRotationSheet = YES;
    [shortcut sendActionsForControlEvents:UIControlEventTouchUpInside];
    XCTAssertEqual(session.requests, 0);
    XCTAssertEqual(viewer.rotationSheet.preferredStyle, UIAlertControllerStyleActionSheet);
    XCTAssertEqualObjects(viewer.rotationSheet.title, @"Switch to Portrait?");
    XCTAssertTrue([viewer.rotationSheet.message containsString:@"Screen sharing may pause"]);
    XCTAssertEqualObjects([viewer.rotationSheet.actions valueForKey:@"title"], (@[@"Cancel", @"Switch Display"]));
    XCTAssertEqual(viewer.rotationSheet.actions.firstObject.style, UIAlertActionStyleDefault);
    [viewer cancelDisplayModeConfirmation];
    XCTAssertFalse([viewer acceptCurrentDisplayModeConfirmation]);
    XCTAssertFalse(shortcut.hidden);
    XCTAssertEqual(session.requests, 0);

    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    [shortcut sendActionsForControlEvents:UIControlEventTouchUpInside];
    XCTAssertNotNil([viewer valueForKey:@"displayConfirmation"]);
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    XCTAssertFalse([viewer acceptCurrentDisplayModeConfirmation]);
    XCTAssertEqual(session.requests, 0);

    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    [shortcut sendActionsForControlEvents:UIControlEventTouchUpInside];
    XCTAssertTrue([viewer acceptCurrentDisplayModeConfirmation]);
    XCTAssertEqual(session.requests, 1);
    XCTAssertEqual(session.lastPreset, CompanionVNCDesktopPortrait);
    [viewer stopViewer];
}
- (void)testConfirmedRotationKeepsVirtualOwnerAndActiveFiles {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return;
    NSDictionary *cases = self.fixture[@"orientationChange"];
    XCTAssertEqual(cases.count, 6u);
    for (NSString *scenario in cases) {
        DesktopSizeSession *session = [DesktopSizeSession new];
        DesktopSizeViewer *viewer = [self viewerWithDeviceLandscape:session];
        viewer.connectHandler = ^(NSString *user, NSString *password, BOOL remember) {};
        viewer.captureRotationSheet = YES;
        __block BOOL transferring = [scenario isEqual:@"activeTransfer"];
        viewer.filesTransferActiveHandler = ^{ return transferring; };
        __block NSInteger retirements = 0, saves = 0;
        viewer.disconnectHandler = ^{ retirements++; };
        viewer.desktopSizeSelectionHandler = ^(NSInteger preset) { saves++; };
        BOOL reverse = [scenario isEqual:@"portraitToLandscape"] || [scenario isEqual:@"changedViewport"];
        NSInteger from = reverse ? CompanionVNCDesktopPortrait : CompanionVNCDesktopMatchDevice;
        NSInteger to = reverse ? CompanionVNCDesktopMatchDevice : CompanionVNCDesktopPortrait;
        if (reverse) {
            session.snapshot = @{@"layoutVirtual": @YES, @"layoutCount": @1, @"layoutWidth": @1320, @"layoutHeight": @2376,
                                 @"framebufferWidth": @1320, @"framebufferHeight": @2376};
            viewer.verifiedVirtualDesktopSizePreset = from;
            viewer.verifiedVirtualDesktopPixels = session.devicePortraitViewportPixels;
            viewer.simulatedLandscapePixels = session.deviceLandscapeViewportPixels;
        }
        viewer.restoredDesktopSizePreset = from;
        [self layoutViewer:viewer inDeviceOrientation:from];
        if ([scenario isEqual:@"sameOrientation"]) {
            viewer.simulatedLandscapePixels = CGSizeMake(2400, 1280);
            [viewer performControlAction:@{@"kind": @"desktopSize", @"preset": @(from),
                @"resizePixels": [NSValue valueWithCGSize:viewer.simulatedLandscapePixels]}];
            XCTAssertNil(viewer.rotationSheet);
        } else {
            [self layoutViewer:viewer inDeviceOrientation:to];
            UIButton *button = [viewer valueForKey:@"desktopRotationButton"];
            XCTAssertFalse(button.hidden, @"%@", scenario);
            [button sendActionsForControlEvents:UIControlEventTouchUpInside];
            XCTAssertEqualObjects(viewer.rotationSheet.actions.lastObject.title, @"Switch Display");
            if ([scenario isEqual:@"transferStartedDuringConfirmation"]) transferring = YES;
            if ([scenario isEqual:@"changedViewport"]) viewer.simulatedLandscapePixels = CGSizeMake(2400, 1280);
            XCTAssertEqual([viewer acceptCurrentDisplayModeConfirmation], ![cases[scenario] isEqual:@"cancel"], @"%@", scenario);
            XCTAssertFalse([viewer acceptCurrentDisplayModeConfirmation]);
        }
        XCTAssertFalse(viewer.requestedResume, @"%@", scenario);
        XCTAssertEqual(retirements, 0);
        XCTAssertEqual(session.requests, [cases[scenario] isEqual:@"inPlace"] ? 1 : 0, @"%@", scenario);
        XCTAssertEqual(saves, 0);
        XCTAssertEqual(viewer.verifiedVirtualDesktopSizePreset, from);
        viewer.disconnectHandler = nil;
        [viewer stopViewer];
    }
}
- (void)testRotationOffersDeviceSizeAfterLayoutReleasesThePointer {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return;
    DesktopSizeSession *session = [DesktopSizeSession new];
    DesktopSizeViewer *viewer = [self viewerWithDeviceLandscape:session];
    UIButton *shortcut = [viewer valueForKey:@"desktopRotationButton"];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    XCTAssertTrue(shortcut.hidden);

    [session setValue:@YES forKey:@"running"];
    [session setValue:@YES forKey:@"inputReady"];
    session.localPointerInteractionActive = YES;
    XCTAssertTrue(session.localPointerInteractionActive);
    XCTAssertFalse(session.desktopSizeAvailable);

    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    XCTAssertFalse(session.localPointerInteractionActive);
    XCTAssertFalse(shortcut.hidden);
    XCTAssertEqualObjects(shortcut.configuration.title, @"Switch to Portrait");
    XCTAssertEqual(session.requests, 0);
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    XCTAssertTrue(shortcut.hidden);
    [viewer stopViewer];
}
- (void)testRotationDismissAndDesktopTouchKeepTheCurrentSizeAndGesture {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return;
    DesktopSizeSession *session = [DesktopSizeSession new];
    DesktopSizeViewer *viewer = [self viewerWithDeviceLandscape:session];
    UIButton *shortcut = [viewer valueForKey:@"desktopRotationButton"];
    UIButton *dismiss = [viewer valueForKey:@"dismissRotationButton"];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    XCTAssertFalse(dismiss.hidden);
    XCTAssertGreaterThanOrEqual(dismiss.bounds.size.width, 44);
    XCTAssertGreaterThanOrEqual(dismiss.bounds.size.height, 44);
    XCTAssertFalse(CGRectIntersectsRect(shortcut.frame, dismiss.frame));
    CGPoint center = CGPointMake(CGRectGetMidX(dismiss.frame), CGRectGetMidY(dismiss.frame));
    XCTAssertEqual([viewer.view hitTest:center withEvent:nil], dismiss);
    [dismiss sendActionsForControlEvents:UIControlEventTouchUpInside];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    XCTAssertTrue(shortcut.hidden && dismiss.hidden);
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    XCTAssertFalse(shortcut.hidden);
    UIGestureRecognizer *tap = [viewer valueForKey:@"click"];
    XCTAssertTrue([tap.delegate gestureRecognizer:tap shouldReceiveTouch:[UITouch new]]);
    XCTAssertTrue(shortcut.hidden && dismiss.hidden);
    XCTAssertNil([viewer valueForKey:@"displayConfirmation"]);
    XCTAssertEqual(session.requests, 0);
    [viewer stopViewer];
}
- (void)testDeviceSizeRotationShortcutExpiresAndStaysHiddenUntilAnotherRotation {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return;
    DesktopSizeSession *session = [DesktopSizeSession new];
    DesktopSizeViewer *viewer = [self viewerWithDeviceLandscape:session];
    UIButton *shortcut = [viewer valueForKey:@"desktopRotationButton"];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    NSTimeInterval started = NSProcessInfo.processInfo.systemUptime;
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    XCTAssertFalse(shortcut.hidden);
    NSPredicate *hidden = [NSPredicate predicateWithFormat:@"hidden == YES"];
    XCTestExpectation *dismissed = [self expectationForPredicate:hidden evaluatedWithObject:shortcut handler:nil];
    [self waitForExpectations:@[dismissed] timeout:4.5];
    XCTAssertGreaterThanOrEqual(NSProcessInfo.processInfo.systemUptime - started, 2.9);
    XCTAssertTrue([[viewer valueForKey:@"dismissRotationButton"] isHidden]);
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    XCTAssertTrue(shortcut.hidden);
    XCTAssertEqual(session.requests, 0);
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    XCTAssertFalse(shortcut.hidden);
    [viewer stopViewer];
    XCTAssertTrue(shortcut.hidden);
}

- (void)testUnwrittenResizeKeepsRotationShortcutForTheVerifiedGeometry {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return;
    DesktopSizeSession *session = [DesktopSizeSession new];
    DesktopSizeViewer *viewer = [self viewerWithDeviceLandscape:session];
    viewer.restoredDesktopSizePreset = CompanionVNCDesktopMatchDevice;
    UIButton *shortcut = [viewer valueForKey:@"desktopRotationButton"];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    viewer.simulatedLandscapePixels = CGSizeMake(2528, 1116);
    XCTAssertTrue([viewer applyDesktopSizePreset:CompanionVNCDesktopMatchDevice]);
    XCTAssertTrue(CGSizeEqualToSize(session.deviceLandscapeViewportPixels, viewer.simulatedLandscapePixels));
    [viewer becameInactive];
    [viewer foregrounded];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopMatchDevice];
    [self layoutViewer:viewer inDeviceOrientation:CompanionVNCDesktopPortrait];
    XCTAssertFalse(shortcut.hidden);
    XCTAssertEqualObjects(shortcut.configuration.title, @"Switch to Portrait");
    [viewer stopViewer];
}
- (NSArray *)kindsInSections:(NSArray *)sections {
    NSMutableArray *kinds=[NSMutableArray new];
    for (NSDictionary *section in sections) [kinds addObjectsFromArray:[section[@"items"] valueForKey:@"kind"]];
    return kinds;
}
- (void)testMonitorChoiceFollowsGeometryAcrossConnections {
    NSDictionary *main = @{@"id":@8, @"pointX":@0, @"pointY":@0, @"pixelWidth":@5120, @"pixelHeight":@2880};
    NSDictionary *left = @{@"id":@2, @"pointX":@(-1280), @"pointY":@80, @"pixelWidth":@1280, @"pixelHeight":@800};
    NSArray *rows = [CompanionVNCDisplayPicker choicesForDisplays:@[left, main] layoutAspect:2 selectedID:nil streaming:NO
        monitorOwner:@"attempt" primaryVideo:YES];
    XCTAssertEqualObjects([rows valueForKey:@"title"], (@[@"Main Display", @"Secondary Display", @"All Displays"]));
    XCTAssertEqualObjects([rows valueForKey:@"selected"], (@[@YES, @NO, @NO]));
    XCTAssertEqualObjects(rows[0][@"subtitle"], @"High Performance · 5120 × 2880 px");
    XCTAssertEqualObjects(rows[1][@"subtitle"], @"Standard · 1280 × 800 px");
    XCTAssertEqualObjects(rows[2][@"monitorTarget"], (@{@"all":@YES}));
    NSDictionary *target = rows[1][@"monitorTarget"];
    XCTAssertNil(target[@"id"]);
    NSMutableDictionary *changed = [left mutableCopy]; changed[@"id"] = @3;
    XCTAssertEqualObjects([CompanionVNCDisplayPicker displayForTarget:target inDisplays:(@[main, changed])], changed);
    XCTAssertNil([CompanionVNCDisplayPicker displayForTarget:target inDisplays:@[main]]);
    XCTAssertNil([CompanionVNCDisplayPicker displayForTarget:target inDisplays:(@[changed, left])]);
    changed[@"pointX"] = @2560;
    XCTAssertNil([CompanionVNCDisplayPicker displayForTarget:target inDisplays:(@[main, changed])]);
}
- (void)testDisplayMenusOnlyOfferRelevantMonitorAndSizeChoices {
    DesktopSizeSession *session=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:session];
    NSArray *displays=@[@{@"id":@5},@{@"id":@1}];
    session.catalogue=@{@"views":displays}; session.snapshot=@{@"layoutVirtual":@NO};
    [viewer setValue:displays forKey:@"displayViews"];
    NSArray *mirror=[self kindsInSections:[viewer displayMenuSections]];
    XCTAssertTrue([mirror containsObject:@"displays"]); XCTAssertTrue([mirror containsObject:@"virtualDisplay"]); XCTAssertTrue([mirror containsObject:@"mirrorDisplay"]);
    XCTAssertFalse([mirror containsObject:@"desktopSizeMenu"]); XCTAssertFalse([mirror containsObject:@"displaySettings"]);
    [viewer setValue:@[displays[0]] forKey:@"displayViews"];
    XCTAssertTrue([[self kindsInSections:[viewer displayMenuSections]] containsObject:@"displays"], @"Streaming one monitor must retain access to the full host catalogue");
    session.catalogue=@{@"views":@[displays[0]]};
    XCTAssertFalse([[self kindsInSections:[viewer displayMenuSections]] containsObject:@"displays"], @"A genuinely single-monitor Mac needs no picker");
    session.catalogue=@{@"views":displays};
    [viewer setValue:displays forKey:@"displayViews"]; session.snapshot=[self acceptedSnapshot];
    XCTAssertFalse([[self kindsInSections:[viewer displayMenuSections]] containsObject:@"displays"]);
    XCTAssertTrue([[self kindsInSections:[viewer displayMenuSections]] containsObject:@"desktopSizeMenu"]);
    session.catalogue=@{};
    XCTAssertFalse([[self kindsInSections:[viewer displayMenuSections]] containsObject:@"displaySettings"]);
    XCTAssertFalse([[self kindsInSections:[viewer displayMenuSections]] containsObject:@"desktopSizeMenu"]);
    session.snapshot=@{@"layoutVirtual":@NO};
    XCTAssertTrue([[self kindsInSections:[viewer displayMenuSections]] containsObject:@"displays"], @"Legacy hosts retain local multi-display selection");
    [viewer setValue:@[displays[0]] forKey:@"displayViews"];
    XCTAssertFalse([[self kindsInSections:[viewer displayMenuSections]] containsObject:@"displays"]);
    [viewer stopViewer];
}
- (void)testBusyDisplayMenuKeepsItsChoicesButDisablesThem {
    DesktopSizeSession *session=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:session];
    NSArray *displays=@[@{@"id":@5},@{@"id":@1}];
    session.catalogue=@{@"views":displays}; [viewer setValue:displays forKey:@"displayViews"];
    NSArray *before=[self kindsInSections:[viewer displayMenuSections]];
    session.available=NO; session.usable=NO;
    NSArray *busy=[viewer displayMenuSections];
    XCTAssertEqualObjects([self kindsInSections:busy],before);
    for (NSDictionary *item in busy[0][@"items"]) XCTAssertTrue([item[@"disabled"] boolValue], @"%@",item[@"kind"]);
    [viewer stopViewer];
}
- (void)testInputOnlyOmitsScreenAndPointerOptionsAndOffersResume {
    DesktopSizeSession *session=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:session];
    session.catalogue=@{@"views":@[@{@"id":@5},@{@"id":@1}]};
    viewer.inputOnly=YES;
    XCTAssertEqualObjects([self kindsInSections:[viewer displayMenuSections]],(@[@"inputOnly",@"fullscreen",@"trackpadKeyboardBar"]));
    XCTAssertEqualObjects([viewer displayMenuSections][0][@"items"][0][@"title"],@"Show Mac Screen");
    XCTAssertEqualObjects([self kindsInSections:[viewer inputMenuSections]],(@[@"composeText",@"keyboard",@"keys"]));
    XCTAssertFalse([[self kindsInSections:[viewer displayMenuSections]] containsObject:@"desktopSizeMenu"]);
    viewer.inputOnly=NO;
    NSDictionary *pointer=[viewer inputMenuSections].firstObject;
    XCTAssertEqualObjects(pointer[@"title"],@"Pointer Mode");
    XCTAssertEqualObjects([pointer[@"items"] valueForKey:@"symbol"],(@[@"cursorarrow",@"cursorarrow.motionlines"]));
    NSArray *input=[self kindsInSections:[viewer inputMenuSections]];
    XCTAssertTrue([input containsObject:@"setPointer"]); XCTAssertTrue([input containsObject:@"setTrackpad"]);
    XCTAssertFalse([input containsObject:@"input"]); XCTAssertFalse([input containsObject:@"gestures"]);
    [viewer stopViewer];
}
- (void)testMenuSnapshotsStayStableWhenReadinessAndDisplayCatalogueChange {
    DesktopSizeSession *session=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:session];
    NSArray *displays=@[@{@"id":@5},@{@"id":@1}];
    session.catalogue=@{@"views":displays}; [viewer setValue:displays forKey:@"displayViews"];
    [viewer showViewMenu]; NSArray *snapshot=viewer.menuSections;
    NSArray *kinds=[[self kindsInSections:snapshot] copy];
    for (NSUInteger i=0;i<10;i++) {
        session.usable=NO; session.snapshot=@{@"layoutVirtual":@YES};
        [viewer setValue:@[displays[0]] forKey:@"displayViews"];
        [viewer updateConnectionChrome];
        XCTAssertEqual(viewer.menuSections,snapshot);
        XCTAssertEqualObjects([self kindsInSections:viewer.menuSections],kinds);
    }
    [viewer showViewMenu]; XCTAssertFalse([[self kindsInSections:viewer.menuSections] containsObject:@"displays"]);
    [viewer stopViewer];
}
- (void)testFlatDisplayMenuRendersConditionalRowsAtNormalAndAccessibilitySizes {
    UIWindowScene *scene=(id)UIApplication.sharedApplication.connectedScenes.anyObject;
    UIWindow *previous=nil; for (UIWindow *candidate in scene.windows) if (candidate.isKeyWindow) previous=candidate;
    UIWindow *window=[[UIWindow alloc] initWithWindowScene:scene];
    for (NSNumber *virtual in @[@NO,@YES]) for (NSString *category in @[UIContentSizeCategoryLarge,UIContentSizeCategoryAccessibilityExtraExtraExtraLarge]) {
        DesktopSizeSession *session=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:session];
        session.catalogue=@{@"views":@[@{@"id":@5},@{@"id":@9}]}; session.snapshot=virtual.boolValue ? self.acceptedSnapshot : self.physicalSnapshot;
        CompanionVNCMenu *menu=[CompanionVNCMenu new]; menu.title=@"Display"; menu.sections=[viewer displayMenuSections];
        UINavigationController *navigation=[[UINavigationController alloc] initWithRootViewController:menu];
        navigation.traitOverrides.preferredContentSizeCategory=category;
        window.rootViewController=navigation; [window makeKeyAndVisible]; [navigation.view layoutIfNeeded]; [menu.view layoutIfNeeded]; [menu.tableView reloadData]; [menu.tableView layoutIfNeeded];
        NSArray *mode=menu.sections[0][@"items"];
        XCTAssertEqualObjects([mode valueForKey:@"kind"],virtual.boolValue ? (@[@"virtualDisplay",@"desktopSizeMenu",@"mirrorDisplay"]) : (@[@"virtualDisplay",@"mirrorDisplay",@"displays"]));
        for (NSUInteger row=0;row<mode.count;row++) {
            NSIndexPath *path=[NSIndexPath indexPathForRow:row inSection:0];
            [menu.tableView scrollToRowAtIndexPath:path atScrollPosition:UITableViewScrollPositionMiddle animated:NO]; [menu.tableView layoutIfNeeded];
            UITableViewCell *cell=[menu.tableView cellForRowAtIndexPath:path]; XCTAssertNotNil(cell);
            XCTAssertGreaterThanOrEqual(cell.bounds.size.height,44);
            XCTAssertLessThanOrEqual(cell.bounds.size.width,menu.tableView.bounds.size.width);
        }
        [menu.tableView setContentOffset:CGPointZero animated:NO]; [menu.tableView layoutIfNeeded];
        UIImage *image=[[[UIGraphicsImageRenderer alloc] initWithSize:window.bounds.size] imageWithActions:^(UIGraphicsImageRendererContext *context){ [window drawViewHierarchyInRect:window.bounds afterScreenUpdates:YES]; }];
        XCTAttachment *attachment=[XCTAttachment attachmentWithImage:image]; attachment.name=[NSString stringWithFormat:@"flat-display-%@-%@",virtual.boolValue?@"virtual":@"mirror",category]; attachment.lifetime=XCTAttachmentLifetimeKeepAlways; [self addAttachment:attachment];
        [viewer stopViewer];
    }
    window.hidden=YES; window.rootViewController=nil; [previous makeKeyAndVisible];
}
- (void)testPublicPresetsMatchGoldenPacketsAndRejectUnknownValues {
    for (NSDictionary *row in self.fixture[@"landscapePresets"]) {
        NSInteger preset=[row[@"id"] integerValue]; CompanionVNCDesktopSize size;
        XCTAssertTrue(CompanionVNCDesktopSizeForPreset((int)preset,&size)); XCTAssertGreaterThan(size.width,size.height);
        XCTAssertEqual(size.width,[row[@"points"][0] intValue]); XCTAssertEqual(size.height,[row[@"points"][1] intValue]);
        uint8_t packet[196]; XCTAssertTrue(CompanionVNCDesktopDisplayPacket(size,packet,sizeof(packet)));
        NSMutableString *hex=[NSMutableString new]; for (NSUInteger i=0;i<sizeof(packet);i++) [hex appendFormat:@"%02x",packet[i]];
        XCTAssertEqualObjects(hex,row[@"hex"]);
        CompanionVNCSession *session=[CompanionVNCSession new];
        [session setValue:@3200 forKey:@"framebufferWidth"]; [session setValue:@1200 forKey:@"framebufferHeight"];
        for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer",@"coverageLayoutValid"]) [session setValue:@YES forKey:key];
        XCTAssertFalse([session requestDesktopSizePreset:0]); XCTAssertFalse([session requestDesktopSizePreset:4]);
        XCTAssertFalse([session requestDesktopSizePreset:NSIntegerMax]);
        [session setValue:@YES forKey:@"inputOnly"]; XCTAssertFalse([session requestDesktopSizePreset:preset]);
        [session setValue:@NO forKey:@"inputOnly"]; [session setValue:@YES forKey:@"reviewInputSuspended"]; XCTAssertFalse([session requestDesktopSizePreset:preset]);
        [session setValue:@NO forKey:@"reviewInputSuspended"]; [session setValue:@YES forKey:@"inputReady"];
        XCTAssertTrue([session requestDesktopSizePreset:preset]);
        XCTAssertFalse([session requestDesktopSizePreset:preset]); [session setValue:@NO forKey:@"running"]; [session stop];
    }
}
- (void)testRememberOnlyExactAcceptedUsableDesktopAndKeepPreviousChoiceOnFailure {
    DesktopSizeSession *session=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:session];
    __block NSInteger saved=0, saves=0; viewer.desktopSizeSelectionHandler=^(NSInteger value){saved=value;saves++;};
    XCTAssertTrue([viewer applyDesktopSizePreset:2]); XCTAssertEqual(saves,0);
    session.snapshot=self.acceptedSnapshot; session.usable=NO; [viewer updateDesktopSizeState]; XCTAssertEqual(saves,0);
    NSMutableDictionary *different=[self.acceptedSnapshot mutableCopy]; different[@"layoutWidth"]=@2048; different[@"probeOutcome"]=@1;
    session.usable=YES; session.snapshot=different; [viewer updateDesktopSizeState]; XCTAssertEqual(saves,0);
    session.snapshot=self.acceptedSnapshot; [viewer updateDesktopSizeState]; XCTAssertEqual(saved,2); XCTAssertEqual(saves,1);
    [viewer updateDesktopSizeState]; XCTAssertEqual(saves,1);
    XCTAssertTrue([viewer applyDesktopSizePreset:3]); session.snapshot=@{@"probeOutcome":@4};
    [viewer updateDesktopSizeState]; XCTAssertEqual(saved,2); XCTAssertEqual(saves,1); XCTAssertEqual(viewer.restoredDesktopSizePreset,2);
    [viewer stopViewer];
}
- (void)testAlreadyMatchingChoiceSavesOnceAndExternalGeometryChangeDoesNotLeaveSpinner {
    DesktopSizeSession *session=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:session];
    __block NSInteger saves=0; viewer.desktopSizeSelectionHandler=^(NSInteger preset){saves++;};
    session.snapshot=self.acceptedSnapshot;
    XCTAssertTrue([viewer applyDesktopSizePreset:2]); [viewer updateDesktopSizeState];
    XCTAssertEqual(session.requests,0); XCTAssertEqual(saves,1);
    XCTAssertTrue([viewer applyDesktopSizePreset:3]); [viewer updateDesktopSizeState];
    XCTAssertEqualObjects([viewer valueForKey:@"pendingDesktopSizePreset"],@0);
    XCTAssertEqual(saves,1); XCTAssertEqual(viewer.restoredDesktopSizePreset,2);
    [viewer stopViewer];
}
- (void)testSavedSizeRestoresOnceButNewMacAndLocalLayoutNeverRequestResize {
    DesktopSizeSession *session=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:session];
    [viewer updateDesktopSizeState]; XCTAssertEqual(session.requests,0);
    viewer.restoredDesktopSizePreset=2; [viewer setValue:@NO forKey:@"desktopSizeRestored"];
    session.usable=NO; [viewer updateDesktopSizeState]; XCTAssertEqual(session.requests,0);
    session.usable=YES; [viewer updateDesktopSizeState]; XCTAssertEqual(session.requests,1); XCTAssertEqual(session.lastPreset,2);
    for (NSValue *value in @[[NSValue valueWithCGSize:CGSizeMake(440,956)],[NSValue valueWithCGSize:CGSizeMake(956,440)],[NSValue valueWithCGSize:CGSizeMake(1024,1366)]]) {
        viewer.view.frame=(CGRect){CGPointZero,value.CGSizeValue}; [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
        [viewer keyboardFrame:[NSNotification notificationWithName:UIKeyboardWillChangeFrameNotification object:nil userInfo:@{
            UIKeyboardFrameEndUserInfoKey:[NSValue valueWithCGRect:CGRectMake(0,value.CGSizeValue.height-300,value.CGSizeValue.width,300)],
            UIKeyboardAnimationDurationUserInfoKey:@0,UIKeyboardAnimationCurveUserInfoKey:@0}]];
        [viewer updateDesktopSizeState]; XCTAssertEqual(session.requests,1);
    }
    [viewer stopViewer];
}
- (NSDictionary *)fixture {
    NSURL *url = [[NSBundle bundleForClass:self.class] URLForResource:@"ios-dynamic-resolution-prototype-v1" withExtension:@"json"];
    return [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:url] options:0 error:NULL];
}
- (void)writeLayoutBody:(NSString *)hex peer:(int)peer {
    NSMutableData *body = [NSMutableData new];
    for (NSUInteger i=0; i<hex.length; i+=2) { unsigned int value=0; [[NSScanner scannerWithString:[hex substringWithRange:NSMakeRange(i,2)]] scanHexInt:&value]; uint8_t byte=value; [body appendBytes:&byte length:1]; }
    uint8_t prefix[2]={(uint8_t)(body.length>>8),(uint8_t)body.length};
    XCTAssertEqual(write(peer,prefix,2),2); XCTAssertEqual(write(peer,body.bytes,body.length),body.length);
}
- (void)deliverLayout:(NSDictionary *)row session:(CompanionVNCSession *)session client:(rfbClient *)client peer:(int)peer {
    [self writeLayoutBody:row[@"bodyHex"] peer:peer];
    XCTAssertTrue([session displayLayout:client encoding:1105]);
    [session updatedX:0 y:0 width:0 height:0]; // Metadata contributes no pixel coverage.
}
- (void)queueFramebufferResizeOnPeer:(int)peer width:(int)width height:(int)height extendedScreenID:(NSNumber *)screenID {
    uint32_t encoding = screenID ? rfbEncodingExtDesktopSize : rfbEncodingNewFBSize;
    const uint8_t resize[] = {rfbFramebufferUpdate, 0, 0, 1, 0, 0, 0, 0,
        (uint8_t)(width >> 8), (uint8_t)width, (uint8_t)(height >> 8), (uint8_t)height,
        (uint8_t)(encoding >> 24), (uint8_t)(encoding >> 16), (uint8_t)(encoding >> 8), (uint8_t)encoding};
    XCTAssertEqual(write(peer, resize, sizeof(resize)), sizeof(resize));
    if (screenID) {
        rfbExtDesktopSizeMsg layout = {.numberOfScreens = 1};
        rfbExtDesktopScreen screen = {.id = htonl(screenID.unsignedIntValue), .width = htons(width), .height = htons(height)};
        XCTAssertEqual(write(peer, &layout, sizeof(layout)), sizeof(layout));
        XCTAssertEqual(write(peer, &screen, sizeof(screen)), sizeof(screen));
    }
}
- (void)testSameSizeDisplayRearrangementRetiresVolumeRevision {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    rfbClient *client = rfbGetClient(8,3,4); client->sock=pair[0]; client->width=3200; client->height=1200;
    CompanionVNCSession *session = [CompanionVNCSession new]; session.inputOnly = YES;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    for (NSString *key in @[@"running",@"established",@"inputReady"]) [session setValue:@YES forKey:key];
    NSDictionary *layout = self.fixture[@"monitorLayouts"][@"all"];
    [self deliverLayout:layout session:session client:client peer:pair[1]];
    XCTAssertTrue(session.ordinaryControlInputAvailable);
    NSUInteger revision = session.ordinaryControlInputRevision;
    NSUInteger gestureEpoch = [[session valueForKey:@"gestureLifecycleEpoch"] unsignedIntegerValue];
    NSArray *oldRecords = [session valueForKey:@"layoutDiagnostics"][@"records"];

    // Swap the two displays' identities without changing the canvas size.
    NSMutableString *sameSize = [layout[@"bodyHex"] mutableCopy];
    NSString *firstID = [sameSize substringWithRange:NSMakeRange((20+16)*2,8)];
    NSString *secondID = [sameSize substringWithRange:NSMakeRange((20+56+16)*2,8)];
    XCTAssertNotEqualObjects(firstID, secondID);
    [sameSize replaceCharactersInRange:NSMakeRange((20+16)*2,8) withString:secondID];
    [sameSize replaceCharactersInRange:NSMakeRange((20+56+16)*2,8) withString:firstID];
    NSMutableDictionary *rearranged = [layout mutableCopy]; rearranged[@"bodyHex"] = sameSize;
    [self deliverLayout:rearranged session:session client:client peer:pair[1]];
    NSArray *newRecords = [session valueForKey:@"layoutDiagnostics"][@"records"];
    XCTAssertEqual(oldRecords.count, 2); XCTAssertEqual(newRecords.count, 2);
    XCTAssertEqualObjects(oldRecords[0][@"id"], newRecords[1][@"id"]);
    XCTAssertEqualObjects(oldRecords[1][@"id"], newRecords[0][@"id"]);
    XCTAssertGreaterThan([[session valueForKey:@"gestureLifecycleEpoch"] unsignedIntegerValue], gestureEpoch);
    XCTAssertNotEqual(session.ordinaryControlInputRevision, revision);
    __block BOOL admitted = NO;
    XCTAssertFalse([session performWithOrdinaryControlInputAtRevision:revision action:^{ admitted = YES; }]);
    XCTAssertFalse(admitted);
    NSUInteger rearrangedRevision = session.ordinaryControlInputRevision;
    [self deliverLayout:rearranged session:session client:client peer:pair[1]];
    XCTAssertEqual(session.ordinaryControlInputRevision, rearrangedRevision);
    XCTAssertTrue([session performWithOrdinaryControlInputAtRevision:rearrangedRevision action:^{ admitted = YES; }]);
    XCTAssertTrue(admitted);
    [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
}

- (void)testViewportBoundsAndPacketUseAuthoritativeVectors {
    NSURL *url = [[NSBundle bundleForClass:self.class] URLForResource:@"ios-dynamic-resolution-prototype-v1" withExtension:@"json"];
    NSDictionary *fixture = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:url] options:0 error:NULL];
    XCTAssertNotNil(fixture);
    for (NSDictionary *row in fixture[@"packetCases"]) {
        CompanionVNCDesktopSize size = {[row[@"points"][0] intValue], [row[@"points"][1] intValue]};
        uint8_t packet[196]; XCTAssertTrue(CompanionVNCDesktopDisplayPacket(size, packet, sizeof(packet)));
        NSMutableString *hex = [NSMutableString new]; for (NSUInteger i = 0; i < sizeof(packet); i++) [hex appendFormat:@"%02x", packet[i]];
        XCTAssertEqualObjects(hex, row[@"hex"]);
    }
    CompanionVNCDesktopSize size;
    XCTAssertFalse(CompanionVNCDesktopSizeForViewport(NAN, 400, &size));
    XCTAssertFalse(CompanionVNCDesktopSizeForViewport(INFINITY, 400, &size));
    XCTAssertTrue(CompanionVNCDesktopSizeForViewport(1920, 1080, &size));
    XCTAssertEqual(size.width, 1632); XCTAssertEqual(size.height, 916);
}
- (void)testRequestIsOwnedByLiveForegroundDesktopAndRetiresQueuedInput {
    CompanionVNCSession *session = [CompanionVNCSession new];
    XCTAssertFalse([session requestDesktopSizeWidth:832 height:440]);
    for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer"]) [session setValue:@YES forKey:key];
    [session setValue:@YES forKey:@"paused"];
    XCTAssertFalse([session requestDesktopSizeWidth:832 height:440]);
    [session setValue:@NO forKey:@"paused"];
    XCTAssertTrue([session tryClickX:1 y:1 mask:1]);
    XCTAssertTrue([session requestDesktopSizeWidth:832 height:440]);
    XCTAssertEqual([[session valueForKey:@"events"] count], 0);
    XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
    XCTAssertFalse([session requestDesktopSizeWidth:440 height:832]);
    [session setValue:@NO forKey:@"running"]; [session stop];
}
- (void)testSoleOwnerWritesOneRequestAndTimeoutRequiresFreshBaseline {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    CompanionVNCSession *session = [CompanionVNCSession new];
    rfbClient *client = rfbGetClient(8,3,4); client->sock = pair[0]; client->width = 2; client->height = 2;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer", @"coverageLayoutValid"]) [session setValue:@YES forKey:key];
    XCTAssertTrue([session requestDesktopSizeWidth:832 height:440]);
    XCTAssertTrue([session processDesktopSizeChange:client]);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequests"], @0);
    [session setValue:@NO forKey:@"releaseInputRequested"]; // The socket owner consumed and completed release.
    XCTAssertTrue([session processDesktopSizeChange:client]);
    uint8_t bytes[196], expected[196]; XCTAssertEqual(recv(pair[1], bytes, sizeof(bytes), MSG_WAITALL), 196);
    XCTAssertTrue(CompanionVNCDesktopDisplayPacket((CompanionVNCDesktopSize){1132,600}, expected, sizeof(expected)));
    XCTAssertEqual(memcmp(bytes, expected, 196), 0);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequests"], @1);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeVerificationFailed"], @NO);
    [session setValue:@(NSProcessInfo.processInfo.systemUptime - 21) forKey:@"desktopResizeStarted"];
    XCTAssertTrue([session processDesktopSizeChange:client]);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeTimedOut"], @1);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeVerificationFailed"], @YES);
    XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
    [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testResizeDoesNotAcceptOldPhysicalPixelsAndRequiresVirtualLayoutAndFreshFrame {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    CompanionVNCSession *session = [CompanionVNCSession new];
    rfbClient *client = rfbGetClient(8,3,4); client->sock=pair[0]; client->width=1600; client->height=1600;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    NSURL *url = [[NSBundle bundleForClass:self.class] URLForResource:@"ios-dynamic-resolution-prototype-v1" withExtension:@"json"];
    NSDictionary *fixture = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:url] options:0 error:NULL];
    int peer = pair[1];
    void (^layout)(NSDictionary *) = ^(NSDictionary *row) {
        NSString *hex = row[@"bodyHex"]; NSMutableData *body = [NSMutableData new];
        for (NSUInteger i=0; i<hex.length; i+=2) { unsigned int value=0; [[NSScanner scannerWithString:[hex substringWithRange:NSMakeRange(i,2)]] scanHexInt:&value]; uint8_t byte=value; [body appendBytes:&byte length:1]; }
        uint8_t prefix[2]={(uint8_t)(body.length>>8),(uint8_t)body.length};
        XCTAssertEqual(write(peer,prefix,2),2); XCTAssertEqual(write(peer,body.bytes,body.length),body.length);
        XCTAssertTrue([session displayLayout:client encoding:1105]);
        [session updatedX:0 y:0 width:0 height:0]; // End the metadata callback, as the decoder does.
    };
    layout(fixture[@"layoutCases"][0]);
    for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
    XCTAssertTrue([session requestDesktopSizeWidth:320 height:320]);
    [session setValue:@NO forKey:@"releaseInputRequested"];
    XCTAssertTrue([session processDesktopSizeChange:client]);
    uint8_t bytes[196]; XCTAssertEqual(recv(pair[1],bytes,196,MSG_WAITALL),196);
    XCTAssertTrue([session configureDesktopUpdates:client]); XCTAssertTrue([session requestFullDesktop:client]);
    XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1, @"Virtual sizing also waits for the new layout before requesting pixels");
    [session updatedX:0 y:0 width:1600 height:1600]; [session publishFrame:client];
    XCTAssertEqualObjects(session.diagnosticCounters[@"presentedFrames"],@0); XCTAssertFalse([session tryClickX:20 y:20 mask:1]);
    layout(fixture[@"layoutCases"][1]);
    [session publishFrame:client];
    XCTAssertEqualObjects(session.diagnosticCounters[@"presentedFrames"],@0);
    XCTAssertFalse(session.connected); // A same-size physical-to-virtual handoff retires old pixels too.
    XCTestExpectation *fresh = [self expectationWithDescription:@"Fresh virtual pixels"];
    session.frameHandler = ^(UIImage *image) { XCTAssertEqual(CGImageGetWidth(image.CGImage),1600); [fresh fulfill]; };
    [session updatedX:0 y:0 width:1600 height:1600];
    [session publishFrame:client]; [self waitForExpectations:@[fresh] timeout:2];
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeAccepted"],@1); XCTAssertTrue(session.connected);
    [session setValue:@NO forKey:@"running"]; [session stop]; session.frameHandler=nil; rfbClientCleanup(client); close(pair[1]);
}
- (void)testDisplayMetadataAloneResizesTheCanvasAndFreshPixelsReopenInput {
    [self checkVirtualResizeAndFreshPixelsFrom:self.fixture[@"layoutCases"][0]];
}
- (NSArray<NSDictionary *> *)headlessLayouts {
    NSDictionary *original = self.fixture[@"headlessDesktop"];
    NSMutableDictionary *combined = [original mutableCopy];
    combined[@"bodyHex"] = original[@"combinedBodyHex"];
    return @[original, combined];
}
- (void)testHeadlessDesktopCannotConfirmAResizeUntilFreshVirtualPixelsArrive {
    for (NSDictionary *layout in self.headlessLayouts) [self checkVirtualResizeAndFreshPixelsFrom:layout];
}
- (void)checkVirtualResizeAndFreshPixelsFrom:(NSDictionary *)source {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session = [CompanionVNCSession new];
    rfbClient *client = rfbGetClient(8,3,4); client->sock=pair[0];
    client->width = [source[@"pixelWidth"] intValue]; client->height = [source[@"pixelHeight"] intValue];
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    [self deliverLayout:source session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
    XCTAssertTrue([session requestDesktopSizeWidth:440 height:956]);
    [session setValue:@NO forKey:@"releaseInputRequested"]; XCTAssertTrue([session processDesktopSizeChange:client]);
    uint8_t bytes[196]; XCTAssertEqual(recv(pair[1],bytes,196,MSG_WAITALL),196);
    [self deliverLayout:source session:session client:client peer:pair[1]];
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeLayoutSeen"], @NO);
    XCTAssertFalse([session tryClickX:20 y:20 mask:1]);
    [self deliverLayout:self.fixture[@"layoutCases"][3] session:session client:client peer:pair[1]];
    XCTAssertEqual(client->width,1200); XCTAssertEqual(client->height,2600);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeLayoutResizes"],@1);
    XCTAssertFalse(session.connected); XCTAssertEqualObjects(session.diagnosticCounters[@"probeAccepted"],@0);
    XCTestExpectation *fresh=[self expectationWithDescription:@"Complete new canvas"];
    session.frameHandler=^(UIImage *image){ XCTAssertEqual(CGImageGetHeight(image.CGImage),2600); [fresh fulfill]; };
    [session updatedX:0 y:0 width:1200 height:2600]; [session publishFrame:client]; [self waitForExpectations:@[fresh] timeout:2];
    XCTAssertTrue(session.connected); XCTAssertEqualObjects(session.diagnosticCounters[@"probeAccepted"],@1);
    [session setValue:@NO forKey:@"running"]; [session stop]; session.frameHandler=nil; rfbClientCleanup(client); close(pair[1]);
}
- (void)testDeviceSizeKeepsProbingAfterStaleLayoutUntilMatchOrDeadline {
    NSDictionary *policy = self.fixture[@"deviceSizeLayoutProbe"];
    NSDictionary *stale = self.fixture[@"layoutCases"][[policy[@"initialLayoutCase"] unsignedIntegerValue]];
    NSDictionary *portrait = self.fixture[policy[@"matchingLayout"]];
    int width = [portrait[@"pixelWidth"] intValue], height = [portrait[@"pixelHeight"] intValue];
    double deadline = [self.fixture[@"displayModeHandoffPolicy"][@"virtualLayoutDeadlineSeconds"] doubleValue];

    for (NSNumber *receivesMatchingLayout in @[@YES, @NO]) {
        int pair[2];
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
        CompanionVNCSession *session = [CompanionVNCSession new];
        rfbClient *client = rfbGetClient(8, 3, 4);
        client->sock = pair[0];
        client->width = [stale[@"pixelWidth"] intValue];
        client->height = [stale[@"pixelHeight"] intValue];
        [session configureClient:client];
        XCTAssertTrue([session allocate:client]);
        [self deliverLayout:stale session:session client:client peer:pair[1]];
        for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer"])
            [session setValue:@YES forKey:key];
        session.devicePortraitViewportPixels = CGSizeMake(width, height);
        XCTAssertTrue([session requestDesktopSizePreset:CompanionVNCDesktopPortrait]);
        [session setValue:@NO forKey:@"releaseInputRequested"];
        XCTAssertTrue([session processDesktopSizeChange:client]);
        uint8_t packet[CompanionVNCDesktopPacketBytes];
        XCTAssertEqual(recv(pair[1], packet, sizeof(packet), MSG_DONTWAIT), sizeof(packet));

        // The framebuffer switches to portrait before the matching layout reaches the client.
        client->width = width;
        client->height = height;
        XCTAssertTrue([session allocate:client]);
        for (NSNumber *age in policy[@"probeAges"]) {
            [session setValue:@(NSProcessInfo.processInfo.systemUptime - age.doubleValue) forKey:@"desktopResizeStarted"];
            NSNumber *started = [session valueForKey:@"desktopResizeStarted"];
            [self deliverLayout:stale session:session client:client peer:pair[1]];
            XCTAssertEqualObjects([session valueForKey:@"desktopResizeStarted"], started);
            XCTAssertEqual(client->height, height);
            XCTAssertEqualObjects(session.diagnosticCounters[@"probeLayoutSeen"], @NO);
            XCTAssertFalse(session.desktopFrameReady);
            XCTAssertTrue([session requestPendingDesktopLayout:client]);
            ssize_t count = recv(pair[1], packet, sizeof(packet), MSG_DONTWAIT);
            XCTAssertEqual(count, 10);
            if (count == 10) {
                NSMutableString *hex = [NSMutableString new];
                for (NSUInteger byte = 0; byte < 10; byte++) [hex appendFormat:@"%02x", packet[byte]];
                XCTAssertEqualObjects(hex, self.fixture[@"layoutProbePacketHex"]);
            }
            if (receivesMatchingLayout.boolValue) break;
        }
        if (receivesMatchingLayout.boolValue) {
            [self deliverLayout:portrait session:session client:client peer:pair[1]];
            [session setValue:@(NSProcessInfo.processInfo.systemUptime - 2) forKey:@"desktopResizeStarted"];
            XCTAssertTrue([session requestPendingDesktopLayout:client]);
            XCTAssertEqual(recv(pair[1], packet, sizeof(packet), MSG_DONTWAIT), -1);
            XCTAssertEqualObjects(session.diagnosticCounters[@"probeLayoutSeen"], @YES);
            XCTAssertFalse(session.desktopFrameReady);
            XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
            [self presentFullImage:@"Complete portrait frame" session:session client:client];
            XCTAssertEqualObjects(session.diagnosticCounters[@"probeAccepted"], @1);
        } else {
            [session setValue:@(NSProcessInfo.processInfo.systemUptime - deadline + 0.25) forKey:@"desktopResizeStarted"];
            XCTAssertTrue([session requestPendingDesktopLayout:client]);
            XCTAssertEqual(recv(pair[1], packet, sizeof(packet), MSG_DONTWAIT), -1);
            XCTAssertTrue([session processDesktopSizeChange:client]);
            XCTAssertEqualObjects(session.diagnosticCounters[@"probeAwaiting"], @YES);
            [session setValue:@(NSProcessInfo.processInfo.systemUptime - deadline) forKey:@"desktopResizeStarted"];
            XCTAssertTrue([session processDesktopSizeChange:client]);
            XCTAssertEqualObjects(session.diagnosticCounters[@"probeAwaiting"], @NO);
            XCTAssertEqualObjects(session.diagnosticCounters[@"probeVerificationFailed"], @YES);
            XCTAssertEqualObjects(session.diagnosticCounters[@"probeAccepted"], @0);
        }
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequests"], @1);
        [session finish:@"Disconnected"];
        rfbClientCleanup(client);
        close(pair[1]);
    }
}
- (void)testDifferentHostSizeRecoversFreshPixelsWithoutClaimingAcceptance {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new];
    rfbClient *client=rfbGetClient(8,3,4); client->sock=pair[0]; client->width=1600; client->height=1600;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    [self deliverLayout:self.fixture[@"layoutCases"][0] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
    XCTAssertTrue([session requestDesktopSizeWidth:440 height:956]);
    [session setValue:@NO forKey:@"releaseInputRequested"]; XCTAssertTrue([session processDesktopSizeChange:client]);
    uint8_t bytes[196]; XCTAssertEqual(recv(pair[1],bytes,196,MSG_WAITALL),196);
    [self deliverLayout:self.fixture[@"layoutCases"][2] session:session client:client peer:pair[1]];
    XCTAssertEqual(client->width,1600); XCTAssertEqual(client->height,1200); XCTAssertFalse(session.connected);
    [session setValue:@(NSProcessInfo.processInfo.systemUptime-21) forKey:@"desktopResizeStarted"];
    XCTAssertTrue([session processDesktopSizeChange:client]);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeOutcome"],@4);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeAccepted"],@0); XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequests"],@1);
    XCTestExpectation *fresh=[self expectationWithDescription:@"Usable host fallback"];
    session.frameHandler=^(UIImage *image){ XCTAssertEqual(CGImageGetHeight(image.CGImage),1200); [fresh fulfill]; };
    [session updatedX:0 y:0 width:1600 height:1200]; [session publishFrame:client]; [self waitForExpectations:@[fresh] timeout:2];
    XCTAssertTrue(session.connected); XCTAssertTrue(session.running);
    [session setValue:@NO forKey:@"running"]; [session stop]; session.frameHandler=nil; rfbClientCleanup(client); close(pair[1]);
}
- (void)testFramebufferResizeStillRequiresMatchingDisplayMetadata {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new];
    rfbClient *client=rfbGetClient(8,3,4); client->sock=pair[0]; client->width=1600; client->height=1600;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    [self deliverLayout:self.fixture[@"layoutCases"][1] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
    XCTAssertTrue([session requestDesktopSizeWidth:440 height:956]);
    [session setValue:@NO forKey:@"releaseInputRequested"]; XCTAssertTrue([session processDesktopSizeChange:client]);
    uint8_t bytes[196]; XCTAssertEqual(recv(pair[1],bytes,196,MSG_WAITALL),196);
    // Standard DesktopSize arrived first; the retained virtual layout still has the old dimensions.
    client->width=1200; client->height=2600; XCTAssertTrue([session allocate:client]);
    [session updatedX:0 y:0 width:1200 height:2600]; [session publishFrame:client];
    XCTAssertFalse(session.connected); XCTAssertEqualObjects(session.diagnosticCounters[@"presentedFrames"],@0);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeAccepted"],@0);
    [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testUnsolicitedLayoutCannotResizeCanvasAndDisplaySelectionSurvivesUICallback {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new];
    rfbClient *client=rfbGetClient(8,3,4); client->sock=pair[0]; client->width=1600; client->height=1600;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    [self deliverLayout:self.fixture[@"layoutCases"][3] session:session client:client peer:pair[1]];
    XCTAssertEqual(client->width,1600); XCTAssertEqual(client->height,1600);
    XCTestExpectation *callback=[self expectationWithDescription:@"Pending layout consumed"];
    dispatch_async(dispatch_get_main_queue(),^{[callback fulfill];}); [self waitForExpectations:@[callback] timeout:2];
    XCTAssertEqual([session.desktopDisplayLayout[@"views"] count],1);
    for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
    XCTAssertFalse([session requestDesktopDisplayID:999]); XCTAssertTrue([session requestDesktopDisplayID:9]);
    [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testBackToBackLayoutsDeliverSelectedGeometryBeforeItsFreshFrame {
    for (NSNumber *repeat in @[@NO,@YES]) {
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
        CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
        client->sock=pair[0]; client->width=3200; client->height=1200;
        [session configureClient:client]; XCTAssertTrue([session allocate:client]);
        for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
        NSMutableArray *events=[NSMutableArray new]; __block NSDictionary *visibleLayout=nil;
        session.displayLayoutHandler=^(NSDictionary *layout){
            XCTAssertTrue(NSThread.isMainThread); visibleLayout=layout; [events addObject:@"layout"];
        };
        NSDictionary *layouts=self.fixture[@"monitorLayouts"];
        // Hold the main thread through both reports. The second report allocates a
        // new selected-stream canvas before the first callback can run.
        [self deliverLayout:layouts[@"all"] session:session client:client peer:pair[1]];
        XCTAssertTrue([session requestDesktopDisplayID:9]);
        [session setValue:@NO forKey:@"releaseInputRequested"]; XCTAssertTrue([session processDesktopSizeChange:client]);
        uint8_t packet[8]; XCTAssertEqual(recv(pair[1],packet,8,MSG_WAITALL),8);
        [self deliverLayout:layouts[@"second"] session:session client:client peer:pair[1]];
        XCTAssertEqual(client->width,1600); XCTAssertEqual(client->height,1200);
        XCTestExpectation *fresh=[self expectationWithDescription:@"Selected layout precedes its image"];
        session.frameHandler=^(UIImage *image){
            [events addObject:@"frame"];
            XCTAssertEqual([visibleLayout[@"views"] count],1);
            NSDictionary *display=[visibleLayout[@"views"] firstObject];
            XCTAssertEqualObjects(display[@"id"],@9);
            XCTAssertEqualObjects(display[@"x"],@0); XCTAssertEqualObjects(display[@"y"],@0);
            XCTAssertEqualObjects(display[@"width"],@1); XCTAssertEqualObjects(display[@"height"],@1);
            XCTAssertEqual(CGImageGetWidth(image.CGImage),1600); [fresh fulfill];
        };
        [session updatedX:0 y:0 width:1600 height:1200]; [session publishFrame:client];
        if (repeat.boolValue) [self deliverLayout:layouts[@"second"] session:session client:client peer:pair[1]];
        XCTestExpectation *drained=[self expectationWithDescription:@"All queued metadata delivered"];
        dispatch_async(dispatch_get_main_queue(),^{ [drained fulfill]; });
        [self waitForExpectations:@[fresh,drained] timeout:2];
        XCTAssertEqualObjects(events,repeat.boolValue ? (@[@"layout",@"frame",@"layout"]) : (@[@"layout",@"frame"]));
        XCTAssertEqual([session.desktopDisplayLayout[@"views"] count],2, @"The full host catalogue remains available");
        session.displayLayoutHandler=nil; session.frameHandler=nil; [session setValue:@NO forKey:@"running"];
        [session stop]; rfbClientCleanup(client); close(pair[1]);
    }
}
- (void)testQueuedLayoutsRejectRetiredEpochsAndPublishCurrentSnapshots {
    for (NSString *boundary in @[@"sameEpoch",@"pause",@"resume",@"stop",@"replacement"]) {
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
        CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
        client->sock=pair[0]; client->width=3200; client->height=1200;
        [session configureClient:client]; XCTAssertTrue([session allocate:client]);
        for (NSString *key in @[@"running",@"established",@"inputReady"]) [session setValue:@YES forKey:key];
        __block NSUInteger layouts=0;
        session.displayLayoutHandler=^(NSDictionary *layout){ layouts++; XCTAssertTrue(NSThread.isMainThread); };
        NSDictionary *all=self.fixture[@"monitorLayouts"][@"all"];
        [self deliverLayout:all session:session client:client peer:pair[1]];
        if ([boundary isEqualToString:@"pause"] || [boundary isEqualToString:@"resume"]) [session pauseWithCompletion:nil];
        if ([boundary isEqualToString:@"resume"]) [session resume];
        if ([boundary isEqualToString:@"stop"]) [session stop];
        if ([boundary isEqualToString:@"replacement"]) [session setValue:@([[session valueForKey:@"generation"] integerValue]+1) forKey:@"generation"];
        BOOL newSnapshot=[boundary isEqualToString:@"sameEpoch"] || [boundary isEqualToString:@"resume"];
        if (newSnapshot) [self deliverLayout:all session:session client:client peer:pair[1]];
        XCTestExpectation *drained=[self expectationWithDescription:boundary];
        dispatch_async(dispatch_get_main_queue(),^{ [drained fulfill]; });
        [self waitForExpectations:@[drained] timeout:2];
        XCTAssertEqual(layouts,[boundary isEqualToString:@"sameEpoch"] ? 2 : newSnapshot ? 1 : 0, @"%@",boundary);
        session.displayLayoutHandler=nil; [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
    }
}
- (void)testPhysicalAllCatalogueChangesAdoptCanvasAndRequireFreshPixelsWithoutSelection {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
    client->sock=pair[0]; client->width=3200; client->height=1200;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    NSDictionary *vectors=self.fixture[@"physicalCatalogueRecovery"];
    [self deliverLayout:vectors[@"all"] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
    [session setValue:@YES forKey:@"desktopResizeSelection"]; [session setValue:@0 forKey:@"desktopResizeDisplayID"];
    uint8_t bytes[64];
    for (NSString *name in @[@"one",@"all",@"one"]) {
        XCTAssertTrue([session configureDesktopUpdates:client]); XCTAssertEqual(recv(pair[1],bytes,16,MSG_DONTWAIT),16);
        [self deliverLayout:vectors[name] session:session client:client peer:pair[1]];
        XCTAssertEqual(recv(pair[1],bytes,16,MSG_DONTWAIT),16); // Retire old subscription, no selection packet.
        XCTAssertEqual(bytes[0],9); XCTAssertEqual(CompanionVNCBE32(bytes+4),UINT32_MAX);
        int width=[name isEqualToString:@"all"]?3200:1600;
        XCTAssertEqual(client->width,width); XCTAssertEqual(client->height,1200);
        XCTAssertEqual([session.desktopDisplayLayout[@"views"] count],[name isEqualToString:@"all"]?2:1);
        XCTAssertFalse(session.connected); XCTAssertFalse([session tryClickX:5 y:5 mask:1]);
        XCTAssertEqualObjects(session.diagnosticCounters[@"baselineExpectedPixels"],@(width*1200));
        XCTAssertTrue([session configureDesktopUpdates:client]); XCTAssertEqual(recv(pair[1],bytes,16,MSG_DONTWAIT),16);
        XCTAssertEqual(CompanionVNCBE16(bytes+12),width); XCTAssertEqual(CompanionVNCBE16(bytes+14),1200);
        XCTAssertTrue([session requestFullDesktop:client]); XCTAssertEqual(recv(pair[1],bytes,10,MSG_DONTWAIT),10);
        XCTAssertEqual(CompanionVNCBE16(bytes+6),width);
        [session updatedX:0 y:0 width:width height:600]; [session publishFrame:client]; XCTAssertFalse(session.connected);
        XCTestExpectation *fresh=[self expectationWithDescription:@"Fresh resized physical catalogue baseline"];
        session.frameHandler=^(UIImage *image){[fresh fulfill];}; [session setValue:@0 forKey:@"lastFrame"];
        [session updatedX:0 y:600 width:width height:600]; [session publishFrame:client];
        [self waitForExpectations:@[fresh] timeout:2]; session.frameHandler=nil; XCTAssertTrue(session.connected);
        // Repeated metadata cannot restart an already proven baseline.
        [self deliverLayout:vectors[name] session:session client:client peer:pair[1]]; XCTAssertTrue(session.connected);
    }
    XCTAssertEqualObjects(session.diagnosticCounters[@"physicalLayoutAdoptions"],@3);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequests"],@0); XCTAssertEqualObjects(session.diagnosticCounters[@"probeAccepted"],@0);
    [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testUnsolicitedPhysicalRecoveryRejectsUnprovenAndSelectedOrVirtualSessions {
    for (NSString *blocked in @[@"established",@"appleGestureServer",@"priorVirtual",@"selected",@"headerSelected",@"headerVirtual",@"pending",@"paused",@"oversized"]) {
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
        CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
        client->sock=pair[0]; client->width=3200; client->height=1200; [session configureClient:client]; XCTAssertTrue([session allocate:client]);
        [self deliverLayout:self.fixture[@"physicalCatalogueRecovery"][@"all"] session:session client:client peer:pair[1]];
        for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
        NSDictionary *row=self.fixture[@"physicalCatalogueRecovery"][@"one"];
        if ([blocked isEqualToString:@"established"] || [blocked isEqualToString:@"appleGestureServer"]) [session setValue:@NO forKey:blocked];
        if ([blocked isEqualToString:@"priorVirtual"]) [session setValue:@YES forKey:@"desktopResizeVirtualLayout"];
        if ([blocked isEqualToString:@"selected"]) { [session setValue:@YES forKey:@"desktopResizeSelection"]; [session setValue:@5 forKey:@"desktopResizeDisplayID"]; }
        if ([blocked isEqualToString:@"headerSelected"]) row=self.fixture[@"monitorLayouts"][@"first"];
        if ([blocked isEqualToString:@"headerVirtual"]) row=self.fixture[@"layoutCases"][3];
        if ([blocked isEqualToString:@"pending"]) [session setValue:@YES forKey:@"desktopResizePending"];
        if ([blocked isEqualToString:@"paused"]) [session setValue:@YES forKey:@"paused"];
        if ([blocked isEqualToString:@"oversized"]) row=self.fixture[@"physicalCatalogueRecovery"][@"oversized"];
        [self deliverLayout:row session:session client:client peer:pair[1]];
        XCTAssertEqual(client->width,3200,@"%@",blocked); XCTAssertEqual(client->height,1200,@"%@",blocked);
        [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
    }
}
- (void)testMissingSelectionMetadataRetriesOnlyTinyProbeAtBoundedAges {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
    client->sock=pair[0]; client->width=3200; client->height=1200; [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    [self deliverLayout:self.fixture[@"monitorLayouts"][@"all"] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
    XCTAssertTrue([session requestDesktopDisplayID:5]); [session setValue:@NO forKey:@"releaseInputRequested"];
    XCTAssertTrue([session processDesktopSizeChange:client]); uint8_t bytes[32]; XCTAssertEqual(recv(pair[1],bytes,8,MSG_WAITALL),8);
    for (NSNumber *age in @[@0,@0.1,@0.6,@0.7,@1.6,@2,@5.9]) {
        [session setValue:@(NSProcessInfo.processInfo.systemUptime-age.doubleValue) forKey:@"desktopResizeStarted"];
        XCTAssertTrue([session requestPendingDesktopLayout:client]);
        BOOL expected=age.doubleValue==0 || age.doubleValue==0.6 || age.doubleValue==1.6;
        ssize_t count=recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT); XCTAssertEqual(count,expected?10:-1);
        if (count==10) { XCTAssertEqual(bytes[0],3); XCTAssertEqual(CompanionVNCBE16(bytes+6),1); XCTAssertEqual(CompanionVNCBE16(bytes+8),1); }
        XCTAssertFalse(session.connected);
    }
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeMetadataRequests"],@3);
    [self deliverLayout:self.fixture[@"monitorLayouts"][@"first"] session:session client:client peer:pair[1]];
    XCTAssertTrue([session requestPendingDesktopLayout:client]); XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1);
    [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testMirrorRestartsVirtualSessionOnceUsingExistingTransientLoginAndNeverReappliesSize {
    DesktopSizeSession *session=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:session];
    session.snapshot=self.acceptedSnapshot; viewer.restoredDesktopSizePreset=2;
    __block NSInteger choice=-1; viewer.desktopSizeSelectionHandler=^(NSInteger value){choice=value;};
    XCTAssertTrue([viewer applyMirrorDisplay]); XCTAssertTrue(viewer.requestedResume);
    XCTAssertEqual(choice,-1); XCTAssertEqual(viewer.restoredDesktopSizePreset,0);
    [viewer setValue:@NO forKey:@"starting"]; session.snapshot=self.physicalSnapshot;
    [viewer updateDesktopSizeState]; XCTAssertEqual(choice,-1, @"Pixels during cleanup do not verify the handoff");
    [viewer finishMirrorCleanup]; [viewer updateDesktopSizeState]; XCTAssertEqual(choice,0); XCTAssertEqual(session.requests,0);
    viewer.requestedResume=NO; XCTAssertTrue([viewer applyMirrorDisplay]); XCTAssertFalse(viewer.requestedResume);
    [viewer setValue:@YES forKey:@"inputInactive"]; XCTAssertFalse([viewer applyMirrorDisplay]);
    [viewer stopViewer];
}
- (void)testSelectedMonitorAndAllDisplaysUseSocketAndFreshPixelsAndRetainCatalogue {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new];
    rfbClient *client=rfbGetClient(8,3,4); client->sock=pair[0]; client->width=3200; client->height=1200;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    NSDictionary *layouts=self.fixture[@"monitorLayouts"];
    [self deliverLayout:layouts[@"all"] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
    XCTAssertFalse([session requestDesktopDisplayID:999]);
    __block NSUInteger frameCount=0;
    for (NSNumber *identifier in @[@5,@9,@0]) {
        XCTAssertTrue([session requestDesktopDisplayID:identifier.unsignedIntValue]);
        XCTAssertFalse([session tryClickX:5 y:5 mask:1]);
        [session setValue:@NO forKey:@"releaseInputRequested"]; XCTAssertTrue([session processDesktopSizeChange:client]);
        uint8_t packet[8], expected[8]; XCTAssertEqual(recv(pair[1],packet,8,MSG_WAITALL),8);
        CompanionVNCDesktopSelectionPacket(identifier.unsignedIntValue,expected); XCTAssertEqual(memcmp(packet,expected,8),0);
        // Before the fresh matching layout, old pixels never accept the operation.
        [session updatedX:0 y:0 width:client->width height:client->height]; [session publishFrame:client];
        XCTAssertFalse(session.connected);
        NSString *name=identifier.unsignedIntValue==5 ? @"first" : identifier.unsignedIntValue==9 ? @"second" : @"all";
        [self deliverLayout:layouts[name] session:session client:client peer:pair[1]];
        XCTAssertEqual(client->width,identifier.unsignedIntValue ? 1600 : 3200);
        XCTAssertEqual([session.desktopDisplayLayout[@"views"] count],2);
        XCTAssertFalse(session.connected);
        XCTestExpectation *fresh=[self expectationWithDescription:@"Fresh selected display pixels"];
        session.frameHandler=^(UIImage *image){ frameCount++; [fresh fulfill]; };
        [session setValue:@0 forKey:@"lastFrame"];
        [session updatedX:0 y:0 width:client->width height:client->height]; [session publishFrame:client];
        [self waitForExpectations:@[fresh] timeout:2];
        XCTAssertTrue(session.connected); XCTAssertEqualObjects(session.diagnosticCounters[@"probeOutcome"],@2);
    }
    XCTAssertEqual(frameCount,3);
    [session setValue:@NO forKey:@"running"]; [session stop]; session.frameHandler=nil; rfbClientCleanup(client); close(pair[1]);
}
- (void)testSelectedStreamRetainsGlobalCatalogueWithoutWaitingForUnsentPixels {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new];
    rfbClient *client=rfbGetClient(8,3,4); client->sock=pair[0]; client->width=8144; client->height=2134;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    NSDictionary *vectors=self.fixture[@"selectedCatalogueLayouts"];
    XCTAssertTrue([self.fixture[@"physicalSelectionDelivery"][@"validatedCurrentStreamRepeatRetainsDelivery"] boolValue]);
    NSDictionary *all=@{@"bodyHex":vectors[@"catalogueHex"]};
    [self deliverLayout:all session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
    __block NSDictionary *visibleLayout=nil;
    session.displayLayoutHandler=^(NSDictionary *layout){ visibleLayout=layout; };
    uint8_t delivery[16];
    XCTAssertTrue([session configureDesktopUpdates:client]); XCTAssertEqual(recv(pair[1],delivery,16,MSG_WAITALL),16);
    struct timeval timeout={.tv_sec=1}; setsockopt(pair[1],SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));
    for (NSNumber *identifier in @[@5,@9,@0]) {
        XCTAssertTrue([session requestDesktopDisplayID:identifier.unsignedIntValue]);
        [session setValue:@NO forKey:@"releaseInputRequested"]; XCTAssertTrue([session processDesktopSizeChange:client]);
        uint8_t packet[8]; XCTAssertEqual(recv(pair[1],packet,8,MSG_WAITALL),8);
        NSDictionary *row=identifier.intValue==5 ? vectors[@"cases"][0] : identifier.intValue==9 ? vectors[@"cases"][1] : all;
        if (identifier.intValue!=5) {
            // The real loop configures updates between old and matching reports.
            // A repeat of the proven stream must not silence the target metadata.
            [self deliverLayout:vectors[@"cases"][identifier.intValue==9 ? 0 : 1] session:session client:client peer:pair[1]];
            XCTAssertEqual(client->width,identifier.intValue==9 ? 5120 : 3024); XCTAssertFalse(session.connected);
            XCTAssertEqualObjects(session.diagnosticCounters[@"probeOutcome"],@1);
            XCTAssertTrue([session configureDesktopUpdates:client]);
            XCTAssertEqual(recv(pair[1],delivery,16,MSG_DONTWAIT),-1, @"No disable packet before the requested layout");
            XCTAssertEqualObjects(session.diagnosticCounters[@"automaticDesktopUpdates"],@YES);
        }
        BOOL wasActive=[session.diagnosticCounters[@"automaticDesktopUpdates"] boolValue];
        [self deliverLayout:row session:session client:client peer:pair[1]];
        if (wasActive) { XCTAssertEqual(recv(pair[1],delivery,16,MSG_WAITALL),16); XCTAssertEqual(delivery[4],255); }
        XCTAssertTrue([session configureDesktopUpdates:client]); XCTAssertEqual(recv(pair[1],delivery,16,MSG_WAITALL),16);
        XCTAssertEqual(delivery[0],9); XCTAssertEqual(delivery[4],0);
        int width=identifier.intValue==5 ? 5120 : identifier.intValue==9 ? 3024 : 8144;
        int height=identifier.intValue==9 ? 1964 : 2134;
        XCTAssertEqual(client->width,width); XCTAssertEqual(client->height,height);
        XCTAssertEqual([session.desktopDisplayLayout[@"views"] count],2);
        XCTAssertFalse(session.connected);
        if (client->width!=width || client->height!=height) break; // Keep a failed regression bounded.
        uint64_t expectedPixels=identifier.intValue ? (uint64_t)width*height : (uint64_t)5120*2134+(uint64_t)3024*1964;
        XCTAssertEqualObjects(session.diagnosticCounters[@"baselineExpectedPixels"],@(expectedPixels));
        XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
        XCTestExpectation *fresh=[self expectationWithDescription:@"Fresh selected stream"];
        session.frameHandler=^(UIImage *image){
            XCTAssertEqual(CGImageGetWidth(image.CGImage),width);
            if (identifier.intValue) XCTAssertEqualObjects(visibleLayout[@"backingScale"],@2);
            [fresh fulfill];
        };
        [session setValue:@0 forKey:@"lastFrame"];
        [session updatedX:0 y:0 width:width height:height]; [session publishFrame:client];
        [self waitForExpectations:@[fresh] timeout:3]; session.frameHandler=nil;
        XCTAssertTrue(session.connected); XCTAssertEqualObjects(session.diagnosticCounters[@"probeOutcome"],@2);
        // Repeated selected-stream metadata must not discard a usable baseline.
        [self deliverLayout:row session:session client:client peer:pair[1]];
        XCTAssertTrue(session.connected);
    }
    XCTAssertTrue([session requestDesktopDisplayID:0]); XCTAssertTrue(session.connected);
    XCTAssertTrue([session processDesktopSizeChange:client]);
    uint8_t noRequest[32]; XCTAssertEqual(recv(pair[1],noRequest,sizeof(noRequest),MSG_DONTWAIT),-1);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequests"],@3);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeAccepted"],@3);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeNoops"],@1);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeTimedOut"],@0);
    [session setValue:@NO forKey:@"running"]; [session stop]; session.displayLayoutHandler=nil; session.frameHandler=nil; rfbClientCleanup(client); close(pair[1]);
}
- (void)testMonitorSwitchDoesNotRearmOrRefreshTheOldCanvasBeforeMatchingLayout {
    XCTAssertEqualObjects(self.fixture[@"selectionHandoffOrder"],(@[@"release-held-input",@"retain-established-physical-delivery",@"select-display",@"request-one-pixel-metadata",@"await-matching-layout",@"retire-old-subscription-if-bounds-change",@"start-matching-updates",@"request-full-stream",@"present-fresh-baseline"]));
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new];
    rfbClient *client=rfbGetClient(8,3,4); client->sock=pair[0]; client->width=3200; client->height=1200;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    [self deliverLayout:self.fixture[@"monitorLayouts"][@"all"] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
    uint8_t bytes[64]; XCTAssertTrue([session configureDesktopUpdates:client]); XCTAssertEqual(recv(pair[1],bytes,16,MSG_WAITALL),16);
    XCTAssertTrue([session requestDesktopDisplayID:5]); [session setValue:@NO forKey:@"releaseInputRequested"];
    XCTAssertTrue([session processDesktopSizeChange:client]); XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),8);
    XCTAssertEqual(bytes[0],13); // Preserve the established metadata-delivery path.
    XCTAssertEqualObjects(session.diagnosticCounters[@"automaticDesktopUpdates"],@YES);
    XCTAssertTrue([session configureDesktopUpdates:client]);
    XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1, @"Never rearm the old combined desktop after selecting a monitor");
    XCTAssertTrue([session requestPendingDesktopLayout:client]); XCTAssertEqual(recv(pair[1],bytes,10,MSG_WAITALL),10);
    NSMutableString *hex=[NSMutableString new]; for (NSUInteger i=0;i<10;i++) [hex appendFormat:@"%02x",bytes[i]];
    XCTAssertEqualObjects(hex,self.fixture[@"layoutProbePacketHex"]);
    XCTAssertTrue([session requestPendingDesktopLayout:client]);
    XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1, @"Solicit metadata once, without polling");
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeMetadataRequests"],@1);
    XCTAssertTrue([session requestFullDesktop:client]);
    XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1, @"Never request old canvas pixels while waiting for layout");
    [self deliverLayout:self.fixture[@"monitorLayouts"][@"first"] session:session client:client peer:pair[1]];
    XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),16); // Retire the old bounds only after metadata.
    XCTAssertEqual(bytes[0],9); XCTAssertEqual(CompanionVNCBE32(bytes+4),UINT32_MAX);
    XCTAssertTrue([session configureDesktopUpdates:client]); XCTAssertEqual(recv(pair[1],bytes,16,MSG_WAITALL),16);
    XCTAssertEqual(CompanionVNCBE16(bytes+12),1600); XCTAssertEqual(CompanionVNCBE16(bytes+14),1200);
    XCTAssertTrue([session requestFullDesktop:client]); XCTAssertEqual(recv(pair[1],bytes,10,MSG_WAITALL),10);
    XCTAssertEqual(CompanionVNCBE16(bytes+6),1600); XCTAssertEqual(CompanionVNCBE16(bytes+8),1200);
    [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testPhysicalSelectionsKeepEstablishedMetadataDeliveryAcrossTwoCompleteCycles {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
    client->sock=pair[0]; client->width=3200; client->height=1200; [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    NSDictionary *layouts=self.fixture[@"monitorLayouts"];
    [self deliverLayout:layouts[@"all"] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
    uint8_t bytes[64]; XCTAssertTrue([session configureDesktopUpdates:client]); XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),16);
    for (NSNumber *identifier in @[@5,@9,@0,@5,@9,@0]) {
        int oldWidth=client->width;
        XCTAssertTrue([session requestDesktopDisplayID:identifier.unsignedIntValue]); [session setValue:@NO forKey:@"releaseInputRequested"];
        XCTAssertTrue([session processDesktopSizeChange:client]); XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),8);
        XCTAssertEqual(bytes[0],13); XCTAssertEqualObjects(session.diagnosticCounters[@"automaticDesktopUpdates"],@YES);
        XCTAssertTrue([session configureDesktopUpdates:client]); XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1);
        // The peer can send its new layout on the established automatic stream.
        // Do not restart old bounds, admit input, or present pre-layout pixels.
        [session updatedX:0 y:0 width:oldWidth height:1200]; [session publishFrame:client]; XCTAssertFalse(session.connected);
        NSString *name=identifier.intValue==5?@"first":identifier.intValue==9?@"second":@"all";
        [self deliverLayout:layouts[name] session:session client:client peer:pair[1]];
        int width=identifier.intValue?1600:3200;
        ssize_t stop=recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT); XCTAssertEqual(stop,oldWidth!=width?16:-1);
        if (stop==16) { XCTAssertEqual(bytes[0],9); XCTAssertEqual(CompanionVNCBE32(bytes+4),UINT32_MAX); }
        XCTAssertTrue([session configureDesktopUpdates:client]); XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),16);
        XCTAssertEqual(CompanionVNCBE16(bytes+12),width); XCTAssertEqual(CompanionVNCBE16(bytes+14),1200);
        XCTAssertTrue([session requestFullDesktop:client]); XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),10);
        XCTAssertEqual(CompanionVNCBE16(bytes+6),width); XCTAssertFalse(session.connected);
        XCTestExpectation *fresh=[self expectationWithDescription:@"Fresh selected-stream baseline while metadata delivery stays live"];
        session.frameHandler=^(UIImage *image){[fresh fulfill];}; [session setValue:@0 forKey:@"lastFrame"];
        [session updatedX:0 y:0 width:width height:1200]; [session publishFrame:client]; [self waitForExpectations:@[fresh] timeout:2]; session.frameHandler=nil;
        XCTAssertTrue(session.connected);
    }
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeAccepted"],@6); XCTAssertEqualObjects(session.diagnosticCounters[@"probeTimedOut"],@0);
    XCTAssertEqualObjects(session.diagnosticCounters[@"selectionDeliveryPreserved"],@6);
    [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testKeepingPhysicalMetadataDeliveryDoesNotBypassPauseOrVirtualSizeRetirement {
    for (NSString *mode in @[@"pause",@"virtual",@"inputOnly",@"invalidLayout"]) {
        BOOL virtualSize=[mode isEqualToString:@"virtual"];
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
        CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
        client->sock=pair[0]; client->width=3200; client->height=1200; [session configureClient:client]; XCTAssertTrue([session allocate:client]);
        [self deliverLayout:self.fixture[@"monitorLayouts"][@"all"] session:session client:client peer:pair[1]];
        for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
        uint8_t bytes[256]; XCTAssertTrue([session configureDesktopUpdates:client]); XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),16);
        XCTAssertTrue(virtualSize?[session requestDesktopSizePreset:2]:[session requestDesktopDisplayID:5]);
        [session setValue:@NO forKey:@"releaseInputRequested"]; XCTAssertTrue([session processDesktopSizeChange:client]);
        ssize_t count=recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT);
        if (virtualSize) { XCTAssertEqual(count,212); XCTAssertEqual(bytes[0],9); XCTAssertEqual(bytes[16],29); }
        else {
            XCTAssertEqual(count,8);
            if ([mode isEqualToString:@"pause"]) [session setValue:@YES forKey:@"paused"];
            else if ([mode isEqualToString:@"inputOnly"]) session.inputOnly=YES;
            else [session setValue:@NO forKey:@"coverageLayoutValid"];
            XCTAssertTrue([session configureDesktopUpdates:client]); XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),16);
            XCTAssertEqual(bytes[0],9); XCTAssertEqual(CompanionVNCBE32(bytes+4),UINT32_MAX);
            XCTAssertFalse(session.connected); XCTAssertFalse([session tryClickX:5 y:5 mask:1]);
        }
        XCTAssertEqualObjects(session.diagnosticCounters[@"automaticDesktopUpdates"],@NO);
        [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
    }
}
- (void)testChoosingAnAlreadyPresentedMonitorIsImmediateAndDoesNotRetireInput {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new];
    rfbClient *client=rfbGetClient(8,3,4); client->sock=pair[0]; client->width=1600; client->height=1200;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    [self deliverLayout:self.fixture[@"monitorLayouts"][@"first"] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
    XCTestExpectation *fresh=[self expectationWithDescription:@"Initially usable monitor"];
    session.frameHandler=^(UIImage *image){[fresh fulfill];};
    [session updatedX:0 y:0 width:1600 height:1200]; [session publishFrame:client]; [self waitForExpectations:@[fresh] timeout:2]; session.frameHandler=nil;
    for (NSUInteger i=0;i<3;i++) {
        XCTAssertTrue([session requestDesktopDisplayID:5]); XCTAssertTrue(session.connected);
        XCTAssertTrue([session processDesktopSizeChange:client]);
        uint8_t bytes[32]; XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1);
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequests"],@0);
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeOutcome"],@2);
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeAwaiting"],@NO);
    }
    [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testAlreadyActiveDisplayFinishesViewerSelectionImmediately {
    DesktopSizeSession *session=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:session];
    session.snapshot=@{@"probeOutcome":@2};
    NSDictionary *display=@{@"id":@5,@"title":@"Display 1",@"x":@0,@"y":@0,@"width":@1,@"height":@1};
    [viewer setValue:@[display] forKey:@"displayViews"];
    __block NSUInteger saves=0; viewer.displaySelectionHandler=^(NSNumber *identifier){ XCTAssertEqualObjects(identifier,@5); saves++; };
    XCTAssertTrue([viewer applyStreamDisplay:@5]);
    XCTAssertNil([viewer valueForKey:@"pendingStreamDisplayID"]); XCTAssertEqual(saves,1);
    [viewer stopViewer];
}
- (void)testProgressingBaselineDoesNotQueueAnotherFullImage {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
    client->sock=pair[0]; client->width=client->height=100; [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    for (NSString *key in @[@"running",@"established"]) [session setValue:@YES forKey:key];
    [session setValue:@NO forKey:@"desktopRefreshPending"];
    [session updatedX:0 y:0 width:100 height:50]; double now=NSProcessInfo.processInfo.systemUptime;
    [session setValue:@(now-1.5) forKey:@"baselineStarted"]; [session setValue:@(now-1.5) forKey:@"lastFullRefresh"];
    XCTAssertTrue([session maintainDesktopBaseline:client now:now]);
    uint8_t bytes[32]; XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1, @"The first image is making progress; do not queue another full copy");
    XCTAssertEqualObjects(session.diagnosticCounters[@"fullRefreshRetries"],@0);
    [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testSwitchBaselineDoesNotCreateRoutinePullsAndRestartsTheChainOnceReady {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    struct timeval timeout={.tv_sec=1}; setsockopt(pair[1],SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));
    CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
    client->sock=pair[0]; client->width=3200; client->height=1200; [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    [self deliverLayout:self.fixture[@"monitorLayouts"][@"all"] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
    XCTAssertTrue([session requestDesktopDisplayID:5]); [session setValue:@NO forKey:@"releaseInputRequested"];
    XCTAssertTrue([session processDesktopSizeChange:client]); uint8_t bytes[32]; XCTAssertEqual(recv(pair[1],bytes,8,MSG_WAITALL),8);
    [self deliverLayout:self.fixture[@"monitorLayouts"][@"first"] session:session client:client peer:pair[1]];
    XCTAssertTrue([session configureDesktopUpdates:client]); XCTAssertEqual(recv(pair[1],bytes,16,MSG_WAITALL),16);
    XCTAssertFalse(SupportsClient2Server(client,rfbFramebufferUpdateRequest));
    const uint8_t empty[]={0,0,0,0}; XCTAssertEqual(send(pair[1],empty,4,0),4); XCTAssertTrue(HandleRFBServerMessage(client));
    XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1);
    XCTAssertTrue([session requestFullDesktop:client]); XCTAssertEqual(recv(pair[1],bytes,10,MSG_WAITALL),10);
    XCTestExpectation *fresh=[self expectationWithDescription:@"New target ready"];
    session.frameHandler=^(UIImage *image){[fresh fulfill];}; [session updatedX:0 y:0 width:1600 height:1200]; [session publishFrame:client];
    [self waitForExpectations:@[fresh] timeout:2]; session.frameHandler=nil;
    XCTAssertTrue(session.connected); XCTAssertTrue([session configureDesktopUpdates:client]);
    XCTAssertTrue(SupportsClient2Server(client,rfbFramebufferUpdateRequest)); XCTAssertTrue([session resumeDesktopPull:client]);
    XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),10);
    XCTAssertEqual(bytes[0],3); XCTAssertEqual(bytes[1],1);
    XCTAssertTrue([session resumeDesktopPull:client]); XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1);
    [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testStallRetriesAndAbsoluteDeadlineFollowIndexedPolicy {
    for (NSDictionary *row in self.fixture[@"baselineRefreshPolicy"][@"cases"]) {
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
        CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
        client->sock=pair[0]; client->width=client->height=100; [session configureClient:client]; XCTAssertTrue([session allocate:client]);
        for (NSString *key in @[@"running",@"established"]) [session setValue:@YES forKey:key];
        double now=NSProcessInfo.processInfo.systemUptime;
        [session setValue:@(now-[row[@"elapsed"] doubleValue]) forKey:@"baselineStarted"];
        [session setValue:@(now-[row[@"lastRequestAge"] doubleValue]) forKey:@"lastFullRefresh"];
        [session setValue:@(now-[row[@"lastProgressAge"] doubleValue]) forKey:@"baselineLastProgress"];
        [session setValue:row[@"retries"] forKey:@"fullRefreshRetries"];
        // A pending flag cannot request more pixels beyond the hard deadline.
        [session setValue:row[@"expired"] forKey:@"desktopRefreshPending"];
        XCTAssertEqual([session maintainDesktopBaseline:client now:now],![row[@"expired"] boolValue],@"%@",row[@"name"]);
        uint8_t bytes[32]; ssize_t count=recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT);
        XCTAssertEqual(count,[row[@"retry"] boolValue]?10:-1,@"%@",row[@"name"]);
        if ([row[@"expired"] boolValue]) XCTAssertEqualObjects(session.diagnosticCounters[@"failureStage"],@102);
        XCTAssertFalse(session.connected);
        [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
    }
}
- (void)testDuplicatePixelsDoNotPostponeAStallRetry {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
    client->sock=pair[0]; client->width=client->height=100; [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    for (NSString *key in @[@"running",@"established"]) [session setValue:@YES forKey:key];
    [session updatedX:0 y:0 width:100 height:50]; double now=NSProcessInfo.processInfo.systemUptime;
    [session setValue:@(now-2) forKey:@"baselineStarted"]; [session setValue:@(now-2) forKey:@"lastFullRefresh"]; [session setValue:@(now-2) forKey:@"baselineLastProgress"];
    [session updatedX:0 y:0 width:100 height:50]; [session updatedX:100 y:0 width:1 height:1];
    XCTAssertEqualWithAccuracy([[session valueForKey:@"baselineLastProgress"] doubleValue],now-2,0.001);
    XCTAssertTrue([session maintainDesktopBaseline:client now:now]); uint8_t bytes[32]; XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),10);
    XCTAssertEqualObjects(session.diagnosticCounters[@"fullRefreshRetries"],@1);
    XCTAssertFalse(session.connected);
    [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testSubscriptionRefreshFlagsCoalesceOnlyWithinTheSameIncompleteBaseline {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
    client->sock=pair[0]; client->width=client->height=100; [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    for (NSString *key in @[@"running",@"established"]) [session setValue:@YES forKey:key];
    double now=NSProcessInfo.processInfo.systemUptime; uint8_t bytes[32];
    [session setValue:@YES forKey:@"desktopRefreshPending"]; XCTAssertTrue([session maintainDesktopBaseline:client now:now]);
    XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),10);
    [session setValue:@YES forKey:@"desktopRefreshPending"]; XCTAssertTrue([session maintainDesktopBaseline:client now:now+0.1]);
    XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1);
    XCTAssertEqualObjects(session.diagnosticCounters[@"coalescedFullRefreshes"],@1);
    client->width=101; XCTAssertTrue([session allocate:client]);
    XCTAssertTrue([session maintainDesktopBaseline:client now:NSProcessInfo.processInfo.systemUptime]);
    XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),10); XCTAssertEqual(CompanionVNCBE16(bytes+6),101);
    XCTAssertEqualObjects(session.diagnosticCounters[@"fullRefreshRequests"],@2);
    [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testVirtualStartupReprobesOnceAndKeepsFallbackImageThroughSameSizeAnnouncements {
    NSDictionary *layout = self.fixture[@"monitorLayouts"][@"all"];
    NSDictionary *expected = self.fixture[@"displayModeHandoffPolicy"][@"sizeOnlyStartupReplyProbe"][@"afterFallbackImage"];
    int width = [layout[@"pixelWidth"] intValue], height = [layout[@"pixelHeight"] intValue];
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    rfbClient *client = rfbGetClient(8, 3, 4);
    client->sock = pair[0]; client->width = width; client->height = height;
    CompanionVNCSession *session = [CompanionVNCSession new];
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer"]) [session setValue:@YES forKey:key];
    session.displayHandoffInputBlocked = YES;
    session.prioritizeVirtualDisplayHandoff = YES;
    XCTAssertTrue([session installDesktopReadService:client]);
    XCTAssertTrue([session configureDesktopUpdates:client]);

    // The idle peer answers the full-refresh fallback with pixels and no Apple layout.
    double now = NSProcessInfo.processInfo.systemUptime + 2;
    XCTAssertTrue([session maintainDesktopBaseline:client now:now]);
    uint8_t request[10] = {0};
    XCTAssertEqual(recv(pair[1], request, sizeof(request), MSG_DONTWAIT), 10);
    XCTAssertEqual(request[0], rfbFramebufferUpdateRequest); XCTAssertEqual(request[1], 0);
    XCTAssertEqual(CompanionVNCBE16(request + 6), width); XCTAssertEqual(CompanionVNCBE16(request + 8), height);
    XCTestExpectation *preview = [self expectationWithDescription:@"Physical fallback image presented"];
    session.frameHandler = ^(UIImage *image) { [preview fulfill]; };
    [session updatedX:0 y:0 width:width height:height]; [session publishFrame:client];
    [self waitForExpectations:@[preview] timeout:2];
    XCTAssertTrue(session.desktopFrameReady); XCTAssertFalse([session requestDesktopSizePresetForHandoff:1]);

    // The first notice must solicit metadata. The duplicate must retain the same complete image.
    for (int notice = 0; notice < 2; notice++) {
        [self queueFramebufferResizeOnPeer:pair[1] width:width height:height extendedScreenID:notice == 0 ? @5 : nil];
        XCTAssertTrue([session handleServerMessage:client]);
        XCTAssertTrue([session maintainDesktopBaseline:client now:now]);
        int probes = 0, fullRequests = 0;
        ssize_t length;
        while ((length = recv(pair[1], request, sizeof(request), MSG_DONTWAIT)) > 0) {
            XCTAssertEqual(length, 10); XCTAssertEqual(request[0], rfbFramebufferUpdateRequest);
            XCTAssertEqual(CompanionVNCBE16(request + 2), 0); XCTAssertEqual(CompanionVNCBE16(request + 4), 0);
            if (request[1] == 0 && CompanionVNCBE16(request + 6) == width && CompanionVNCBE16(request + 8) == height) {
                fullRequests++;
                continue;
            }
            XCTAssertEqual(CompanionVNCBE16(request + 6), 1); XCTAssertEqual(CompanionVNCBE16(request + 8), 1);
            if (request[1] == 0) probes++;
        }
        XCTAssertEqualObjects(@(probes), expected[notice == 0 ? @"firstSameSizeProbeCount" : @"duplicateProbeCount"]);
        XCTAssertEqualObjects(@(fullRequests), expected[@"additionalFullRefreshCount"]);
        XCTAssertTrue(session.desktopFrameReady);
        XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], @(width * height));
        XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
    }
    [self deliverLayout:layout session:session client:client peer:pair[1]];
    // A duplicate can follow the matching layout before the viewer queues its preset.
    [self queueFramebufferResizeOnPeer:pair[1] width:width height:height extendedScreenID:nil];
    XCTAssertTrue([session handleServerMessage:client]);
    XCTAssertTrue(session.desktopFrameReady);
    [session setValue:@YES forKey:@"physicalHandoffAtBoundary"]; // The outer worker has completed this update.
    XCTAssertTrue([session requestDesktopSizePresetForHandoff:1], @"Start the virtual resize without another physical image");
    [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testRoutinePullRestartWaitsThroughPauseInputOnlyAndRetirement {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
    client->sock=pair[0]; client->width=client->height=100; [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    for (NSString *key in @[@"running",@"established",@"inputReady",@"baselinePresented",@"routinePullPausedForSwitch"]) [session setValue:@YES forKey:key];
    uint8_t bytes[32];
    for (NSString *key in @[@"paused",@"inputOnly",@"stopping",@"overflow"]) {
        [session setValue:@YES forKey:key]; XCTAssertTrue([session resumeDesktopPull:client]); XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1);
        [session setValue:@NO forKey:key];
    }
    // Leaving input-only mode retires readiness until its replacement baseline.
    XCTAssertFalse(session.connected); XCTAssertTrue([session resumeDesktopPull:client]);
    XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1);
    [session setValue:@YES forKey:@"inputReady"]; [session setValue:@YES forKey:@"baselinePresented"];
    [session setValue:@NO forKey:@"modeChanged"]; // The socket owner consumed the mode transition and presented fresh pixels.
    XCTAssertTrue([session resumeDesktopPull:client]); XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),10);
    XCTAssertTrue([session resumeDesktopPull:client]); XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1);
    XCTAssertEqualObjects(session.diagnosticCounters[@"routinePullRestarts"],@1);
    [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testSwitchHistoryIsBoundedNumericAndDoesNotSurviveOwnerReplacement {
    CompanionVNCSession *session=[CompanionVNCSession new]; NSLock *lock=[session valueForKey:@"lock"];
    double now=NSProcessInfo.processInfo.systemUptime;
    for (NSUInteger i=1;i<=15;i++) {
        [session setValue:@(now-1) forKey:@"desktopResizeAdmitted"]; [session setValue:@(now-0.9) forKey:@"desktopResizeStarted"];
        [session setValue:@(i) forKey:@"desktopResizeRequests"]; [session setValue:@NO forKey:@"desktopResizeSampleRecorded"];
        [session setValue:@2 forKey:@"desktopResizeOutcome"]; [session setValue:@900 forKey:@"desktopResizeCompleteMS"];
        [lock lock]; [session recordDesktopSwitchLocked:now]; [lock unlock];
    }
    NSArray *samples=session.diagnosticCounters[@"switches"]; XCTAssertEqual(samples.count,12); XCTAssertEqualObjects(samples[0][@"sequence"],@4);
    for (NSDictionary *sample in samples) for (id value in sample.allValues) XCTAssertTrue([value isKindOfClass:NSNumber.class]);
    [session connectAddresses:@[] port:5900 username:@"synthetic" password:@"synthetic"];
    XCTAssertEqual([session.diagnosticCounters[@"switches"] count],0); [session stop];
}
- (void)testReadMetricsSeparateBufferedParserBytesFromSocketReadAhead {
    NSDictionary *row=self.fixture[@"switchTimingDiagnostics"][@"bufferedRead"];
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    rfbClient *client=rfbGetClient(8,3,4); client->sock=pair[0]; XCTAssertTrue(SetNonBlocking(client->sock));
    CompanionVNCReadMetrics metrics={0}; CompanionVNCReadService service={.metrics=&metrics};
    CompanionVNCSetReadService(client,&service);
    NSData *payload=[NSMutableData dataWithLength:[row[@"sentBytes"] unsignedIntegerValue]];
    XCTAssertEqual(write(pair[1],payload.bytes,payload.length),payload.length);
    for (NSUInteger i=0;i<[row[@"requests"] count];i++) {
        uint8_t bytes[32]; XCTAssertTrue(ReadFromRFBServer(client,(char *)bytes,[row[@"requests"][i] unsignedIntValue]));
        XCTAssertEqual(metrics.deliveredBytes,[row[@"deliveredTotals"][i] unsignedLongLongValue]);
        XCTAssertEqual(metrics.socketBytes,[row[@"socketReadTotals"][i] unsignedLongLongValue]);
    }
    XCTAssertEqual(client->buffered,0); XCTAssertEqual(metrics.waitCalls,0);
    CompanionVNCSetReadService(client,NULL); rfbClientCleanup(client); close(pair[1]);
}
- (void)testReadMetricsCountLargeAndPhasedReadsWithoutChangingBytes {
    NSDictionary *policy=self.fixture[@"switchTimingDiagnostics"], *phased=policy[@"phasedRead"];
    for (NSNumber *large in @[@NO,@YES]) {
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
        rfbClient *client=rfbGetClient(8,3,4); client->sock=pair[0]; XCTAssertTrue(SetNonBlocking(client->sock));
        CompanionVNCReadMetrics metrics={0}; CompanionVNCReadService service={.metrics=&metrics}; CompanionVNCSetReadService(client,&service);
        NSUInteger first=large.boolValue?0:[phased[@"firstBytes"] unsignedIntegerValue];
        NSUInteger length=large.boolValue?[policy[@"largeReadBytes"] unsignedIntegerValue]:first+[phased[@"lastBytes"] unsignedIntegerValue];
        NSMutableData *payload=[NSMutableData dataWithLength:length], *received=[NSMutableData dataWithLength:length];
        uint8_t *pattern=payload.mutableBytes; for(NSUInteger i=0;i<length;i++) pattern[i]=(uint8_t)(i%251);
        if(first) XCTAssertEqual(write(pair[1],payload.bytes,first),first);
        XCTestExpectation *sent=[self expectationWithDescription:@"Synthetic remaining bytes sent"]; int peer=pair[1];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
            usleep([phased[@"delayMicroseconds"] unsignedIntValue]);
            NSUInteger offset=first;
            while(offset<length) { ssize_t count=write(peer,(const uint8_t *)payload.bytes+offset,length-offset); if(count<=0) break; offset+=(NSUInteger)count; }
            XCTAssertEqual(offset,length); [sent fulfill];
        });
        XCTAssertTrue(ReadFromRFBServer(client,received.mutableBytes,(unsigned int)length));
        [self waitForExpectations:@[sent] timeout:2];
        XCTAssertEqualObjects(received,payload); XCTAssertEqual(metrics.socketBytes,length); XCTAssertEqual(metrics.deliveredBytes,length);
        XCTAssertGreaterThan(metrics.waitCalls,0); XCTAssertGreaterThan(metrics.waitMS,0);
        CompanionVNCSetReadService(client,NULL); rfbClientCleanup(client); close(pair[1]);
    }
}
- (void)testReadMetricsDisabledOrRejectedDoNotConsumeOrChangeTheStream {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    rfbClient *client=rfbGetClient(8,3,4); client->sock=pair[0]; XCTAssertTrue(SetNonBlocking(client->sock));
    CompanionVNCReadMetrics metrics={0}; CompanionVNCReadService reject={.service=RejectMetricRead,.metrics=&metrics};
    CompanionVNCSetReadService(client,&reject);
    uint8_t payload[]={1,2,3,4}, received[4]={0}; XCTAssertEqual(write(pair[1],payload,sizeof(payload)),sizeof(payload));
    XCTAssertFalse(ReadFromRFBServer(client,(char *)received,sizeof(received)));
    XCTAssertEqual(metrics.socketBytes,0); XCTAssertEqual(metrics.deliveredBytes,0); XCTAssertEqual(metrics.waitCalls,0);
    XCTAssertEqual(recv(client->sock,received,sizeof(received),MSG_PEEK|MSG_DONTWAIT),sizeof(payload));
    CompanionVNCSetReadService(client,NULL); XCTAssertTrue(ReadFromRFBServer(client,(char *)received,sizeof(received)));
    XCTAssertEqual(memcmp(received,payload,sizeof(payload)),0); XCTAssertEqual(metrics.socketBytes,0); XCTAssertEqual(metrics.deliveredBytes,0);
    rfbClientCleanup(client); close(pair[1]);
}
- (void)testSwitchMetricsCapturePhaseBytesAndNeverReuseAFailedOrReplacementOwnersSample {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
    client->sock=pair[0]; client->width=3200; client->height=1200; [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    XCTAssertTrue([session installDesktopReadService:client]);
    [self deliverLayout:self.fixture[@"monitorLayouts"][@"all"] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
    XCTAssertTrue([session requestDesktopDisplayID:5]); [session setValue:@NO forKey:@"releaseInputRequested"];
    XCTAssertTrue([session processDesktopSizeChange:client]); uint8_t bytes[32]; XCTAssertEqual(recv(pair[1],bytes,8,MSG_WAITALL),8);
    [self deliverLayout:self.fixture[@"monitorLayouts"][@"first"] session:session client:client peer:pair[1]];
    NSUInteger fresh=[self.fixture[@"switchTimingDiagnostics"][@"bufferedRead"][@"sentBytes"] unsignedIntegerValue];
    NSData *payload=[NSMutableData dataWithLength:fresh]; XCTAssertEqual(write(pair[1],payload.bytes,payload.length),payload.length);
    XCTAssertTrue(ReadFromRFBServer(client,(char *)bytes,(unsigned int)fresh));
    XCTAssertFalse(session.connected);
    XCTestExpectation *ready=[self expectationWithDescription:@"Measured fresh image becomes usable"];
    ready.expectedFulfillmentCount=2; __block NSUInteger frames=0; int peer=pair[1];
    session.frameHandler=^(UIImage *image){
        if (++frames==1) {
            // Another complete frame can be queued while the first callback is
            // presenting. The accepted switch must retain its first-frame sample.
            XCTAssertEqual(write(peer,payload.bytes,payload.length),payload.length);
            uint8_t later[32]; XCTAssertTrue(ReadFromRFBServer(client,(char *)later,(unsigned int)fresh));
            [session updatedX:0 y:0 width:1 height:1]; [session setValue:@0 forKey:@"lastFrame"]; [session publishFrame:client];
        }
        [ready fulfill];
    };
    [session updatedX:0 y:0 width:1600 height:1200]; [session publishFrame:client];
    [self waitForExpectations:@[ready] timeout:2]; session.frameHandler=nil;
    NSDictionary *sample=[session.diagnosticCounters[@"switches"] lastObject];
    XCTAssertEqualObjects(sample[@"readMeasurementsAvailable"],@YES); XCTAssertEqualObjects(sample[@"processingClockAvailable"],@YES);
    XCTAssertEqualObjects(sample[@"freshRfbBytes"],@(fresh)); XCTAssertGreaterThan([sample[@"rfbBytes"] unsignedIntegerValue],fresh);
    for (NSString *key in @[@"processingCPUMS",@"freshProcessingCPUMS",@"socketWaitMS",@"freshSocketWaitMS",@"frameCopyMS",@"presentationQueueMS",@"frameCallbackMS"]) {
        XCTAssertNotNil(sample[key]); XCTAssertTrue(isfinite([sample[key] doubleValue])); XCTAssertGreaterThanOrEqual([sample[key] doubleValue],0);
    }
    XCTAssertTrue(session.connected); XCTAssertEqualObjects(sample[@"outcome"],@2);
    XCTAssertTrue([session requestDesktopDisplayID:0]); [session setValue:@NO forKey:@"releaseInputRequested"];
    XCTAssertTrue([session processDesktopSizeChange:client]);
    [session finish:@"Synthetic incomplete switch"];
    sample=[session.diagnosticCounters[@"switches"] lastObject];
    XCTAssertEqualObjects(sample[@"readMeasurementsAvailable"],@NO); XCTAssertEqualObjects(sample[@"rfbBytes"],@0);
    XCTAssertEqualObjects(sample[@"freshRfbBytes"],@0); XCTAssertEqualObjects(sample[@"processingCPUMS"],@0);
    CompanionVNCSetReadService(client,NULL); rfbClientCleanup(client); close(pair[1]);
    [session connectAddresses:@[] port:5900 username:@"synthetic" password:@"synthetic"];
    XCTAssertEqual([session.diagnosticCounters[@"switches"] count],0); [session stop];
}
- (void)withDisplayMenuViewer:(void (^)(CompanionVNCViewer *, CompanionVNCSession *))body {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
    client->sock=pair[0]; client->width=3200; client->height=1200; [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    [self deliverLayout:self.fixture[@"monitorLayouts"][@"all"] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer",@"baselinePresented"]) [session setValue:@YES forKey:key];
    CompanionVNCViewer *viewer=[CompanionVNCViewer new]; [viewer loadViewIfNeeded]; viewer.session=session;
    viewer.view.frame=CGRectMake(0,0,440,956); [viewer setValue:@YES forKey:@"trackpadMode"]; [viewer setValue:@YES forKey:@"foreground"];
    [viewer frame:[[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(640,240)] imageWithActions:^(UIGraphicsImageRendererContext *ctx){}]];
    [(UIView *)[viewer valueForKey:@"login"] setHidden:YES]; [viewer updateConnectionChrome];
    UIWindowScene *scene=(UIWindowScene *)UIApplication.sharedApplication.connectedScenes.allObjects.firstObject;
    UIWindow *previous=scene.keyWindow, *window=[[UIWindow alloc] initWithWindowScene:scene];
    window.frame=viewer.view.frame; window.rootViewController=viewer; [window makeKeyAndVisible]; [viewer.view layoutIfNeeded];
    body(viewer,session);
    if (viewer.presentedViewController) {
        XCTestExpectation *closed=[self expectationWithDescription:@"Native display picker closes"];
        [viewer dismissViewControllerAnimated:NO completion:^{[closed fulfill];}]; [self waitForExpectations:@[closed] timeout:2];
    }
    window.hidden=YES; [previous makeKeyAndVisible]; [session setValue:@NO forKey:@"running"]; [viewer stopViewer]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testDisplayFailureNumericSummarySurvivesReconnectAndCleanExitDoesNotReplaceIt {
    CompanionVNCViewer *viewer=[CompanionVNCViewer new]; [viewer loadViewIfNeeded]; [viewer setValue:@YES forKey:@"foreground"];
    [viewer prepareConnection]; CompanionVNCSession *failed=viewer.session;
    [failed setValue:@102 forKey:@"failureStage"]; [failed setValue:@3200 forKey:@"framebufferWidth"];
    [failed setValue:@1200 forKey:@"framebufferHeight"]; [failed setValue:@3840000 forKey:@"expectedPixels"];
    [failed setValue:@1920000 forKey:@"receivedPixels"];
    __block NSDictionary *last; viewer.diagnosticHandler=^(NSDictionary *snapshot){last=snapshot;};
    failed.stateHandler(@"Desktop did not finish loading — reconnect",@{@"handshakeStage":@5,@"failureStage":@102});
    NSDictionary *retained=last[@"lastConnectionFailure"]; XCTAssertNotNil(retained);
    XCTAssertEqualObjects(retained[@"failureStage"],@102); XCTAssertEqualObjects(retained[@"baselineExpectedPixels"],@3840000);
    XCTAssertEqualObjects(retained[@"baselineReceivedPixels"],@1920000);
    [viewer prepareConnection]; [viewer reportDiagnostics:viewer.session.diagnosticCounters];
    XCTAssertEqualObjects(last[@"lastConnectionFailure"],retained);
    viewer.session.stateHandler(@"Disconnected",@{@"handshakeStage":@5,@"failureStage":@0});
    XCTAssertEqualObjects(last[@"lastConnectionFailure"],retained,@"An intentional clean exit must not erase the last failure");
    [viewer stopViewer];
}
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
- (void)testMirrorMonitorHandoffCropsOnlyTheVerifiedAggregateAndRejectsStaleChoices {
    [self withDisplayMenuViewer:^(CompanionVNCViewer *viewer, CompanionVNCSession *session) {
        viewer.displayLayout = session.desktopDisplayLayout;
        NSArray *views = viewer.displayLayout[@"views"];
        XCTAssertEqualObjects([views valueForKey:@"pointX"], (@[@0, @800]));
        id handoff = [viewer valueForKey:@"displayHandoff"];
        [handoff setValue:@{@"all":@YES} forKey:@"monitorTarget"];
        NSArray *items = [viewer displayMenuSections][0][@"items"];
        NSArray *choices = [items lastObject][@"choices"];
        XCTAssertEqualObjects([choices valueForKey:@"title"], (@[@"Main Display", @"Secondary Display", @"All Displays"]));
        NSMutableDictionary *stale = [choices[1] mutableCopy];
        stale[@"monitorOwner"] = @"retired";
        [viewer performControlAction:stale];
        XCTAssertNil([viewer valueForKey:@"selectedDisplay"]);
        [viewer performControlAction:choices[1]];
        XCTAssertEqualObjects([viewer valueForKey:@"selectedDisplay"], views[1]);
        CGRect right = [[viewer valueForKey:@"activeCrop"] CGRectValue];
        XCTAssertEqual(right.origin.x, right.size.width);
        XCTAssertGreaterThan(right.size.width, 0);
        CGPoint pointer = CGPointZero;
        XCTAssertTrue(CompanionVNCPointerPoint(right, CGPointMake(12, 16), false, &pointer));
        XCTAssertEqual(pointer.x, right.origin.x + 12);
        XCTAssertFalse(CompanionVNCPointerPoint(right, CGPointMake(-1, 16), false, &pointer));
        [viewer performControlAction:choices[2]];
        XCTAssertNil([viewer valueForKey:@"selectedDisplay"]);
        XCTAssertEqual([[viewer valueForKey:@"activeCrop"] CGRectValue].size.width, 2 * right.size.width);
        XCTAssertNil([viewer valueForKey:@"pendingStreamDisplayID"]);
        [viewer performControlAction:choices[1]];
        NSDictionary *target = [handoff valueForKey:@"monitorTarget"];
        NSMutableDictionary *third = [views[1] mutableCopy];
        third[@"id"] = @934; third[@"pointX"] = @1600;
        viewer.displayLayout = @{@"views":@[views[0],views[1],third], @"aspectRatio":@4};
        XCTAssertEqualObjects([handoff valueForKey:@"monitorTarget"], target);
        [viewer frame:[[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(960,240)] imageWithActions:^(UIGraphicsImageRendererContext *ctx){}]];
        XCTAssertEqualObjects([viewer valueForKey:@"selectedDisplay"], views[1]);
        viewer.displayLayout = @{@"views":@[views[0]], @"aspectRatio":viewer.displayLayout[@"aspectRatio"]};
        XCTAssertNil([viewer valueForKey:@"selectedDisplay"]);
        XCTAssertEqualObjects([handoff valueForKey:@"monitorTarget"], (@{@"all":@YES}));
    }];
}
#endif
- (void)testSingleMonitorStreamKeepsOtherMonitorAndAllDisplaysReachable {
    for (NSNumber *target in @[@9,@0]) {
        [self withDisplayMenuViewer:^(CompanionVNCViewer *viewer, CompanionVNCSession *session) {
            NSDictionary *catalogue=session.desktopDisplayLayout;
            NSArray *displays=catalogue[@"views"]; XCTAssertEqual(displays.count,2);
            // Selected-stream metadata contains only its local-origin monitor.
            // The authenticated session retains the complete physical catalogue.
            viewer.displayLayout=@{@"aspectRatio":@1.3333333333,@"views":@[displays.firstObject],@"virtual":@NO};
            XCTAssertEqual([[viewer valueForKey:@"displayViews"] count],1);
            XCTAssertEqual([session.desktopDisplayLayout[@"views"] count],2);
            NSArray *items=[viewer displayMenuSections][0][@"items"];
            NSUInteger index=[items indexOfObjectPassingTest:^BOOL(NSDictionary *item,NSUInteger i,BOOL *stop) { return [item[@"kind"] isEqual:@"displays"]; }];
            XCTAssertNotEqual(index,NSNotFound,@"The monitor picker must remain reachable after selecting a single stream");
            if (index!=NSNotFound) XCTAssertFalse([items[index][@"disabled"] boolValue]);
            NSArray *choices=items[index][@"choices"];
            XCTAssertEqualObjects([choices valueForKey:@"displayID"],(@[@5,@9,@0]));
            XCTAssertEqualObjects(choices[2][@"title"],@"All Displays");
            for (NSDictionary *choice in choices) XCTAssertNotNil(choice[@"image"]);
            [viewer performControlAction:choices[target.unsignedIntValue ? 1 : 2]];
            XCTAssertEqualObjects([viewer valueForKey:@"pendingStreamDisplayID"],target);
            XCTAssertEqualObjects([session valueForKey:@"desktopResizeDisplayID"],target);
        }];
    }
}
- (void)testDisplayPickerKeepsTheTouchedRowStableAcrossRepeatedServerRefreshes {
    [self withDisplayMenuViewer:^(CompanionVNCViewer *viewer,CompanionVNCSession *session){
        BOOL animations=UIView.areAnimationsEnabled; [UIView setAnimationsEnabled:NO];
        [viewer showViewMenu];
        UINavigationController *navigation=(id)viewer.presentedViewController;
        CompanionVNCMenu *menu=(id)navigation.topViewController;
        XCTestExpectation *shown=[self expectationForPredicate:[NSPredicate predicateWithBlock:^BOOL(id object,NSDictionary *bindings){
            return menu.view.window != nil && !navigation.isBeingPresented;
        }] evaluatedWithObject:menu handler:nil];
        [self waitForExpectations:@[shown] timeout:2];
        [menu.tableView layoutIfNeeded];
        NSIndexPath *path=[NSIndexPath indexPathForRow:2 inSection:0];
        [menu.tableView scrollToRowAtIndexPath:path atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
        [menu.tableView layoutIfNeeded];
        UITableViewCell *cell=[menu.tableView cellForRowAtIndexPath:path];
        UIButton *picker=cell.accessibilityElements.firstObject;
        XCTAssertTrue(picker.enabled && picker.showsMenuAsPrimaryAction);
        XCTAssertEqualObjects(picker.accessibilityLabel, @"Monitor");
        XCTAssertEqualObjects(picker.accessibilityValue, @"All Displays");
        NSArray<UIAction *> *actions=(id)picker.menu.children;
        XCTAssertEqual(actions.count,3);
        XCTAssertEqualObjects(actions.lastObject.title,@"All Displays");
        XCTAssertEqual(actions.lastObject.state,UIMenuElementStateOn);
        XCTAssertTrue([actions.firstObject.subtitle hasSuffix:@" px"]);
        for (UIAction *action in actions) XCTAssertNotNil(action.image);
        CGRect before=[picker convertRect:picker.bounds toView:viewer.view.window];
        for (NSUInteger i=0;i<20;i++) {
            viewer.displayLayout=session.desktopDisplayLayout;
            [menu.tableView layoutIfNeeded];
        }
        viewer.displayLayout=@{@"views":@[],@"aspectRatio":@1};
        XCTAssertEqual(cell,[menu.tableView cellForRowAtIndexPath:path]);
        XCTAssertTrue(CGRectEqualToRect(before,[picker convertRect:picker.bounds toView:viewer.view.window]));
        XCTAssertEqualObjects(picker.menu.children,actions);
        [picker sendAction:actions[1]];
        XCTestExpectation *switched=[self expectationForPredicate:[NSPredicate predicateWithBlock:^BOOL(id object,NSDictionary *bindings){
            return viewer.presentedViewController == nil && [[viewer valueForKey:@"pendingStreamDisplayID"] isEqual:@9];
        }] evaluatedWithObject:viewer handler:nil];
        [self waitForExpectations:@[switched] timeout:3];
        [UIView setAnimationsEnabled:animations];
    }];
}
- (void)testNativeDisplayMenuRetiresPointerAndLateCallbacksCannotBlockItsChoice {
    XCTAssertEqualObjects(self.fixture[@"displayMenuHandoff"][@"sessionStillRejectsActivePointerRequests"],@YES);
    [self withDisplayMenuViewer:^(CompanionVNCViewer *viewer,CompanionVNCSession *session){
        session.localPointerInteractionActive=YES; XCTAssertFalse([session requestDesktopDisplayID:5]);
        CompanionVNCControls *controls=[viewer valueForKey:@"controls"]; [controls open];
        XCTAssertFalse(session.localPointerInteractionActive);
        DesktopMenuPan *pan=[DesktopMenuPan new]; pan.sampleState=UIGestureRecognizerStateChanged; CGPoint point;
        XCTAssertFalse([viewer pointerForGesture:pan point:&point],@"A late pan callback must not reactivate input behind the control panel");
        XCTAssertFalse(session.localPointerInteractionActive);
        [controls close];
        pan.sampleState=UIGestureRecognizerStateBegan; XCTAssertTrue([viewer pointerForGesture:pan point:&point]);
        XCTAssertTrue(session.localPointerInteractionActive,@"A fresh desktop gesture still works after closing the panel");
        [viewer showViewMenu];
        XCTAssertFalse(session.localPointerInteractionActive,@"Presenting the native picker ends prior pointer ownership");
        XCTAssertNotNil(viewer.presentedViewController);
        pan.sampleState=UIGestureRecognizerStateChanged;
        XCTAssertFalse([viewer pointerForGesture:pan point:&point],@"Late callbacks behind a modal menu are ignored");
        CompanionVNCMenu *picker=(id)((UINavigationController *)viewer.presentedViewController).topViewController;
        session.localPointerInteractionActive=YES; // Earlier callback queued before the explicit choice.
        picker.selectionHandler(picker.sections[0][@"items"][2][@"choices"][0]);
        XCTAssertFalse(session.localPointerInteractionActive);
        XCTAssertEqualObjects([viewer valueForKey:@"pendingStreamDisplayID"],@5);
        XCTAssertTrue([[session valueForKey:@"desktopResizePending"] boolValue]);
        XCTAssertFalse(session.connected,@"The new frame must still complete before input reopens");
    }];
}
- (void)testRejectedDisplayChoiceKeepsNoticeAndNeverBypassesPausedSession {
    [self withDisplayMenuViewer:^(CompanionVNCViewer *viewer,CompanionVNCSession *session){
        [viewer showViewMenu]; [session setValue:@YES forKey:@"paused"];
        CompanionVNCMenu *picker=(id)((UINavigationController *)viewer.presentedViewController).topViewController;
        picker.selectionHandler(picker.sections[0][@"items"][2][@"choices"][0]);
        XCTAssertNil([viewer valueForKey:@"pendingStreamDisplayID"]);
        XCTAssertFalse([[session valueForKey:@"desktopResizePending"] boolValue]);
        XCTAssertGreaterThan([[viewer valueForKey:@"displayNoticeUntil"] doubleValue],NSProcessInfo.processInfo.systemUptime);
        XCTAssertEqualObjects([viewer cursorDiagnosticFlags][@"displaySelectionRejections"],@1);
        XCTAssertGreaterThan([[viewer cursorDiagnosticFlags][@"displaySelectionRejectMask"] unsignedIntegerValue],0);
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequests"],@0);
    }];
}
- (void)testMatchingDisplayKeepsProgressAfterLayoutDeadlineButHonorsBaselineDeadline {
    for (NSNumber *expire in @[@NO,@YES]) {
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
        CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
        client->sock=pair[0]; client->width=3200; client->height=1200; [session configureClient:client]; XCTAssertTrue([session allocate:client]);
        [self deliverLayout:self.fixture[@"monitorLayouts"][@"all"] session:session client:client peer:pair[1]];
        for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
        XCTAssertTrue([session requestDesktopDisplayID:5]); [session setValue:@NO forKey:@"releaseInputRequested"];
        XCTAssertTrue([session processDesktopSizeChange:client]); uint8_t bytes[32]; XCTAssertEqual(recv(pair[1],bytes,8,MSG_WAITALL),8);
        [self deliverLayout:self.fixture[@"monitorLayouts"][@"first"] session:session client:client peer:pair[1]];
        XCTAssertTrue([session requestFullDesktop:client]); XCTAssertEqual(recv(pair[1],bytes,10,MSG_WAITALL),10);
        [session setValue:@NO forKey:@"desktopRefreshPending"]; [session updatedX:0 y:0 width:1600 height:600];
        NSNumber *received=session.diagnosticCounters[@"baselineReceivedPixels"]; double now=NSProcessInfo.processInfo.systemUptime;
        [session setValue:@(now-6.5) forKey:@"desktopResizeStarted"];
        [session setValue:@(now-(expire.boolValue?8.1:2.0)) forKey:@"baselineStarted"];
        [session setValue:@(now-0.1) forKey:@"baselineLastProgress"]; [session setValue:@(now-1.5) forKey:@"lastFullRefresh"];
        XCTAssertTrue([session processDesktopSizeChange:client]);
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeTimedOut"],@0);
        XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"],received,@"The layout was accepted; do not throw away its fresh pixels at six seconds");
        XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1);
        XCTAssertFalse(session.connected);
        if (expire.boolValue) {
            XCTAssertFalse([session maintainDesktopBaseline:client now:now]); XCTAssertEqualObjects(session.diagnosticCounters[@"failureStage"],@102);
            XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1);
        } else {
            XCTAssertTrue([session maintainDesktopBaseline:client now:now]);
            XCTAssertEqual(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT),-1);
            XCTestExpectation *fresh=[self expectationWithDescription:@"Complete the same progressing baseline"];
            session.frameHandler=^(UIImage *image){[fresh fulfill];}; [session updatedX:0 y:600 width:1600 height:600]; [session publishFrame:client];
            [self waitForExpectations:@[fresh] timeout:2]; session.frameHandler=nil;
            XCTAssertTrue(session.connected); XCTAssertEqualObjects(session.diagnosticCounters[@"probeAccepted"],@1);
            XCTAssertEqualObjects(session.diagnosticCounters[@"fullRefreshRequests"],@1);
        }
        [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
    }
}
- (void)testDisplaySelectionTimeoutAndInterruptedStateDoNotPersistOrAdmitInput {
    DesktopSizeSession *fake=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:fake];
    __block NSUInteger saves=0; viewer.displaySelectionHandler=^(NSNumber *identifier){saves++;};
    [viewer setValue:@5 forKey:@"pendingStreamDisplayID"]; fake.snapshot=@{@"probeOutcome":@3};
    [viewer updateDesktopSizeState]; XCTAssertEqual(saves,0); XCTAssertNil([viewer valueForKey:@"pendingStreamDisplayID"]);
    for (NSString *key in @[@"inputInactive",@"restoreViewportPending",@"inputOnly"]) {
        [viewer setValue:@YES forKey:key]; XCTAssertFalse([viewer applyStreamDisplay:@5]); [viewer setValue:@NO forKey:key];
    }
    [viewer setValue:[NSObject new] forKey:@"textReview"]; XCTAssertFalse([viewer applyStreamDisplay:@5]); [viewer setValue:nil forKey:@"textReview"];
    XCTAssertFalse([viewer applyStreamDisplay:@(-1)]); XCTAssertFalse([viewer applyStreamDisplay:@(UINT64_MAX)]);
    [viewer stopViewer];
}
- (void)testReplacementOwnerCannotReusePreviousDisplayIDsOrPendingResize {
    CompanionVNCSession *session=[CompanionVNCSession new];
    [session setValue:@{@"views":@[@{@"id":@5}]} forKey:@"desktopCatalogue"];
    [session setValue:@3 forKey:@"desktopResizeOutcome"]; [session setValue:@2 forKey:@"desktopResizeRequests"];
    [session setValue:@YES forKey:@"desktopResizeAwaiting"];
    // No endpoints: exercise synchronous owner setup without contacting a Mac.
    [session connectAddresses:@[] port:5900 username:@"synthetic" password:@"synthetic"];
    XCTAssertEqual(session.desktopDisplayLayout.count,0);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequests"],@0);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeAwaiting"],@NO);
    XCTAssertFalse([session requestDesktopDisplayID:5]); [session stop];
}
- (void)testMirrorHandoffReusesUnrememberedLoginAndDropsOldVirtualDisplayID {
    CompanionVNCViewer *viewer=[CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    DesktopSizeSession *session=[DesktopSizeSession new]; session.usable=YES; session.available=YES; session.snapshot=self.acceptedSnapshot;
    viewer.session=session;
    id<DesktopLoginRecoveryTesting> state=[viewer valueForKey:@"credentialState"];
    [state editWithUsername:@"synthetic" password:@"transient-only" remember:NO]; [state beginLogin]; [state authenticated];
    UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8,8)];
    UIImage *image=[renderer imageWithActions:^(UIGraphicsImageRendererContext *context){ [UIColor.whiteColor setFill]; UIRectFill(CGRectMake(0,0,8,8)); }];
    [viewer setValue:image forKey:@"lastFramebuffer"]; [viewer setValue:@{@"id":@99} forKey:@"selectedDisplay"];
    [viewer setValue:[NSValue valueWithCGRect:CGRectMake(0,0,8,8)] forKey:@"activeCrop"];
    __block NSUInteger attempts=0; __block BOOL retired=NO;
    viewer.disconnectHandler=^{retired=YES;};
    viewer.connectHandler=^(NSString *user,NSString *password,BOOL remember){
        attempts++; XCTAssertTrue(retired, @"Retire the old SSH owner before opening its replacement"); XCTAssertEqualObjects(user,@"synthetic"); XCTAssertEqualObjects(password,@"transient-only"); XCTAssertFalse(remember);
        XCTAssertNil([viewer valueForKey:@"resumeDisplayID"]);
        XCTAssertTrue(CGSizeEqualToSize([[viewer valueForKey:@"resumeCropSize"] CGSizeValue],CGSizeZero));
    };
    XCTAssertTrue([viewer applyMirrorDisplay]); XCTAssertEqual(attempts,1);
    XCTAssertNotNil([state loginForResume]); viewer.connectHandler=nil; viewer.disconnectHandler=nil; [viewer stopViewer];
}
- (void)testSavedMonitorWaitsForUsablePixelsAndRequestsStreamInsteadOfOnlyCropping {
    DesktopSizeSession *session=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:session];
    NSDictionary *display=@{@"id":@5,@"title":@"Display 1",@"pixelWidth":@1600,@"pixelHeight":@1200,@"x":@0,@"y":@0,@"width":@0.5,@"height":@1};
    session.catalogue=@{@"views":@[display],@"aspectRatio":@(3200.0/1200)};
    [viewer setValue:@[display] forKey:@"displayViews"]; [viewer setValue:@(3200.0/1200) forKey:@"displayAspect"];
    [viewer setValue:[NSValue valueWithCGSize:CGSizeMake(3200,1200)] forKey:@"framebufferSize"];
    viewer.restoredDisplayID=@5; viewer.restoredDesktopSizePreset=0;
    session.available=NO; session.usable=NO; [viewer restoreSavedDisplay]; XCTAssertNil(session.requestedDisplay);
    XCTAssertEqualObjects(viewer.restoredDisplayID,@5);
    session.available=YES; session.usable=YES; [viewer restoreSavedDisplay];
    XCTAssertEqualObjects(session.requestedDisplay,@5); XCTAssertEqualObjects([viewer valueForKey:@"pendingStreamDisplayID"],@5);
    XCTAssertNil(viewer.restoredDisplayID);
    [viewer stopViewer];
}
- (void)testImmediateClosureLeavesNumericRequestOutcome {
    CompanionVNCSession *session = [CompanionVNCSession new];
    for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer"]) [session setValue:@YES forKey:key];
    XCTAssertTrue([session requestDesktopSizeWidth:832 height:440]);
    [session finish:@"Disconnected"];
    NSDictionary *counters = session.diagnosticCounters;
    XCTAssertEqualObjects(counters[@"probeOutcome"], @3);
    XCTAssertEqualObjects(counters[@"probeRequestWritten"], @NO);
    XCTAssertEqualObjects(counters[@"probeAwaiting"], @NO);
    XCTAssertEqualObjects(counters[@"sessionRunning"], @NO);
    XCTAssertEqualObjects(counters[@"sessionEstablished"], @NO);
    XCTAssertNotNil(counters[@"sampleUptime"]);
}
- (void)testMirrorHandoffBlocksEveryRemoteInputPathWithoutBlockingFreshPixels {
    CompanionVNCSession *owner=[CompanionVNCSession new];
    for (NSString *key in @[@"running",@"established",@"inputReady",@"baselinePresented"]) [owner setValue:@YES forKey:key];
    XCTAssertTrue(owner.desktopFrameReady); XCTAssertTrue(owner.composedTextReady);
    owner.displayHandoffInputBlocked=YES;
    XCTAssertTrue(owner.desktopFrameReady, @"Mode verification must still observe a fully presented baseline");
    XCTAssertFalse(owner.composedTextReady); XCTAssertFalse([owner tryClickX:1 y:1 mask:1]);
    NSArray *keys=@[@{@"key":@65,@"down":@YES}]; XCTAssertFalse([owner tryKeyEvents:keys]);
    [owner pointerX:1 y:1 mask:1]; [owner key:65 down:YES]; owner.localPointerInteractionActive=YES;
    XCTAssertFalse(owner.localPointerInteractionActive); XCTAssertEqual([[owner valueForKey:@"events"] count],0);
    [owner suspendInputForInterruption]; [owner resumeInputAfterInterruption]; [owner resumeInputAfterReview];
    XCTAssertTrue(owner.displayHandoffInputBlocked, @"Other readiness gates cannot release the display handoff");
    owner.displayHandoffInputBlocked=NO; XCTAssertTrue(owner.composedTextReady); XCTAssertTrue([owner tryClickX:1 y:1 mask:1]);
    [owner stop]; [owner setValue:@NO forKey:@"running"];
}
- (DesktopSizeViewer *)mirrorViewerWithSession:(DesktopSizeSession *)session attempt:(NSUInteger)attempt {
    DesktopSizeViewer *viewer=[self viewerWithSession:session];
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"]; [viewer setValue:@(attempt) forKeyPath:@"displayHandoff.attempts"];
    [viewer setValue:[NSMutableArray new] forKeyPath:@"displayHandoff.observedLayouts"];
    session.displayHandoffInputBlocked=YES;
    return viewer;
}
- (void)testSavedMirrorEntersFullRestartOnceThenAcceptsOnlyFreshPhysicalOwner {
    NSDictionary *policy=self.fixture[@"mirrorHandoffPolicy"];
    XCTAssertEqualObjects(policy[@"maximumFreshConnectionsPerRestart"],@2); XCTAssertEqualObjects(policy[@"retirementGraceMilliseconds"],@16000);
    DesktopSizeSession *session=[DesktopSizeSession new]; session.snapshot=self.acceptedSnapshot;
    DesktopSizeViewer *viewer=[self mirrorViewerWithSession:session attempt:1];
    session.usable=NO; [viewer updateDisplayModeRestoration]; XCTAssertFalse([[viewer valueForKeyPath:@"displayHandoff.retryScheduled"] boolValue]);
    session.usable=YES; __block NSUInteger retirements=0; viewer.disconnectHandler=^{retirements++;};
    [viewer setValue:@(CompanionVNCRecoveryPhaseProbing) forKey:@"recoveryPhase"];
    [viewer updateDisplayModeRestoration]; [viewer updateDisplayModeRestoration];
    XCTAssertFalse([[viewer valueForKey:@"checkingResume"] boolValue], @"The old resume watchdog must not exceed the handoff budget");
    XCTAssertEqual(retirements,0); XCTAssertTrue(session.displayHandoffInputBlocked);
    XCTestExpectation *turn=[self expectationWithDescription:@"deferred retry"];
    dispatch_async(dispatch_get_main_queue(), ^{ [turn fulfill]; }); [self waitForExpectations:@[turn] timeout:2];
    XCTAssertEqual(retirements,1); XCTAssertTrue(viewer.requestedResume); XCTAssertTrue([[viewer valueForKeyPath:@"displayHandoff.active"] boolValue]);
    XCTAssertTrue([[viewer valueForKeyPath:@"displayHandoff.fullRestart"] boolValue]); XCTAssertEqual(viewer.mirrorRetirementDelay,16);
    // The real coordinator creates the replacement and increments the attempt.
    [viewer prepareConnection]; XCTAssertTrue(viewer.session.displayHandoffInputBlocked);
    XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.attempts"],@2);
    DesktopSizeSession *physical=[DesktopSizeSession new]; physical.usable=YES; physical.displayHandoffInputBlocked=YES;
    physical.snapshot=self.physicalSnapshot; viewer.session=physical;
    [viewer updateDisplayModeRestoration]; XCTAssertTrue(physical.displayHandoffInputBlocked);
    [viewer finishMirrorCleanup]; [viewer updateDisplayModeRestoration];
    XCTAssertTrue(physical.displayHandoffInputBlocked, @"Layout alone must wait for the replacement viewport");
    UIGraphicsImageRendererFormat *format=[UIGraphicsImageRendererFormat defaultFormat]; format.scale=1;
    CGSize pixels=CGSizeMake([physical.snapshot[@"framebufferWidth"] doubleValue], [physical.snapshot[@"framebufferHeight"] doubleValue]);
    UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc] initWithSize:pixels format:format];
    [viewer frame:[renderer imageWithActions:^(UIGraphicsImageRendererContext *context){}]];
    [viewer updateDisplayModeRestoration]; XCTAssertFalse(physical.displayHandoffInputBlocked);
    XCTAssertFalse([[viewer valueForKeyPath:@"displayHandoff.active"] boolValue]); XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.outcome"],@2);
    XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.observedLayouts"],(@[@YES,@NO]));
    XCTAssertEqual(retirements,1); viewer.disconnectHandler=nil; [viewer stopViewer];
}
- (void)testFullMirrorRestartRejectsVirtualResultWithoutAnotherConnectionOrRemoteInput {
    DesktopSizeSession *session=[DesktopSizeSession new]; session.snapshot=self.acceptedSnapshot;
    DesktopSizeViewer *viewer=[self mirrorViewerWithSession:session attempt:1];
    [viewer setValue:@YES forKeyPath:@"displayHandoff.fullRestart"]; [viewer setValue:@1 forKeyPath:@"displayHandoff.recoveryAttempts"];
    __block NSUInteger retirements=0; viewer.disconnectHandler=^{retirements++;};
    [viewer updateDisplayModeRestoration]; [viewer updateDisplayModeRestoration];
    XCTAssertTrue(session.displayHandoffInputBlocked); XCTAssertFalse(viewer.requestedResume);
    XCTestExpectation *turn=[self expectationWithDescription:@"failed Mirror retirement"];
    dispatch_async(dispatch_get_main_queue(), ^{[turn fulfill];}); [self waitForExpectations:@[turn] timeout:2];
    XCTAssertEqual(retirements,1); XCTAssertFalse(viewer.requestedResume); XCTAssertEqual(session.requests,0);
    XCTAssertTrue(session.displayHandoffInputBlocked, @"A virtual result must not reopen remote input");
    XCTAssertFalse([[viewer valueForKeyPath:@"displayHandoff.active"] boolValue]);
    XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.outcome"],@3);
    XCTAssertTrue([[viewer valueForKey:@"loginIssueDetails"] containsString:@"still using a virtual display"]);
    viewer.disconnectHandler=nil; [viewer stopViewer];
}
- (void)testExplicitMirrorRequestsOneFullCleanupWithoutDelayForPhysicalMonitorSwitch {
    DesktopSizeSession *session=[DesktopSizeSession new]; session.snapshot=self.acceptedSnapshot;
    DesktopSizeViewer *viewer=[self viewerWithSession:session];
    XCTAssertEqual(viewer.mirrorRetirementDelay,0);
    XCTAssertTrue([viewer applyMirrorDisplay]); XCTAssertEqual(viewer.mirrorRetirementDelay,16);
    XCTAssertTrue([[viewer valueForKeyPath:@"displayHandoff.fullRestart"] boolValue]);
    ((UIView *)[viewer valueForKey:@"login"]).hidden=YES; // Connected desktop presentation.
    [viewer showMirrorCleanupRemaining:16];
    XCTAssertEqualObjects(((UILabel *)[viewer valueForKey:@"status"]).text,@"Switching display mode…");
    XCTAssertFalse(((UIView *)[viewer valueForKey:@"statusBackdrop"]).hidden);
    [viewer finishMirrorCleanup]; XCTAssertEqual(viewer.mirrorRetirementDelay,0);
    [viewer updateDisplayModeRestoration];
    XCTestExpectation *turn=[self expectationWithDescription:@"no fast reconnect"];
    viewer.requestedResume=NO; dispatch_async(dispatch_get_main_queue(),^{[turn fulfill];}); [self waitForExpectations:@[turn] timeout:2];
    XCTAssertTrue(viewer.requestedResume); XCTAssertEqual(viewer.mirrorRetirementDelay,16);
    XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.recoveryAttempts"],@1); [viewer stopViewer];
    session=[DesktopSizeSession new]; session.snapshot=@{@"layoutVirtual":@NO};
    viewer=[self viewerWithSession:session];
    XCTAssertTrue([viewer applyMirrorDisplay]); XCTAssertEqual(viewer.mirrorRetirementDelay,0); XCTAssertFalse(viewer.requestedResume);
    XCTAssertTrue([viewer applyStreamDisplay:@5]); XCTAssertEqual(viewer.mirrorRetirementDelay,0); [viewer stopViewer];
}
- (void)testQuietIntervalRemainsRequiredAcrossReplacementPreparationUntilItFinishes {
    CompanionVNCViewer *viewer=[CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseWaitingForCleanup) forKeyPath:@"displayHandoff.phase"];
    [viewer prepareConnection]; XCTAssertEqual(viewer.mirrorRetirementDelay,16); XCTAssertTrue(viewer.session.displayHandoffInputBlocked);
    [viewer prepareConnection]; XCTAssertEqual(viewer.mirrorRetirementDelay,16);
    [viewer setValue:@YES forKey:@"starting"]; [viewer showMirrorCleanupRemaining:9];
    [viewer becameInactive]; XCTAssertFalse(viewer.connectionForegroundAvailable);
    [viewer showMirrorCleanupRemaining:8]; XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.cleanupRemaining"],@9);
    [viewer foregrounded]; XCTAssertTrue(viewer.connectionForegroundAvailable);
    XCTAssertEqual(viewer.mirrorRetirementDelay,16); [viewer finishMirrorCleanup]; XCTAssertEqual(viewer.mirrorRetirementDelay,0);
    [viewer stopViewer]; XCTAssertFalse(viewer.connectionForegroundAvailable); XCTAssertEqual(viewer.mirrorRetirementDelay,0);
}
- (void)testPendingMirrorRetryCannotCrossExitOwnerReplacementOrInactivity {
    for (NSString *reason in @[@"exit",@"replacement",@"inactive",@"background"]) {
        DesktopSizeSession *session=[DesktopSizeSession new]; session.snapshot=self.acceptedSnapshot;
        DesktopSizeViewer *viewer=[self mirrorViewerWithSession:session attempt:1]; viewer.disconnectHandler=^{};
        [viewer updateDisplayModeRestoration]; XCTAssertTrue([[viewer valueForKeyPath:@"displayHandoff.retryScheduled"] boolValue]);
        if ([reason isEqualToString:@"exit"]) [viewer stopViewer];
        if ([reason isEqualToString:@"replacement"]) [viewer prepareConnection];
        if ([reason isEqualToString:@"inactive"]) [viewer setValue:@YES forKey:@"inputInactive"];
        if ([reason isEqualToString:@"background"]) [viewer setValue:@NO forKey:@"foreground"];
        XCTestExpectation *turn=[self expectationWithDescription:reason]; dispatch_async(dispatch_get_main_queue(),^{[turn fulfill];});
        [self waitForExpectations:@[turn] timeout:2]; XCTAssertFalse(viewer.requestedResume,@"%@",reason);
        viewer.disconnectHandler=nil; [viewer stopViewer];
    }
}
- (void)testInitialSavedMirrorUsesTransientLoginAndKeepsInputBlockedUntilPhysicalBaseline {
    CompanionVNCViewer *viewer=[CompanionVNCViewer new]; [viewer loadViewIfNeeded]; viewer.restoredDesktopSizePreset=0;
    ((UITextField *)[viewer valueForKey:@"username"]).text=@"synthetic";
    ((UITextField *)[viewer valueForKey:@"password"]).text=@"transient";
    __block NSUInteger connects=0; viewer.connectHandler=^(NSString *user,NSString *password,BOOL remember){
        connects++; [viewer prepareConnection]; XCTAssertTrue(viewer.session.displayHandoffInputBlocked);
        XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.attempts"],@1);
    };
    [viewer startResuming:NO]; XCTAssertEqual(connects,1);
    [viewer showConnectionFailureStage:4];
    XCTAssertFalse([[viewer valueForKeyPath:@"displayHandoff.active"] boolValue]); XCTAssertFalse([[viewer valueForKeyPath:@"displayHandoff.retryScheduled"] boolValue]);
    XCTAssertEqual(connects,1); viewer.connectHandler=nil; [viewer stopViewer];
}

- (void)testBothModeAlertsCancelWithoutChangingPreferenceOrRetiringOwner {
    for (NSNumber *target in @[@0,@2]) {
        DesktopSizeSession *session=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:session];
        BOOL fromVirtual=target.integerValue==0;
        session.snapshot=fromVirtual ? self.acceptedSnapshot : self.physicalSnapshot;
        viewer.restoredDesktopSizePreset=fromVirtual ? 2 : 0;
        __block NSUInteger retires=0,saves=0;
        viewer.disconnectHandler=^{retires++;}; viewer.desktopSizeSelectionHandler=^(NSInteger p){saves++;};
        UIAlertController *alert=[viewer displayModeConfirmationForPreset:target.integerValue]; XCTAssertNotNil(alert);
        XCTAssertEqualObjects(alert.title,fromVirtual ? @"Switch to Mirror Mac Screen?" : @"Switch to Virtual Display?");
        XCTAssertEqualObjects(alert.message,fromVirtual ? @"Your connection will restart to show your Mac’s displays." : @"Your connection will restart. Your Mac’s screen may go dark.");
        XCTAssertEqualObjects([alert.actions valueForKey:@"title"],(@[@"Cancel",@"Switch & Reconnect"]));
        XCTAssertEqual(alert.actions[0].style,UIAlertActionStyleCancel);
        [viewer cancelDisplayModeConfirmation]; XCTAssertFalse([viewer acceptCurrentDisplayModeConfirmation]);
        XCTAssertEqual(retires,0); XCTAssertEqual(saves,0); XCTAssertFalse(viewer.requestedResume);
        XCTAssertEqual(viewer.restoredDesktopSizePreset,fromVirtual?2:0); XCTAssertEqual(viewer.session,session);
        viewer.disconnectHandler=nil; [viewer stopViewer];
    }
}
- (void)testBothModeSwitchesRestartWithOneOwnerAndSaveOnlyMatchingFreshPixels {
    for (NSNumber *target in @[@0,@2]) {
        DesktopSizeSession *old=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:old];
        BOOL fromVirtual=target.integerValue==0;
        old.snapshot=fromVirtual ? self.acceptedSnapshot : self.physicalSnapshot;
        viewer.restoredDesktopSizePreset=fromVirtual ? 2 : 0;
        [viewer setValue:@{@"id":@9} forKey:@"selectedDisplay"];
        [viewer setValue:@2 forKey:@"pendingDesktopSizePreset"]; // Busy requests cannot open a confirmation.
        XCTAssertNil([viewer displayModeConfirmationForPreset:target.integerValue]); [viewer setValue:@0 forKey:@"pendingDesktopSizePreset"];
        __block NSUInteger retires=0,saves=0; __block NSInteger saved=-1;
        viewer.disconnectHandler=^{retires++;}; viewer.desktopSizeSelectionHandler=^(NSInteger p){saves++;saved=p;};
        UIAlertController *alert=[viewer displayModeConfirmationForPreset:target.integerValue]; XCTAssertNotNil(alert);
        XCTAssertTrue([viewer acceptCurrentDisplayModeConfirmation]); XCTAssertFalse([viewer acceptCurrentDisplayModeConfirmation]);
        XCTAssertEqual(retires,1); XCTAssertTrue(viewer.requestedResume); XCTAssertEqual(saves,0); XCTAssertEqual(old.requests,0);
        XCTAssertTrue(old.displayHandoffInputBlocked); XCTAssertNil([viewer valueForKey:@"selectedDisplay"]);
        XCTAssertNil(old.stateHandler); XCTAssertNil(old.frameHandler); XCTAssertNil(old.cursorHandler); XCTAssertNil(old.displayLayoutHandler);
        DesktopSizeSession *fresh=[DesktopSizeSession new]; fresh.usable=NO; fresh.available=YES; fresh.displayHandoffInputBlocked=YES;
        fresh.snapshot=target.integerValue ? self.acceptedSnapshot : self.physicalSnapshot;
        if (fromVirtual) [viewer finishMirrorCleanup];
        viewer.session=fresh; [viewer updateDisplayModeRestoration]; XCTAssertEqual(saves,0); XCTAssertTrue(fresh.displayHandoffInputBlocked);
        fresh.usable=YES; [viewer updateDisplayModeRestoration];
        XCTAssertEqual(saves,1); XCTAssertEqual(saved,target.integerValue); XCTAssertFalse(fresh.displayHandoffInputBlocked);
        XCTAssertFalse([[viewer valueForKeyPath:@"displayHandoff.active"] boolValue]);
        viewer.disconnectHandler=nil; [viewer stopViewer];
    }
}
- (void)testSupersededDisplayConfirmationCannotConsumeCurrentConfirmation {
    DesktopSizeSession *session = [DesktopSizeSession new];
    DesktopSizeViewer *viewer = [self viewerWithSession:session];
    XCTAssertNotNil([viewer displayModeConfirmationForPreset:1]);
    id previous = [viewer valueForKey:@"displayConfirmation"];
    XCTAssertNotNil([viewer displayModeConfirmationForPreset:2]);
    XCTAssertFalse([viewer acceptDisplayModeConfirmation:previous]);
    XCTAssertTrue([viewer acceptCurrentDisplayModeConfirmation]);
    XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.targetPreset"], @2);
    [viewer stopViewer];
}

- (void)testConfirmationCannotCrossReplacementInactivityExitOrFileTransferWarning {
    for (NSString *reason in @[@"replacement",@"inactive",@"exit"]) {
        DesktopSizeSession *old=[DesktopSizeSession new]; old.snapshot=self.acceptedSnapshot;
        DesktopSizeViewer *viewer=[self viewerWithSession:old]; viewer.restoredDesktopSizePreset=2;
        viewer.filesTransferActiveHandler=^{return YES;};
        UIAlertController *alert=[viewer displayModeConfirmationForPreset:0];
        XCTAssertTrue([alert.message hasSuffix:@"File transfers using this connection will stop."]);
        if ([reason isEqualToString:@"replacement"]) [viewer prepareConnection];
        else if ([reason isEqualToString:@"inactive"]) [viewer becameInactive];
        else [viewer stopViewer];
        XCTAssertFalse([viewer acceptCurrentDisplayModeConfirmation]); XCTAssertFalse(viewer.requestedResume);
        XCTAssertEqual(viewer.restoredDesktopSizePreset,2); [viewer stopViewer];
    }
    DesktopSizeSession *physical=[DesktopSizeSession new]; physical.snapshot=self.physicalSnapshot;
    DesktopSizeViewer *viewer=[self viewerWithSession:physical];
    XCTAssertNil([viewer displayModeConfirmationForPreset:0]); XCTAssertTrue([viewer applyStreamDisplay:@5]);
    XCTAssertNil([viewer valueForKey:@"displayConfirmation"]); XCTAssertFalse(viewer.requestedResume);
    XCTAssertEqualObjects(physical.requestedDisplay,@5); XCTAssertEqual(viewer.session,physical); [viewer stopViewer];
}
- (void)testVirtualModeHandoffRequestsOnceWhileAllRemoteInputRemainsBlocked {
    DesktopSizeSession *session=[DesktopSizeSession new]; session.snapshot=self.physicalSnapshot;
    DesktopSizeViewer *viewer=[self viewerWithSession:session];
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"]; [viewer setValue:@2 forKeyPath:@"displayHandoff.targetPreset"];
    session.displayHandoffInputBlocked=YES;
    [viewer updateDisplayModeRestoration]; [viewer updateDisplayModeRestoration];
    XCTAssertEqual(session.requests,1); XCTAssertEqual(session.lastPreset,2); XCTAssertTrue(session.displayHandoffInputBlocked);
    XCTAssertFalse([session tryClickX:1 y:1 mask:1]); XCTAssertFalse(session.composedTextReady);
    session.snapshot=@{@"layoutVirtual":@YES,@"layoutCount":@1,@"probeOutcome":@3};
    __block NSUInteger saves=0; viewer.desktopSizeSelectionHandler=^(NSInteger p){saves++;};
    viewer.restoredDesktopSizePreset=2; [viewer setValue:@0 forKeyPath:@"displayHandoff.previousPreset"];
    [viewer updateDisplayModeRestoration];
    XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.failedPreset"],@2);
    XCTAssertEqual(viewer.restoredDesktopSizePreset,0); XCTAssertEqual(saves,0);
    XCTAssertEqualObjects([viewer valueForKey:@"lastConnectionFailure"][@"displayModeFailureStage"],@117);
    XCTAssertNil(session.stateHandler); XCTAssertNil(session.frameHandler);
    XCTAssertTrue([[[viewer valueForKey:@"loginIssueDetails"] lowercaseString] containsString:@"virtual display"]);
    XCTAssertNotNil([(id<DesktopLoginRecoveryTesting>)[viewer valueForKey:@"credentialState"] loginForResume]);
    [viewer stopViewer];
}
- (void)testVirtualModeHandoffKeepsTheRequestedPresetForAHostRotatedFrame {
    DesktopSizeSession *session = [DesktopSizeSession new]; session.snapshot = self.physicalSnapshot;
    DesktopSizeViewer *viewer = [self viewerWithSession:session];
    NSDictionary *rotated = self.fixture[@"rotatedVirtualPresetLayout"];
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"];
    [viewer setValue:rotated[@"preset"] forKeyPath:@"displayHandoff.targetPreset"];
    session.displayHandoffInputBlocked = YES;
    __block NSInteger savedPreset = 0;
    viewer.desktopSizeSelectionHandler = ^(NSInteger preset) { savedPreset = preset; };
    [viewer updateDisplayModeRestoration];
    XCTAssertEqual(session.requests, 1);
    NSMutableDictionary *snapshot = [self.acceptedSnapshot mutableCopy];
    snapshot[@"layoutWidth"] = rotated[@"pixelWidth"]; snapshot[@"layoutHeight"] = rotated[@"pixelHeight"];
    session.snapshot = snapshot;
    [viewer updateDisplayModeRestoration];
    XCTAssertTrue(session.displayHandoffInputBlocked, @"Landscape pixels cannot verify a portrait layout");
    snapshot[@"framebufferWidth"] = rotated[@"pixelWidth"]; snapshot[@"framebufferHeight"] = rotated[@"pixelHeight"];
    session.snapshot = snapshot;
    [viewer updateDisplayModeRestoration];
    XCTAssertFalse(session.displayHandoffInputBlocked);
    XCTAssertEqual(savedPreset, [rotated[@"preset"] integerValue]);
    XCTAssertEqual(session.requests, 1);
    [viewer stopViewer];

    DesktopSizeSession *replacement = [DesktopSizeSession new]; replacement.snapshot = snapshot;
    viewer = [self viewerWithSession:replacement];
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"];
    [viewer setValue:rotated[@"preset"] forKeyPath:@"displayHandoff.targetPreset"];
    replacement.displayHandoffInputBlocked = YES; savedPreset = 0;
    viewer.desktopSizeSelectionHandler = ^(NSInteger preset) { savedPreset = preset; };
    [viewer updateDisplayModeRestoration];
    XCTAssertFalse(replacement.displayHandoffInputBlocked);
    XCTAssertEqual(savedPreset, [rotated[@"preset"] integerValue]);
    XCTAssertEqual(replacement.requests, 0, @"A replacement with the correct virtual image needs no resize");
    [viewer stopViewer];
}
- (void)testVirtualSwitchUsesItsOwnDeadlineAndReportsWhichPhaseFailed {
    for (NSNumber *written in @[@NO, @YES]) {
        DesktopSizeSession *session = [DesktopSizeSession new]; session.snapshot = self.physicalSnapshot;
        DesktopSizeViewer *viewer = [self viewerWithSession:session];
        [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"];
        [viewer setValue:@2 forKeyPath:@"displayHandoff.targetPreset"];
        session.displayHandoffInputBlocked = YES;
        [viewer updateDisplayModeRestoration];
        XCTAssertEqual(session.requests, 1);
        if (written.boolValue) {
            [viewer setValue:self.fixture[@"displayModeHandoffPolicy"][@"maximumVirtualFirstImageRecoveries"] forKeyPath:@"displayHandoff.recoveryAttempts"];
            session.snapshot = @{@"probeRequestWritten": @YES, @"probeOutcome": @1};
            NSNumber *generation = [viewer valueForKeyPath:@"displayHandoff.verificationDeadline"];
            XCTAssertNotNil(generation);
            [viewer expireDisplayModeVerification:session generation:generation.unsignedIntegerValue];
            XCTAssertTrue([[viewer valueForKeyPath:@"displayHandoff.active"] boolValue]);
        }
        session.ended = !written.boolValue;
        session.snapshot = @{@"probeRequestWritten": written, @"probeOutcome": @3, @"failureStage": written.boolValue ? @120 : @0};
        [viewer updateDisplayModeRestoration];
        XCTAssertEqualObjects([viewer valueForKey:@"lastConnectionFailure"][@"displayModeFailureStage"], written.boolValue ? @120 : @119);
        XCTAssertNotNil([(id<DesktopLoginRecoveryTesting>)[viewer valueForKey:@"credentialState"] loginForResume]);
        [viewer stopViewer];
    }
}
- (void)testVirtualWatchdogEndsWrittenSwitchWhileNativeWorkerIsUnresponsive {
    for (NSNumber *stage in @[@117, @120]) {
        DesktopSizeSession *session = [DesktopSizeSession new]; session.snapshot = self.physicalSnapshot;
        DesktopSizeViewer *viewer = [self viewerWithSession:session];
        [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"];
        [viewer setValue:@2 forKeyPath:@"displayHandoff.targetPreset"];
        session.displayHandoffInputBlocked = YES;
        [viewer updateDisplayModeRestoration];
        XCTAssertEqual(session.requests, 1);
        session.snapshot = @{@"probeRequestWritten": @YES, @"probeOutcome": @1};
        session.expiredStage = stage.integerValue;
        if (stage.integerValue == 120) [viewer setValue:@1 forKeyPath:@"displayHandoff.recoveryAttempts"];
        NSUInteger generation = [[viewer valueForKeyPath:@"displayHandoff.verificationGeneration"] unsignedIntegerValue];
        [viewer checkVirtualDisplayHandoffDeadline:session generation:generation - 1];
        XCTAssertTrue([[viewer valueForKeyPath:@"displayHandoff.active"] boolValue]);
        XCTestExpectation *retired = [self expectationWithDescription:@"Independent watchdog retires the unresponsive owner"];
        viewer.disconnectHandler = ^{ [retired fulfill]; };
        [self waitForExpectations:@[retired] timeout:2];
        XCTAssertEqualObjects([viewer valueForKeyPath:@"lastConnectionFailure.displayModeFailureStage"], stage);
        XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.failedPreset"], @2);
        viewer.disconnectHandler = nil;
        [viewer stopViewer];
    }
}
- (void)testVirtualFirstImageStallReconnectsOnceAndVerifiesTheReplacement {
    for (NSNumber *replacementReady in @[@YES, @NO]) {
        DesktopSizeSession *session = [DesktopSizeSession new]; session.snapshot = self.physicalSnapshot;
        DesktopSizeViewer *viewer = [self viewerWithSession:session];
        [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"];
        [viewer setValue:@2 forKeyPath:@"displayHandoff.targetPreset"];
        session.displayHandoffInputBlocked = YES;
        __block NSUInteger retirements = 0, saves = 0;
        viewer.disconnectHandler = ^{ retirements++; };
        viewer.desktopSizeSelectionHandler = ^(NSInteger preset) { XCTAssertEqual(preset, 2); saves++; };
        [viewer updateDisplayModeRestoration];
        XCTAssertEqual(session.requests, 1);
        session.expiredStage = 120;
        NSUInteger generation = [[viewer valueForKeyPath:@"displayHandoff.verificationGeneration"] unsignedIntegerValue];
        [viewer checkVirtualDisplayHandoffDeadline:session generation:generation];
        XCTAssertEqual(retirements, 1);
        XCTAssertTrue(viewer.requestedResume);
        XCTAssertEqual(saves, 0);
        XCTAssertNil([viewer valueForKeyPath:@"displayHandoff.failedPreset"]);
        XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.recoveryAttempts"], self.fixture[@"displayModeHandoffPolicy"][@"maximumVirtualFirstImageRecoveries"]);

        DesktopSizeSession *replacement = [DesktopSizeSession new]; replacement.usable = YES; replacement.available = YES;
        replacement.displayHandoffInputBlocked = YES;
        replacement.snapshot = replacementReady.boolValue ? self.acceptedSnapshot : self.physicalSnapshot;
        viewer.session = replacement; viewer.requestedResume = NO;
        [viewer updateDisplayModeRestoration];
        if (replacementReady.boolValue) {
            XCTAssertEqual(replacement.requests, 0);
            XCTAssertEqual(saves, 1);
            XCTAssertFalse(replacement.displayHandoffInputBlocked);
        } else {
            XCTAssertEqual(replacement.requests, 1);
            replacement.snapshot = @{@"probeRequestWritten": @YES, @"probeOutcome": @3, @"failureStage": @120};
            [viewer updateDisplayModeRestoration];
            XCTAssertEqual(retirements, 2);
            XCTAssertEqual(saves, 0);
            XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.failedPreset"], @2);
        }
        XCTAssertFalse(viewer.requestedResume);
        viewer.disconnectHandler = nil; [viewer stopViewer];
    }
}
- (void)testBorrowedFilesFinishesBeforeTheViewerClosesTheTunnelAndShowsRecovery {
    DesktopSizeSession *session = [DesktopSizeSession new]; session.snapshot = self.physicalSnapshot;
    DesktopSizeViewer *viewer = [self viewerWithSession:session];
    viewer.preferredVirtualDesktopSizePreset = CompanionVNCDesktopMatchDevice;
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"];
    [viewer setValue:@(CompanionVNCDesktopMatchDevice) forKeyPath:@"displayHandoff.targetPreset"];
    session.displayHandoffInputBlocked = YES;
    [viewer updateDisplayModeRestoration];
    XCTAssertEqual(session.requests, 1);
    session.snapshot = @{@"probeRequestWritten": @YES, @"probeOutcome": @1};
    session.expiredStage = 120;
    __block BOOL transferring = YES;
    __block NSUInteger streamRetirements = 0, disconnects = 0;
    viewer.filesTransferActiveHandler = ^BOOL { return transferring; };
    viewer.retireDesktopStreamHandler = ^{ streamRetirements++; };
    viewer.disconnectHandler = ^{ disconnects++; };

    NSUInteger generation = [[viewer valueForKeyPath:@"displayHandoff.verificationGeneration"] unsignedIntegerValue];
    [viewer checkVirtualDisplayHandoffDeadline:session generation:generation];
    [viewer finishDeferredDisplayFailureAfterFiles];
    XCTAssertEqualObjects([viewer valueForKey:@"deferredDisplayFailure"], @120);
    XCTAssertEqual(streamRetirements, 1);
    XCTAssertEqual(disconnects, 0);
    XCTAssertEqual(viewer.startCount, 0);
    transferring = NO;
    [viewer finishDeferredDisplayFailureAfterFiles];
    [viewer finishDeferredDisplayFailureAfterFiles];
    XCTAssertEqual(disconnects, 1);
    XCTAssertEqual(viewer.startCount, 0);
    XCTAssertEqualObjects([viewer valueForKeyPath:@"lastConnectionFailure.displayModeFailureStage"], @120);
    [viewer stopViewer];
}
- (void)testTrackpadMenuCanAbandonDeferredDisplayRecoveryWithActiveFiles {
    for (NSNumber *handoff in @[@NO, @YES]) {
        CompanionVNCViewer *viewer = [CompanionVNCViewer new];
        viewer.preventsAutomaticConnection = YES;
        [viewer loadViewIfNeeded];
        id<DesktopLoginRecoveryTesting> login = [viewer valueForKey:@"credentialState"];
        [login editWithUsername:@"synthetic" password:@"transient" remember:NO];
        [login beginLogin]; [login authenticated];
        DesktopSizeSession *session = [DesktopSizeSession new];
        session.ended = YES;
        viewer.session = session;
        if (handoff.boolValue) {
            [viewer setValue:@(CompanionVNCDisplayHandoffPhaseWaitingForResize) forKeyPath:@"displayHandoff.phase"];
            [viewer setValue:@4 forKeyPath:@"displayHandoff.targetPreset"];
        }
        __block NSUInteger disconnects = 0, connects = 0;
        viewer.filesTransferActiveHandler = ^BOOL { return YES; };
        viewer.disconnectHandler = ^{ disconnects++; };
        viewer.connectHandler = ^(NSString *user, NSString *password, BOOL remember) { connects++; };
        XCTAssertTrue([viewer deferDisplayFailureForFiles:120]);

        [viewer performControlAction:@{@"kind": @"inputOnly"}];
        XCTAssertNotNil([viewer valueForKey:@"displayConfirmation"]);
        [viewer cancelDisplayModeConfirmation];
        XCTAssertFalse(viewer.inputOnly);
        XCTAssertEqual(disconnects, 0);
        XCTAssertEqual(connects, 0);
        XCTAssertNotNil([viewer valueForKey:@"deferredDisplayFailure"]);

        [viewer performControlAction:@{@"kind": @"inputOnly"}];
        XCTAssertTrue([viewer acceptCurrentDisplayModeConfirmation]);
        XCTAssertTrue(viewer.inputOnly);
        XCTAssertNil([viewer valueForKey:@"deferredDisplayFailure"]);
        XCTAssertEqual(disconnects, 1);
        XCTAssertEqual(connects, 1);
        [viewer stopViewer];
    }
}
- (void)testLiveDeviceSizeFailurePreservesFilesAndRetriesTheWorkingSizeAfterSettlement {
    DesktopSizeViewer *viewer = [DesktopSizeViewer new];
    [viewer loadViewIfNeeded]; [viewer prepareConnection];
    id<DesktopLoginRecoveryTesting> login = [viewer valueForKey:@"credentialState"];
    [login editWithUsername:@"synthetic" password:@"transient" remember:NO];
    [login beginLogin]; [login authenticated];
    viewer.restoredDesktopSizePreset = CompanionVNCDesktopBalanced;
    viewer.verifiedVirtualDesktopSizePreset = CompanionVNCDesktopMoreSpace;
    CompanionVNCSession *session = viewer.session;
    session.deviceLandscapeViewportPixels = CGSizeMake(2528, 1248);
    [viewer setValue:@(CompanionVNCDesktopMatchDevice) forKey:@"pendingDesktopSizePreset"];
    [session setValue:@YES forKey:@"running"];
    [session setValue:@YES forKey:@"desktopResizeRequestWritten"];
    [session setValue:@YES forKey:@"desktopResizeVerificationFailed"];
    [session setValue:@3 forKey:@"desktopResizeOutcome"];
    __block BOOL transferring = YES;
    __block NSUInteger streamRetirements = 0, disconnects = 0;
    viewer.filesTransferActiveHandler = ^BOOL { return transferring; };
    viewer.retireDesktopStreamHandler = ^{ streamRetirements++; };
    viewer.disconnectHandler = ^{ disconnects++; };
    session.stateHandler(@"Connected", session.diagnosticCounters);
    XCTAssertEqualObjects([viewer valueForKey:@"deferredDisplayFailure"], @117);
    XCTAssertEqual(streamRetirements, 1);
    XCTAssertEqual(disconnects, 0);
    [session setValue:@NO forKey:@"running"];
    transferring = NO;
    [viewer finishDeferredDisplayFailureAfterFiles];
    XCTAssertEqual(disconnects, 1);
    XCTAssertEqual(viewer.startCount, 0);
    XCTAssertNotNil([login loginForResume]);
    XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.failedPreset"], @(CompanionVNCDesktopMoreSpace));
    XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.fallbackFromPreset"], @(CompanionVNCDesktopMatchDevice));
    [viewer connectionAction];
    XCTAssertEqual(viewer.startCount, 1);
    XCTAssertTrue(viewer.requestedResume);
    XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.targetPreset"], @(CompanionVNCDesktopMoreSpace));
    [viewer stopViewer];
}
- (void)testDesktopStreamLossAfterWrittenDeviceResizeLetsFilesFinishWithoutSizeFallback {
    for (NSString *attempt in @[@"written live resize", @"unwritten live resize", @"written mode switch"]) {
        BOOL written = ![attempt isEqualToString:@"unwritten live resize"];
        BOOL modeSwitch = [attempt isEqualToString:@"written mode switch"];
        DesktopSizeViewer *viewer = [DesktopSizeViewer new];
        [viewer loadViewIfNeeded];
        [viewer prepareConnection];
        NSInteger preset = CompanionVNCDesktopMatchDevice;
        viewer.restoredDesktopSizePreset = CompanionVNCDesktopBalanced;
        viewer.verifiedVirtualDesktopSizePreset = CompanionVNCDesktopMoreSpace;
        viewer.requestedVirtualDesktopSizePreset = preset;
        if (modeSwitch) {
            [viewer setValue:@(CompanionVNCDisplayHandoffPhaseWaitingForResize) forKeyPath:@"displayHandoff.phase"];
            [viewer setValue:@(preset) forKeyPath:@"displayHandoff.targetPreset"];
            [viewer setValue:@(CompanionVNCDesktopBalanced) forKeyPath:@"displayHandoff.previousPreset"];
            [viewer setValue:@YES forKeyPath:@"displayHandoff.fullRestart"];
        } else [viewer setValue:@(preset) forKey:@"pendingDesktopSizePreset"];
        CompanionVNCSession *session = viewer.session;
        [session setValue:@YES forKey:@"running"];
        [session setValue:@YES forKey:@"desktopResizeAwaiting"];
        [session setValue:@(written) forKey:@"desktopResizeRequestWritten"];

        __block BOOL transferring = YES;
        __block NSUInteger streamRetirements = 0, disconnects = 0, rejections = 0;
        viewer.filesTransferActiveHandler = ^BOOL { return transferring; };
        viewer.retireDesktopStreamHandler = ^{ streamRetirements++; };
        viewer.disconnectHandler = ^{ disconnects++; };
        viewer.desktopSizeRejectedHandler = ^(NSInteger rejected) { rejections++; };
        XCTestExpectation *ended = [self expectationWithDescription:attempt];
        void (^handleState)(NSString *, NSDictionary *) = session.stateHandler;
        session.stateHandler = ^(NSString *state, NSDictionary *stats) {
            handleState(state, stats);
            if ([state isEqualToString:@"Connection ended — reconnect"]) [ended fulfill];
        };
        [session finish:@"Connection ended — reconnect"];
        [self waitForExpectations:@[ended] timeout:2];
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeOutcome"], @3);
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeVerificationFailed"], @NO);
        if (written) {
            XCTAssertEqualObjects([viewer valueForKey:@"deferredDisplayFailure"], @0);
            XCTAssertEqual(streamRetirements, 1);
            XCTAssertEqual(disconnects, 0);
            XCTAssertNil([viewer valueForKey:@"recoveryController"]);
            [viewer finishDeferredDisplayFailureAfterFiles];
            XCTAssertEqual(disconnects, 0);
        } else {
            XCTAssertNil([viewer valueForKey:@"deferredDisplayFailure"]);
            XCTAssertEqual(streamRetirements, 0);
            XCTAssertEqual(disconnects, 1);
        }

        transferring = NO;
        [viewer finishDeferredDisplayFailureAfterFiles];
        [viewer finishDeferredDisplayFailureAfterFiles];
        XCTAssertEqual(disconnects, 1);
        XCTAssertNotNil([viewer valueForKey:@"recoveryController"]);
        XCTAssertEqualObjects([viewer valueForKey:@"recoveryStage"], @0);
        XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.failedPreset"], modeSwitch ? @(preset) : nil);
        XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.fallbackFromPreset"], @0);
        XCTAssertEqual(viewer.requestedVirtualDesktopSizePreset, preset);
        XCTAssertEqual(viewer.restoredDesktopSizePreset, CompanionVNCDesktopBalanced);
        XCTAssertEqual(viewer.verifiedVirtualDesktopSizePreset, CompanionVNCDesktopMoreSpace);
        XCTAssertEqual(viewer.startCount, 0);
        XCTAssertEqual(rejections, 0);
        [viewer stopViewer];
    }
}
- (void)testInterruptedQueuedVirtualSwitchReplacesOwnerOnForegroundReturn {
    XCTAssertTrue([self.fixture[@"displayModeHandoffPolicy"][@"foregroundReplacesInterruptedVirtualOwner"] boolValue]);
    for (NSNumber *backgrounded in @[@NO, @YES]) {
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
        CompanionVNCSession *session = [CompanionVNCSession new];
        rfbClient *client = rfbGetClient(8, 3, 4);
        client->sock = pair[0]; client->width = 3200; client->height = 1200;
        [session configureClient:client]; XCTAssertTrue([session allocate:client]);
        [self deliverLayout:self.fixture[@"monitorLayouts"][@"all"] session:session client:client peer:pair[1]];
        for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer", @"baselinePresented"]) [session setValue:@YES forKey:key];
        session.displayHandoffInputBlocked = YES;

        DesktopSizeViewer *viewer = [self viewerWithSession:[DesktopSizeSession new]]; viewer.session = session;
        [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"];
        [viewer setValue:@YES forKeyPath:@"displayHandoff.fullRestart"];
        [viewer setValue:@2 forKeyPath:@"displayHandoff.targetPreset"];
        __block NSUInteger saves = 0;
        viewer.desktopSizeSelectionHandler = ^(NSInteger preset) { saves++; };
        [viewer updateDisplayModeRestoration];
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeAwaiting"], @YES);
        [viewer becameInactive];
        if (backgrounded.boolValue) [viewer background];
        XCTAssertTrue(session.running);
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeInterrupted"], @YES);
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequestWritten"], @NO);
        XCTAssertFalse(viewer.requestedResume);
        [viewer foregrounded];
        XCTAssertTrue(viewer.requestedResume);
        XCTAssertNil(session.stateHandler);
        XCTAssertNil([viewer valueForKeyPath:@"displayHandoff.failedPreset"]);
        XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.targetPreset"], @2);
        XCTAssertNotNil([(id<DesktopLoginRecoveryTesting>)[viewer valueForKey:@"credentialState"] loginForResume]);
        XCTAssertEqual(saves, 0);
        [viewer stopViewer]; [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
    }
}
- (void)testBackgroundRetirementBeforeVirtualResizeResumesWithoutConnectionLoss {
    for (NSNumber *endedBeforeForeground in @[@NO, @YES]) {
        DesktopSizeViewer *viewer = [self viewerWithSession:[DesktopSizeSession new]];
        [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"];
        [viewer setValue:@YES forKeyPath:@"displayHandoff.fullRestart"];
        [viewer setValue:@2 forKeyPath:@"displayHandoff.targetPreset"];
        [viewer prepareConnection];
        CompanionVNCSession *source = viewer.session;
        [source setValue:@YES forKey:@"running"];
        [source setValue:@YES forKey:@"established"];
        void (^sourceState)(NSString *, NSDictionary *) = source.stateHandler;
        __block NSUInteger retirements = 0, saves = 0;
        viewer.disconnectHandler = ^{ retirements++; };
        viewer.desktopSizeSelectionHandler = ^(NSInteger preset) { saves++; };

        [viewer background];
        XCTAssertTrue([viewer retireDisplaySourceForBackgroundPause:source]);
        XCTAssertNil(source.stateHandler);
        XCTAssertEqual(retirements, 1);
        XCTAssertFalse(viewer.requestedResume);
        XCTAssertEqualObjects(source.diagnosticCounters[@"probeRequestWritten"], @NO);
        NSDictionary *terminal = @{@"failureStage": @0, @"handshakeStage": @5};
        if (endedBeforeForeground.boolValue) {
            [source setValue:@NO forKey:@"running"];
            sourceState(@"Connection ended — reconnect", terminal);
        }
        XCTAssertNil([viewer valueForKey:@"lastConnectionFailure"]);
        [viewer foregrounded];
        XCTAssertTrue(viewer.requestedResume, @"Foreground recovery must replace a stopped or retiring owner");
        [source setValue:@NO forKey:@"running"];
        sourceState(@"Connection ended — reconnect", terminal);
        XCTAssertNil([viewer valueForKeyPath:@"displayHandoff.failedPreset"]);
        XCTAssertNil([viewer valueForKey:@"lastConnectionFailure"]);
        XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.targetPreset"], @2);
        XCTAssertNotNil([(id<DesktopLoginRecoveryTesting>)[viewer valueForKey:@"credentialState"] loginForResume]);
        XCTAssertEqual(saves, 0);
        viewer.disconnectHandler = nil;
        [viewer stopViewer];
    }
}
- (void)testStartupTimeoutExplainsOnlyTheCurrentStandardAttempt {
    NSURL *url = [[NSBundle bundleForClass:self.class] URLForResource:@"direct-screen-sharing-v1" withExtension:@"json"];
    NSDictionary *profile = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:url] options:0 error:NULL];
    NSArray *reasons = profile[@"desktopCopySummary"][@"startupTimeoutReasons"];
    XCTAssertEqual(reasons.count, 5u);
    for (NSUInteger i = 0; i < reasons.count; i++) {
        DesktopSizeSession *session = [DesktopSizeSession new];
        DesktopSizeViewer *viewer = [self viewerWithSession:session];
        session.prioritizeVirtualDisplayHandoff = YES;
        session.snapshot = @{@"failureStage":@102, @"layoutCount":@(i != 0), @"layoutWidth":@1600, @"layoutHeight":@900,
            @"framebufferWidth":i == 1 ? @900 : @1600, @"framebufferHeight":@900, @"baselineExpectedPixels":@1440000,
            @"baselineReceivedPixels":i == 4 ? @1440000 : i == 3 ? @720000 : @0, @"raw":@"never copy this"};
        [viewer showConnectionFailureStage:102];
        NSString *summary = [viewer valueForKeyPath:@"connectionSnapshot.summary"];
        XCTAssertTrue([summary containsString:[@"Reason: " stringByAppendingString:reasons[i]]], @"%@", summary);
        XCTAssertTrue([[viewer valueForKey:@"loginIssueDetails"] containsString:reasons[i]]);
        XCTAssertFalse([summary containsString:@"never copy this"]);
        XCTAssertFalse([summary containsString:@"SSH identity verified"]);
        [viewer showConnectionFailureStage:110];
        XCTAssertFalse([[viewer valueForKeyPath:@"connectionSnapshot.summary"] containsString:reasons[i]]);
        [viewer stopViewer];
    }
}
- (void)testVirtualSourceWaitHonorsPixelProgressBeforeTheFirstLayout {
    NSDictionary *policy = self.fixture[@"displayModeHandoffPolicy"][@"virtualSourceProbe"];
    double idle = [policy[@"idleSeconds"] doubleValue], cap = [policy[@"absoluteSeconds"] doubleValue];
    XCTAssertGreaterThan(cap, idle);
    for (NSString *mode in @[@"progress", @"probeOnly", @"stalled", @"hardCap", @"mirror", @"legacy"]) {
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
        CompanionVNCSession *session = [CompanionVNCSession new];
        rfbClient *client = rfbGetClient(8, 3, 4);
        client->sock = pair[0]; client->width = 3200; client->height = 1200;
        [session configureClient:client]; XCTAssertTrue([session allocate:client]);
        for (NSString *key in @[@"running", @"established", @"inputReady"]) [session setValue:@YES forKey:key];
        [session setValue:@(![mode isEqual:@"legacy"]) forKey:@"appleGestureServer"];
        session.displayHandoffInputBlocked = YES;
        session.prioritizeVirtualDisplayHandoff = ![mode isEqual:@"mirror"];
        int width = [mode isEqual:@"probeOnly"] ? [policy[@"probePixels"] intValue] : 1600;
        [session updatedX:0 y:0 width:width height:1];
        double now = NSProcessInfo.processInfo.systemUptime;
        [session setValue:@(now - ([mode isEqual:@"hardCap"] ? cap : idle + 0.1)) forKey:@"baselineStarted"];
        [session setValue:@(now - 0.1) forKey:@"lastFullRefresh"];
        if ([mode isEqual:@"stalled"]) {
            [session setValue:@(now - idle) forKey:@"baselineLastProgress"];
            [session updatedX:0 y:0 width:width height:1]; // Duplicate pixels cannot buy time.
        }
        BOOL keepReading = [mode isEqual:@"progress"];
        XCTAssertEqual([session maintainDesktopBaseline:client now:now], keepReading, @"%@", mode);
        XCTAssertEqualObjects(session.diagnosticCounters[@"failureStage"], keepReading ? @0 : @102, @"%@", mode);
        XCTAssertFalse(session.desktopFrameReady);
        XCTAssertFalse([session requestDesktopSizePresetForHandoff:1]);
        if (keepReading) {
            [self deliverLayout:self.fixture[@"monitorLayouts"][@"all"] session:session client:client peer:pair[1]];
            XCTAssertTrue([session maintainDesktopBaseline:client now:NSProcessInfo.processInfo.systemUptime]);
            XCTAssertEqualObjects(session.diagnosticCounters[@"inputEvents"], @0);
        }
        [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
    }
}
- (void)testVirtualStartupKeepsOnePixelPullAfterFullRefreshWhenMetadataIsMissing {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    CompanionVNCSession *session = [CompanionVNCSession new];
    rfbClient *client = rfbGetClient(8, 3, 4);
    client->sock = pair[0]; client->width = 3200; client->height = 1200;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    for (NSString *key in @[@"running", @"established", @"inputReady"]) [session setValue:@YES forKey:key];
    session.displayHandoffInputBlocked = YES;
    session.prioritizeVirtualDisplayHandoff = YES;
    XCTAssertTrue([session configureDesktopUpdates:client]); // Non-Apple host.
    XCTAssertEqual(client->updateRect.w, 3200); XCTAssertEqual(client->updateRect.h, 1200);
    [session setValue:@YES forKey:@"appleGestureServer"];
    session.prioritizeVirtualDisplayHandoff = NO; // Mirror.
    XCTAssertTrue([session configureDesktopUpdates:client]);
    XCTAssertEqual(client->updateRect.w, 3200); XCTAssertEqual(client->updateRect.h, 1200);
    session.prioritizeVirtualDisplayHandoff = YES;
    XCTAssertTrue([session configureDesktopUpdates:client]);
    NSArray *probe = self.fixture[@"displayModeHandoffPolicy"][@"appleVirtualStartupProbePixels"];
    XCTAssertEqual(client->updateRect.w, [probe[0] intValue]); XCTAssertEqual(client->updateRect.h, [probe[1] intValue]);
    double now = NSProcessInfo.processInfo.systemUptime;
    for (NSString *key in @[@"baselineStarted", @"lastFullRefresh", @"baselineLastProgress"]) [session setValue:@(now - 2) forKey:key];
    XCTAssertTrue([session maintainDesktopBaseline:client now:now]);
    XCTAssertTrue([session configureDesktopUpdates:client]);
    XCTAssertTrue(SendIncrementalFramebufferUpdateRequest(client));
    NSArray *requests = self.fixture[@"displayModeHandoffPolicy"][@"appleVirtualStartupFallbackRequests"];
    XCTAssertEqual(requests.count, 2u);
    for (NSDictionary *request in requests) {
        uint8_t bytes[10] = {0};
        XCTAssertEqual(recv(pair[1], bytes, sizeof(bytes), MSG_DONTWAIT), 10);
        XCTAssertEqual(bytes[0], rfbFramebufferUpdateRequest);
        XCTAssertEqual(bytes[1], [request[@"incremental"] boolValue]);
        XCTAssertEqual(CompanionVNCBE16(bytes + 6), [request[@"width"] intValue]);
        XCTAssertEqual(CompanionVNCBE16(bytes + 8), [request[@"height"] intValue]);
    }
    XCTAssertFalse([session requestDesktopSizePresetForHandoff:1]);
    [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testVirtualStartupRequestsResizeFromPhysicalMetadataBeforeAnyOldPixels {
    [self checkVirtualStartupFromNativeLayout:self.fixture[@"monitorLayouts"][@"widePhysicalDesktop"]];
}
- (void)testHeadlessVirtualStartupRequestsItsOwnDisplayBeforeOldPixels {
    for (NSDictionary *layout in self.headlessLayouts) [self checkVirtualStartupFromNativeLayout:layout];
}
- (void)testHeadlessMirrorAndTrackpadUseTheNativeDesktop {
    for (NSDictionary *layout in self.headlessLayouts) [self checkHeadlessMirrorAndTrackpad:layout];
}
- (void)checkHeadlessMirrorAndTrackpad:(NSDictionary *)source {
    for (NSNumber *inputOnly in @[@NO, @YES]) {
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
        CompanionVNCSession *session = [CompanionVNCSession new];
        session.inputOnly = inputOnly.boolValue;
        rfbClient *client = rfbGetClient(8, 3, 4);
        client->sock = pair[0];
        client->width = [source[@"pixelWidth"] intValue];
        client->height = [source[@"pixelHeight"] intValue];
        [session configureClient:client]; XCTAssertTrue([session allocate:client]);
        for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer"])
            [session setValue:@YES forKey:key];
        [self deliverLayout:source session:session client:client peer:pair[1]];
        XCTAssertEqualObjects(session.diagnosticCounters[@"layoutVirtual"], @NO);
        XCTAssertEqualObjects(session.diagnosticCounters[@"layoutCount"], @1);
        XCTAssertFalse(session.desktopFrameReady);
        if (inputOnly.boolValue) {
            XCTAssertEqual(client->frameBuffer, NULL);
            XCTAssertFalse([session requestDesktopSizePreset:2]);
        } else {
            XCTestExpectation *fresh = [self expectationWithDescription:@"Fresh native desktop"];
            session.frameHandler = ^(UIImage *image) {
                XCTAssertEqual(CGImageGetWidth(image.CGImage), 1920);
                XCTAssertEqual(CGImageGetHeight(image.CGImage), 1080);
                [fresh fulfill];
            };
            [session updatedX:0 y:0 width:client->width height:client->height];
            [session publishFrame:client];
            [self waitForExpectations:@[fresh] timeout:2];
            XCTAssertTrue(session.desktopFrameReady);
        }
        XCTAssertTrue(session.connected);
        XCTAssertTrue([session tryClickX:1919 y:1079 mask:1]);
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequestWritten"], @NO);
        session.frameHandler = nil;
        [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
    }
}
- (void)checkVirtualStartupFromNativeLayout:(NSDictionary *)source {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    struct timeval timeout = {.tv_sec = 2};
    setsockopt(pair[1], SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    DesktopSizeViewer *viewer = [DesktopSizeViewer new]; [viewer loadViewIfNeeded];
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"];
    [viewer setValue:@2 forKeyPath:@"displayHandoff.targetPreset"];
    [viewer prepareConnection];
    [viewer setValue:@YES forKey:@"restoreViewportPending"];
    CompanionVNCSession *session = viewer.session;
    XCTAssertEqualObjects(self.fixture[@"displayModeHandoffPolicy"][@"virtualRequestBeforePhysicalPixels"], @YES);
    rfbClient *client = rfbGetClient(8, 3, 4);
    client->sock = pair[0]; client->width = [source[@"pixelWidth"] intValue]; client->height = [source[@"pixelHeight"] intValue];
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer"]) [session setValue:@YES forKey:key];
    XCTAssertFalse([session requestDesktopSizePresetForHandoff:2], @"A connected socket alone cannot authorize resizing");
    [self deliverLayout:source session:session client:client peer:pair[1]];
    XCTAssertFalse(session.desktopFrameReady);
    XCTAssertFalse([session tryClickX:1 y:1 mask:1]);

    // Leave the first physical pixel message incomplete for the entire test.
    uint8_t oldUpdate = rfbFramebufferUpdate;
    XCTAssertEqual(write(pair[1], &oldUpdate, 1), 1);
    XCTestExpectation *sent = [self expectationWithDescription:@"Resize issued before the first physical image"];
    XCTestExpectation *finished = [self expectationWithDescription:@"Socket owner retired"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [session processConnectedClient:client];
        [finished fulfill];
    });
    int peer = pair[1];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        uint8_t packet[196] = {0};
        for (NSUInteger i = 0; i < 8; i++) {
            if (recv(peer, packet, 1, MSG_WAITALL) != 1) break;
            size_t size = packet[0] == 9 ? 16 : packet[0] == 3 ? 10 : packet[0] == 29 ? 196 : 0;
            if (!size || recv(peer, packet + 1, size - 1, MSG_WAITALL) != size - 1) break;
            XCTAssertNotEqual(packet[0], 9, @"Do not start automatic delivery of the obsolete physical desktop");
            if (packet[0] == 29) {
                uint8_t expected[196];
                XCTAssertTrue(CompanionVNCDesktopDisplayPacket((CompanionVNCDesktopSize){1280,800}, expected, sizeof(expected)));
                XCTAssertEqual(memcmp(packet, expected, sizeof(packet)), 0);
                [sent fulfill];
                break;
            }
        }
        shutdown(peer, SHUT_WR); // Release a partial reader, even on regression.
    });
    [self waitForExpectations:@[sent, finished] timeout:4];
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequestWritten"], @YES);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeAccepted"], @0);
    XCTAssertEqualObjects(session.diagnosticCounters[@"presentedFrames"], @0);
    [viewer stopViewer];
    close(peer);
}
- (void)testVirtualFirstImageDeadlineDuringAnIncompletePixelRead {
    for (NSString *condition in @[@"newPixels", @"duplicatePixels", @"hardCap"]) {
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
        CompanionVNCSession *session = [CompanionVNCSession new];
        rfbClient *client = rfbGetClient(8, 3, 4);
        client->sock = pair[0]; client->width = 1600; client->height = 1600;
        [session configureClient:client]; XCTAssertTrue([session allocate:client]);
        [self deliverLayout:self.fixture[@"layoutCases"][0] session:session client:client peer:pair[1]];
        for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer"]) [session setValue:@YES forKey:key];
        XCTAssertTrue([session requestDesktopSizeWidth:440 height:956]);
        [session setValue:@NO forKey:@"releaseInputRequested"];
        XCTAssertTrue([session processDesktopSizeChange:client]);
        uint8_t resize[196];
        XCTAssertEqual(recv(pair[1], resize, sizeof(resize), MSG_WAITALL), sizeof(resize));
        [self deliverLayout:self.fixture[@"layoutCases"][3] session:session client:client peer:pair[1]];
        XCTAssertTrue([session installDesktopReadService:client]);
        client->readTimeout = 1; // The switch budget must supersede the ordinary read retry count.
        if ([condition isEqualToString:@"duplicatePixels"]) [session updatedX:0 y:0 width:64 height:1];

        // A raw rectangle with a partial row; the decoder cannot report any
        // new pixel coverage until the remainder of this same read arrives.
        uint8_t prefix[17] = {rfbFramebufferUpdate, 0, 0, 1, 0, 0, 0, 0, 0, 64, 0, 1, 0, 0, 0, rfbEncodingRaw, 0};
        XCTAssertEqual(write(pair[1], prefix, sizeof(prefix)), sizeof(prefix));
        double now = NSProcessInfo.processInfo.systemUptime;
        [session setValue:@(now - ([condition isEqualToString:@"hardCap"] ? 29.2 : 12)) forKey:@"virtualImageStarted"];
        [session setValue:@(now - 7.2) forKey:@"virtualImageLastProgress"];
        int peer = pair[1];
        dispatch_group_t writer = dispatch_group_create();
        dispatch_group_enter(writer);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1400 * NSEC_PER_MSEC), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            uint8_t remainder[255] = {0};
            XCTAssertEqual(write(peer, remainder, sizeof(remainder)), sizeof(remainder));
            dispatch_group_leave(writer);
        });
        BOOL continues = [condition isEqualToString:@"newPixels"];
        XCTAssertEqual([session handleServerMessage:client], continues, @"%@", condition);
        XCTAssertEqualObjects(session.diagnosticCounters[@"failureStage"], continues ? @0 : @102, @"%@", condition);
        XCTAssertFalse(session.desktopFrameReady);
        XCTAssertEqual(dispatch_group_wait(writer, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)), 0);
        [session finish:@"Disconnected"]; rfbClientCleanup(client); close(peer);
    }
}
- (void)testVirtualHandoffLayoutDeadlineAppliesDuringAPartialMessage {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    CompanionVNCSession *session = [CompanionVNCSession new];
    rfbClient *client = rfbGetClient(8, 3, 4);
    client->sock = pair[0]; client->width = 3200; client->height = 1200;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    [self deliverLayout:self.fixture[@"monitorLayouts"][@"all"] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer", @"baselinePresented"]) [session setValue:@YES forKey:key];
    session.displayHandoffInputBlocked = YES;
    XCTAssertTrue([session requestDesktopSizePresetForHandoff:2]);
    [session setValue:@NO forKey:@"releaseInputRequested"];
    XCTAssertTrue([session processDesktopSizeChange:client]);
    double written = [[session valueForKey:@"desktopResizeStarted"] doubleValue];
    XCTAssertEqual([session expiredVirtualDisplayHandoffStageAtTime:written + 19.9], 0);
    XCTAssertEqual([session expiredVirtualDisplayHandoffStageAtTime:written + 20], 117);
    // An interim virtual layout at another size cannot start the first-image clock.
    [self deliverLayout:self.fixture[@"layoutCases"][3] session:session client:client peer:pair[1]];
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeLayoutSeen"], @YES);
    double now = NSProcessInfo.processInfo.systemUptime;
    [session setValue:@(now - 9) forKey:@"baselineStarted"];
    XCTAssertTrue([session maintainDesktopBaseline:client now:now]);
    XCTAssertTrue([session installDesktopReadService:client]);
    [session setValue:@(NSProcessInfo.processInfo.systemUptime - 19.5) forKey:@"desktopResizeStarted"];
    uint8_t incomplete = rfbFramebufferUpdate;
    XCTAssertEqual(write(pair[1], &incomplete, 1), 1);
    XCTAssertFalse([session handleServerMessage:client]);
    XCTAssertEqualObjects(session.diagnosticCounters[@"failureStage"], @117);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeTimedOut"], @1);
    [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testLiveDeviceLayoutDeadlineAppliesDuringAPartialMessage {
    NSDictionary *policy = self.fixture[@"deviceSizeLayoutProbe"];
    XCTAssertTrue([policy[@"partialReadUsesLayoutDeadline"] boolValue]);
    double deadline = [self.fixture[@"displayModeHandoffPolicy"][@"virtualLayoutDeadlineSeconds"] doubleValue];
    for (NSNumber *reachesDeadline in @[@NO, @YES]) {
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
        CompanionVNCSession *session = [CompanionVNCSession new];
        rfbClient *client = rfbGetClient(8, 3, 4);
        client->sock = pair[0]; client->width = 1600; client->height = 1200;
        [session configureClient:client]; XCTAssertTrue([session allocate:client]);
        [self deliverLayout:self.fixture[@"layoutCases"][2] session:session client:client peer:pair[1]];
        for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer"])
            [session setValue:@YES forKey:key];
        session.devicePortraitViewportPixels = CGSizeMake(1320, 2376);
        XCTAssertTrue([session requestDesktopSizePreset:CompanionVNCDesktopPortrait]);
        [session setValue:@NO forKey:@"releaseInputRequested"];
        XCTAssertTrue([session processDesktopSizeChange:client]);
        XCTAssertTrue([session installDesktopReadService:client]);
        client->readTimeout = 1; // Compress the ordinary socket deadline.
        if (reachesDeadline.boolValue)
            [session setValue:@(NSProcessInfo.processInfo.systemUptime - deadline + 0.2) forKey:@"desktopResizeStarted"];
        uint8_t type = rfbFramebufferUpdate;
        XCTAssertEqual(write(pair[1], &type, 1), 1);
        dispatch_group_t writer = dispatch_group_create();
        int peer = pair[1];
        if (!reachesDeadline.boolValue) {
            dispatch_group_enter(writer);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC),
                dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                uint8_t remainder[3] = {0};
                XCTAssertEqual(write(peer, remainder, sizeof(remainder)), sizeof(remainder));
                dispatch_group_leave(writer);
            });
        }
        XCTAssertEqual([session handleServerMessage:client], !reachesDeadline.boolValue);
        XCTAssertEqualObjects(session.diagnosticCounters[@"failureStage"], reachesDeadline.boolValue ? @117 : @0);
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeVerificationFailed"], reachesDeadline);
        XCTAssertEqual(dispatch_group_wait(writer, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)), 0);
        [session finish:@"Disconnected"];
        rfbClientCleanup(client); close(peer);
    }
}
- (void)testLiveDeviceResizeWatchdogBoundsVerificationAndRecoveryWrites {
    NSDictionary *portrait = self.fixture[@"rotatedVirtualPresetLayout"];
    for (NSString *phase in @[@"layout", @"image", @"interruption", @"baseline", @"prewrite", @"prewriteInterruption"]) {
        BOOL waitingForImage = [phase isEqualToString:@"image"];
        BOOL prewrite = [phase hasPrefix:@"prewrite"];
        BOOL interrupted = [phase isEqualToString:@"interruption"] || [phase isEqualToString:@"prewriteInterruption"];
        BOOL baseline = [phase isEqualToString:@"baseline"];
        int pair[2];
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
        int yes = 1;
        XCTAssertEqual(setsockopt(pair[0], SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes)), 0);
        CompanionVNCSession *session = [CompanionVNCSession new];
        rfbClient *client = rfbGetClient(8, 3, 4);
        client->sock = pair[0]; client->width = 1600; client->height = 1200;
        [session configureClient:client]; XCTAssertTrue([session allocate:client]);
        [self deliverLayout:self.fixture[@"layoutCases"][2] session:session client:client peer:pair[1]];
        for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer", @"baselinePresented"])
            [session setValue:@YES forKey:key];
        session.devicePortraitViewportPixels = CGSizeMake([portrait[@"pixelWidth"] doubleValue], [portrait[@"pixelHeight"] doubleValue]);
        XCTAssertTrue([session requestDesktopSizePreset:CompanionVNCDesktopPortrait]);
        [session setValue:@NO forKey:@"releaseInputRequested"];
        if (!prewrite) XCTAssertTrue([session processDesktopSizeChange:client]);
        XCTAssertTrue([session installDesktopReadService:client]);
        XCTAssertTrue([session registerSocket:client->sock]);
        if (waitingForImage) {
            [self deliverLayout:portrait session:session client:client peer:pair[1]];
            XCTAssertGreaterThan([[session valueForKey:@"virtualImageStarted"] doubleValue], 0);
        }

        // Stall the next write without a remote host. Cross the normal phase
        // deadline with the socket worker unable to run its read-side checks.
        uint8_t bytes[4096] = {0};
        while (send(pair[0], bytes, sizeof(bytes), MSG_DONTWAIT) > 0) {}
        while (send(pair[0], bytes, 1, MSG_DONTWAIT) > 0) {}
        XCTAssertEqual(errno, EWOULDBLOCK);
        double now = NSProcessInfo.processInfo.systemUptime;
        if (prewrite) {
            [session setValue:@(now - 19.4) forKey:@"desktopResizeAdmitted"];
        } else if (baseline) {
            [session setValue:@(now - 20.1) forKey:@"desktopResizeStarted"];
            XCTAssertTrue([session processDesktopSizeChange:client]);
            XCTAssertEqualObjects(session.diagnosticCounters[@"probeAwaiting"], @NO);
            [session setValue:@(now - 7.4) forKey:@"liveDeviceResizeRecoveryStarted"];
        } else if (waitingForImage)
            [session setValue:@(now - 7.4) forKey:@"virtualImageLastProgress"];
        else [session setValue:@(now - 19.4) forKey:@"desktopResizeStarted"];

        dispatch_group_t writer = dispatch_group_create();
        dispatch_group_async(writer, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            BOOL written = prewrite ? [session processDesktopSizeChange:client]
                : waitingForImage || baseline ? [session requestFullDesktop:client] : [session requestPendingDesktopLayout:client];
            XCTAssertFalse(written);
        });
        XCTAssertNotEqual(dispatch_group_wait(writer, dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC)), 0L);
        if (interrupted) {
            [session suspendInputForInterruption];
            XCTAssertNotEqual(dispatch_group_wait(writer, dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC)), 0L);
            XCTAssertEqualObjects(session.diagnosticCounters[@"failureStage"], @0);
            [session resumeInputAfterInterruption];
            [session setValue:@(NSProcessInfo.processInfo.systemUptime - 7.4) forKey:@"liveDeviceResizeRecoveryStarted"];
        }
        long completed = dispatch_group_wait(writer, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC));
        XCTAssertEqual(completed, 0L);
        NSNumber *expectedStage = waitingForImage || interrupted || baseline ? @102 : prewrite ? @0 : @117;
        XCTAssertEqualObjects(session.diagnosticCounters[@"failureStage"], expectedStage);
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequestWritten"], @(!prewrite));
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeVerificationFailed"], @(!interrupted && !prewrite));
        close(pair[1]);
        if (completed != 0 && dispatch_group_wait(writer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) != 0) return;
        [session finish:@"Disconnected"]; rfbClientCleanup(client);
    }
}
- (void)testInterruptedLiveDeviceResizeCannotExpireInTheReadService {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    CompanionVNCSession *session = [CompanionVNCSession new];
    rfbClient *client = rfbGetClient(8, 3, 4);
    client->sock = pair[0]; client->width = 1600; client->height = 1200;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    [self deliverLayout:self.fixture[@"layoutCases"][2] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer"])
        [session setValue:@YES forKey:key];
    session.deviceLandscapeViewportPixels = CGSizeMake(2528, 1248);
    XCTAssertTrue([session requestDesktopSizePreset:CompanionVNCDesktopMatchDevice]);
    [session setValue:@NO forKey:@"releaseInputRequested"];
    XCTAssertTrue([session processDesktopSizeChange:client]);
    [session suspendInputForInterruption];
    [session setValue:@(NSProcessInfo.processInfo.systemUptime - 21) forKey:@"desktopResizeStarted"];
    XCTAssertTrue([session servicePendingInput:client]);
    [session setValue:@NO forKey:@"releaseInputRequested"];
    XCTAssertTrue([session processDesktopSizeChange:client]);
    double oldBaseline = NSProcessInfo.processInfo.systemUptime - 10;
    [session setValue:@(oldBaseline) forKey:@"baselineStarted"];
    [session setValue:@(oldBaseline) forKey:@"liveDeviceResizeRecoveryStarted"];
    XCTAssertTrue([session maintainDesktopBaseline:client now:NSProcessInfo.processInfo.systemUptime]);
    [session resumeInputAfterInterruption];
    XCTAssertTrue([session servicePendingInput:client]);
    XCTAssertTrue([session maintainDesktopBaseline:client now:NSProcessInfo.processInfo.systemUptime]);
    XCTAssertEqualObjects(session.diagnosticCounters[@"failureStage"], @0);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeAwaiting"], @NO);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeVerificationFailed"], @NO);
    [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testInterruptedLiveResizeDoesNotWriteAfterPreparingTheSocket {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    InterruptingResizeSession *session = [InterruptingResizeSession new];
    rfbClient *client = rfbGetClient(8, 3, 4);
    client->sock = pair[0]; client->width = 1600; client->height = 1200;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    [self deliverLayout:self.fixture[@"layoutCases"][2] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer"])
        [session setValue:@YES forKey:key];
    session.deviceLandscapeViewportPixels = CGSizeMake(2528, 1248);
    XCTAssertTrue([session requestDesktopSizePreset:CompanionVNCDesktopMatchDevice]);
    [session setValue:@NO forKey:@"releaseInputRequested"];
    XCTAssertTrue([session processDesktopSizeChange:client]);
    uint8_t bytes[CompanionVNCDesktopPacketBytes];
    XCTAssertEqual(recv(pair[1], bytes, sizeof(bytes), MSG_DONTWAIT), -1);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequestWritten"], @NO);
    XCTAssertTrue([session requestPendingDesktopLayout:client]);
    XCTAssertEqual(recv(pair[1], bytes, sizeof(bytes), MSG_DONTWAIT), -1);
    [session resumeInputAfterInterruption];
    [session setValue:@NO forKey:@"releaseInputRequested"];
    XCTAssertTrue([session processDesktopSizeChange:client]);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeAwaiting"], @NO);
    [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testRotatedVirtualLayoutStartsImageBudgetAndRequiresFreshPortraitPixels {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    CompanionVNCSession *session = [CompanionVNCSession new];
    rfbClient *client = rfbGetClient(8, 3, 4);
    client->sock = pair[0]; client->width = 1600; client->height = 1600;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    [self deliverLayout:self.fixture[@"layoutCases"][0] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer", @"baselinePresented"]) [session setValue:@YES forKey:key];
    NSDictionary *rotated = self.fixture[@"rotatedVirtualPresetLayout"];
    session.displayHandoffInputBlocked = YES;
    XCTAssertTrue([session requestDesktopSizePresetForHandoff:[rotated[@"preset"] integerValue]]);
    [session setValue:@NO forKey:@"releaseInputRequested"];
    XCTAssertTrue([session processDesktopSizeChange:client]);
    [self deliverLayout:rotated session:session client:client peer:pair[1]];
    double started = [[session valueForKey:@"virtualImageStarted"] doubleValue];
    XCTAssertGreaterThan(started, 0);
    XCTAssertEqual([session expiredVirtualDisplayHandoffStageAtTime:started + 8], 120);
    XCTAssertEqual(client->width, [rotated[@"pixelWidth"] intValue]);
    XCTAssertEqual(client->height, [rotated[@"pixelHeight"] intValue]);
    [session updatedX:0 y:0 width:client->width height:1600]; [session publishFrame:client];
    XCTAssertFalse(session.desktopFrameReady);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeAccepted"], @0);
    XCTestExpectation *fresh = [self expectationWithDescription:@"Complete portrait virtual frame"];
    session.frameHandler = ^(UIImage *image) {
        XCTAssertEqual(CGImageGetWidth(image.CGImage), [rotated[@"pixelWidth"] unsignedIntegerValue]);
        XCTAssertEqual(CGImageGetHeight(image.CGImage), [rotated[@"pixelHeight"] unsignedIntegerValue]);
        [fresh fulfill];
    };
    [session updatedX:0 y:1600 width:client->width height:client->height - 1600]; [session publishFrame:client];
    [self waitForExpectations:@[fresh] timeout:2];
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeAccepted"], @1);
    XCTAssertTrue(session.desktopFrameReady);
    XCTAssertFalse(session.composedTextReady);
    [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testVirtualReplacementUsesImageProgressDeadlineWithoutAnotherResize {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    CompanionVNCSession *session = [CompanionVNCSession new];
    NSDictionary *rotated = self.fixture[@"rotatedVirtualPresetLayout"];
    NSDictionary *timing = self.fixture[@"virtualReplacementFirstImage"];
    rfbClient *client = rfbGetClient(8, 3, 4);
    NSArray *original = rotated[@"requestedPixels"];
    client->sock = pair[0]; client->width = [original[0] intValue]; client->height = [original[1] intValue];
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    for (NSString *key in @[@"running", @"established", @"appleGestureServer", @"inputReady"]) [session setValue:@YES forKey:key];
    session.displayHandoffInputBlocked = YES;
    session.replacementVirtualDisplayPreset = [rotated[@"preset"] integerValue];
    DesktopSizeViewer *viewer = [DesktopSizeViewer new]; [viewer loadViewIfNeeded];
    viewer.session = session;
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"];
    [viewer setValue:rotated[@"preset"] forKeyPath:@"displayHandoff.targetPreset"];
    [viewer setValue:@YES forKeyPath:@"displayHandoff.fullRestart"];
    __block NSInteger savedPreset = 0;
    viewer.desktopSizeSelectionHandler = ^(NSInteger preset) { savedPreset = preset; };
    XCTAssertFalse(session.waitingForReplacementVirtualImage);
    XCTestExpectation *preview = [self expectationWithDescription:@"Landscape preview delivered before any layout"];
    session.frameHandler = ^(UIImage *image) {
        XCTAssertEqual(CGImageGetWidth(image.CGImage), [original[0] unsignedIntegerValue]);
        XCTAssertEqual(CGImageGetHeight(image.CGImage), [original[1] unsignedIntegerValue]);
        [preview fulfill];
    };
    [session updatedX:0 y:0 width:client->width height:client->height];
    [session publishFrame:client];
    [self waitForExpectations:@[preview] timeout:2];
    XCTAssertTrue(session.desktopFrameReady);
    [viewer updateDisplayModeRestoration];
    XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
    [self deliverLayout:rotated session:session client:client peer:pair[1]];
    [viewer updateDisplayModeRestoration];
    XCTAssertTrue(session.waitingForReplacementVirtualImage);
    XCTAssertFalse(session.desktopFrameReady);
    XCTAssertEqual(savedPreset, 0);
    XCTAssertFalse([[session valueForKey:@"desktopResizePending"] boolValue]);
    XCTAssertEqual(client->width, [rotated[@"pixelWidth"] intValue]);
    XCTAssertEqual(client->height, [rotated[@"pixelHeight"] intValue]);
    XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], @0);
    XCTAssertGreaterThan([[session valueForKey:@"virtualImageStarted"] doubleValue], 0);
    double started = NSProcessInfo.processInfo.systemUptime - [timing[@"progressElapsed"] doubleValue];
    [session setValue:@(started) forKey:@"baselineStarted"];
    [session setValue:@(started) forKey:@"virtualImageStarted"];
    [session setValue:@(started) forKey:@"virtualImageLastProgress"];
    int split = client->height / 2;
    [session updatedX:0 y:0 width:client->width height:split];
    XCTAssertGreaterThan([[session valueForKey:@"virtualImageLastProgress"] doubleValue], started);
    double progress = started + [timing[@"progressElapsed"] doubleValue];
    [session setValue:@(progress) forKey:@"virtualImageLastProgress"];
    [self deliverLayout:rotated session:session client:client peer:pair[1]];
    [session updatedX:0 y:0 width:client->width height:split];
    XCTAssertTrue([session processDesktopSizeChange:client]);
    XCTAssertEqualObjects([session valueForKey:@"virtualImageStarted"], @(started));
    XCTAssertEqualObjects([session valueForKey:@"virtualImageLastProgress"], @(progress));
    double stillLoading = started + [timing[@"continueElapsed"] doubleValue];
    XCTAssertEqual([session expiredVirtualDisplayHandoffStageAtTime:stillLoading], 0);
    XCTAssertTrue([session maintainDesktopBaseline:client now:stillLoading]);
    XCTAssertEqual([session expiredVirtualDisplayHandoffStageAtTime:started + [timing[@"stallElapsed"] doubleValue]], 120);
    double cap = started + [timing[@"hardCapElapsed"] doubleValue];
    [session setValue:@(cap - 0.5) forKey:@"virtualImageLastProgress"];
    XCTAssertEqual([session expiredVirtualDisplayHandoffStageAtTime:cap], 120);
    XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
    XCTestExpectation *fresh = [self expectationWithDescription:@"Replacement presents a complete portrait frame"];
    session.frameHandler = ^(UIImage *image) {
        XCTAssertEqual(CGImageGetWidth(image.CGImage), [rotated[@"pixelWidth"] unsignedIntegerValue]);
        XCTAssertEqual(CGImageGetHeight(image.CGImage), [rotated[@"pixelHeight"] unsignedIntegerValue]);
        [fresh fulfill];
    };
    [session updatedX:0 y:split width:client->width height:client->height - split];
    [session setValue:@0 forKey:@"lastFrame"];
    [session publishFrame:client];
    [self waitForExpectations:@[fresh] timeout:2];
    XCTAssertTrue(session.desktopFrameReady);
    XCTAssertFalse(session.waitingForReplacementVirtualImage);
    XCTAssertEqual([session expiredVirtualDisplayHandoffStageAtTime:cap], 0);
    XCTAssertTrue([session processDesktopSizeChange:client]);
    [self deliverLayout:rotated session:session client:client peer:pair[1]];
    XCTAssertTrue(session.desktopFrameReady);
    XCTAssertEqualObjects([session valueForKey:@"virtualImageStarted"], @(started));
    XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
    [viewer updateDisplayModeRestoration];
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequests"], @0);
    XCTAssertEqual(savedPreset, [rotated[@"preset"] integerValue]);
    XCTAssertTrue([session tryClickX:1 y:1 mask:1]);
    [viewer stopViewer];
    [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testVirtualStartupWaitsForTheImageMatchingTheSourceLayoutBeforeRequestingAnotherPreset {
    [self assertVirtualStartupAfterLayoutWithExtendedScreenID:nil];
}
- (void)withVirtualStartupSession:(void (^)(CompanionVNCSession *, rfbClient *, int, NSDictionary *))body {
    NSDictionary *layout = self.fixture[@"rotatedVirtualPresetLayout"];
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    rfbClient *client = rfbGetClient(8, 3, 4);
    client->sock = pair[0]; client->width = [layout[@"pixelWidth"] intValue]; client->height = [layout[@"pixelHeight"] intValue];
    CompanionVNCSession *session = [CompanionVNCSession new];
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer"]) [session setValue:@YES forKey:key];
    session.displayHandoffInputBlocked = YES;
    session.prioritizeVirtualDisplayHandoff = YES;
    XCTAssertTrue([session installDesktopReadService:client]);
    XCTAssertTrue([session configureDesktopUpdates:client]);
    body(session, client, pair[1], layout);
    [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
}
- (NSUInteger)takeFullImageRequestsFromPeer:(int)peer client:(rfbClient *)client {
    NSUInteger count = 0;
    uint8_t packet[10];
    ssize_t length;
    while ((length = recv(peer, packet, sizeof(packet), MSG_DONTWAIT)) > 0) {
        XCTAssertEqual(length, (ssize_t)sizeof(packet));
        if (length != sizeof(packet)) break;
        XCTAssertEqual(packet[0], rfbFramebufferUpdateRequest);
        if (packet[1] == 1) continue; // A routine incremental pull may follow a server message.
        XCTAssertEqual(packet[1], 0);
        XCTAssertEqual(CompanionVNCBE16(packet + 2), 0); XCTAssertEqual(CompanionVNCBE16(packet + 4), 0);
        XCTAssertEqual(CompanionVNCBE16(packet + 6), client->width); XCTAssertEqual(CompanionVNCBE16(packet + 8), client->height);
        count++;
    }
    return count;
}
- (NSUInteger)beginVirtualImage:(NSDictionary *)layout session:(CompanionVNCSession *)session client:(rfbClient *)client peer:(int)peer {
    [self deliverLayout:layout session:session client:client peer:peer];
    XCTAssertTrue([session configureDesktopUpdates:client]);
    uint8_t subscription[16] = {0};
    XCTAssertEqual(recv(peer, subscription, sizeof(subscription), MSG_DONTWAIT), (ssize_t)sizeof(subscription));
    XCTAssertEqual(subscription[0], 9);
    XCTAssertTrue([session maintainDesktopBaseline:client now:NSProcessInfo.processInfo.systemUptime]);
    return [self takeFullImageRequestsFromPeer:peer client:client];
}
- (UIImage *)assertFirstHandoffFramePresented:(CompanionVNCSession *)session client:(rfbClient *)client {
    XCTestExpectation *fresh = [self expectationWithDescription:@"First complete handoff image presented"];
    __block UIImage *presented = nil;
    session.frameHandler = ^(UIImage *image) {
        XCTAssertEqual(CGImageGetWidth(image.CGImage), (size_t)client->width);
        XCTAssertEqual(CGImageGetHeight(image.CGImage), (size_t)client->height);
        presented = image;
        [fresh fulfill];
    };
    [session publishFrame:client]; [self waitForExpectations:@[fresh] timeout:2];
    session.frameHandler = nil;
    XCTAssertTrue(session.desktopFrameReady);
    XCTAssertEqualObjects(session.diagnosticCounters[@"presentedFrames"], @1);
    XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
    return presented;
}
- (void)presentFullImage:(NSString *)description session:(CompanionVNCSession *)session client:(rfbClient *)client {
    XCTestExpectation *presented = [self expectationWithDescription:description];
    session.frameHandler = ^(UIImage *image) { [presented fulfill]; };
    [session updatedX:0 y:0 width:client->width height:client->height];
    [session setValue:@0 forKey:@"lastFrame"];
    [session publishFrame:client];
    [self waitForExpectations:@[presented] timeout:2];
    session.frameHandler = nil;
    XCTAssertTrue(session.desktopFrameReady);
}
- (void)testFallbackImageWaitsForMatchingPhysicalGeometryBeforeVirtualResize {
    NSDictionary *physical = self.fixture[@"layoutCases"][0];
    [self withVirtualStartupSession:^(CompanionVNCSession *session, rfbClient *client, int peer, NSDictionary *serverInit) {
        int width = [physical[@"pixelWidth"] intValue], height = [physical[@"pixelHeight"] intValue];
        XCTAssertNotEqualObjects(serverInit[@"pixelHeight"], physical[@"pixelHeight"]);
        XCTAssertEqualObjects(physical[@"virtual"], @NO);

        [self presentFullImage:@"Fallback image presented before display metadata" session:session client:client];
        [self queueFramebufferResizeOnPeer:peer width:client->width height:client->height extendedScreenID:nil];
        XCTAssertTrue([session handleServerMessage:client]);
        XCTAssertTrue(session.desktopFrameReady);

        [self deliverLayout:physical session:session client:client peer:peer];
        [self queueFramebufferResizeOnPeer:peer width:width height:height extendedScreenID:nil];
        XCTAssertFalse([session shouldYieldForDisplayHandoff:client], @"Keep reading the queued size correction");
        XCTAssertFalse([session requestDesktopSizePresetForHandoff:2]);
        XCTAssertTrue([session handleServerMessage:client]);
        XCTAssertEqual(client->width, width);
        XCTAssertEqual(client->height, height);
        [self presentFullImage:@"Corrected physical image presented" session:session client:client];
        [session setValue:@YES forKey:@"physicalHandoffAtBoundary"]; // The outer worker has completed this update.
        XCTAssertTrue([session requestDesktopSizePresetForHandoff:2]);
    }];
}
- (void)testFallbackImageWaitsForPhysicalUpdateBoundaryBeforeVirtualResize {
    [self withVirtualStartupSession:^(CompanionVNCSession *session, rfbClient *client, int peer, NSDictionary *preset) {
        [self presentFullImage:@"Fallback image" session:session client:client];
        [self queueFramebufferResizeOnPeer:peer width:client->width height:client->height extendedScreenID:nil];
        XCTAssertTrue([session handleServerMessage:client]);

        // Deliver the physical and already-requested virtual layouts in one update. Hold the
        // second rectangle until the main thread has tried to request the preset.
        uint8_t update[] = {rfbFramebufferUpdate, 0, 0, 2};
        rfbFramebufferUpdateRectHeader rect = {.r = {.w = htons(client->width), .h = htons(client->height)}, .encoding = htonl(1105)};
        XCTAssertEqual(write(peer, update, sizeof(update)), sizeof(update));
        XCTAssertEqual(write(peer, &rect, sizeof(rect)), sizeof(rect));
        [self writeLayoutBody:preset[@"sameSizePhysicalBodyHex"] peer:peer];
        XCTestExpectation *physicalSeen = [self expectationWithDescription:@"Physical layout delivered mid-update"];
        session.displayLayoutHandler = ^(NSDictionary *layout) {
            XCTAssertEqualObjects(layout[@"virtual"], @NO);
            [physicalSeen fulfill];
        };
        XCTestExpectation *decoded = [self expectationWithDescription:@"Both layout rectangles decoded"];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            XCTAssertTrue([session handleServerMessage:client]);
            [decoded fulfill];
        });
        [self waitForExpectations:@[physicalSeen] timeout:2];
        XCTAssertFalse([session requestDesktopSizePresetForHandoff:[preset[@"preset"] integerValue]]);
        session.displayLayoutHandler = nil;
        XCTAssertEqual(write(peer, &rect, sizeof(rect)), sizeof(rect));
        [self writeLayoutBody:preset[@"bodyHex"] peer:peer];
        [self waitForExpectations:@[decoded] timeout:2];
        XCTAssertEqualObjects(session.diagnosticCounters[@"layoutVirtual"], @YES);
        [self presentFullImage:@"Requested virtual image" session:session client:client];
        XCTAssertEqualObjects(session.diagnosticCounters[@"presentedFrames"], @2);
        XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequests"], @0);
    }];
}
- (void)testRepeatedUnverifiedPhysicalCatalogueCannotTriggerVirtualResize {
    DesktopSizeViewer *viewer = [DesktopSizeViewer new]; [viewer loadViewIfNeeded];
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"];
    [viewer setValue:@2 forKeyPath:@"displayHandoff.targetPreset"];
    [viewer prepareConnection];
    CompanionVNCSession *session = viewer.session;
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    int peer = pair[1];
    rfbClient *client = rfbGetClient(8, 3, 4);
    client->sock = pair[0]; client->width = 2560; client->height = 1600;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer", @"inputBlockedSinceStartup"])
        [session setValue:@YES forKey:key];
    XCTestExpectation *finished = [self expectationWithDescription:@"Socket owner retired"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [session processConnectedClient:client];
        [finished fulfill];
    });
    NSString *body = self.fixture[@"physicalCatalogueRecovery"][@"one"][@"bodyHex"];
    uint8_t update[] = {rfbFramebufferUpdate, 0, 0, 1};
    rfbFramebufferUpdateRectHeader rect = {.r = {.w = htons(1600), .h = htons(1200)}, .encoding = htonl(1105)};
    for (int announcement = 0; announcement < 2; announcement++) {
        XCTAssertEqual(write(peer, update, sizeof(update)), sizeof(update));
        XCTAssertEqual(write(peer, &rect, sizeof(rect)), sizeof(rect));
        [self writeLayoutBody:body peer:peer];
    }
    // Reaching the next empty update proves the worker has passed both layout boundaries.
    uint8_t emptyUpdate[] = {rfbFramebufferUpdate, 0, 0, 0};
    XCTAssertEqual(write(peer, emptyUpdate, sizeof(emptyUpdate)), sizeof(emptyUpdate));
    XCTestExpectation *processed = [self expectationForPredicate:[NSPredicate predicateWithFormat:@"diagnosticCounters.serverMessages >= 3"]
                                            evaluatedWithObject:session handler:nil];
    [self waitForExpectations:@[processed] timeout:3];
    NSDictionary *stats = session.diagnosticCounters;
    XCTAssertEqualObjects(stats[@"layoutWidth"], @1600); XCTAssertEqualObjects(stats[@"layoutHeight"], @1200);
    XCTAssertEqualObjects(stats[@"framebufferWidth"], @2560); XCTAssertEqualObjects(stats[@"framebufferHeight"], @1600);
    XCTAssertEqualObjects(stats[@"physicalLayoutAdoptions"], @0);
    XCTAssertEqualObjects(stats[@"probeRequestWritten"], @NO);
    XCTAssertEqualObjects(stats[@"probeRequests"], @0);

    [self queueFramebufferResizeOnPeer:peer width:1600 height:1200 extendedScreenID:nil];
    XCTestExpectation *sent = [self expectationForPredicate:[NSPredicate predicateWithFormat:@"diagnosticCounters.probeRequestWritten == YES"]
                                        evaluatedWithObject:session handler:nil];
    [self waitForExpectations:@[sent] timeout:3];
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequests"], @1);
    XCTAssertEqualObjects(session.diagnosticCounters[@"presentedFrames"], @0);
    [viewer stopViewer]; shutdown(peer, SHUT_WR);
    [self waitForExpectations:@[finished] timeout:3]; close(peer);
}
- (void)testFirstVirtualLayoutAfterPixelFreeDiscoveryRetriesRequestsFreshFrame {
    NSDictionary *baseline = self.fixture[@"baselineRefreshPolicy"];
    NSDictionary *policy = self.fixture[@"displayModeHandoffPolicy"][@"confirmedVirtualStartupImage"];
    [self withVirtualStartupSession:^(CompanionVNCSession *session, rfbClient *client, int peer, NSDictionary *layout) {
        // Exercise the real retry writes with a deterministic clock, withholding all pixels.
        double stall = [baseline[@"stallSeconds"] doubleValue];
        NSUInteger retries = [baseline[@"maximumRetries"] unsignedIntegerValue];
        double started = NSProcessInfo.processInfo.systemUptime - (retries + 1) * stall;
        for (NSString *key in @[@"baselineStarted", @"lastFullRefresh", @"baselineLastProgress"]) [session setValue:@(started) forKey:key];
        for (NSUInteger i = 1; i <= retries; i++) {
            XCTAssertTrue([session maintainDesktopBaseline:client now:started + i * stall]);
            XCTAssertEqual([self takeFullImageRequestsFromPeer:peer client:client], 1u);
        }
        XCTAssertEqualObjects(session.diagnosticCounters[@"fullRefreshRetries"], @(retries));
        XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], @0);

        NSUInteger requests = [self beginVirtualImage:layout session:session client:client peer:peer];
        XCTAssertEqualObjects(@(requests), policy[@"maximumFreshBaselinesAfterMetadataRetries"]);
        XCTAssertEqualObjects(session.diagnosticCounters[@"fullRefreshRetries"], @0);
        NSNumber *imageStarted = [session valueForKey:@"baselineStarted"];
        XCTAssertGreaterThan(imageStarted.doubleValue, started);
        XCTAssertEqual([self beginVirtualImage:layout session:session client:client peer:peer], 0u);
        XCTAssertEqualObjects([session valueForKey:@"baselineStarted"], imageStarted);
        XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], @0);
        if (requests != 1) { XCTFail(@"An idle peer needs a fresh full request to send the virtual image"); return; }
        client->GotFrameBufferUpdate(client, 0, 0, client->width, client->height);
        [self assertFirstHandoffFramePresented:session client:client];
    }];
}
- (void)testDuplicateNewFBSizePreservesFirstVirtualImageStrips {
    NSDictionary *policy = self.fixture[@"displayModeHandoffPolicy"][@"confirmedVirtualStartupImage"];
    [self withVirtualStartupSession:^(CompanionVNCSession *session, rfbClient *client, int peer, NSDictionary *layout) {
        XCTAssertEqual([self beginVirtualImage:layout session:session client:client peer:peer], 1u);
        const uint32_t colors[] = {0x00112233, 0x00445566, 0x00778899};
        for (int strip = 0; strip < 3; strip++) {
            int y = strip * client->height / 3, end = (strip + 1) * client->height / 3;
            client->GotFillRect(client, 0, y, client->width, end - y, colors[strip]);
            client->GotFrameBufferUpdate(client, 0, y, client->width, end - y);
            NSNumber *covered = @(client->width * end);
            XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], covered);
            if (strip == 2) break;

            [self queueFramebufferResizeOnPeer:peer width:client->width height:client->height extendedScreenID:nil];
            XCTAssertTrue([session handleServerMessage:client]);
            XCTAssertTrue([session maintainDesktopBaseline:client now:NSProcessInfo.processInfo.systemUptime]);
            XCTAssertEqualObjects(@([self takeFullImageRequestsFromPeer:peer client:client]), policy[@"extraFullRefreshesForDuplicateNewFBSize"]);
            XCTAssertEqualObjects(session.diagnosticCounters[@"framebufferAllocations"], @1);
            XCTAssertEqualObjects(@([session.diagnosticCounters[@"baselineReceivedPixels"] isEqual:covered]), policy[@"duplicateNewFBSizePreservesCoverage"]);
            XCTAssertFalse(session.desktopFrameReady);
            XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
        }
        UIImage *image = [self assertFirstHandoffFramePresented:session client:client];
        if (!image) return;
        NSData *pixels = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(image.CGImage)));
        NSUInteger expectedBytes = (NSUInteger)client->height * client->width * sizeof(uint32_t);
        XCTAssertEqual(pixels.length, expectedBytes);
        if (pixels.length != expectedBytes) return;
        const uint32_t *data = pixels.bytes;
        for (int strip = 0; strip < 3; strip++) {
            int y = strip * client->height / 3;
            XCTAssertEqual(data[y * client->width], colors[strip]);
        }
    }];
}
- (void)testMismatchedVirtualStartupSourceSkipsObsoleteFullRequestsUntilItsPresentationDeadline {
    NSDictionary *fixture = self.fixture;
    NSDictionary *source = fixture[@"layoutCases"][2];
    NSDictionary *baseline = fixture[@"baselineRefreshPolicy"];
    NSDictionary *policy = fixture[@"displayModeHandoffPolicy"][@"confirmedVirtualStartupImage"];
    [self withVirtualStartupSession:^(CompanionVNCSession *session, rfbClient *client, int peer, NSDictionary *serverInit) {
        XCTAssertNotEqualObjects(serverInit[@"pixelHeight"], source[@"pixelHeight"]);
        XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], @0);
        XCTAssertEqualObjects([session valueForKey:@"virtualStartupDeadline"], @0);
        double before = NSProcessInfo.processInfo.systemUptime;
        [self deliverLayout:source session:session client:client peer:peer];
        double after = NSProcessInfo.processInfo.systemUptime;
        XCTAssertEqualObjects(session.diagnosticCounters[@"layoutVirtual"], @YES);
        XCTAssertEqualObjects(session.diagnosticCounters[@"layoutHeight"], source[@"pixelHeight"]);
        XCTAssertEqual(client->height, [serverInit[@"pixelHeight"] intValue]);
        XCTAssertTrue([session configureDesktopUpdates:client]);
        XCTAssertEqual(client->updateRect.w, 1);
        XCTAssertEqual(client->updateRect.h, 1);

        double deadline = [[session valueForKey:@"virtualStartupDeadline"] doubleValue];
        double budget = [policy[@"presentationDeadlineSeconds"] doubleValue];
        XCTAssertGreaterThanOrEqual(deadline, before + budget);
        XCTAssertLessThanOrEqual(deadline, after + budget);
        double started = deadline - budget;
        XCTAssertTrue([session maintainDesktopBaseline:client now:started]);
        XCTAssertTrue([session maintainDesktopBaseline:client now:started + [baseline[@"stallSeconds"] doubleValue]]);

        // The peer repeats the obsolete ServerInit size, then finishes its old image.
        [self queueFramebufferResizeOnPeer:peer width:client->width height:client->height extendedScreenID:nil];
        XCTAssertTrue([session handleServerMessage:client]);
        XCTAssertEqualObjects([session valueForKey:@"virtualStartupDeadline"], @(deadline));
        XCTAssertTrue([session configureDesktopUpdates:client]);
        XCTAssertEqual(client->updateRect.w, 1);
        XCTAssertEqual(client->updateRect.h, 1);
        client->GotFillRect(client, 0, 0, client->width, client->height, 0x00112233);
        client->GotFrameBufferUpdate(client, 0, 0, client->width, client->height);
        XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], @(client->width * client->height));
        [session publishFrame:client];
        XCTAssertFalse([[session valueForKey:@"framePending"] boolValue]);
        XCTAssertFalse(session.desktopFrameReady);
        XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
        XCTAssertTrue([session maintainDesktopBaseline:client now:deadline - 0.25]);
        XCTAssertEqualObjects(session.diagnosticCounters[@"failureStage"], @0);
        XCTAssertFalse([session maintainDesktopBaseline:client now:deadline]);
        XCTAssertEqualObjects(session.diagnosticCounters[@"failureStage"], @102);
        XCTAssertEqualObjects(session.diagnosticCounters[@"presentedFrames"], @0);

        // Inspect all writes, including the retry opportunity and the decoder's routine pull.
        NSUInteger fullRequests = 0;
        uint8_t request[10];
        ssize_t length;
        while ((length = recv(peer, request, sizeof(request), MSG_DONTWAIT)) > 0) {
            XCTAssertEqual(length, (ssize_t)sizeof(request));
            if (length != sizeof(request)) break;
            XCTAssertEqual(request[0], rfbFramebufferUpdateRequest);
            XCTAssertEqual(CompanionVNCBE16(request + 2), 0);
            XCTAssertEqual(CompanionVNCBE16(request + 4), 0);
            int width = CompanionVNCBE16(request + 6), height = CompanionVNCBE16(request + 8);
            if (request[1] == 0 && width == client->width && height == client->height) fullRequests++;
            else {
                XCTAssertEqual(width, 1);
                XCTAssertEqual(height, 1);
            }
        }
        XCTAssertEqualObjects(@(fullRequests), policy[@"fullRefreshesWhileSizeMismatches"]);
    }];
}
- (void)testHeadlessMirrorRetiresVirtualPixelsAtTheSameSizeAndDisplayID {
    for (NSDictionary *layout in self.headlessLayouts) [self checkHeadlessMirrorRetiresVirtualPixels:layout];
}
- (void)checkHeadlessMirrorRetiresVirtualPixels:(NSDictionary *)native {
    NSDictionary *virtual = @{@"bodyHex": native[@"sameSizeVirtualBodyHex"]};
    int width = [native[@"pixelWidth"] intValue], height = [native[@"pixelHeight"] intValue];
    int half = height / 2;
    for (NSNumber *queuedFrame in @[@NO, @YES]) {
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
        rfbClient *client = rfbGetClient(8, 3, 4);
        client->sock = pair[0]; client->width = width; client->height = height;
        CompanionVNCSession *session = [CompanionVNCSession new];
        [session configureClient:client]; XCTAssertTrue([session allocate:client]);
        for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer"])
            [session setValue:@YES forKey:key];
        session.displayHandoffInputBlocked = YES;
        [self deliverLayout:virtual session:session client:client peer:pair[1]];
        XCTAssertEqualObjects(session.diagnosticCounters[@"layoutVirtual"], @YES);
        [session updatedX:0 y:0 width:width height:queuedFrame.boolValue ? height : half];
        if (queuedFrame.boolValue) {
            [session publishFrame:client];
            XCTAssertTrue([[session valueForKey:@"framePending"] boolValue]);
        }

        [self deliverLayout:native session:session client:client peer:pair[1]];
        XCTAssertEqualObjects(session.diagnosticCounters[@"layoutVirtual"], @NO);
        XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], @0);
        [session updatedX:0 y:half width:width height:height - half];
        [session publishFrame:client];
        XCTestExpectation *drained = [self expectationWithDescription:@"Old and partial frames rejected"];
        dispatch_async(dispatch_get_main_queue(), ^{ [drained fulfill]; });
        [self waitForExpectations:@[drained] timeout:2];
        XCTAssertEqualObjects(session.diagnosticCounters[@"presentedFrames"], @0);
        XCTAssertFalse(session.desktopFrameReady);
        XCTAssertFalse([session tryClickX:1 y:1 mask:1]);

        // Repeated native metadata must preserve the new bottom half.
        [self deliverLayout:native session:session client:client peer:pair[1]];
        XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], @(width * (height - half)));
        [session updatedX:0 y:0 width:width height:half];
        [session setValue:@0 forKey:@"lastFrame"];
        [self assertFirstHandoffFramePresented:session client:client];
        session.displayHandoffInputBlocked = NO;
        XCTAssertTrue([session tryClickX:1 y:1 mask:1]);
        [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
    }
}
- (CompanionVNCSession *)startBlockedMirror:(rfbClient *)client {
    CompanionVNCSession *session = [MirrorStartupSession new];
    session.displayHandoffInputBlocked = YES;
    [self startMirrorSession:session client:client];
    return session;
}
- (void)startMirrorSession:(CompanionVNCSession *)session client:(rfbClient *)client {
    [session connectSocket:client->sock username:@"test" password:@"test"];
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    for (NSString *key in @[@"established", @"inputReady", @"appleGestureServer"])
        [session setValue:@YES forKey:key];
}
- (void)testHeadlessMirrorDoesNotMovePointerBeforeFirstImage {
    for (NSDictionary *native in self.headlessLayouts) {
        for (NSNumber *reblocked in @[@NO, @YES]) {
            int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
            rfbClient *client = rfbGetClient(8, 3, 4);
            client->sock = pair[0]; client->width = [native[@"pixelWidth"] intValue]; client->height = [native[@"pixelHeight"] intValue];
            CompanionVNCSession *session = [self startBlockedMirror:client];
            client->supportedMessages.client2server[rfbPointerEvent / 8] |= 1 << (rfbPointerEvent % 8);
            client->supportedMessages.client2server[rfbFramebufferUpdateRequest / 8] |= 1 << (rfbFramebufferUpdateRequest % 8);
            [self deliverLayout:@{@"bodyHex": native[@"sameSizeVirtualBodyHex"]} session:session client:client peer:pair[1]];
            [session updatedX:0 y:0 width:client->width height:client->height / 2];
            if (reblocked.boolValue) {
                // A later handoff must still release previously admitted input.
                session.displayHandoffInputBlocked = NO;
                session.displayHandoffInputBlocked = YES;
            }
            [self deliverLayout:native session:session client:client peer:pair[1]];
            XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], @0);
            XCTAssertTrue([[session valueForKey:@"releaseInputRequested"] boolValue]);
            XCTestExpectation *finished = [self expectationWithDescription:@"Mirror owner retired"];
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                [session processConnectedClient:client];
                [finished fulfill];
            });
            // Read through the first framebuffer request, before shutdown can
            // trigger its own release. Count complete packets at the peer.
            struct timeval timeout = {.tv_sec = 2};
            XCTAssertEqual(setsockopt(pair[1], SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout)), 0);
            NSUInteger pointers = 0;
            uint8_t packet[16] = {0};
            for (int i = 0; i < 4; i++) {
                if (recv(pair[1], packet, 1, MSG_WAITALL) != 1) break;
                ssize_t size = packet[0] == rfbPointerEvent ? 6 : packet[0] == 9 ? 16 : packet[0] == rfbFramebufferUpdateRequest ? 10 : 0;
                if (!size || recv(pair[1], packet + 1, size - 1, MSG_WAITALL) != size - 1) break;
                if (packet[0] == rfbPointerEvent) { XCTAssertEqual(packet[1], 0); pointers++; }
                if (packet[0] == rfbFramebufferUpdateRequest) break;
            }
            XCTAssertEqual(packet[0], rfbFramebufferUpdateRequest);
            XCTAssertEqualObjects(@(pointers), reblocked.boolValue ? @1 : native[@"mirrorPointerEventsBeforeFirstImage"]);
            XCTAssertFalse(session.desktopFrameReady);
            shutdown(pair[1], SHUT_WR);
            [self waitForExpectations:@[finished] timeout:3];
            close(pair[1]);
        }
    }
}
- (void)testHeadlessMirrorWaitsForSizeCorrectionAfterRepeatedMismatchedLayout {
    NSMutableDictionary *physical = [self.fixture[@"physicalCatalogueRecovery"][@"one"] mutableCopy];
    physical[@"pixelWidth"] = @1600; physical[@"pixelHeight"] = @1200;
    for (NSDictionary *layout in [self.headlessLayouts arrayByAddingObject:physical]) {
        [self checkMirrorCorrection:layout screenID:nil];
        for (NSNumber *screenID in self.fixture[@"headlessDesktop"][@"mirrorCorrectionScreenIDs"])
            [self checkMirrorCorrection:layout screenID:screenID];
    }
}
- (void)checkMirrorCorrection:(NSDictionary *)native screenID:(NSNumber *)screenID {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    rfbClient *client = rfbGetClient(8, 3, 4);
    client->sock = pair[0]; client->width = 2560; client->height = 1600;
    CompanionVNCSession *session = [self startBlockedMirror:client];
    XCTAssertTrue([session installDesktopReadService:client]);
    for (int i = 0; i < 2; i++) {
        [self deliverLayout:native session:session client:client peer:pair[1]];
        XCTAssertEqual(client->width, 2560); XCTAssertEqual(client->height, 1600);
        XCTAssertEqualObjects(session.diagnosticCounters[@"physicalLayoutAdoptions"], @0);
        XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
    }
    int width = [native[@"pixelWidth"] intValue], height = [native[@"pixelHeight"] intValue];
    if ([screenID isEqual:@0]) {
        [self queueFramebufferResizeOnPeer:pair[1] width:width - 2 height:height extendedScreenID:screenID];
        XCTAssertTrue([session handleServerMessage:client]);
        XCTAssertEqual(client->width, 2560); XCTAssertEqual(client->height, 1600);
    }
    [self queueFramebufferResizeOnPeer:pair[1] width:width height:height extendedScreenID:screenID];
    XCTAssertTrue([session handleServerMessage:client]);
    XCTAssertEqual(client->width, width); XCTAssertEqual(client->height, height);
    [self deliverLayout:native session:session client:client peer:pair[1]];
    XCTAssertFalse(session.desktopFrameReady);
    [self presentFullImage:@"Corrected Mirror desktop" session:session client:client];
    session.displayHandoffInputBlocked = NO;
    XCTAssertTrue([session tryClickX:1 y:1 mask:1]);
    [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testMirrorCorrectionRetiresReadinessBeforePublishingNewDimensions {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    rfbClient *client = rfbGetClient(8, 3, 4);
    client->sock = pair[0]; client->width = 2560; client->height = 1600;
    MirrorStartupSession *session = (MirrorStartupSession *)[self startBlockedMirror:client];
    XCTAssertTrue([session installDesktopReadService:client]);
    [self presentFullImage:@"Old image before layout" session:session client:client];
    NSDictionary *native = self.fixture[@"headlessDesktop"];
    [self deliverLayout:native session:session client:client peer:pair[1]];
    NSUInteger oldEpoch = [[session valueForKey:@"presentationEpoch"] unsignedIntegerValue];
    __block BOOL checked = NO;
    __weak MirrorStartupSession *weak = session;
    // Observe exactly the state available to a queued Connected callback.
    session.beforeCoverageReset = ^{
        checked = YES;
        XCTAssertEqualObjects(weak.diagnosticCounters[@"framebufferWidth"], native[@"pixelWidth"]);
        XCTAssertGreaterThan([[weak valueForKey:@"presentationEpoch"] unsignedIntegerValue], oldEpoch);
        XCTAssertFalse(weak.desktopFrameReady);
        XCTAssertTrue(weak.displayHandoffInputBlocked);
        XCTAssertFalse([weak tryClickX:30 y:40 mask:1]);
    };
    [self queueFramebufferResizeOnPeer:pair[1] width:[native[@"pixelWidth"] intValue]
                               height:[native[@"pixelHeight"] intValue] extendedScreenID:@0];
    XCTAssertTrue([session handleServerMessage:client]);
    XCTAssertTrue(checked);
    XCTAssertFalse(session.desktopFrameReady);
    [self presentFullImage:@"New Mirror image" session:session client:client];
    [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testMirrorCorrectionRejectsUnrequestedSelectedHeader {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    rfbClient *client = rfbGetClient(8, 3, 4);
    client->sock = pair[0]; client->width = 3200; client->height = 1200;
    CompanionVNCSession *session = [self startBlockedMirror:client];
    XCTAssertTrue([session installDesktopReadService:client]);
    [self deliverLayout:self.fixture[@"physicalCatalogueRecovery"][@"all"] session:session client:client peer:pair[1]];
    NSDictionary *all = session.desktopDisplayLayout;
    XCTAssertEqual([all[@"views"] count], 2);
    [self deliverLayout:self.fixture[@"monitorLayouts"][@"first"] session:session client:client peer:pair[1]];
    [self queueFramebufferResizeOnPeer:pair[1] width:1600 height:1200 extendedScreenID:@0];
    XCTAssertTrue([session handleServerMessage:client]);
    XCTAssertEqual(client->width, 3200);
    XCTAssertEqualObjects(session.desktopDisplayLayout, all);
    [session updatedX:0 y:0 width:1600 height:1200];
    [session publishFrame:client];
    XCTAssertFalse([[session valueForKey:@"framePending"] boolValue]);
    XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
    [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
}
- (CompanionVNCViewer *)connectedMirrorWithSession:(DesktopSizeSession *)session {
    CompanionVNCViewer *viewer = [CompanionVNCViewer new];
    viewer.preventsAutomaticConnection = YES;
    [viewer loadViewIfNeeded];
    viewer.view.frame = CGRectMake(0, 0, 440, 956);
    [viewer.view layoutIfNeeded];
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseCompleted) forKeyPath:@"displayHandoff.phase"];
    [viewer prepareConnectionWithSession:session];
    id<DesktopLoginRecoveryTesting> login = [viewer valueForKey:@"credentialState"];
    [login editWithUsername:@"synthetic" password:@"transient" remember:NO];
    [login beginLogin]; [login authenticated];
    session.usable = session.available = YES;
    session.snapshot = self.physicalSnapshot;
    return viewer;
}
- (UIImage *)recoveryFrame:(CGSize)size {
    UIGraphicsImageRendererFormat *format = UIGraphicsImageRendererFormat.defaultFormat;
    format.scale = 1;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [UIColor.systemBlueColor setFill]; UIRectFill((CGRect){CGPointZero, size});
    }];
}
- (NSDictionary *)twoMonitorLayout {
    NSDictionary *right = @{@"id":@9, @"title":@"Display 2", @"x":@.5, @"y":@0, @"width":@.5, @"height":@1};
    NSDictionary *left = @{@"id":@5, @"title":@"Display 1", @"x":@0, @"y":@0, @"width":@.5, @"height":@1};
    return @{@"aspectRatio":@(3200.0/1200), @"views":@[left, right]};
}
- (void)testMirrorReplacementPreservesViewportInEitherCallbackOrder {
    NSDictionary *layout = self.twoMonitorLayout, *right = [layout[@"views"] lastObject];
    UIImage *image = [self recoveryFrame:CGSizeMake(3200, 1200)];
    for (NSNumber *selected in @[@YES, @NO]) for (NSNumber *frameFirst in @[@YES, @NO]) {
        DesktopSizeSession *old = [DesktopSizeSession new], *next = [DesktopSizeSession new];
        CompanionVNCViewer *viewer = [self connectedMirrorWithSession:old];
        old.displayLayoutHandler(layout); old.frameHandler(image); old.stateHandler(@"Connected", old.snapshot);
        if (selected.boolValue) [viewer selectDisplay:right];
        [viewer applyViewportRatio:3 center:CGPointMake(.7,.5)];
        CGPoint center = viewer.viewportCenter;
        XCTAssertGreaterThan(center.x, .6);
        UIScrollView *canvas = [viewer valueForKey:@"canvas"];
        UIImageView *display = [viewer valueForKey:@"image"];
        UIImage *cached = display.image;
        __weak CompanionVNCViewer *weak = viewer;
        viewer.connectHandler = ^(NSString *user, NSString *password, BOOL save) {
            [weak prepareConnectionWithSession:next];
        };
        [viewer background]; old.ended = YES; [viewer foregrounded];
        XCTAssertEqual(viewer.session, next);
        XCTAssertTrue(next.displayHandoffInputBlocked);
        next.usable = YES; next.snapshot = self.physicalSnapshot;
        if (frameFirst.boolValue) next.frameHandler(image); else next.displayLayoutHandler(layout);
        if (selected.boolValue) {
            XCTAssertEqual(display.image, cached);
            XCTAssertTrue(next.displayHandoffInputBlocked);
        }
        if (frameFirst.boolValue) next.displayLayoutHandler(layout); else next.frameHandler(image);
        next.stateHandler(@"Connected", next.snapshot);
        XCTAssertFalse(next.displayHandoffInputBlocked);
        XCTAssertEqualObjects([viewer valueForKey:@"selectedDisplay"][@"id"], selected.boolValue ? @9 : nil);
        XCTAssertEqualWithAccuracy(canvas.zoomScale / canvas.minimumZoomScale, 3, .001);
        XCTAssertEqualWithAccuracy(viewer.viewportCenter.x, center.x, .002);
        [viewer stopViewer];
    }
}
- (void)testMirrorReplacementSurvivesSecondBackgroundDuringHandshake {
    for (NSNumber *endedBeforeForeground in @[@YES, @NO]) {
        DesktopSizeSession *old = [DesktopSizeSession new], *opening = [DesktopSizeSession new], *next = [DesktopSizeSession new];
        CompanionVNCViewer *viewer = [self connectedMirrorWithSession:old];
        UIImage *image = [self recoveryFrame:CGSizeMake(3200, 1200)];
        old.displayLayoutHandler(self.twoMonitorLayout); old.frameHandler(image); old.stateHandler(@"Connected", old.snapshot);
        __block NSUInteger calls = 0, saves = 0;
        __weak CompanionVNCViewer *weak = viewer;
        viewer.desktopSizeSelectionHandler = ^(NSInteger preset) { saves++; };
        viewer.connectHandler = ^(NSString *user, NSString *password, BOOL save) {
            XCTAssertEqualObjects(password, @"transient");
            calls++;
            [weak prepareConnectionWithSession:calls == 1 ? opening : next];
        };
        [viewer background]; old.ended = YES; [viewer foregrounded];
        XCTAssertEqual(viewer.session, opening);
        XCTAssertFalse(opening.established);
        void (^terminal)(NSString *, NSDictionary *) = opening.stateHandler;
        [viewer background];
        XCTAssertNil(opening.stateHandler);
        void (^finish)(void) = ^{
            opening.ended = YES;
            terminal(@"Connection or handshake failed", @{@"failureStage":@0});
        };
        if (endedBeforeForeground.boolValue) finish();
        XCTAssertEqual(calls, 1);
        [viewer foregrounded];
        if (!endedBeforeForeground.boolValue) finish();
        XCTAssertEqual(calls, 2);
        XCTAssertEqual(viewer.session, next);
        XCTAssertNil([viewer valueForKey:@"lastConnectionFailure"]);
        if (viewer.session == next) {
            XCTAssertTrue(next.displayHandoffInputBlocked);
            next.usable = YES; next.snapshot = self.physicalSnapshot;
            next.displayLayoutHandler(self.twoMonitorLayout); next.frameHandler(image); next.stateHandler(@"Connected", next.snapshot);
            XCTAssertFalse(next.displayHandoffInputBlocked);
            XCTAssertEqual(saves, 0);
        }
        [viewer stopViewer];
    }
}
- (void)drainMirrorCallbacks {
    // A delivered frame may itself enqueue Connected.
    XCTestExpectation *drained = [self expectationWithDescription:@"Mirror callbacks delivered"];
    dispatch_async(dispatch_get_main_queue(), ^{
        dispatch_async(dispatch_get_main_queue(), ^{ [drained fulfill]; });
    });
    [self waitForExpectations:@[drained] timeout:2];
}
- (void)deliverMirrorImage:(CompanionVNCSession *)session client:(rfbClient *)client {
    [session updatedX:0 y:0 width:client->width height:client->height];
    [session setValue:@0 forKey:@"lastFrame"];
    [session publishFrame:client];
    [self drainMirrorCallbacks];
}
- (void)repeatMirrorSize:(CompanionVNCSession *)session client:(rfbClient *)client peer:(int)peer {
    NSDictionary *policy = self.fixture[@"physicalCatalogueRecovery"][@"mirrorDuplicateNewFBSize"];
    NSDictionary *before = session.diagnosticCounters;
    [self takeFullImageRequestsFromPeer:peer client:client]; // Discard any genuine correction's pull.
    for (int i = 0; i < [policy[@"repeatCount"] intValue]; i++) {
        [self queueFramebufferResizeOnPeer:peer width:client->width height:client->height extendedScreenID:nil];
        XCTAssertTrue([session handleServerMessage:client]);
    }
    NSDictionary *after = session.diagnosticCounters;
    XCTAssertEqualObjects(@([self takeFullImageRequestsFromPeer:peer client:client]), policy[@"additionalFullRefreshes"]);
    XCTAssertEqualObjects(@([after[@"framebufferAllocations"] integerValue] - [before[@"framebufferAllocations"] integerValue]),
                          policy[@"additionalAllocations"]);
    XCTAssertEqualObjects(@([after[@"displayLayoutMessages"] integerValue] - [before[@"displayLayoutMessages"] integerValue]),
                          policy[@"additionalLayoutReports"]);
    XCTAssertEqualObjects(after[@"baselineReceivedPixels"], before[@"baselineReceivedPixels"]);
    XCTAssertFalse(session.desktopFrameReady);
    XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
}
- (void)testDuplicateNewFBSizePreservesFirstMirrorImageStrips {
    for (NSDictionary *layout in self.headlessLayouts) {
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
        rfbClient *client = rfbGetClient(8, 3, 4); client->sock = pair[0];
        int w = client->width = [layout[@"pixelWidth"] intValue], h = client->height = [layout[@"pixelHeight"] intValue];
        CompanionVNCSession *session = [self startBlockedMirror:client];
        XCTAssertTrue([session installDesktopReadService:client]);
        [self deliverLayout:layout session:session client:client peer:pair[1]];
        [self drainMirrorCallbacks];
        [session updatedX:0 y:0 width:w height:h/2];
        [self repeatMirrorSize:session client:client peer:pair[1]];
        [session updatedX:0 y:h/2 width:w height:h-h/2];
        [session publishFrame:client]; [self drainMirrorCallbacks];
        XCTAssertTrue(session.desktopFrameReady);
        [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
    }
}
- (void)testSameSizeMirrorAllocationReplaysOnlyLayoutAndRequiresFreshPixels {
    NSDictionary *native = self.headlessLayouts.lastObject;
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    rfbClient *client = rfbGetClient(8, 3, 4); client->sock = pair[0];
    client->width = [native[@"pixelWidth"] intValue]; client->height = [native[@"pixelHeight"] intValue];
    CompanionVNCSession *session = [self startBlockedMirror:client];
    NSMutableArray *callbacks = [NSMutableArray new];
    session.displayLayoutHandler = ^(NSDictionary *layout) {
        XCTAssertEqualObjects(layout[@"pixelWidth"], native[@"pixelWidth"]);
        [callbacks addObject:@"layout"];
    };
    session.frameHandler = ^(UIImage *image) { [callbacks addObject:@"image"]; };
    [self deliverLayout:native session:session client:client peer:pair[1]];
    [session updatedX:0 y:0 width:client->width height:client->height];
    [session publishFrame:client];
    // Force an actual allocation before either queued callback reaches the viewer.
    XCTAssertTrue([session allocate:client]);
    [self drainMirrorCallbacks];
    XCTAssertEqualObjects(callbacks, (@[@"layout"]));
    XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], @0);
    XCTAssertFalse(session.desktopFrameReady);
    XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
    [self deliverMirrorImage:session client:client];
    XCTAssertEqualObjects(callbacks, (@[@"layout", @"image"]));
    XCTAssertTrue(session.desktopFrameReady);
    [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testMirrorReconnectKeepsQueuedLayoutAcrossDuplicateNewFBSize {
    for (NSNumber *headless in @[@YES, @NO]) for (NSNumber *corrected in @[@NO, @YES]) @autoreleasepool {
        NSDictionary *catalogue = self.fixture[@"physicalCatalogueRecovery"];
        NSDictionary *native = headless.boolValue ? self.headlessLayouts.lastObject : catalogue[@"all"];
        int w = headless.boolValue ? [native[@"pixelWidth"] intValue] : [catalogue[@"mirrorStartup"][@"correctedWidth"] intValue];
        int h = headless.boolValue ? [native[@"pixelHeight"] intValue] : [catalogue[@"mirrorStartup"][@"correctedHeight"] intValue];
        DesktopSizeSession *old = [DesktopSizeSession new];
        CompanionVNCViewer *viewer = [self connectedMirrorWithSession:old];
        old.frameHandler([self recoveryFrame:CGSizeMake(w,h)]); old.stateHandler(@"Connected", old.snapshot);
        [viewer applyViewportRatio:3 center:CGPointMake(.7,.5)];
        MirrorStartupSession *session = [MirrorStartupSession new];
        __weak CompanionVNCViewer *weak = viewer;
        viewer.connectHandler = ^(NSString *user, NSString *password, BOOL save) {
            [weak prepareConnectionWithSession:session];
        };
        [viewer background]; old.ended = YES; [viewer foregrounded];
        XCTAssertEqual(viewer.session, session);
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
        rfbClient *client = rfbGetClient(8, 3, 4); client->sock = pair[0];
        client->width = corrected.boolValue ? 1600 : w; client->height = corrected.boolValue ? 1200 : h;
        [self startMirrorSession:session client:client];
        XCTAssertTrue([session installDesktopReadService:client]);
        [self deliverLayout:native session:session client:client peer:pair[1]];
        if (corrected.boolValue) {
            [self queueFramebufferResizeOnPeer:pair[1] width:w height:h extendedScreenID:nil];
            XCTAssertTrue([session handleServerMessage:client]);
            XCTAssertEqual(client->width, w); XCTAssertEqual(client->height, h);
        }
        // The layout and any correction are still queued on the main thread.
        [self repeatMirrorSize:session client:client peer:pair[1]];
        [self deliverMirrorImage:session client:client];
        XCTAssertEqual([[viewer valueForKey:@"displayViews"] count], headless.boolValue ? 1u : 2u);
        XCTAssertFalse([[viewer valueForKey:@"restoreViewportPending"] boolValue]);
        XCTAssertFalse(session.displayHandoffInputBlocked);
        XCTAssertTrue(session.desktopFrameReady);
        UIScrollView *canvas = [viewer valueForKey:@"canvas"];
        XCTAssertEqualWithAccuracy(canvas.zoomScale / canvas.minimumZoomScale, 3, .001);
        [viewer stopViewer]; rfbClientCleanup(client); close(pair[1]);
    }
}
- (void)testMirrorCorrectionPreservesCatalogueWhenUnrequestedSelectionMatchesOldSize {
    NSDictionary *all = self.fixture[@"physicalCatalogueRecovery"][@"all"];
    NSDictionary *first = self.fixture[@"monitorLayouts"][@"first"];
    CompanionVNCViewer *viewer = [CompanionVNCViewer new];
    viewer.preventsAutomaticConnection = YES; [viewer loadViewIfNeeded];
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"];
    MirrorStartupSession *session = [MirrorStartupSession new];
    [viewer prepareConnectionWithSession:session];
    __block NSUInteger saves = 0;
    viewer.desktopSizeSelectionHandler = ^(NSInteger preset) { saves++; };
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    rfbClient *client = rfbGetClient(8, 3, 4); client->sock = pair[0];
    client->width = [first[@"pixelWidth"] intValue]; client->height = [first[@"pixelHeight"] intValue];
    [self startMirrorSession:session client:client];
    XCTAssertTrue([session installDesktopReadService:client]);
    for (NSDictionary *row in @[all, all, first]) [self deliverLayout:row session:session client:client peer:pair[1]];
    [self deliverMirrorImage:session client:client];
    XCTAssertEqual([session.desktopDisplayLayout[@"views"] count], 2);
    XCTAssertEqualObjects(session.diagnosticCounters[@"layoutWidth"], @3200);
    XCTAssertTrue(session.displayHandoffInputBlocked);
    XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
    XCTAssertEqual(saves, 0);
    [self queueFramebufferResizeOnPeer:pair[1] width:3200 height:1200 extendedScreenID:@0];
    XCTAssertTrue([session handleServerMessage:client]);
    XCTAssertEqual(client->width, 3200);
    XCTAssertFalse(session.desktopFrameReady);
    [self deliverMirrorImage:session client:client];
    XCTAssertEqual([[viewer valueForKey:@"displayViews"] count], 2);
    XCTAssertFalse(session.displayHandoffInputBlocked);
    XCTAssertEqual(saves, 1);
    [viewer stopViewer]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testMirrorReconcilesMonitorReportsAcrossCorrectionAndPresentation {
    NSDictionary *policy = self.fixture[@"physicalCatalogueRecovery"][@"unrequestedMonitor"];
    XCTAssertEqual([policy[@"timings"] count], 4);
    XCTAssertEqual([policy[@"corrections"] count], 3);
    for (NSString *timing in policy[@"timings"]) {
        for (NSString *correction in policy[@"corrections"]) @autoreleasepool {
            [self checkMirrorReportsAt:timing correction:correction policy:policy];
        }
    }
}
- (void)checkMirrorReportsAt:(NSString *)timing correction:(NSString *)correction policy:(NSDictionary *)policy {
    NSDictionary *all = self.fixture[@"physicalCatalogueRecovery"][@"all"];
    NSDictionary *single = self.fixture[@"monitorLayouts"][policy[@"report"]];
    DesktopSizeSession *old = [DesktopSizeSession new];
    CompanionVNCViewer *viewer = [self connectedMirrorWithSession:old];
    old.displayLayoutHandler(self.twoMonitorLayout);
    old.frameHandler([self recoveryFrame:CGSizeMake(3200, 1200)]);
    old.stateHandler(@"Connected", old.snapshot);
    [viewer applyViewportRatio:3 center:CGPointMake(.7,.5)];
    MirrorStartupSession *session = [MirrorStartupSession new];
    __weak CompanionVNCViewer *weak = viewer;
    viewer.connectHandler = ^(NSString *user, NSString *password, BOOL save) {
        [weak prepareConnectionWithSession:session];
    };
    [viewer background]; old.ended = YES; [viewer foregrounded];
    XCTAssertEqual(viewer.session, session);
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    int peer = pair[1];
    rfbClient *client = rfbGetClient(8, 3, 4); client->sock = pair[0];
    client->width = 1600; client->height = 1200;
    [self startMirrorSession:session client:client];
    XCTAssertTrue([session installDesktopReadService:client]);
    void (^observe)(NSString *) = ^(NSString *step) {
        if (![timing isEqual:step]) return;
        for (int i = 0; i < [policy[@"repeatCount"] intValue]; i++)
            [self deliverLayout:single session:session client:client peer:peer];
        [self drainMirrorCallbacks];
        XCTAssertEqualObjects(session.diagnosticCounters[@"displayLayout"][@"currentDisplayID"], @5);
        XCTAssertEqualObjects(session.diagnosticCounters[@"layoutWidth"], @3200, @"%@ %@", timing, correction);
        XCTAssertEqual([session.desktopDisplayLayout[@"views"] count], 2);
    };
    [self deliverLayout:all session:session client:client peer:peer];
    [self deliverLayout:all session:session client:client peer:peer];
    observe(@"beforeCorrection");
    NSNumber *screen = @{@"zero":@0, @"nonzero":@5}[correction];
    [self queueFramebufferResizeOnPeer:peer width:3200 height:1200 extendedScreenID:screen];
    XCTAssertTrue([session handleServerMessage:client]);
    XCTAssertEqual(client->width, 3200);
    observe(@"afterCorrection");
    [session updatedX:0 y:0 width:3200 height:600];
    observe(@"partialImage");
    [session publishFrame:client]; [self drainMirrorCallbacks];
    XCTAssertFalse(session.desktopFrameReady);
    XCTAssertTrue(session.displayHandoffInputBlocked);
    XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
    [session updatedX:0 y:600 width:3200 height:600];
    [session publishFrame:client]; [self drainMirrorCallbacks];
    observe(@"afterPresentation");
    XCTAssertTrue(session.desktopFrameReady);
    XCTAssertFalse(session.displayHandoffInputBlocked, @"%@ %@", timing, correction);
    XCTAssertEqual([[viewer valueForKey:@"displayViews"] count], 2);
    UIScrollView *canvas = [viewer valueForKey:@"canvas"];
    XCTAssertEqualWithAccuracy(canvas.zoomScale / canvas.minimumZoomScale, 3, .001);
    [viewer stopViewer]; rfbClientCleanup(client); close(peer);
}
- (void)testVirtualStartupKeepsFullSourceUntilRequestedLayout {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    rfbClient *client = rfbGetClient(8, 3, 4); client->sock = pair[0];
    client->width = 3200; client->height = 1200;
    MirrorStartupSession *session = [MirrorStartupSession new];
    session.displayHandoffInputBlocked = YES;
    session.prioritizeVirtualDisplayHandoff = YES;
    [self startMirrorSession:session client:client];
    NSDictionary *all = self.fixture[@"physicalCatalogueRecovery"][@"all"];
    NSDictionary *single = self.fixture[@"monitorLayouts"][@"first"];
    [self deliverLayout:all session:session client:client peer:pair[1]];
    [self deliverLayout:single session:session client:client peer:pair[1]];
    XCTAssertEqualObjects(session.diagnosticCounters[@"layoutWidth"], @3200);
    XCTAssertEqual([session.desktopDisplayLayout[@"views"] count], 2);
    [session setValue:@YES forKey:@"physicalHandoffAtBoundary"]; // The worker finished decoding the full update.
    XCTAssertTrue([session requestDesktopSizePresetForHandoff:2]);
    [self deliverLayout:single session:session client:client peer:pair[1]];
    XCTAssertEqualObjects(session.diagnosticCounters[@"layoutWidth"], @3200);
    XCTAssertFalse(session.desktopFrameReady);
    XCTAssertTrue(session.displayHandoffInputBlocked);
    XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
    [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testRepeatedCataloguePreservesSelectedViewport {
    DesktopSizeSession *old = [DesktopSizeSession new];
    CompanionVNCViewer *viewer = [self connectedMirrorWithSession:old];
    NSDictionary *layout = self.twoMonitorLayout;
    old.displayLayoutHandler(layout);
    old.frameHandler([self recoveryFrame:CGSizeMake(3200, 1200)]);
    old.stateHandler(@"Connected", old.snapshot);
    [viewer selectDisplay:[layout[@"views"] lastObject]];
    [viewer applyViewportRatio:3 center:CGPointMake(.7,.5)];
    CGPoint center = viewer.viewportCenter;
    old.displayLayoutHandler([layout mutableCopy]);
    UIScrollView *canvas = [viewer valueForKey:@"canvas"];
    XCTAssertEqualWithAccuracy(canvas.zoomScale / canvas.minimumZoomScale, 3, .001);
    XCTAssertEqualWithAccuracy(viewer.viewportCenter.x, center.x, .002);
    XCTAssertEqualObjects([viewer valueForKey:@"selectedDisplay"][@"id"], @9);
    [viewer stopViewer];
}
- (void)testMirrorReplacementIgnoresObsoleteFrameUntilCorrectedImage {
    // 2560 x 960 has the same aspect ratio as the corrected 3200 x 1200.
    for (NSNumber *height in @[@1600, @960])
    for (NSNumber *selected in @[@YES, @NO]) for (NSNumber *imageFirst in @[@YES, @NO]) {
        DesktopSizeSession *old = [DesktopSizeSession new];
        CompanionVNCViewer *viewer = [self connectedMirrorWithSession:old];
        NSDictionary *layout = self.twoMonitorLayout;
        old.displayLayoutHandler(layout); old.frameHandler([self recoveryFrame:CGSizeMake(3200, 1200)]);
        old.stateHandler(@"Connected", old.snapshot);
        if (selected.boolValue) [viewer selectDisplay:[layout[@"views"] lastObject]];
        [viewer applyViewportRatio:3 center:CGPointMake(.7,.5)];
        CGPoint center = viewer.viewportCenter;
        UIImageView *display = [viewer valueForKey:@"image"];
        UIImage *prior = display.image;
        MirrorStartupSession *session = [MirrorStartupSession new];
        __weak CompanionVNCViewer *weak = viewer;
        viewer.connectHandler = ^(NSString *user, NSString *password, BOOL save) {
            [weak prepareConnectionWithSession:session];
        };
        [viewer background]; old.ended = YES; [viewer foregrounded];
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
        rfbClient *client = rfbGetClient(8, 3, 4); client->sock = pair[0];
        client->width = 2560; client->height = height.intValue;
        [self startMirrorSession:session client:client];
        XCTAssertTrue([session installDesktopReadService:client]);
        if (imageFirst.boolValue) [self deliverMirrorImage:session client:client];
        [self deliverLayout:self.fixture[@"physicalCatalogueRecovery"][@"all"] session:session client:client peer:pair[1]];
        [self drainMirrorCallbacks];
        if (!imageFirst.boolValue) [self deliverMirrorImage:session client:client];
        [self queueFramebufferResizeOnPeer:pair[1] width:3200 height:1200 extendedScreenID:@0];
        XCTAssertTrue([session handleServerMessage:client]);
        [self drainMirrorCallbacks];
        XCTAssertEqual(client->width, 3200);
        XCTAssertTrue(session.displayHandoffInputBlocked);
        XCTAssertTrue([[viewer valueForKey:@"restoreViewportPending"] boolValue]);
        XCTAssertEqual(display.image, prior);
        [self deliverMirrorImage:session client:client];
        XCTAssertFalse([[viewer valueForKey:@"restoreViewportPending"] boolValue]);
        XCTAssertFalse(session.displayHandoffInputBlocked);
        XCTAssertEqualObjects([viewer valueForKey:@"selectedDisplay"][@"id"], selected.boolValue ? @9 : nil);
        UIScrollView *canvas = [viewer valueForKey:@"canvas"];
        XCTAssertEqualWithAccuracy(canvas.zoomScale / canvas.minimumZoomScale, 3, .001);
        XCTAssertEqualWithAccuracy(viewer.viewportCenter.x, center.x, .002);
        [viewer stopViewer]; rfbClientCleanup(client); close(pair[1]);
    }
}
- (void)testNativeMirrorResumeTransportFailureRetriesWithoutVirtualRelease {
    [self checkMirrorRetryAfterFailure:110];
    [self checkMirrorRetryAfterFailure:118];
}
- (void)checkMirrorRetryAfterFailure:(NSInteger)stage {
    DesktopSizeSession *old = [DesktopSizeSession new];
    CompanionVNCViewer *viewer = [self connectedMirrorWithSession:old];
    old.frameHandler([self recoveryFrame:CGSizeMake(3200,1200)]);
    old.stateHandler(@"Connected", old.snapshot);
    __block NSUInteger attempts = 0;
    __weak CompanionVNCViewer *weak = viewer;
    viewer.connectHandler = ^(NSString *user, NSString *password, BOOL save) {
        attempts++;
        XCTAssertEqual(weak.mirrorRetirementDelay, 0);
        XCTAssertEqualObjects(user, @"synthetic");
        XCTAssertEqualObjects(password, @"transient");
        [weak prepareConnection];
    };
    [viewer background]; old.ended = YES; [viewer foregrounded];
    XCTAssertEqual(attempts, 1);
    [viewer showConnectionFailureStage:stage];
    if (stage == 110) {
        // Model the restored form without accessing saved credentials.
        [viewer setValue:@"synthetic" forKeyPath:@"username.text"];
        [viewer setValue:@"transient" forKeyPath:@"password.text"];
    } else {
        // Display verification retains a private login for the retry.
        XCTAssertEqualObjects([viewer valueForKeyPath:@"password.text"], @"");
    }
    [viewer connectionAction];
    XCTAssertEqual(attempts, 2);
    XCTAssertEqual(viewer.mirrorRetirementDelay, 0);
    [viewer stopViewer];
}
- (void)testVerifiedVirtualFallbackResumesInsteadOfSavedMirror {
    UIImage *image = [self recoveryFrame:CGSizeMake(2560,1600)];
    for (NSNumber *stillVirtual in @[@YES, @NO]) {
        DesktopSizeSession *old = [DesktopSizeSession new];
        CompanionVNCViewer *viewer = [self connectedMirrorWithSession:old];
        __weak CompanionVNCViewer *weak = viewer;
        __block NSUInteger attempts = 0, saves = 0;
        viewer.desktopSizeSelectionHandler = ^(NSInteger preset) { saves++; };
        viewer.connectHandler = ^(NSString *user, NSString *password, BOOL save) {
            attempts++;
            [weak prepareConnectionWithSession:[DesktopSizeSession new]];
        };
        viewer.restoredDesktopSizePreset = 4;
        [viewer setValue:@(CompanionVNCDisplayHandoffPhaseWaitingForResize) forKeyPath:@"displayHandoff.phase"];
        [viewer setValue:@4 forKeyPath:@"displayHandoff.targetPreset"];
        [viewer setValue:@0 forKeyPath:@"displayHandoff.previousPreset"];
        old.snapshot = @{@"probeRequestWritten": @YES};
        [viewer finishDisplayModeAttemptWithFailure:117];
        DesktopSizeSession *working = (id)viewer.session;
        working.usable = YES; working.snapshot = self.acceptedSnapshot;
        working.frameHandler(image); working.stateHandler(@"Connected", working.snapshot);
        XCTAssertEqual(viewer.restoredDesktopSizePreset, 0);
        XCTAssertEqual(viewer.verifiedVirtualDesktopSizePreset, CompanionVNCDesktopBalanced);
        [viewer background]; working.ended = YES; [viewer foregrounded];
        DesktopSizeSession *next = (id)viewer.session;
        XCTAssertEqual(attempts, 2);
        XCTAssertEqual(next.replacementVirtualDisplayPreset, CompanionVNCDesktopBalanced);
        XCTAssertTrue(CGSizeEqualToSize(next.replacementVirtualDisplayPixels, image.size));
        XCTAssertFalse([viewer beginPendingDisplayCleanupIfNeeded:NO]);
        XCTAssertTrue(next.displayHandoffInputBlocked);
        next.available = next.usable = YES;
        if (!stillVirtual.boolValue) {
            next.snapshot = self.physicalSnapshot;
            next.stateHandler(@"Connected", next.snapshot);
            XCTAssertEqual(next.lastPreset, CompanionVNCDesktopBalanced);
            XCTAssertTrue(next.displayHandoffInputBlocked);
        }
        next.snapshot = self.acceptedSnapshot;
        next.frameHandler(image); next.stateHandler(@"Connected", next.snapshot);
        XCTAssertEqual(next.requests, stillVirtual.boolValue ? 0 : 1);
        XCTAssertFalse(next.displayHandoffInputBlocked);
        XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.phase"], @(CompanionVNCDisplayHandoffPhaseCompleted));
        XCTAssertEqual(viewer.restoredDesktopSizePreset, 0);
        XCTAssertEqual(saves, 0);
        [viewer stopViewer];
    }
}
- (void)testMirrorCorrectionRestoresSavedMonitorWithoutAnotherReport {
    for (NSNumber *screenID in self.fixture[@"headlessDesktop"][@"mirrorCorrectionScreenIDs"])
        [self checkMirrorViewerCorrection:screenID resume:NO layout:self.fixture[@"physicalCatalogueRecovery"][@"all"]];
}
- (void)testMirrorRetainsZeroCurrentIDCatalogueOnlyWithIndependentSizeCorrection {
    NSDictionary *layout = self.fixture[@"monitorLayouts"][@"all"];
    [self checkMirrorViewerCorrection:nil resume:NO layout:layout];
    [self checkMirrorViewerCorrection:@5 resume:NO layout:layout];
}
- (void)testMirrorForegroundReplacementVerifiesCorrectedImageWithoutSaving {
    [self checkMirrorViewerCorrection:@0 resume:YES layout:self.fixture[@"physicalCatalogueRecovery"][@"all"]];
}
- (void)checkMirrorViewerCorrection:(NSNumber *)screenID resume:(BOOL)resume layout:(NSDictionary *)layout {
    NSDictionary *catalogue = self.fixture[@"physicalCatalogueRecovery"];
    NSDictionary *policy = catalogue[@"mirrorStartup"];
    CompanionVNCViewer *viewer = [CompanionVNCViewer new];
    viewer.preventsAutomaticConnection = YES;
    [viewer loadViewIfNeeded]; [viewer setValue:@YES forKey:@"foreground"];
    MirrorStartupSession *session = [MirrorStartupSession new];
    __block NSUInteger attempts = 0, saves = 0;
    viewer.desktopSizeSelectionHandler = ^(NSInteger preset) { saves++; };
    if (resume) {
        [viewer setValue:@(CompanionVNCDisplayHandoffPhaseCompleted) forKeyPath:@"displayHandoff.phase"];
        MirrorStartupSession *old = [MirrorStartupSession new];
        [viewer prepareConnectionWithSession:old];
        for (NSString *key in @[@"running", @"established", @"inputReady", @"baselinePresented"])
            [old setValue:@YES forKey:key];
        id<DesktopLoginRecoveryTesting> login = [viewer valueForKey:@"credentialState"];
        [login editWithUsername:@"synthetic" password:@"transient" remember:NO]; [login beginLogin]; [login authenticated];
        __weak CompanionVNCViewer *weak = viewer;
        viewer.connectHandler = ^(NSString *name, NSString *password, BOOL remember) {
            attempts++; [weak prepareConnectionWithSession:session];
        };
        [viewer background];
        [old setValue:@NO forKey:@"running"]; [old setValue:@NO forKey:@"established"];
        [viewer foregrounded];
        XCTAssertEqual(attempts, 1);
        XCTAssertEqual(viewer.session, session);
    } else {
        [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"];
        viewer.restoredDisplayID = policy[@"savedDisplayID"];
        [viewer prepareConnectionWithSession:session];
    }
    XCTAssertTrue(session.displayHandoffInputBlocked);
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    rfbClient *client = rfbGetClient(8, 3, 4); client->sock = pair[0];
    client->width = [policy[@"initialWidth"] intValue]; client->height = [policy[@"initialHeight"] intValue];
    [self startMirrorSession:session client:client];
    XCTAssertTrue([session installDesktopReadService:client]);
    // Keep the old layout callbacks queued across the correction.
    for (int i = 0; i < [policy[@"reportsBeforeCorrection"] intValue]; i++)
        [self deliverLayout:layout session:session client:client peer:pair[1]];
    int w = [policy[@"correctedWidth"] intValue], h = [policy[@"correctedHeight"] intValue];
    if ([layout isEqual:self.fixture[@"monitorLayouts"][@"all"]]) {
        // ID zero in the Apple header does not authorize an RFB zero-ID resize.
        [self queueFramebufferResizeOnPeer:pair[1] width:w height:h extendedScreenID:@0];
        XCTAssertTrue([session handleServerMessage:client]);
        XCTAssertEqual(client->width, [policy[@"initialWidth"] intValue]);
        XCTAssertEqual(client->height, [policy[@"initialHeight"] intValue]);
        XCTAssertFalse(session.desktopFrameReady);
    }
    [self queueFramebufferResizeOnPeer:pair[1] width:w height:h extendedScreenID:screenID];
    XCTAssertTrue([session handleServerMessage:client]);
    XCTAssertEqual(client->width, w); XCTAssertEqual(client->height, h);
    XCTAssertEqualObjects(policy[@"reportsAfterCorrection"], @0);
    XCTAssertFalse(session.desktopFrameReady);
    XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
    if (client->width == w && client->height == h) {
        [session updatedX:0 y:0 width:w height:h];
        [session publishFrame:client];
        [self drainMirrorCallbacks];
        XCTAssertEqual([[viewer valueForKey:@"displayViews"] count], 2);
        XCTAssertEqual([session.desktopDisplayLayout[@"views"] count], 2);
        NSArray *items = [viewer displayMenuSections].firstObject[@"items"];
        XCTAssertEqualObjects([items valueForKey:@"kind"], (@[@"virtualDisplay", @"mirrorDisplay", @"displays"]));
        XCTAssertFalse(session.displayHandoffInputBlocked);
        if (resume) {
            XCTAssertEqual(attempts, 1); XCTAssertEqual(saves, 0);
            XCTAssertTrue(session.desktopFrameReady);
            XCTAssertTrue([session tryClickX:w-1 y:0 mask:1]);
        } else {
            XCTAssertEqualObjects([viewer valueForKey:@"pendingStreamDisplayID"], policy[@"savedDisplayID"]);
            XCTAssertNil(viewer.restoredDisplayID);
        }
    }
    [viewer stopViewer]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testVirtualStartupSameSizeModeFlipRequiresFreshVirtualPixelsBeforeOriginalDeadline {
    NSDictionary *physical = self.fixture[@"layoutCases"][0], *virtual = self.fixture[@"layoutCases"][1];
    for (NSNumber *returnsToVirtual in @[@NO, @YES]) {
        [self withVirtualStartupSession:^(CompanionVNCSession *session, rfbClient *client, int peer, NSDictionary *serverInit) {
            int width = [virtual[@"pixelWidth"] intValue], height = [virtual[@"pixelHeight"] intValue], half = height / 2;
            [self queueFramebufferResizeOnPeer:peer width:width height:height extendedScreenID:nil];
            XCTAssertTrue([session handleServerMessage:client]);
            [self deliverLayout:virtual session:session client:client peer:peer];
            double deadline = [[session valueForKey:@"virtualStartupDeadline"] doubleValue];
            XCTAssertGreaterThan(deadline, NSProcessInfo.processInfo.systemUptime);
            [session updatedX:0 y:0 width:width height:half];
            XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], @(width * half));

            [self deliverLayout:physical session:session client:client peer:peer];
            XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], @0);
            [session updatedX:0 y:half width:width height:height - half];
            [session publishFrame:client];
            XCTAssertFalse([[session valueForKey:@"framePending"] boolValue], @"Halves from different displays cannot form one image");
            [session updatedX:0 y:0 width:width height:half];
            [session publishFrame:client];
            XCTestExpectation *drained = [self expectationWithDescription:@"Physical frame delivery checked"];
            dispatch_async(dispatch_get_main_queue(), ^{ [drained fulfill]; });
            [self waitForExpectations:@[drained] timeout:2];
            XCTAssertEqualObjects(session.diagnosticCounters[@"presentedFrames"], @0);
            XCTAssertFalse([session shouldYieldForDisplayHandoff:client]);
            XCTAssertFalse([session requestDesktopSizePresetForHandoff:2]);
            XCTAssertEqualObjects([session valueForKey:@"virtualStartupDeadline"], @(deadline));
            XCTAssertTrue([session maintainDesktopBaseline:client now:deadline - 0.25]);

            if (returnsToVirtual.boolValue) {
                [self deliverLayout:virtual session:session client:client peer:peer];
                XCTAssertEqualObjects([session valueForKey:@"virtualStartupDeadline"], @(deadline));
                XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], @0);
                [session updatedX:0 y:0 width:width height:height];
                [self assertFirstHandoffFramePresented:session client:client];
                XCTAssertEqualObjects([session valueForKey:@"virtualStartupDeadline"], @0);
            } else {
                XCTAssertFalse([session maintainDesktopBaseline:client now:deadline]);
                XCTAssertEqualObjects(session.diagnosticCounters[@"failureStage"], @102);
            }
        }];
    }
}
- (void)testVirtualStartupKeepsOneDeadlineThroughPhysicalMetadataAndLateSizeCorrection {
    NSDictionary *source = self.fixture[@"layoutCases"][2];
    NSDictionary *physical = self.fixture[@"layoutCases"][0];
    for (NSNumber *presentInTime in @[@YES, @NO]) {
        [self withVirtualStartupSession:^(CompanionVNCSession *session, rfbClient *client, int peer, NSDictionary *serverInit) {
            XCTAssertNotEqualObjects(serverInit[@"pixelHeight"], source[@"pixelHeight"]);
            [self deliverLayout:source session:session client:client peer:peer];
            double deadline = [[session valueForKey:@"virtualStartupDeadline"] doubleValue];
            for (NSDictionary *announcement in @[physical, source, source]) {
                [self deliverLayout:announcement session:session client:client peer:peer];
                XCTAssertEqualObjects(session.diagnosticCounters[@"layoutVirtual"], announcement[@"virtual"]);
                XCTAssertEqualObjects([session valueForKey:@"virtualStartupDeadline"], @(deadline));
            }

            XCTAssertTrue([session maintainDesktopBaseline:client now:deadline - 1]);
            [self queueFramebufferResizeOnPeer:peer width:[source[@"pixelWidth"] intValue] height:[source[@"pixelHeight"] intValue] extendedScreenID:nil];
            XCTAssertTrue([session handleServerMessage:client]);
            XCTAssertEqual(client->height, [source[@"pixelHeight"] intValue]);
            XCTAssertEqualObjects([session valueForKey:@"virtualStartupDeadline"], @(deadline));
            [session updatedX:0 y:0 width:client->width height:client->height - 1];
            XCTAssertTrue([session maintainDesktopBaseline:client now:deadline - 0.25]);
            XCTAssertFalse(session.desktopFrameReady);
            [session updatedX:0 y:client->height - 1 width:client->width height:1];
            if (presentInTime.boolValue) {
                [self assertFirstHandoffFramePresented:session client:client];
                NSLock *lock = [session valueForKey:@"lock"];
                [lock lock];
                BOOL expired = [session expireVirtualStartupIfNeededLocked:deadline];
                [lock unlock];
                XCTAssertFalse(expired);
                XCTAssertEqualObjects(session.diagnosticCounters[@"failureStage"], @0);
                XCTAssertTrue(session.desktopFrameReady);
            } else {
                [session publishFrame:client];
                XCTAssertTrue([[session valueForKey:@"framePending"] boolValue]);
                XCTAssertFalse([session maintainDesktopBaseline:client now:deadline]);
                XCTestExpectation *drained = [self expectationWithDescription:@"Queued frame handled after expiry"];
                dispatch_async(dispatch_get_main_queue(), ^{ [drained fulfill]; });
                [self waitForExpectations:@[drained] timeout:2];
                XCTAssertFalse(session.desktopFrameReady);
                XCTAssertEqualObjects(session.diagnosticCounters[@"failureStage"], @102);
                XCTAssertEqualObjects(session.diagnosticCounters[@"presentedFrames"], @0);
            }
        }];
    }
}
- (void)testVirtualStartupWatchdogInterruptsABlockedSubscriptionWrite {
    double budget = [self.fixture[@"displayModeHandoffPolicy"][@"confirmedVirtualStartupImage"][@"presentationDeadlineSeconds"] doubleValue];
    [self withVirtualStartupSession:^(CompanionVNCSession *session, rfbClient *client, int peer, NSDictionary *layout) {
        XCTAssertTrue([session registerSocket:client->sock]);
        int yes = 1;
        XCTAssertEqual(setsockopt(client->sock, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes)), 0);
        uint8_t padding[4096] = {0};
        while (send(client->sock, padding, sizeof(padding), MSG_DONTWAIT) > 0) {}
        while (send(client->sock, padding, 1, MSG_DONTWAIT) > 0) {}
        XCTAssertEqual(errno, EWOULDBLOCK);

        [self deliverLayout:layout session:session client:client peer:peer];
        double deadline = [[session valueForKey:@"virtualStartupDeadline"] doubleValue];
        XCTestExpectation *finished = [self expectationWithDescription:@"Blocked subscription write interrupted"];
        dispatch_group_t writer = dispatch_group_create();
        dispatch_group_async(writer, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            XCTAssertFalse([session configureDesktopUpdates:client]);
            XCTAssertGreaterThanOrEqual(NSProcessInfo.processInfo.systemUptime, deadline);
            [finished fulfill];
        });
        XCTWaiterResult result = [XCTWaiter waitForExpectations:@[finished] timeout:budget + 3];
        XCTAssertEqual(result, XCTWaiterResultCompleted);
        if (result != XCTWaiterResultCompleted) shutdown(client->sock, SHUT_RDWR);
        dispatch_group_wait(writer, DISPATCH_TIME_FOREVER);
        XCTAssertEqualObjects(session.diagnosticCounters[@"failureStage"], @102);
        XCTAssertEqualObjects(session.diagnosticCounters[@"presentedFrames"], @0);
    }];
}
- (void)testVirtualStartupFrameRetiredDuringPresentationKeepsTheOriginalDeadline {
    NSDictionary *newLayout = self.fixture[@"layoutCases"][2];
    [self withVirtualStartupSession:^(CompanionVNCSession *session, rfbClient *client, int peer, NSDictionary *layout) {
        [self deliverLayout:layout session:session client:client peer:peer];
        NSNumber *deadline = [session valueForKey:@"virtualStartupDeadline"];
        XCTestExpectation *changed = [self expectationWithDescription:@"Layout changed during frame callback"];
        __weak CompanionVNCSession *owner = session;
        session.frameHandler = ^(UIImage *image) {
            [self deliverLayout:newLayout session:owner client:client peer:peer];
            [changed fulfill];
        };
        [session updatedX:0 y:0 width:client->width height:client->height];
        [session publishFrame:client];
        [self waitForExpectations:@[changed] timeout:2];
        session.frameHandler = nil;
        XCTAssertEqualObjects(session.diagnosticCounters[@"presentedFrames"], @0);
        XCTAssertEqualObjects([session valueForKey:@"virtualStartupDeadline"], deadline);
        XCTAssertFalse(session.desktopFrameReady);
    }];
}
- (void)testVirtualStartupAcceptsScreenIDZeroSizeCorrectionAfterVirtualLayout {
    NSNumber *screenID = self.fixture[@"displayModeHandoffPolicy"][@"virtualLayoutFirstSizeCorrectionScreenID"];
    XCTAssertEqualObjects(screenID, @0);
    [self assertVirtualStartupAfterLayoutWithExtendedScreenID:screenID];
}
- (void)assertVirtualStartupAfterLayoutWithExtendedScreenID:(NSNumber *)screenID {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    NSDictionary *source = self.fixture[@"rotatedVirtualPresetLayout"];
    int width = [source[@"pixelWidth"] intValue], height = [source[@"pixelHeight"] intValue];
    rfbClient *client = rfbGetClient(8, 3, 4);
    client->sock = pair[0]; client->width = width; client->height = height + 40;
    CompanionVNCSession *session = [CompanionVNCSession new];
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer"]) [session setValue:@YES forKey:key];
    session.displayHandoffInputBlocked = YES;
    session.prioritizeVirtualDisplayHandoff = YES;
    XCTAssertTrue([session installDesktopReadService:client]);

    [session updatedX:0 y:0 width:1 height:1];
    [self deliverLayout:source session:session client:client peer:pair[1]];
    XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], @0);
    [session updatedX:0 y:0 width:client->width height:client->height];
    [self queueFramebufferResizeOnPeer:pair[1] width:width height:height extendedScreenID:screenID];
    XCTAssertFalse([session shouldYieldForDisplayHandoff:client], @"The owner must read the pending size correction");
    [session publishFrame:client];
    XCTAssertFalse([[session valueForKey:@"framePending"] boolValue], @"The old image cannot complete startup");
    XCTAssertFalse([session requestDesktopSizePresetForHandoff:1]);

    XCTAssertTrue([session handleServerMessage:client]);
    XCTAssertEqual(client->height, height);
    XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], @0);
    XCTAssertFalse([session tryClickX:1 y:1 mask:1]);
    [session updatedX:0 y:0 width:width height:height - 1];
    XCTAssertFalse([session shouldYieldForDisplayHandoff:client]);
    XCTAssertFalse([session requestDesktopSizePresetForHandoff:1]);
    [session updatedX:0 y:height - 1 width:width height:1];
    XCTAssertTrue([session shouldYieldForDisplayHandoff:client]);
    XCTestExpectation *fresh = [self expectationWithDescription:@"Complete frame matching the reported virtual layout"];
    session.frameHandler = ^(UIImage *image) {
        XCTAssertEqual(CGImageGetWidth(image.CGImage), (size_t)width);
        XCTAssertEqual(CGImageGetHeight(image.CGImage), (size_t)height);
        [fresh fulfill];
    };
    [session publishFrame:client]; [self waitForExpectations:@[fresh] timeout:2];
    XCTAssertEqualObjects(session.diagnosticCounters[@"presentedFrames"], @1);
    XCTAssertTrue([session requestDesktopSizePresetForHandoff:1], @"A different preset is allowed after the source frame");
    [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testVirtualReplacementKeepsReadingUntilCoverageMatchesTheLayout {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    CompanionVNCSession *session = [CompanionVNCSession new];
    NSDictionary *rotated = self.fixture[@"rotatedVirtualPresetLayout"];
    int width = [rotated[@"pixelWidth"] intValue], height = [rotated[@"pixelHeight"] intValue];
    rfbClient *client = rfbGetClient(8, 3, 4);
    client->sock = pair[0]; client->width = width; client->height = height;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    for (NSString *key in @[@"running", @"established", @"appleGestureServer"]) [session setValue:@YES forKey:key];
    session.displayHandoffInputBlocked = YES;
    session.prioritizeVirtualDisplayHandoff = YES;
    session.replacementVirtualDisplayPreset = [rotated[@"preset"] integerValue];
    __block BOOL previewDelivered = NO;
    session.frameHandler = ^(UIImage *image) { previewDelivered = YES; };
    [session updatedX:0 y:0 width:width height:height];
    [session publishFrame:client];
    XCTAssertTrue([[session valueForKey:@"framePending"] boolValue]);
    [self deliverLayout:rotated session:session client:client peer:pair[1]];
    XCTAssertTrue(session.waitingForReplacementVirtualImage);
    NSNumber *imageStarted = [session valueForKey:@"virtualImageStarted"];
    XCTestExpectation *drained = [self expectationWithDescription:@"Queued preview callback was handled"];
    dispatch_async(dispatch_get_main_queue(), ^{ [drained fulfill]; });
    [self waitForExpectations:@[drained] timeout:2];
    XCTAssertFalse(previewDelivered);

    // An in-flight resize can still apply the old orientation after matching metadata.
    client->width = height; client->height = width;
    XCTAssertTrue([session allocate:client]);
    [session updatedX:0 y:0 width:client->width height:client->height];
    XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], session.diagnosticCounters[@"baselineExpectedPixels"]);
    [self queueFramebufferResizeOnPeer:pair[1] width:width height:height extendedScreenID:nil];
    XCTAssertFalse([session shouldYieldForDisplayHandoff:client], @"Old pixels must not block the queued resize");
    [session publishFrame:client];
    XCTAssertFalse(session.desktopFrameReady);
    XCTAssertFalse([[session valueForKey:@"framePending"] boolValue]);

    XCTAssertTrue([session handleServerMessage:client]);
    XCTAssertEqual(client->width, width);
    XCTAssertEqual(client->height, height);
    XCTAssertEqualObjects([session valueForKey:@"virtualImageStarted"], imageStarted);
    XCTAssertFalse([session shouldYieldForDisplayHandoff:client]);
    [session updatedX:0 y:0 width:width height:height];
    XCTAssertTrue([session shouldYieldForDisplayHandoff:client]);
    XCTestExpectation *fresh = [self expectationWithDescription:@"The queued resize allows a fresh portrait frame"];
    session.frameHandler = ^(UIImage *image) {
        XCTAssertEqual(CGImageGetWidth(image.CGImage), (size_t)width);
        XCTAssertEqual(CGImageGetHeight(image.CGImage), (size_t)height);
        [fresh fulfill];
    };
    [session setValue:@0 forKey:@"lastFrame"];
    [session publishFrame:client];
    [self waitForExpectations:@[fresh] timeout:2];
    XCTAssertTrue(session.desktopFrameReady);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeRequests"], @0);
    [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testWrongSizeCompleteFrameCannotBypassTheVirtualFirstImageDeadline {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    CompanionVNCSession *session = [CompanionVNCSession new];
    rfbClient *client = rfbGetClient(8, 3, 4);
    client->sock = pair[0]; client->width = 1600; client->height = 1600;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    [self deliverLayout:self.fixture[@"layoutCases"][0] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running", @"established", @"inputReady", @"appleGestureServer"]) [session setValue:@YES forKey:key];
    XCTAssertTrue([session requestDesktopSizeWidth:440 height:956]);
    [session setValue:@NO forKey:@"releaseInputRequested"];
    XCTAssertTrue([session processDesktopSizeChange:client]);
    [self deliverLayout:self.fixture[@"layoutCases"][3] session:session client:client peer:pair[1]];
    double started = [[session valueForKey:@"virtualImageStarted"] doubleValue];
    XCTAssertGreaterThan(started, 0);
    [self deliverLayout:self.fixture[@"layoutCases"][2] session:session client:client peer:pair[1]];
    [session updatedX:0 y:0 width:1600 height:1200];
    [session publishFrame:client];
    XCTAssertEqualObjects(session.diagnosticCounters[@"baselineReceivedPixels"], @1920000);
    XCTAssertEqualObjects(session.diagnosticCounters[@"baselineExpectedPixels"], @1920000);
    XCTAssertEqualWithAccuracy([[session valueForKey:@"virtualImageLastProgress"] doubleValue], started, 0.00001);
    XCTAssertFalse(session.desktopFrameReady);
    XCTAssertFalse([session maintainDesktopBaseline:client now:started + 8]);
    XCTAssertEqualObjects(session.diagnosticCounters[@"failureStage"], @102, @"An in-session resize timeout offers normal reconnect recovery");
    [session finish:@"Disconnected"]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testHandoffOnlyResizeCannotBypassOtherNativeReadinessGates {
    for (NSString *blocked in @[@"none",@"paused",@"stopping",@"reviewInputSuspended",@"interruptionInputSuspended",@"localPointerInteractionActive",@"coverageLayoutValid"]) {
        CompanionVNCSession *session=[CompanionVNCSession new];
        for (NSString *key in @[@"running",@"established",@"inputReady",@"baselinePresented",@"appleGestureServer",@"coverageLayoutValid"]) [session setValue:@YES forKey:key];
        session.displayHandoffInputBlocked=YES;
        if (![blocked isEqualToString:@"none"]) [session setValue:@(![blocked isEqualToString:@"coverageLayoutValid"]) forKey:[blocked isEqualToString:@"localPointerInteractionActive"]?@"_localPointerInteractionActive":blocked];
        XCTAssertFalse([session requestDesktopSizePreset:2]);
        XCTAssertEqual([session requestDesktopSizePresetForHandoff:2],[blocked isEqualToString:@"none"],@"%@",blocked);
        XCTAssertFalse([session tryClickX:1 y:1 mask:1]); XCTAssertFalse(session.composedTextReady);
        XCTAssertTrue(session.displayHandoffInputBlocked); [session setValue:@NO forKey:@"running"]; [session stop];
    }
}
- (void)testVirtualLayoutCanArriveAfterTwelveSecondsWithoutTimeoutOrOldPixelAcceptance {
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
    CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
    client->sock=pair[0]; client->width=1600; client->height=1600;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    [self deliverLayout:self.fixture[@"layoutCases"][0] session:session client:client peer:pair[1]];
    for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
    XCTAssertTrue([session requestDesktopSizeWidth:440 height:956]);
    [session setValue:@NO forKey:@"releaseInputRequested"]; XCTAssertTrue([session processDesktopSizeChange:client]);
    uint8_t bytes[196]; XCTAssertEqual(recv(pair[1],bytes,196,MSG_WAITALL),196);
    [session setValue:@(NSProcessInfo.processInfo.systemUptime-12.3) forKey:@"desktopResizeStarted"];
    XCTAssertTrue([session processDesktopSizeChange:client]); XCTAssertEqualObjects(session.diagnosticCounters[@"probeOutcome"],@1);
    XCTAssertEqualObjects(session.diagnosticCounters[@"probeTimedOut"],@0);
    [self deliverLayout:self.fixture[@"layoutCases"][3] session:session client:client peer:pair[1]];
    XCTAssertFalse(session.connected); XCTAssertEqualObjects(session.diagnosticCounters[@"probeAccepted"],@0);
    double now = NSProcessInfo.processInfo.systemUptime;
    [session setValue:@(now - 12) forKey:@"virtualImageStarted"];
    XCTAssertTrue([session maintainDesktopBaseline:client now:now]);
    XCTestExpectation *fresh=[self expectationWithDescription:@"late-in-budget virtual frame"];
    session.frameHandler=^(UIImage *image){[fresh fulfill];};
    [session updatedX:0 y:0 width:1200 height:2600]; [session publishFrame:client]; [self waitForExpectations:@[fresh] timeout:2];
    XCTAssertTrue(session.connected); XCTAssertEqualObjects(session.diagnosticCounters[@"probeOutcome"],@2);
    session.frameHandler=nil; [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
}
- (void)testLateVirtualResultIsBoundedAndInterruptionPermanentlyCancelsItsWindow {
    for (NSString *condition in @[@"within",@"expired",@"interrupted"]) {
        int pair[2]; XCTAssertEqual(socketpair(AF_UNIX,SOCK_STREAM,0,pair),0);
        CompanionVNCSession *session=[CompanionVNCSession new]; rfbClient *client=rfbGetClient(8,3,4);
        client->sock=pair[0]; client->width=1600; client->height=1600;
        [session configureClient:client]; XCTAssertTrue([session allocate:client]);
        [self deliverLayout:self.fixture[@"layoutCases"][0] session:session client:client peer:pair[1]];
        for (NSString *key in @[@"running",@"established",@"inputReady",@"appleGestureServer"]) [session setValue:@YES forKey:key];
        XCTAssertTrue([session requestDesktopSizeWidth:440 height:956]);
        [session setValue:@NO forKey:@"releaseInputRequested"]; XCTAssertTrue([session processDesktopSizeChange:client]);
        uint8_t bytes[196]; XCTAssertEqual(recv(pair[1],bytes,196,MSG_WAITALL),196);
        [session setValue:@(NSProcessInfo.processInfo.systemUptime-([condition isEqualToString:@"expired"]?31:21)) forKey:@"desktopResizeStarted"];
        XCTAssertTrue([session processDesktopSizeChange:client]); XCTAssertEqualObjects(session.diagnosticCounters[@"probeOutcome"],@3);
        if ([condition isEqualToString:@"interrupted"]) { [session suspendInputForInterruption]; [session resumeInputAfterInterruption]; }
        [self deliverLayout:self.fixture[@"layoutCases"][3] session:session client:client peer:pair[1]];
        if ([condition isEqualToString:@"within"]) {
            XCTAssertEqualObjects(session.diagnosticCounters[@"probeOutcome"],@1); XCTAssertFalse(session.connected);
            XCTestExpectation *fresh=[self expectationWithDescription:@"reconciled late exact frame"];
            session.frameHandler=^(UIImage *image){[fresh fulfill];};
            [session updatedX:0 y:0 width:1200 height:2600]; [session publishFrame:client]; [self waitForExpectations:@[fresh] timeout:2];
            XCTAssertEqualObjects(session.diagnosticCounters[@"probeOutcome"],@2); XCTAssertTrue(session.connected);
        } else { XCTAssertEqualObjects(session.diagnosticCounters[@"probeOutcome"],@3); }
        session.frameHandler=nil; [session setValue:@NO forKey:@"running"]; [session stop]; rfbClientCleanup(client); close(pair[1]);
    }
}
- (void)testFailureDetachesIntentionalStopCallbacksAndRetryKeepsTargetAndTransientLogin {
    CompanionVNCViewer *viewer=[CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    id<DesktopLoginRecoveryTesting> login=[viewer valueForKey:@"credentialState"];
    [login editWithUsername:@"synthetic" password:@"transient" remember:NO]; [login beginLogin]; [login authenticated];
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"]; [viewer setValue:@YES forKeyPath:@"displayHandoff.fullRestart"];
    [viewer setValue:@0 forKeyPath:@"displayHandoff.targetPreset"]; [viewer setValue:@2 forKeyPath:@"displayHandoff.previousPreset"];
    [viewer prepareConnection]; CompanionVNCSession *owner=viewer.session;
    void (^queued)(NSString *,NSDictionary *)=owner.stateHandler;
    [viewer showConnectionFailureStage:116]; NSString *failure=[viewer valueForKey:@"loginIssueDetails"];
    queued(@"Disconnected",@{@"failureStage":@0});
    XCTAssertEqualObjects([viewer valueForKey:@"loginIssueDetails"],failure); XCTAssertNil(owner.stateHandler);
    XCTAssertEqualObjects([viewer valueForKey:@"lastConnectionFailure"][@"displayModeFailureStage"],@116);
    __block NSUInteger connects=0;
    viewer.connectHandler=^(NSString *user,NSString *password,BOOL remember){
        connects++; XCTAssertEqualObjects(user,@"synthetic"); XCTAssertEqualObjects(password,@"transient"); XCTAssertFalse(remember);
    };
    UIButton *retry=[viewer valueForKey:@"connect"]; XCTAssertTrue(retry.enabled);
    XCTAssertEqualObjects([retry titleForState:UIControlStateNormal],@"Try Again");
    [viewer connectionAction]; XCTAssertEqual(connects,1); XCTAssertEqual(viewer.mirrorRetirementDelay,16);
    XCTAssertEqualObjects([viewer valueForKey:@"lastConnectionFailure"][@"displayModeFailureStage"],@116);
    viewer.connectHandler=nil; [viewer stopViewer]; XCTAssertNil([login loginForResume]);
}

- (void)testFailedDisplayModeRetryPreservesTargetAndTransientLogin {
    for (NSDictionary *failure in @[@{@"target":@0,@"stage":@116}, @{@"target":@0,@"stage":@118},
                                    @{@"target":@2,@"stage":@117}, @{@"target":@2,@"stage":@118}]) {
        CompanionVNCViewer *viewer=[CompanionVNCViewer new]; [viewer loadViewIfNeeded];
        DesktopSizeSession *session=[DesktopSizeSession new]; session.usable=YES; session.available=YES;
        viewer.session=session;
        id<DesktopLoginRecoveryTesting> login=[viewer valueForKey:@"credentialState"];
        [login editWithUsername:@"synthetic" password:@"transient" remember:NO]; [login beginLogin]; [login authenticated];
        UIImage *image=[[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8,8)] imageWithActions:^(UIGraphicsImageRendererContext *context){
            [UIColor.blackColor setFill]; UIRectFill(CGRectMake(0,0,8,8));
        }];
        [viewer setValue:image forKey:@"lastFramebuffer"];
        NSDictionary *inputAction=[viewer displayMenuSections].lastObject[@"items"][0];
        XCTAssertEqualObjects(inputAction[@"kind"],@"inputOnly"); XCTAssertFalse([inputAction[@"disabled"] boolValue]);
        NSInteger target=[failure[@"target"] integerValue];
        viewer.restoredDesktopSizePreset=target == 0 ? 2 : 0;
        [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"]; [viewer setValue:@YES forKeyPath:@"displayHandoff.fullRestart"];
        [viewer setValue:@(target) forKeyPath:@"displayHandoff.targetPreset"];
        [viewer setValue:@(viewer.restoredDesktopSizePreset) forKeyPath:@"displayHandoff.previousPreset"];
        [viewer showConnectionFailureStage:[failure[@"stage"] integerValue]];
        XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.failedPreset"],@(target));
        XCTAssertFalse(((UIView *)[viewer valueForKey:@"controls"]).hidden, @"Recovery over a cached frame keeps the controls menu reachable");
        NSDictionary *action=[viewer displayMenuSections].lastObject[@"items"][0];
        XCTAssertFalse([action[@"disabled"] boolValue], @"Input-only is available while Try Again retries the display target");
        XCTAssertNotNil([login loginForResume]);
        XCTAssertEqualObjects(((UITextField *)[viewer valueForKey:@"username"]).text,@"");
        XCTAssertEqualObjects(((UITextField *)[viewer valueForKey:@"password"]).text,@"");
        __block NSUInteger connects=0;
        viewer.connectHandler=^(NSString *user,NSString *password,BOOL remember){
            connects++; XCTAssertEqualObjects(user,@"synthetic"); XCTAssertEqualObjects(password,@"transient"); XCTAssertFalse(remember);
        };
        viewer.session=[CompanionVNCSession new]; // The failed transport is no longer running.
        [viewer connectionAction];
        XCTAssertEqual(connects,1); XCTAssertEqual(viewer.restoredDesktopSizePreset,target);
        XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.targetPreset"],@(target));
        viewer.connectHandler=nil; [viewer stopViewer]; XCTAssertNil([login loginForResume]);
    }
}

- (void)testRecoveryCardAllowsDisplayAndSessionMenuTaps {
    UIWindowScene *scene=(UIWindowScene *)UIApplication.sharedApplication.connectedScenes.anyObject;
    XCTAssertNotNil(scene);
    if (!scene) return;
    UIWindow *previous=scene.keyWindow, *window=[[UIWindow alloc] initWithWindowScene:scene];
    UIViewController *root=[UIViewController new]; window.rootViewController=root;
    DesktopSizeViewer *viewer=[DesktopSizeViewer new];
    viewer.preventsAutomaticConnection=YES;
    viewer.traitOverrides.preferredContentSizeCategory=UIContentSizeCategoryLarge;
    [root addChildViewController:viewer];
    viewer.view.frame=CGRectMake(0,0,390,740);
    [root.view addSubview:viewer.view]; [viewer didMoveToParentViewController:root];
    [window makeKeyAndVisible];
    @try {
        UIImage *image=[[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8,8)] imageWithActions:^(UIGraphicsImageRendererContext *context){
            [UIColor.blackColor setFill]; UIRectFill(CGRectMake(0,0,8,8));
        }];
        [viewer setValue:image forKey:@"lastFramebuffer"];
        [UIView performWithoutAnimation:^{ [viewer showConnectionFailureStage:117]; }];
        [window layoutIfNeeded]; [viewer.view layoutIfNeeded];
        UIView *recovery=[viewer valueForKey:@"recoveryPanel"];
        CompanionVNCControls *controls=[viewer valueForKey:@"controls"];
        [UIView performWithoutAnimation:^{ [controls.button sendActionsForControlEvents:UIControlEventTouchUpInside]; }];
        XCTAssertTrue(controls.menuOpen);

        UIButton *display=nil;
        NSArray<UIButton *> *choices=[controls valueForKey:@"choices"];
        for (UIButton *choice in choices) {
            if ([choice.accessibilityIdentifier isEqualToString:@"session-action-viewMenu"]) display=choice;
            else if (![choice.accessibilityIdentifier isEqualToString:@"session-action-session"]) continue;
            CGPoint center=[choice convertPoint:CGPointMake(CGRectGetMidX(choice.bounds),CGRectGetMidY(choice.bounds)) toView:viewer.view];
            XCTAssertTrue(CGRectContainsPoint(recovery.frame,center),@"The menu tile overlaps the card in this layout");
            UIView *hit=[viewer.view hitTest:center withEvent:nil];
            XCTAssertTrue(hit == choice || [hit isDescendantOfView:choice],@"Touches must reach %@",choice.accessibilityIdentifier);
        }
        XCTAssertNotNil(display);
        if (!display) return;
        CGPoint center=[display convertPoint:CGPointMake(CGRectGetMidX(display.bounds),CGRectGetMidY(display.bounds)) toView:viewer.view];
        UIView *hit=[viewer.view hitTest:center withEvent:nil];
        if (hit != display && ![hit isDescendantOfView:display]) return;
        [UIView performWithoutAnimation:^{ [display sendActionsForControlEvents:UIControlEventTouchUpInside]; }];
        XCTAssertEqualObjects(viewer.menuTitle,@"Display");
        XCTAssertTrue([[self kindsInSections:viewer.menuSections] containsObject:@"inputOnly"]);
        XCTAssertFalse(controls.menuOpen);
        hit=[viewer.view hitTest:center withEvent:nil];
        XCTAssertTrue(hit == recovery || [hit isDescendantOfView:recovery],@"The closed menu must pass touches to recovery");
    } @finally {
        [viewer stopViewer]; window.hidden=YES; window.rootViewController=nil; [previous makeKeyAndVisible];
    }
}

- (void)testDisplayMenuOpensIndependentInputOnlyAfterDisplayFailure {
    for (NSNumber *target in @[@0,@2]) {
        CompanionVNCViewer *viewer=[CompanionVNCViewer new]; [viewer loadViewIfNeeded];
        id<DesktopLoginRecoveryTesting> login=[viewer valueForKey:@"credentialState"];
        [login editWithUsername:@"synthetic" password:@"transient" remember:NO]; [login beginLogin]; [login authenticated];
        UIImage *image=[[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8,8)] imageWithActions:^(UIGraphicsImageRendererContext *context){
            [UIColor.blackColor setFill]; UIRectFill(CGRectMake(0,0,8,8));
        }];
        [viewer setValue:image forKey:@"lastFramebuffer"];
        [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"]; [viewer setValue:@YES forKeyPath:@"displayHandoff.fullRestart"];
        [viewer setValue:target forKeyPath:@"displayHandoff.targetPreset"]; [viewer setValue:@1 forKeyPath:@"displayHandoff.previousPreset"];
        [viewer showConnectionFailureStage:target.intValue == 0 ? 116 : 117];
        CompanionVNCSession *old=viewer.session;
        NSDictionary *action=[viewer displayMenuSections].lastObject[@"items"][0];
        XCTAssertEqualObjects(action[@"kind"],@"inputOnly"); XCTAssertFalse([action[@"disabled"] boolValue]);
        __block NSUInteger connects=0,disconnects=0,saves=0;
        viewer.disconnectHandler=^{ disconnects++; };
        viewer.desktopSizeSelectionHandler=^(NSInteger preset){ saves++; };
        __weak CompanionVNCViewer *weakViewer=viewer;
        viewer.connectHandler=^(NSString *user,NSString *password,BOOL remember){
            connects++; XCTAssertEqualObjects(user,@"synthetic"); XCTAssertEqualObjects(password,@"transient"); XCTAssertFalse(remember);
            [weakViewer prepareConnection];
        };
        [viewer performControlAction:action];
        XCTAssertTrue(viewer.inputOnly); XCTAssertTrue(viewer.session.inputOnly); XCTAssertNotEqual(viewer.session,old);
        XCTAssertEqual(connects,1); XCTAssertEqual(disconnects,1); XCTAssertEqual(saves,0);
        XCTAssertEqual(viewer.restoredDesktopSizePreset,1); XCTAssertEqual(viewer.mirrorRetirementDelay,0);
        XCTAssertNil(old.stateHandler); XCTAssertNil(old.frameHandler); XCTAssertNil(old.displayLayoutHandler);
        XCTAssertNil([viewer valueForKeyPath:@"displayHandoff.failedPreset"]); XCTAssertNil([viewer valueForKey:@"lastFramebuffer"]);
        for (NSString *key in @[@"displayHandoff.active",@"restoreViewportPending",@"checkingResume",@"awaitingReplacementLayout"]) XCTAssertFalse([[viewer valueForKeyPath:key] boolValue]);
        rfbClient *client=rfbGetClient(8,3,4); client->width=2; client->height=2;
        XCTAssertTrue([viewer.session isKindOfClass:CompanionVNCSession.class]);
        CompanionVNCSession *standard = viewer.session;
        [standard configureClient:client]; XCTAssertTrue([standard allocate:client]);
        for (NSString *key in @[@"running",@"established",@"inputReady"]) [standard setValue:@YES forKey:key];
        viewer.session.stateHandler(@"Connected",viewer.session.diagnosticCounters);
        XCTAssertTrue(((UIView *)[viewer valueForKey:@"login"]).hidden);
        XCTAssertFalse([[viewer valueForKey:@"starting"] boolValue]);
        XCTAssertTrue(CGRectEqualToRect([[viewer valueForKey:@"activeCrop"] CGRectValue],CGRectMake(0,0,2,2)));
        CGPoint point; DesktopMenuPan *pan=[DesktopMenuPan new]; pan.sampleState=UIGestureRecognizerStateBegan;
        XCTAssertTrue([viewer pointerForGesture:pan point:&point]); XCTAssertTrue(isfinite(point.x) && isfinite(point.y));
        XCTAssertTrue([viewer.session tryClickX:1 y:1 mask:1]);
        XCTAssertEqualObjects(viewer.session.diagnosticCounters[@"presentedFrames"],@0);
        XCTAssertEqualObjects(viewer.session.diagnosticCounters[@"probeRequests"],@0);
        [standard setValue:@NO forKey:@"running"]; viewer.connectHandler=nil; viewer.disconnectHandler=nil;
        [viewer stopViewer]; rfbClientCleanup(client);
    }
}
- (void)testInputOnlyMenuActionConfirmsActiveFilesAndRejectsStaleConfirmation {
    for (NSString *boundary in @[@"accept",@"cancel",@"replacement",@"inactive",@"exit"]) {
        DesktopSizeSession *old=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:old];
        [viewer setValue:@5 forKey:@"pendingStreamDisplayID"];
        __block NSUInteger retires=0; viewer.disconnectHandler=^{retires++;};
        viewer.filesTransferActiveHandler=^{return YES;};
        [viewer performControlAction:[viewer displayMenuSections].lastObject[@"items"][0]];
        XCTAssertFalse(viewer.inputOnly); XCTAssertEqual(retires,0); XCTAssertFalse(viewer.requestedResume);
        [viewer cancelDisplayModeConfirmation];
        UIAlertController *alert=[viewer inputOnlyConfirmation]; XCTAssertNotNil(alert);
        XCTAssertEqualObjects(alert.message,@"File transfers using this connection will stop.");
        XCTAssertEqualObjects([alert.actions valueForKey:@"title"],(@[@"Cancel",@"Continue"]));
        if ([boundary isEqualToString:@"cancel"]) [viewer cancelDisplayModeConfirmation];
        else if ([boundary isEqualToString:@"replacement"]) [viewer prepareConnection];
        else if ([boundary isEqualToString:@"inactive"]) [viewer becameInactive];
        else if ([boundary isEqualToString:@"exit"]) [viewer stopViewer];
        NSUInteger before=retires;
        XCTAssertEqual([viewer acceptCurrentDisplayModeConfirmation],[boundary isEqualToString:@"accept"]);
        XCTAssertFalse([viewer acceptCurrentDisplayModeConfirmation]);
        XCTAssertEqual(viewer.inputOnly,[boundary isEqualToString:@"accept"]);
        XCTAssertEqual(retires-before,[boundary isEqualToString:@"accept"] ? 1 : 0);
        if ([boundary isEqualToString:@"accept"]) { XCTAssertTrue(viewer.requestedResume); XCTAssertNil([viewer valueForKey:@"pendingStreamDisplayID"]); }
        viewer.disconnectHandler=nil; viewer.filesTransferActiveHandler=nil; [viewer stopViewer];
    }
}
- (void)testPendingDisplayProgressShowsCancelAndFailureRestoresRetry {
    XCTAssertFalse([self.fixture[@"displayModeHandoffPolicy"][@"pendingNoFrameInputOnlyAction"] boolValue]);
    for (NSNumber *hadInitialFrame in @[@NO,@YES]) {
        CompanionVNCViewer *viewer=[CompanionVNCViewer new]; [viewer loadViewIfNeeded];
        id<DesktopLoginRecoveryTesting> login=[viewer valueForKey:@"credentialState"];
        [login editWithUsername:@"synthetic" password:@"transient" remember:NO]; [login beginLogin];
        [viewer setValue:@YES forKey:@"starting"]; [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"];
        [viewer setValue:@2 forKeyPath:@"displayHandoff.targetPreset"]; [viewer setValue:@0 forKeyPath:@"displayHandoff.previousPreset"];
        if (hadInitialFrame.boolValue) {
            UIImage *image=[[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8,8)] imageWithActions:^(UIGraphicsImageRendererContext *context){
                [UIColor.blueColor setFill]; UIRectFill(CGRectMake(0,0,8,8));
            }];
            [viewer frame:image];
        }
        [viewer updateConnectionChrome];
        XCTAssertEqual([viewer valueForKey:@"lastFramebuffer"] != nil,hadInitialFrame.boolValue);
        XCTAssertFalse(((UIView *)[viewer valueForKey:@"loginScroll"]).hidden);
        XCTAssertTrue(((UIView *)[viewer valueForKey:@"controls"]).hidden);
        UIStackView *actions=[viewer valueForKey:@"loginActions"];
        XCTAssertEqualObjects([actions.arrangedSubviews valueForKey:@"accessibilityIdentifier"],(@[@"mac-login-connect",@"mac-login-cancel"]));
        UIButton *connect=[viewer valueForKey:@"connect"], *cancel=[viewer valueForKey:@"loginCancel"];
        XCTAssertTrue(connect.hidden); XCTAssertFalse(cancel.hidden);
        [viewer showConnectionFailureStage:117];
        XCTAssertNotNil([viewer valueForKey:@"recoveryController"]);
        XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.failedPreset"],@2);
        XCTAssertFalse(viewer.inputOnly);
        if (!hadInitialFrame.boolValue) {
            XCTAssertFalse(connect.hidden); XCTAssertTrue(connect.enabled); XCTAssertEqualObjects(connect.currentTitle,@"Try Again");
            XCTAssertTrue(((UIView *)[viewer valueForKey:@"loginFields"]).hidden);
            XCTAssertFalse(((UIView *)[viewer valueForKey:@"loginDetails"]).hidden);
            XCTAssertFalse(cancel.hidden);
        }
        [viewer stopViewer];
    }
}
- (void)testDisplayFailureShowsTheLoginFormWhenRetryNeedsCredentials {
    CompanionVNCViewer *viewer=[CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"]; [viewer setValue:@2 forKeyPath:@"displayHandoff.targetPreset"];
    [viewer showConnectionFailureStage:117];
    XCTAssertFalse(((UIView *)[viewer valueForKey:@"loginFields"]).hidden);
    UIButton *retry=[viewer valueForKey:@"connect"];
    XCTAssertEqualObjects(retry.currentTitle,@"Try Again"); XCTAssertFalse(retry.enabled);
    [viewer stopViewer];
}
- (void)testInputOnlyMenuActionWithoutSessionCredentialsShowsItsOwnLogin {
    CompanionVNCViewer *viewer=[CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    UIImage *image=[[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8,8)] imageWithActions:^(UIGraphicsImageRendererContext *context){
        [UIColor.blackColor setFill]; UIRectFill(CGRectMake(0,0,8,8));
    }];
    [viewer setValue:image forKey:@"lastFramebuffer"];
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"]; [viewer setValue:@2 forKeyPath:@"displayHandoff.targetPreset"];
    [viewer showConnectionFailureStage:118]; // No retained login; input-only must show its own fields.
    __block NSUInteger connects=0; viewer.connectHandler=^(NSString *u,NSString *p,BOOL remember){ connects++; };
    [viewer performControlAction:[viewer displayMenuSections].lastObject[@"items"][0]];
    XCTAssertEqual(connects,0); XCTAssertTrue(viewer.inputOnly); XCTAssertNil([viewer valueForKeyPath:@"displayHandoff.failedPreset"]);
    XCTAssertFalse(((UIView *)[viewer valueForKey:@"login"]).hidden); XCTAssertNil([viewer valueForKey:@"recoveryController"]);
    XCTAssertEqualObjects(((UITextField *)[viewer valueForKey:@"username"]).text,@"");
    XCTAssertEqualObjects(((UITextField *)[viewer valueForKey:@"password"]).text,@"");
    viewer.connectHandler=nil; [viewer stopViewer];
}

- (void)testDisplayRecoveryDoesNotPermanentlyDisableInputOnly {
    for (NSNumber *target in @[@0,@2]) for (NSNumber *exit in @[@NO,@YES]) {
        DesktopSizeSession *session=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:session];
        [viewer setValue:target forKeyPath:@"displayHandoff.targetPreset"];
        [viewer setValue:@(CompanionVNCDisplayHandoffPhaseFailed) forKeyPath:@"displayHandoff.phase"];
        XCTAssertFalse([[viewer displayMenuSections].lastObject[@"items"][0][@"disabled"] boolValue]);
        if (exit.boolValue) {
            __block NSUInteger exits=0; viewer.macsHandler=^{ exits++; };
            [viewer performControlAction:@{@"kind":@"exit"}]; XCTAssertEqual(exits,1);
        } else {
            [viewer setValue:@(CompanionVNCDisplayHandoffPhaseVerifying) forKeyPath:@"displayHandoff.phase"];
            [viewer completeDisplayModeVerified:YES];
        }
        XCTAssertNil([viewer valueForKeyPath:@"displayHandoff.failedPreset"]);
        if (!exit.boolValue) XCTAssertFalse([[viewer displayMenuSections].lastObject[@"items"][0][@"disabled"] boolValue]);
        viewer.inputOnly=YES; XCTAssertTrue(viewer.inputOnly);
        viewer.macsHandler=nil; [viewer stopViewer];
    }
}

- (void)testModeVerificationDeadlineCannotCrossInterruptionOrOwnerReplacement {
    DesktopSizeSession *old=[DesktopSizeSession new]; old.snapshot=@{@"layoutVirtual":@NO,@"layoutCount":@0};
    DesktopSizeViewer *viewer=[self mirrorViewerWithSession:old attempt:1];
    [viewer setValue:@YES forKeyPath:@"displayHandoff.fullRestart"];
    [viewer updateDisplayModeRestoration]; NSUInteger interrupted=[[viewer valueForKeyPath:@"displayHandoff.verificationGeneration"] unsignedIntegerValue];
    XCTAssertTrue([[viewer valueForKeyPath:@"displayHandoff.verificationTimed"] boolValue]);
    [viewer becameInactive]; XCTAssertFalse([[viewer valueForKeyPath:@"displayHandoff.verificationTimed"] boolValue]);
    [viewer foregrounded]; NSUInteger resumed=[[viewer valueForKeyPath:@"displayHandoff.verificationGeneration"] unsignedIntegerValue];
    XCTAssertGreaterThan(resumed,interrupted); XCTAssertTrue([[viewer valueForKeyPath:@"displayHandoff.verificationTimed"] boolValue]);
    [viewer expireDisplayModeVerification:old generation:interrupted]; XCTAssertTrue([[viewer valueForKeyPath:@"displayHandoff.active"] boolValue]);
    [viewer prepareConnection];
    DesktopSizeSession *fresh=[DesktopSizeSession new]; fresh.usable=YES; fresh.snapshot=old.snapshot; viewer.session=fresh;
    [viewer updateDisplayModeRestoration]; NSUInteger current=[[viewer valueForKeyPath:@"displayHandoff.verificationGeneration"] unsignedIntegerValue];
    [viewer expireDisplayModeVerification:old generation:resumed]; XCTAssertNil([viewer valueForKeyPath:@"displayHandoff.failedPreset"]);
    [viewer expireDisplayModeVerification:fresh generation:current];
    XCTAssertEqualObjects([viewer valueForKey:@"lastConnectionFailure"][@"displayModeFailureStage"],@118);
    XCTAssertFalse([[viewer valueForKeyPath:@"displayHandoff.active"] boolValue]); [viewer stopViewer];
}

- (void)testInitialAppleImageWaitsForMetadataBeforeApplyingEitherSavedMode {
    for (NSNumber *target in @[@0,@2]) {
        DesktopSizeSession *session=[DesktopSizeSession new];
        session.snapshot=@{@"appleDisplayProtocol":@YES,@"layoutVirtual":@NO,@"layoutCount":@0};
        DesktopSizeViewer *viewer=[self mirrorViewerWithSession:session attempt:1];
        [viewer setValue:target forKeyPath:@"displayHandoff.targetPreset"]; viewer.restoredDesktopSizePreset=target.integerValue;
        __block NSUInteger saves=0; viewer.desktopSizeSelectionHandler=^(NSInteger p){XCTAssertEqual(p,target.integerValue); saves++;};
        [viewer updateDisplayModeRestoration];
        XCTAssertTrue([[viewer valueForKeyPath:@"displayHandoff.active"] boolValue]);
        XCTAssertTrue(session.displayHandoffInputBlocked); XCTAssertEqual(saves,0);
        session.snapshot=self.acceptedSnapshot;
        if (target.integerValue) {
            // The matching image was presented just before the discovery callback.
            NSNumber *generation = [viewer valueForKeyPath:@"displayHandoff.verificationDeadline"];
            XCTAssertNotNil(generation);
            [viewer expireDisplayModeVerification:session generation:generation.unsignedIntegerValue];
            XCTAssertEqual(session.requests, 0);
            XCTAssertEqual(viewer.restoredDesktopSizePreset, target.integerValue);
            XCTAssertFalse(session.displayHandoffInputBlocked);
            XCTAssertFalse([[viewer valueForKeyPath:@"displayHandoff.active"] boolValue]); XCTAssertEqual(saves,1);
        } else {
            [viewer updateDisplayModeRestoration];
            XCTAssertTrue([[viewer valueForKeyPath:@"displayHandoff.retryScheduled"] boolValue]);
            XCTestExpectation *next=[self expectationWithDescription:@"late metadata starts bounded Mirror recovery"];
            dispatch_async(dispatch_get_main_queue(),^{[next fulfill];}); [self waitForExpectations:@[next] timeout:2];
            XCTAssertTrue(viewer.requestedResume); XCTAssertEqual(viewer.mirrorRetirementDelay,16); XCTAssertEqual(saves,0);
        }
        [viewer stopViewer];
    }
}
- (void)testDiscoveryGuardRearmsDuringVirtualImageWaitAndBoundsAnUnwrittenResize {
    DesktopSizeSession *session = [DesktopSizeSession new];
    DesktopSizeViewer *viewer = [self mirrorViewerWithSession:session attempt:1];
    [viewer setValue:@1 forKeyPath:@"displayHandoff.targetPreset"];
    session.awaitingFirstFrame = YES;
    [viewer updateDisplayModeRestoration];
    NSNumber *discovery = [viewer valueForKeyPath:@"displayHandoff.verificationDeadline"];
    XCTAssertNotNil(discovery);

    // A virtual layout sized for preset 2 arrives two seconds before discovery expires.
    double budget = [self.fixture[@"displayModeHandoffPolicy"][@"confirmedVirtualStartupImage"][@"presentationDeadlineSeconds"] doubleValue];
    [session setValue:@(NSProcessInfo.processInfo.systemUptime + budget - 2) forKey:@"virtualStartupDeadline"];
    session.snapshot = self.acceptedSnapshot;
    [viewer expireDisplayModeVerification:session generation:discovery.unsignedIntegerValue];
    NSNumber *guard = [viewer valueForKeyPath:@"displayHandoff.verificationDeadline"];
    XCTAssertGreaterThan(guard.unsignedIntegerValue, discovery.unsignedIntegerValue);
    XCTAssertEqual(session.requests, 0);

    [session setValue:@0 forKey:@"virtualStartupDeadline"];
    session.awaitingFirstFrame = NO;
    [viewer updateDisplayModeRestoration];
    XCTAssertEqual(session.requests, 1);
    XCTAssertEqual(session.lastPreset, 1);
    session.snapshot = @{@"probeOutcome": @1, @"probeRequestWritten": @NO};
    [viewer expireDisplayModeVerification:session generation:guard.unsignedIntegerValue];
    XCTAssertEqualObjects([viewer valueForKeyPath:@"lastConnectionFailure.displayModeFailureStage"], @117);
    XCTAssertEqualObjects([viewer valueForKeyPath:@"displayHandoff.failedPreset"], @1);
    [viewer stopViewer];
}
- (void)testNonAppleLegacyImageCanFinishWithoutDisplayMetadataOrSavingMode {
    DesktopSizeSession *session=[DesktopSizeSession new];
    session.snapshot=@{@"appleDisplayProtocol":@NO,@"layoutVirtual":@NO,@"layoutCount":@0};
    DesktopSizeViewer *viewer=[self mirrorViewerWithSession:session attempt:1];
    __block NSUInteger saves=0; viewer.desktopSizeSelectionHandler=^(NSInteger p){saves++;};
    [viewer updateDisplayModeRestoration];
    XCTAssertFalse([[viewer valueForKeyPath:@"displayHandoff.active"] boolValue]);
    XCTAssertFalse(session.displayHandoffInputBlocked); XCTAssertEqual(saves,0); [viewer stopViewer];
}
- (void)testAuthenticatedAppleProtocolIsKnownBeforeItsFirstDisplayLayout {
    CompanionVNCSession *session=[CompanionVNCSession new]; [session setValue:@YES forKey:@"appleGestureServer"];
    XCTAssertEqualObjects(session.diagnosticCounters[@"appleDisplayProtocol"],@YES);
    XCTAssertEqualObjects(session.diagnosticCounters[@"layoutCount"],@0); [session stop];
}
- (void)testMirrorRequiresMatchingFreshFramebufferGeometryBeforeSavingOrOpeningInput {
    DesktopSizeSession *session=[DesktopSizeSession new];
    session.snapshot=@{@"layoutVirtual":@NO,@"layoutCount":@2,@"layoutWidth":@3200,@"layoutHeight":@1200,
        @"framebufferWidth":@1600,@"framebufferHeight":@1200};
    DesktopSizeViewer *viewer=[self mirrorViewerWithSession:session attempt:1]; [viewer setValue:@YES forKeyPath:@"displayHandoff.fullRestart"];
    __block NSUInteger saves=0; viewer.desktopSizeSelectionHandler=^(NSInteger p){saves++;};
    [viewer updateDisplayModeRestoration];
    XCTAssertTrue([[viewer valueForKeyPath:@"displayHandoff.active"] boolValue]); XCTAssertTrue(session.displayHandoffInputBlocked); XCTAssertEqual(saves,0);
    session.snapshot=@{@"layoutVirtual":@NO,@"layoutCount":@2,@"layoutWidth":@3200,@"layoutHeight":@1200,
        @"framebufferWidth":@3200,@"framebufferHeight":@1200};
    session.usable=NO; [viewer updateDisplayModeRestoration]; XCTAssertEqual(saves,0);
    session.usable=YES; [viewer updateDisplayModeRestoration]; XCTAssertEqual(saves,1); XCTAssertFalse(session.displayHandoffInputBlocked);
    [viewer stopViewer];
}
- (void)testSavedMirrorMonitorIsRequestedImmediatelyWhenInitialHandoffGateOpens {
    DesktopSizeSession *session=[DesktopSizeSession new];
    NSArray *views=@[@{@"id":@5,@"x":@0,@"y":@0,@"width":@0.5,@"height":@1},@{@"id":@9,@"x":@0.5,@"y":@0,@"width":@0.5,@"height":@1}];
    session.catalogue=@{@"views":views};
    session.snapshot=@{@"layoutVirtual":@NO,@"layoutCount":@2,@"layoutWidth":@3200,@"layoutHeight":@1200,
        @"framebufferWidth":@3200,@"framebufferHeight":@1200};
    DesktopSizeViewer *viewer=[self mirrorViewerWithSession:session attempt:1]; viewer.restoredDisplayID=@5;
    [viewer setValue:views forKey:@"displayViews"]; [viewer setValue:@(3200.0/1200) forKey:@"displayAspect"];
    [viewer setValue:[NSValue valueWithCGSize:CGSizeMake(3200,1200)] forKey:@"framebufferSize"];
    session.available=NO; [viewer restoreSavedDisplay]; XCTAssertNil(session.requestedDisplay);
    session.available=YES; [viewer updateDisplayModeRestoration];
    XCTAssertEqualObjects(session.requestedDisplay,@5, @"No second framebuffer/layout callback is required to apply the saved monitor");
    [viewer stopViewer];
}
- (void)testSavedMirrorMonitorRestoresAsSoonAsResumeReadinessClears {
    DesktopSizeSession *session=[DesktopSizeSession new];
    DesktopSizeViewer *viewer=[self mirrorViewerWithSession:session attempt:1];
    NSArray *views=@[@{@"id":@5,@"x":@0,@"y":@0,@"width":@0.5,@"height":@1},@{@"id":@9,@"x":@0.5,@"y":@0,@"width":@0.5,@"height":@1}];
    session.catalogue=@{@"views":views}; session.snapshot=self.physicalSnapshot; viewer.restoredDisplayID=@5;
    [viewer setValue:views forKey:@"displayViews"]; [viewer setValue:@(3200.0/1200) forKey:@"displayAspect"];
    [viewer setValue:[NSValue valueWithCGSize:CGSizeMake(3200,1200)] forKey:@"framebufferSize"];
    [viewer setValue:@(CompanionVNCRecoveryPhaseProbing) forKey:@"recoveryPhase"];
    [viewer updateDisplayModeRestoration]; XCTAssertNil(session.requestedDisplay);
    [viewer completeResumeReadiness];
    XCTAssertEqualObjects(session.requestedDisplay,@5, @"Resume readiness retries the saved monitor without another frame or layout callback");
    [viewer stopViewer];
}
- (void)testModeRestartTransportFailuresRetainUnrememberedLoginForExplicitRetry {
    for (NSNumber *stage in @[@110,@114]) {
        CompanionVNCViewer *viewer=[CompanionVNCViewer new]; [viewer loadViewIfNeeded];
        id<DesktopLoginRecoveryTesting> login=[viewer valueForKey:@"credentialState"];
        [login editWithUsername:@"synthetic" password:@"transient" remember:NO]; [login beginLogin]; [login authenticated];
        [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"]; [viewer setValue:@YES forKeyPath:@"displayHandoff.fullRestart"];
        [viewer setValue:@0 forKeyPath:@"displayHandoff.targetPreset"]; [viewer setValue:@2 forKeyPath:@"displayHandoff.previousPreset"];
        [viewer prepareConnection]; [viewer showConnectionFailureStage:stage.integerValue];
        XCTAssertNotNil([login loginForResume]);
        XCTAssertEqualObjects(((UITextField *)[viewer valueForKey:@"username"]).text,@"");
        XCTAssertEqualObjects(((UITextField *)[viewer valueForKey:@"password"]).text,@"");
        __block NSUInteger connects=0;
        viewer.connectHandler=^(NSString *user,NSString *password,BOOL remember){
            connects++; XCTAssertEqualObjects(user,@"synthetic"); XCTAssertEqualObjects(password,@"transient"); XCTAssertFalse(remember);
        };
        [viewer connectionAction]; XCTAssertEqual(connects,1); XCTAssertEqual(viewer.restoredDesktopSizePreset,0);
        viewer.connectHandler=nil; [viewer stopViewer]; XCTAssertNil([login loginForResume]);
    }
}
- (void)testModeRestartCredentialTrustAndCancellationFailuresRetirePrivateRecovery {
    for (NSNumber *stage in @[@2,@7,@8,@111,@112,@113,@115]) {
        CompanionVNCViewer *viewer=[CompanionVNCViewer new]; [viewer loadViewIfNeeded];
        id<DesktopLoginRecoveryTesting> login=[viewer valueForKey:@"credentialState"];
        [login editWithUsername:@"synthetic" password:@"transient" remember:NO]; [login beginLogin]; [login authenticated];
        [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"]; [viewer setValue:@YES forKeyPath:@"displayHandoff.fullRestart"];
        [viewer setValue:@0 forKeyPath:@"displayHandoff.targetPreset"]; [viewer prepareConnection];
        [viewer showConnectionFailureStage:stage.integerValue]; XCTAssertNil([login loginForResume]);
        XCTAssertEqualObjects(((UITextField *)[viewer valueForKey:@"password"]).text,@"");
        [viewer stopViewer];
    }
}
- (void)testDeliberateFormEditReplacesPrivateLoginBeforeModeRetry {
    CompanionVNCViewer *viewer=[CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    id<DesktopLoginRecoveryTesting> login=[viewer valueForKey:@"credentialState"];
    [login editWithUsername:@"original" password:@"original-only" remember:NO]; [login beginLogin];
    [viewer setValue:@(CompanionVNCDisplayHandoffPhaseConnecting) forKeyPath:@"displayHandoff.phase"]; [viewer setValue:@2 forKeyPath:@"displayHandoff.targetPreset"];
    [viewer prepareConnection]; [viewer showConnectionFailureStage:117]; XCTAssertNotNil([login loginForResume]);
    ((UITextField *)[viewer valueForKey:@"username"]).text=@"replacement";
    ((UITextField *)[viewer valueForKey:@"password"]).text=@"replacement-only";
    [viewer loginEdited]; XCTAssertNil([login loginForResume]);
    __block NSUInteger connects=0;
    viewer.connectHandler=^(NSString *user,NSString *password,BOOL remember){
        connects++; XCTAssertEqualObjects(user,@"replacement"); XCTAssertEqualObjects(password,@"replacement-only"); XCTAssertFalse(remember);
    };
    [viewer connectionAction]; XCTAssertEqual(connects,1); viewer.connectHandler=nil; [viewer stopViewer];
}
- (void)testLateExactVirtualFrameReconcilesBothTimeoutOutcomesOnlyAfterFreshPixels {
    for (NSNumber *outcome in @[@3,@4]) {
        DesktopSizeSession *session=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:session];
        session.snapshot=@{@"layoutVirtual":@YES,@"layoutCount":@1,@"layoutWidth":@2048,@"layoutHeight":@1280,
            @"framebufferWidth":@2048,@"framebufferHeight":@1280};
        __block NSInteger saved=-1; viewer.desktopSizeSelectionHandler=^(NSInteger p){saved=p;};
        XCTAssertTrue([viewer applyDesktopSizePreset:2]);
        NSMutableDictionary *timeout=[session.snapshot mutableCopy]; timeout[@"probeOutcome"]=outcome; session.snapshot=timeout;
        [viewer updateDesktopSizeState]; XCTAssertEqualObjects([viewer valueForKey:@"lateDesktopSizePreset"],@2); XCTAssertEqual(saved,-1);
        session.snapshot=self.acceptedSnapshot; session.usable=NO; [viewer updateDesktopSizeState]; XCTAssertEqual(saved,-1);
        session.usable=YES; [viewer updateDesktopSizeState]; XCTAssertEqual(saved,2);
        XCTAssertEqualObjects([viewer valueForKey:@"lateDesktopSizePreset"],@0); [viewer stopViewer];
    }
}
- (void)testInterruptionCannotPersistQueuedDisplayChoiceOrLateSizeResult {
    for (NSNumber *background in @[@NO,@YES]) for (NSNumber *physical in @[@NO,@YES]) {
        DesktopSizeSession *session=[DesktopSizeSession new]; DesktopSizeViewer *viewer=[self viewerWithSession:session];
        session.snapshot=self.acceptedSnapshot;
        if (physical.boolValue) [viewer setValue:@5 forKey:@"pendingStreamDisplayID"];
        else [viewer setValue:@2 forKey:@"pendingDesktopSizePreset"];
        [viewer setValue:@2 forKey:@"lateDesktopSizePreset"];
        __block NSUInteger saves=0; viewer.desktopSizeSelectionHandler=^(NSInteger p){saves++;}; viewer.displaySelectionHandler=^(NSNumber *p){saves++;};
        if (background.boolValue) [viewer background]; else [viewer becameInactive];
        [viewer updateDesktopSizeState];
        XCTAssertEqual(saves,0); XCTAssertEqualObjects([viewer valueForKey:@"pendingDesktopSizePreset"],@0);
        XCTAssertNil([viewer valueForKey:@"pendingStreamDisplayID"]); XCTAssertEqualObjects([viewer valueForKey:@"lateDesktopSizePreset"],@0);
        [viewer stopViewer];
    }
}

@end
