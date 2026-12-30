#import "CompanionVNCSession.h"
#import "CompanionVNCDesktopSize.h"
#import "CompanionVNCFrameSnapshot.h"
#import "CompanionVNCCoverage.h"
#import "CompanionVNCKeyboard.h"
#import "CompanionVNCCursor.h"
#import "CompanionVNCAppleCursor.h"
#import "CompanionVNCAppleUpdates.h"
#import "CompanionVNCDirectConnection.h"
#import "CompanionVNCDirectEndpoint.h"
#import "CompanionVNCDisplayLayout.h"
#import "CompanionVNCGestures.h"
#import "CompanionVNCReadiness.h"
#import <stdarg.h>
#import <rfb/rfbclient.h>
#import <netdb.h>
#import <arpa/inet.h>
#import <sys/socket.h>
#import <unistd.h>
#import <sys/ioctl.h>
#import <time.h>

// Public per-thread CPU clock: elapsed read/decode time also includes blocking.
static double WorkerCPUTimeMS(void) {
    struct timespec value;
    return clock_gettime(CLOCK_THREAD_CPUTIME_ID, &value) == 0 ? value.tv_sec * 1000.0 + value.tv_nsec / 1000000.0 : -1;
}
static NSUInteger UnreadRFBBytes(rfbClient *client) {
    int bytes = 0;
    if (ioctl(client->sock, FIONREAD, &bytes) != 0 || bytes < 0) bytes = 0;
    return (NSUInteger)bytes + client->buffered;
}
typedef struct {
    uint64_t socketBytes, deliveredBytes;
    double waitMS;
} CompanionVNCSwitchReadSnapshot;
static uint64_t ReadCounterDelta(uint64_t end, uint64_t start) { return end >= start ? end - start : 0; }
static char ownerTag;
static CompanionVNCImage *PlatformImage(CGImageRef image) {
#if TARGET_OS_OSX
    return [[NSImage alloc] initWithCGImage:image size:NSMakeSize(CGImageGetWidth(image), CGImageGetHeight(image))];
#else
    return [UIImage imageWithCGImage:image];
#endif
}
static _Thread_local int protocolFailure;
static _Thread_local int protocolStage;
static _Thread_local int readFailure;
static _Thread_local BOOL decoderFailed, appleGestureBanner;
#if TARGET_OS_IOS && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
@interface CompanionVNCSession (FallbackHeader)
- (void)observeAuthenticatedFallback;
@end
// Borrowed only for the synchronous library call on this session's worker.
static _Thread_local CompanionVNCSession * __unsafe_unretained fallbackOwner;
#endif
static const int64_t VirtualStartupImageTimeoutSeconds = 20;
// Classify upstream constants. Only the known banner reads numeric arguments;
// never format or retain server strings, credentials or other arguments.
static void QuietLog(const char *format, ...) {
    // Upstream 0.9.15's ZRLE tile failure logs this constant but returns TRUE.
    // Never format its arguments or accept the resulting rectangle as pixels.
    if (!strcmp(format, "ZRLE decoding failed (%d)\n")) decoderFailed = YES;
    if (!strcmp(format, "Connection timed out\n")) readFailure = 1;
    else if (!strcmp(format, "VNC server closed connection\n")) readFailure = 2;
    else if (!strcmp(format, "read (%d: %s)\n") || !strcmp(format, "read (%s)\n")) readFailure = 3;
    if (!strcmp(format, "VNC server supports protocol version %d.%d (viewer %d.%d)\n")) {
        va_list args; va_start(args, format);
        int major = va_arg(args, int), minor = va_arg(args, int); va_end(args);
        appleGestureBanner = major == 3 && minor == 889; protocolStage = 1;
    }
    else if (!strcmp(format, "Selected Security Scheme %d\n")) protocolStage = 2;
    else if (!strcmp(format, "VNC authentication succeeded\n")) {
#if TARGET_OS_IOS && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
        if (appleGestureBanner && protocolStage == 3 && !protocolFailure && !readFailure)
            [fallbackOwner observeAuthenticatedFallback];
#endif
        protocolStage = 4;
    }
    if (!strcmp(format, "HandleARDAuth: generating keypair failed\n")) protocolFailure = 3;
    else if (!strcmp(format, "HandleARDAuth: creating shared key failed\n")) protocolFailure = 4;
    else if (!strcmp(format, "HandleARDAuth: hashing shared key failed\n")) protocolFailure = 5;
    else if (!strcmp(format, "HandleARDAuth: encrypting credentials failed\n")) protocolFailure = 6;
    else if (!strcmp(format, "HandleARDAuth: reading credential failed\n")) protocolFailure = 7;
    else if (!strcmp(format, "VNC connection failed: %s\n") || !strncmp(format, "VNC authentication failed", 25)) protocolFailure = 8;
    else if (!strncmp(format, "Unknown authentication scheme", 29)) protocolFailure = 2;
    else if (!strcmp(format, "Connection timed out\n") && !protocolFailure) protocolFailure = 1;
}

// Shared by a gesture's queued, copied and sent events. Cancellation is read and
// written under the session lock; only the socket worker changes sent state.
@interface CompanionVNCGestureOwner : NSObject
@property(nonatomic) BOOL cancelled;
@end
@implementation CompanionVNCGestureOwner
@end

static const NSUInteger CompanionVNCInputCapacity = 512;

// Admission and the socket owner's cleanup are separate. A ready owner may
// enqueue behind a release barrier, but the parser cannot bypass that barrier.
typedef NS_ENUM(NSInteger, CompanionVNCInputAdmission) {
    CompanionVNCInputAdmissionRetired,
    CompanionVNCInputAdmissionBlocked,
    CompanionVNCInputAdmissionAwaitingRelease,
    CompanionVNCInputAdmissionReady,
};

@interface CompanionVNCSession () {
    NSLock *_lock;
    CompanionVNCDesktopSize _desktopResizeSize;
    BOOL _desktopResizePending, _desktopResizeAwaiting, _desktopResizeSelection, _desktopResizeVirtualLayout, _desktopResizeRequiresOrientation;
    uint32_t _desktopResizeDisplayID;
    int _desktopResizePixelWidth, _desktopResizePixelHeight;
    NSUInteger _desktopResizeRequests, _desktopResizeAccepted, _desktopResizeTimedOut, _desktopResizeOutcome, _desktopResizeLayoutResizes, _desktopResizeNoops, _desktopResizeMetadataRequests;
    NSArray *_desktopResizeDisplays;
    CompanionVNCDisplayLayout _desktopCatalogueLayout;
    NSDictionary *_desktopCatalogue;
    // Unlike the picker catalogue, this snapshot belongs to the active canvas.
    NSDictionary *_activeNativeCatalogue;
    BOOL _nativeCatalogueAllowsZeroScreenID;
    BOOL _desktopResizeLayoutSeen, _desktopResizeLateEligible, _desktopResizeRequestWritten, _desktopResizeInterrupted, _desktopResizeVerificationFailed;
    NSUInteger _desktopResizeLayoutProbes, _desktopResizeLayoutsAtWrite, _physicalLayoutAdoptions, _selectionDeliveryPreserved;
    double _desktopResizeStarted, _desktopResizeLayoutMS, _desktopResizeCompleteMS;
    double _liveDeviceResizeRecoveryStarted;
    // Physical entries include zero-cost cleanup barriers. All producers use
    // inputQueueFitsLocked:, never this array's count, for user admission.
    NSMutableArray<NSDictionary *> *_events;
#if TARGET_OS_IOS
    NSMutableDictionary<NSString *, void (^)(BOOL)> *_composedTextReplies;
    NSString *_controlSequenceID;
    NSString *_connectionIdentifier;
#endif
    dispatch_queue_t _worker;
    BOOL _running, _established, _stopping, _framePending, _overflow, _inputReady, _inputOnly, _modeChanged;
    BOOL _paused, _releaseInputRequested, _resumeRequested, _awaitingResumeFrame;
    BOOL _reviewInputSuspended, _interruptionInputSuspended, _displayHandoffInputBlocked, _desktopResizeHandoff;
    BOOL _inputBlockedSinceStartup;
    BOOL _physicalHandoffAtBoundary;
    void (^_reviewReleaseCompletion)(void);
    NSUInteger _presentationEpoch, _inputEpoch;
#if TARGET_OS_IOS
    NSUInteger _controlInputRevision;
#endif
    dispatch_semaphore_t _wake;
    void (^_pauseCompletion)(void);
    NSString *_username, *_password;
    uint8_t *_pixels;
    CompanionVNCFrameSnapshot _frameSnapshot;
    GotFillRectProc _decoderFill;
    GotBitmapProc _decoderBitmap;
    GotCopyRectProc _decoderCopy;
    NSUInteger _connections, _updates, _resizes, _inputs, _viewChanges, _presentedFrames;
    NSInteger _generation;
    int _socket;
    NSInteger _failureStage, _readFailure, _credentialRequests;
    NSInteger _framebufferWidth, _framebufferHeight;
    BOOL _probeOnly;
    BOOL _dirty, _extensionFailed, _metadataCallback, _baselinePresented;
    CompanionVNCCoverage _coverage;
    CompanionVNCDisplayLayout _coverageLayout;
    BOOL _coverageLayoutValid;
    double _baselineStarted, _lastFullRefresh, _baselineLastProgress;
    double _virtualStartupDeadline;
    double _virtualImageStarted, _virtualImageLastProgress;
    BOOL _readingVirtualImagePixels;
    BOOL _baselineRequestSent, _routinePullPausedForSwitch;
    NSUInteger _fullRefreshRequests, _coalescedFullRefreshes, _routinePullRestarts;
    NSMutableArray<NSDictionary *> *_desktopSwitchSamples;
    double _desktopResizeAdmitted, _desktopResizeQueueMS, _desktopResizeCPUMSAtWrite, _desktopResizePreLayoutCPU;
    NSUInteger _desktopResizeUnreadAtWrite, _desktopResizeRectsAtWrite, _desktopResizePreLayoutRects, _desktopResizeRefreshRequests;
    BOOL _desktopResizeSampleRecorded, _desktopResizeMetricsReady, _readMeasurementsInstalled;
    CompanionVNCSwitchReadSnapshot _desktopReadAtWrite, _desktopReadAtLayout, _desktopReadAtFrame;
    double _outerSocketWaitMS, _desktopResizeProcessingCPUMS, _desktopResizeCopyMS, _desktopResizeMainQueueMS, _desktopResizeFrameCallbackMS;
    BOOL _desktopResizeProcessingClockAvailable;
#if TARGET_OS_OSX || TARGET_OS_IOS
    CompanionVNCReadMetrics _socketReadMetrics;
    CompanionVNCReadService _readService;
#endif
    NSUInteger _fullRefreshRetries, _receivedPixels, _expectedPixels;
    NSUInteger _decoderFailures;
    NSDictionary *_layoutDiagnostics;
    NSUInteger _layoutMessages;
    double _lastFrame;
    NSMutableSet<NSNumber *> *_heldKeys;
    NSInteger _lastX, _lastY;
    NSInteger _queuedPointerMask;
    BOOL _appleGestureServer, _nativeGestureLayout, _queuedMagnification;
    NSUInteger _gestureLifecycleEpoch, _sentMagnificationLifecycleEpoch;
    CompanionVNCGestureOwner *_admittedGestureOwner, *_sentMagnificationOwner, *_sentScrollOwner;
    CompanionVNCMagnification _sentMagnification;
    BOOL _queuedScroll;
    CompanionVNCScroll _sentScroll;
    NSUInteger _sentScrollLifecycleEpoch;
    int _scrollWidth, _scrollHeight;
    int _magnificationWidth, _magnificationHeight;
    CompanionVNCImage *_cursorImage;
    CGPoint _cursorHotspot, _cursorPosition;
    BOOL _cursorPositionKnown, _cursorPositionDirty, _cursorPending, _cursorDirty, _cursorImageAvailable;
    BOOL _localPointerInteractionActive, _readingServerMessage;
    unsigned int _ordinaryReadTimeout;
    NSUInteger _pointerRevision, _cursorPositionRevision, _serverMessagePointerRevision;
    CompanionVNCImage *_pendingCursorImage;
    CGPoint _pendingCursorHotspot, _pendingCursorPosition;
    BOOL _pendingCursorPositionKnown;
    NSUInteger _pendingCursorEpoch, _pendingCursorPositionRevision;
    double _pendingCursorReceivedAt;
    NSUInteger _serverMessages, _bufferedReadDispatches, _readServiceEvents;
    double _serverMessageTotalMS, _serverMessageMaxMS, _cursorQueueMaxMS;
    uint64_t _frameSnapshotCopiedBytes;
    NSUInteger _workerCPUSamples, _interactiveMessages, _pixelMessages, _cursorOnlyMessages;
    NSUInteger _unreadBytesLatest, _unreadBytesMax, _interactiveUnreadBytesMax;
    double _workerCPUTotalMS, _workerCPUMaxMS, _interactiveWallMS, _interactiveCPUMS, _interactiveMessageMaxMS;
    double _pixelMessageMaxMS, _cursorOnlyMessageMaxMS, _frameCopyTotalMS, _frameCopyMaxMS, _frameMainQueueMaxMS, _frameCallbackMaxMS;
    NSDictionary *_reportedCounters;
    NSUInteger _handshakeStage;
    NSUInteger _cursorShapes, _cursorPositions, _pauses, _resumes, _resumeFrames;
    NSMutableDictionary<NSNumber *, NSDictionary *> *_appleCursorCache;
    NSMutableArray<NSNumber *> *_appleCursorOrder;
    NSUInteger _appleCursorBytes, _appleCursorStores, _appleCursorSelections, _appleCursorMisses;
    NSUInteger _standardCursorReports, _visibleCursorImages, _cursorPublications, _cursorPositionPublications, _cursorPositionsSuppressed;
    BOOL _automaticUpdatesActive, _automaticUpdatePending, _desktopRefreshPending;
    BOOL _startupSizeAnnouncementHandled;
    int _automaticUpdateWidth, _automaticUpdateHeight;
    NSUInteger _automaticUpdateStarts, _automaticUpdateStops;
}
- (rfbCredential *)credential:(int)type;
- (BOOL)initializeClient:(rfbClient *)client inputOnly:(BOOL)inputOnly;
- (BOOL)admitInputOnlyGeometry:(rfbClient *)client;
- (rfbBool)allocate:(rfbClient *)client;
- (void)updatedX:(int)x y:(int)y width:(int)width height:(int)height;
- (BOOL)resetBaseline:(rfbClient *)client;
- (void)retireBaselineLocked;
- (void)enqueueDisplayLayout:(NSDictionary *)layout generation:(NSInteger)generation epoch:(NSUInteger)epoch;
- (void)applyCoverageLayout:(rfbClient *)client;
- (void)publishFrame:(rfbClient *)client;
- (void)cursorShape:(rfbClient *)client x:(int)x y:(int)y width:(int)width height:(int)height bytesPerPixel:(int)bytes;
- (rfbBool)cursorPosition:(rfbClient *)client x:(int)x y:(int)y;
- (rfbBool)appleCursorPosition:(rfbClient *)client x:(int)x y:(int)y;
- (void)publishCursor;
- (BOOL)handleServerMessage:(rfbClient *)client;
- (BOOL)shouldYieldForDisplayHandoff:(rfbClient *)client;
- (BOOL)installDesktopReadService:(rfbClient *)client;
- (BOOL)handleStartupSizeAnnouncementWidth:(int)width height:(int)height;
- (void)beginPixelRectangle:(const rfbRectangle *)rect;
- (void)recordPixelProgress;
- (CompanionVNCSwitchReadSnapshot)switchReadSnapshot;
- (NSDictionary *)pipelineCountersLocked;
- (void)retirePointerInteractionLocked;
- (CompanionVNCInputAdmission)inputAdmissionLocked;
- (BOOL)canQueueInputLocked;
- (BOOL)releaseHeldKeysAndPointer:(rfbClient *)client;
- (BOOL)configureDesktopUpdates:(rfbClient *)client;
- (BOOL)stopAutomaticUpdates:(rfbClient *)client;
- (void)configureFramebufferRequests:(rfbClient *)client;
- (BOOL)requestFullDesktop:(rfbClient *)client;
- (BOOL)maintainDesktopBaseline:(rfbClient *)client now:(double)now;
- (BOOL)checkVirtualImageDeadline:(double)now;
- (void)recordVirtualLayoutTimeoutLocked;
- (void)recordVirtualImageTimeoutLocked;
- (BOOL)matchesRequestedDesktopLayoutLocked;
- (BOOL)waitingForVirtualPresentationLocked;
- (BOOL)verifyingReplacementVirtualDisplayLocked;
- (BOOL)waitingForReplacementVirtualImageLocked;
- (BOOL)matchesReplacementVirtualLayoutLocked;
- (BOOL)virtualImagePendingLocked;
- (void)interruptDesktopResizeLocked;
- (BOOL)resumeDesktopPull:(rfbClient *)client;
- (void)recordDesktopSwitchLocked:(double)now;
- (BOOL)waitingForDesktopLayout;
- (BOOL)requestPendingDesktopLayout:(rfbClient *)client;
- (void)report:(NSString *)state;
- (void)beginSocket:(int)socket addresses:(NSArray<NSString *> *)addresses port:(NSInteger)port user:(NSString *)user password:(NSString *)password;
- (BOOL)registerSocket:(int)socket;
- (void)processConnectedClient:(rfbClient *)client;
- (BOOL)sendInputEvents:(NSArray<NSDictionary *> *)events client:(rfbClient *)client inputEpoch:(NSUInteger)inputEpoch;
- (BOOL)servicePendingInput:(rfbClient *)client;
#if TARGET_OS_IOS
- (BOOL)writeKeyEvent:(uint32_t)key down:(BOOL)down client:(rfbClient *)client;
- (BOOL)writeKeyPair:(uint32_t)key client:(rfbClient *)client;
- (void)cancelComposedTextLocked;
- (void)enqueueControlCleanupLocked;
#endif
- (void)retireNativeGesturesLocked;
- (void)cancelActiveNativeGestureLocked;
- (BOOL)releaseRetiredNativeGestures:(rfbClient *)client;
- (BOOL)inputQueueFitsLocked:(NSUInteger)incoming;
- (void)coalesceControlCleanupsLocked;
- (BOOL)releaseMagnification:(rfbClient *)client;
- (BOOL)sendMagnificationEvent:(NSDictionary *)event client:(rfbClient *)client;
- (BOOL)releaseScroll:(rfbClient *)client;
- (BOOL)sendScrollEvent:(NSDictionary *)event client:(rfbClient *)client;
- (rfbBool)displayLayout:(rfbClient *)client;
- (rfbBool)displayLayout:(rfbClient *)client encoding:(int)encoding;
- (rfbBool)appleCursor:(rfbClient *)client rect:(rfbFramebufferUpdateRectHeader *)rect;
@end

static CompanionVNCSession *Owner(rfbClient *client) {
    return (__bridge CompanionVNCSession *)rfbClientGetClientData(client, &ownerTag);
}
#if TARGET_OS_OSX || TARGET_OS_IOS
static rfbBool ServicePendingInput(rfbClient *client) { return [Owner(client) servicePendingInput:client]; }
static void BeginPixelRectangle(rfbClient *client, const rfbRectangle *rect) { [Owner(client) beginPixelRectangle:rect]; }
static void RecordPixelProgress(rfbClient *client) { [Owner(client) recordPixelProgress]; }
static rfbBool HandleStartupSize(rfbClient *client, int width, int height) {
    return [Owner(client) handleStartupSizeAnnouncementWidth:width height:height];
}
#endif
static rfbBool Allocate(rfbClient *client) { return [Owner(client) allocate:client]; }
static void Updated(rfbClient *client, int x, int y, int w, int h) { [Owner(client) updatedX:x y:y width:w height:h]; }
static rfbCredential *Credential(rfbClient *client, int type) { return [Owner(client) credential:type]; }
static void CursorShape(rfbClient *client, int x, int y, int width, int height, int bytes) {
    CompanionVNCSession *owner = Owner(client);
    [owner cursorShape:client x:x y:y width:width height:height bytesPerPixel:bytes];
    [owner publishCursor];
}
static rfbBool CursorPosition(rfbClient *client, int x, int y) {
    CompanionVNCSession *owner = Owner(client);
    rfbBool handled = [owner cursorPosition:client x:x y:y];
    if (handled) [owner publishCursor];
    return handled;
}
static rfbBool AppleLayout(rfbClient *client, rfbFramebufferUpdateRectHeader *rect) {
#if TARGET_OS_OSX || TARGET_OS_IOS
    if (rect->encoding == 1100) {
        // Header-only Apple CursorPos, distinct from standard PointerPos (-232).
        CompanionVNCSession *owner = Owner(client);
        return [owner appleCursorPosition:client x:rect->r.x y:rect->r.y];
    }
    if (rect->encoding == 1104) {
        CompanionVNCSession *owner = Owner(client);
        rfbBool handled = [owner appleCursor:client rect:rect];
        if (handled) [owner publishCursor];
        return handled;
    }
#endif
    if (rect->encoding != 1101 && rect->encoding != 1105) return FALSE;
    return [Owner(client) displayLayout:client encoding:rect->encoding];
}
// 1101 enables the server's display-info delivery; 1105 selects the newer
// layout format. Requesting 1105 alone leaves its send-display-info gate off.
static int layoutEncodings[] = {1101,
#if TARGET_OS_OSX || TARGET_OS_IOS
    1100, 1104,
#endif
    1105, 0};
static rfbClientProtocolExtension layoutExtension = {.encodings = layoutEncodings, .handleEncoding = AppleLayout};

@implementation CompanionVNCSession
#if TARGET_OS_IOS
@synthesize frameHandler = _frameHandler, cursorHandler = _cursorHandler;
@synthesize stateHandler = _stateHandler, displayLayoutHandler = _displayLayoutHandler;
@synthesize deviceLandscapeViewportPixels = _deviceLandscapeViewportPixels, devicePortraitViewportPixels = _devicePortraitViewportPixels;
@synthesize prioritizeVirtualDisplayHandoff = _prioritizeVirtualDisplayHandoff;
@synthesize replacementVirtualDisplayPreset = _replacementVirtualDisplayPreset, replacementVirtualDisplayPixels = _replacementVirtualDisplayPixels;
#endif

- (BOOL)canQueueDesktopResizeLocked {
    return _running && _established && _inputReady && _appleGestureServer && !_inputOnly
        && !_paused && !_stopping && !_reviewInputSuspended && !_interruptionInputSuspended
        && !_localPointerInteractionActive && !_desktopResizeAwaiting && !_desktopResizePending;
}
- (BOOL)probingInitialPhysicalGeometryLocked {
    // A physical fallback image can be presented while the virtual handoff is still pending.
    return [self canQueueDesktopResizeLocked] && [self verifyingVirtualStartupSourceLocked]
        && !_awaitingResumeFrame && !_overflow && !_desktopResizeVirtualLayout;
}
- (BOOL)correctsMirrorStartupLockedWidth:(int)width height:(int)height {
    size_t bytes;
    return _activeNativeCatalogue && _inputBlockedSinceStartup && !_prioritizeVirtualDisplayHandoff
        && _running && _established && _appleGestureServer && !_inputOnly && !_paused && !_stopping && !_overflow
        && !_desktopResizePending && !_desktopResizeAwaiting && _desktopResizeRequests == 0
        && (width != _framebufferWidth || height != _framebufferHeight)
        && width == _coverageLayout.width && height == _coverageLayout.height
        && CompanionVNCFramebufferByteCount(width, height, &bytes);
}
- (BOOL)handleStartupSizeAnnouncementWidth:(int)width height:(int)height {
    [_lock lock];
    BOOL probing = [self probingInitialPhysicalGeometryLocked];
    BOOL sameFramebuffer = width == _framebufferWidth && height == _framebufferHeight;
    if (probing && !_startupSizeAnnouncementHandled && sameFramebuffer) {
        _startupSizeAnnouncementHandled = YES;
        if (![self hasPhysicalHandoffSourceLocked]) _desktopRefreshPending = YES;
    }
    // A duplicate at the old size cannot correct the geometry or restart the deadline.
    BOOL repeatsObsoleteSize = sameFramebuffer && [self waitingForStartupSizeCorrectionLocked];
    BOOL matchesVirtualStartup = _appleGestureServer && !_inputOnly && [self verifyingVirtualStartupSourceLocked]
        && _coverageLayoutValid && _desktopResizeVirtualLayout && width == _coverageLayout.width && height == _coverageLayout.height
        && (!sameFramebuffer || (_coverageLayout.count == 1 && !_baselinePresented));
    // Apple may use screen ID zero for the explicit size correction. A
    // repeated catalogue alone still cannot resize a Mirror framebuffer.
    BOOL correctsMirror = _nativeCatalogueAllowsZeroScreenID && [self correctsMirrorStartupLockedWidth:width height:height];
    [_lock unlock];
    return probing || matchesVirtualStartup || repeatsObsoleteSize || correctsMirror;
}
- (BOOL)desktopSizeAvailable {
    [_lock lock];
    BOOL available = [self canQueueDesktopResizeLocked] && _coverageLayoutValid && !_displayHandoffInputBlocked;
    [_lock unlock]; return available;
}
- (BOOL)requestDesktopSizePreset:(NSInteger)preset {
    CompanionVNCDesktopSize size;
    if (!self.desktopSizeAvailable || ![self resolveDesktopPreset:preset size:&size]) return NO;
    return [self requestDesktopSize:size handoff:NO requiresOrientation:CompanionVNCDesktopUsesDeviceSize((int)preset)];
}
- (BOOL)requestDesktopSizePresetForHandoff:(NSInteger)preset {
    CompanionVNCDesktopSize size;
    if (![self resolveHandoffDesktopPreset:preset size:&size]) return NO;
    return [self requestDesktopSize:size handoff:YES requiresOrientation:[self handoffDesktopPresetRequiresOrientation:preset]];
}
- (BOOL)resolveDesktopPreset:(NSInteger)preset size:(CompanionVNCDesktopSize *)size {
    if (preset < CompanionVNCDesktopLargerText || preset > CompanionVNCDesktopPortrait) return NO;
    CGSize pixels = preset == CompanionVNCDesktopPortrait ? self.devicePortraitViewportPixels : self.deviceLandscapeViewportPixels;
    return CompanionVNCDesktopSizeForDeviceViewport((int)preset, pixels.width, pixels.height, size);
}
- (BOOL)hasVerifiedReplacementPixelsForPreset:(NSInteger)preset {
    return preset == _replacementVirtualDisplayPreset && !CGSizeEqualToSize(_replacementVirtualDisplayPixels, CGSizeZero);
}
- (BOOL)resolveHandoffDesktopPreset:(NSInteger)preset size:(CompanionVNCDesktopSize *)size {
    if ([self hasVerifiedReplacementPixelsForPreset:preset]) {
        CGSize pixels = _replacementVirtualDisplayPixels;
        return CompanionVNCDesktopSizeForVerifiedPixels((int)preset, pixels.width, pixels.height, size);
    }
    return [self resolveDesktopPreset:preset size:size];
}
- (BOOL)handoffDesktopPresetRequiresOrientation:(NSInteger)preset {
    return [self hasVerifiedReplacementPixelsForPreset:preset] || CompanionVNCDesktopUsesDeviceSize((int)preset);
}
- (BOOL)matchesRequestedWidth:(int)width height:(int)height {
    return CompanionVNCDesktopSizeMatches(width, height, _desktopResizePixelWidth, _desktopResizePixelHeight,
                                         _desktopResizeRequiresOrientation);
}
- (BOOL)verifyingVirtualStartupSourceLocked {
    return _prioritizeVirtualDisplayHandoff && _displayHandoffInputBlocked && _desktopResizeRequests == 0;
}
- (BOOL)hasPhysicalHandoffSourceLocked {
    return _virtualStartupDeadline == 0 && [self verifyingVirtualStartupSourceLocked]
        && !_awaitingResumeFrame && !_overflow
        && _coverageLayoutValid && !_desktopResizeVirtualLayout && _coverageLayout.count > 0
        && _coverageLayout.width == _framebufferWidth && _coverageLayout.height == _framebufferHeight;
}
- (BOOL)hasMismatchedVirtualStartupGeometryLocked {
    if (_virtualStartupDeadline > 0) {
        return !_coverageLayoutValid || !_desktopResizeVirtualLayout || _coverageLayout.count != 1
            || _coverageLayout.width != _framebufferWidth || _coverageLayout.height != _framebufferHeight;
    }
    return [self verifyingVirtualStartupSourceLocked]
        && _coverageLayoutValid && _desktopResizeVirtualLayout
        && (_coverageLayout.width != _framebufferWidth || _coverageLayout.height != _framebufferHeight);
}
- (BOOL)handoffSourceGeometryMatchesLocked {
    if ([self verifyingVirtualStartupSourceLocked] && !_desktopResizeVirtualLayout)
        return [self hasPhysicalHandoffSourceLocked];
    return ![self hasMismatchedVirtualStartupGeometryLocked];
}
- (BOOL)canRequestDesktopSizeForHandoffLocked {
    if (!_displayHandoffInputBlocked || !_coverageLayoutValid) return NO;
    if ([self verifyingVirtualStartupSourceLocked] && !_desktopResizeVirtualLayout) {
        // A later rectangle in this update can still identify the requested virtual display.
        return _physicalHandoffAtBoundary && [self hasPhysicalHandoffSourceLocked];
    }
    return _baselinePresented && !_awaitingResumeFrame && !_overflow && ![self hasMismatchedVirtualStartupGeometryLocked];
}
- (BOOL)waitingForStartupSizeCorrectionLocked {
    return [self hasMismatchedVirtualStartupGeometryLocked] && ![self virtualImagePendingLocked];
}
- (BOOL)waitingForVirtualStartupImage {
    [_lock lock]; BOOL waiting = _virtualStartupDeadline > 0; [_lock unlock]; return waiting;
}
- (BOOL)expireVirtualStartupIfNeededLocked:(double)now {
    if (_virtualStartupDeadline == 0 || now < _virtualStartupDeadline || _paused || _interruptionInputSuspended) return NO;
    _virtualStartupDeadline = 0;
    _failureStage = 102;
    _stopping = YES;
    if (_socket >= 0) shutdown(_socket, SHUT_RDWR);
    dispatch_semaphore_signal(_wake);
    return YES;
}
- (void)armVirtualStartupDeadlineLocked {
    double deadline = NSProcessInfo.processInfo.systemUptime + VirtualStartupImageTimeoutSeconds;
    _virtualStartupDeadline = deadline;
    NSInteger generation = _generation;
    __weak CompanionVNCSession *weak = self;
    // The socket owner may be blocked in a write, so expire it on a separate queue.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, VirtualStartupImageTimeoutSeconds * NSEC_PER_SEC),
                   dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        CompanionVNCSession *owner = weak;
        if (!owner) return;
        [owner->_lock lock];
        if (owner->_generation == generation && owner->_virtualStartupDeadline == deadline)
            [owner expireVirtualStartupIfNeededLocked:deadline];
        [owner->_lock unlock];
    });
}
- (BOOL)isLiveDeviceResizeLocked {
    return _desktopResizeRequiresOrientation && !_desktopResizeHandoff && !_desktopResizeSelection;
}
- (BOOL)isRecoveringLiveDeviceResizeLocked {
    return [self isLiveDeviceResizeLocked] && _liveDeviceResizeRecoveryStarted > 0;
}
- (BOOL)needsLiveDeviceResizeWatchdogLocked {
    return [self isLiveDeviceResizeLocked]
        && (_desktopResizePending || _desktopResizeAwaiting || [self isRecoveringLiveDeviceResizeLocked]);
}
- (void)scheduleLiveDeviceResizeWatchdogLocked {
    NSInteger generation = _generation;
    NSUInteger inputEpoch = _inputEpoch;
    __weak CompanionVNCSession *weak = self;
    // The socket worker can block before, during, or after the resize write.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC),
                   dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        CompanionVNCSession *owner = weak;
        if (!owner) return;
        [owner->_lock lock];
        if (owner->_generation == generation && owner->_inputEpoch == inputEpoch
            && owner->_running && [owner needsLiveDeviceResizeWatchdogLocked]
            && !owner->_paused && !owner->_stopping && !owner->_interruptionInputSuspended) {
            double now = NSProcessInfo.processInfo.systemUptime;
            BOOL recovering = owner->_desktopResizeInterrupted || !(owner->_desktopResizePending || owner->_desktopResizeAwaiting);
            BOOL written = owner->_desktopResizeRequestWritten;
            BOOL waitingForImage = owner->_virtualImageStarted > 0;
            BOOL expired = recovering ? CompanionVNCBaselineTimedOut(now - owner->_liveDeviceResizeRecoveryStarted)
                : !written ? CompanionVNCVirtualLayoutTimedOut(now - owner->_desktopResizeAdmitted, false)
                : waitingForImage ? CompanionVNCVirtualImageTimedOut(now - owner->_virtualImageStarted, now - owner->_virtualImageLastProgress)
                    : CompanionVNCVirtualLayoutTimedOut(now - owner->_desktopResizeStarted, false);
            if (expired) {
                if (recovering) owner->_failureStage = 102;
                else if (written) {
                    if (waitingForImage) [owner recordVirtualImageTimeoutLocked];
                    else [owner recordVirtualLayoutTimeoutLocked];
                }
                owner->_stopping = YES;
                if (owner->_socket >= 0) shutdown(owner->_socket, SHUT_RDWR);
                dispatch_semaphore_signal(owner->_wake);
            } else [owner scheduleLiveDeviceResizeWatchdogLocked];
        }
        [owner->_lock unlock];
    });
}
- (void)resumeLiveDeviceResizeRecoveryLocked {
    if (![self needsLiveDeviceResizeWatchdogLocked]) return;
    // On return the retired resize can only recover input. Give a wedged
    // worker a bounded window to reach the message boundary and refresh pixels.
    _liveDeviceResizeRecoveryStarted = NSProcessInfo.processInfo.systemUptime;
    [self scheduleLiveDeviceResizeWatchdogLocked];
}
// A desktop-size change is owned by this same authenticated socket and input epoch.
- (BOOL)requestDesktopSizeWidth:(double)width height:(double)height {
    CompanionVNCDesktopSize size;
    return CompanionVNCDesktopSizeForViewport(width, height, &size)
        && [self requestDesktopSize:size handoff:NO requiresOrientation:NO];
}
- (BOOL)requestDesktopSize:(CompanionVNCDesktopSize)size handoff:(BOOL)handoff requiresOrientation:(BOOL)requiresOrientation {
    [_lock lock];
    BOOL permitted = ![self expireVirtualStartupIfNeededLocked:NSProcessInfo.processInfo.systemUptime] && [self canQueueDesktopResizeLocked]
        && (handoff ? [self canRequestDesktopSizeForHandoffLocked] : !_displayHandoffInputBlocked);
    if (permitted) {
        _virtualStartupDeadline = 0;
        _desktopResizeHandoff = handoff; _desktopResizeLateEligible = YES;
        _desktopResizeAdmitted = NSProcessInfo.processInfo.systemUptime; _desktopResizeSampleRecorded = NO;
        _desktopResizeSize = size; _desktopResizeRequiresOrientation = requiresOrientation;
        _desktopResizeSelection = NO; _desktopResizePending = YES; _desktopResizeOutcome = 1;
        _desktopResizeRequestWritten = _desktopResizeInterrupted = _desktopResizeVerificationFailed = NO;
        _liveDeviceResizeRecoveryStarted = 0;
        _inputReady = NO; _releaseInputRequested = YES; _inputEpoch++; _presentationEpoch++;
        [_events removeAllObjects]; [self retireNativeGesturesLocked]; [self retirePointerInteractionLocked];
        if ([self isLiveDeviceResizeLocked]) [self scheduleLiveDeviceResizeWatchdogLocked];
    }
    [_lock unlock]; dispatch_semaphore_signal(_wake); return permitted;
}
- (NSDictionary *)desktopDisplayLayout {
    [_lock lock]; NSDictionary *value = _desktopCatalogue ?: @{}; [_lock unlock]; return value;
}
- (BOOL)requestDesktopDisplayID:(uint32_t)identifier {
    [_lock lock];
    NSDictionary *display = nil;
    for (NSDictionary *candidate in _desktopResizeDisplays) if ([candidate[@"id"] unsignedIntValue] == identifier) display = candidate;
    BOOL permitted = (display || (identifier == 0 && _desktopCatalogueLayout.count)) && _coverageLayoutValid && _running && _established && _inputReady && _appleGestureServer && !_inputOnly
        && !_paused && !_stopping && !_reviewInputSuspended && !_displayHandoffInputBlocked && !_interruptionInputSuspended
        && !_localPointerInteractionActive && !_desktopResizeAwaiting && !_desktopResizePending;
    if (permitted && !_desktopResizeVirtualLayout && _baselinePresented && _expectedPixels > 0 && _receivedPixels == _expectedPixels
        && _coverageLayout.width == _framebufferWidth && _coverageLayout.height == _framebufferHeight
        && CompanionVNCDesktopSelectionMatches(&_coverageLayout, &_desktopCatalogueLayout, identifier)) {
        // A server need not announce a layout that is already active. Keep its
        // proven pixels/input and avoid waiting for an acknowledgement it won't send.
        _desktopResizeOutcome = 2; _desktopResizeNoops++;
        [_lock unlock]; [self report:@"Connected"]; return YES;
    }
    if (permitted) {
        _desktopResizeAdmitted = NSProcessInfo.processInfo.systemUptime; _desktopResizeSampleRecorded = NO;
        _desktopResizeLateEligible = NO; _desktopResizeHandoff = NO;
        _desktopResizeDisplayID = identifier; _desktopResizeSelection = YES; _desktopResizePending = YES; _desktopResizeOutcome = 1;
        _desktopResizeRequestWritten = _desktopResizeInterrupted = _desktopResizeVerificationFailed = NO;
        _desktopResizePixelWidth = identifier ? [display[@"pixelWidth"] intValue] : _desktopCatalogueLayout.width;
        _desktopResizePixelHeight = identifier ? [display[@"pixelHeight"] intValue] : _desktopCatalogueLayout.height;
        _desktopResizeLayoutSeen = NO;
        _inputReady = NO; _releaseInputRequested = YES; _inputEpoch++; _presentationEpoch++;
        [_events removeAllObjects]; [self retireNativeGesturesLocked]; [self retirePointerInteractionLocked];
    }
    [_lock unlock]; dispatch_semaphore_signal(_wake); return permitted;
}
- (BOOL)processDesktopSizeChange:(rfbClient *)client {
    [_lock lock];
    if (_desktopResizeHandoff && _desktopResizeInterrupted) { [_lock unlock]; return NO; }
    if (!_desktopResizeAwaiting && ![self waitingForVirtualPresentationLocked]
        && ![self verifyingReplacementVirtualDisplayLocked]) _virtualImageStarted = 0;
    // A UI request can arrive after this loop iteration captured its release
    // flags. Wait for the next iteration to actually release sent input first.
    if (_desktopResizePending && _releaseInputRequested) { [_lock unlock]; return YES; }
    BOOL pending = _desktopResizePending;
    BOOL allowed = _running && _established && _appleGestureServer && !_inputOnly && !_paused
        && !_stopping && !_reviewInputSuspended && (!_displayHandoffInputBlocked || _desktopResizeHandoff)
        && !_interruptionInputSuspended && !_desktopResizeInterrupted;
    if (pending) _desktopResizePending = NO;
    BOOL cancel = (_desktopResizeAwaiting && !allowed) || (pending && (!allowed || !_coverageLayoutValid));
    BOOL exactRequestedLayout = [self matchesRequestedDesktopLayoutLocked];
    double layoutAge = NSProcessInfo.processInfo.systemUptime - _desktopResizeStarted;
    BOOL timedOut = _desktopResizeAwaiting && (_desktopResizeSelection
        ? CompanionVNCDesktopLayoutTimedOut(layoutAge, exactRequestedLayout)
        : CompanionVNCVirtualLayoutTimedOut(layoutAge, exactRequestedLayout || _virtualImageStarted > 0));
    BOOL handoffTimedOut = timedOut && _desktopResizeHandoff;
    if (cancel || timedOut) {
        _virtualImageStarted = 0;
        if (cancel) _desktopResizeLateEligible = NO;
        _desktopResizeVerificationFailed = timedOut && !cancel && !_desktopResizeSelection && _desktopResizeRequestWritten;
        BOOL differentVirtualSize = timedOut && !_desktopResizeSelection && _desktopResizeVirtualLayout && _coverageLayoutValid
            && _coverageLayout.count == 1 && _coverageLayout.width == client->width && _coverageLayout.height == client->height
            && ![self matchesRequestedWidth:client->width height:client->height];
        _desktopResizeAwaiting = NO; _desktopResizeTimedOut++; _desktopResizeOutcome = differentVirtualSize ? 4 : 3;
        if (handoffTimedOut) _failureStage = 117;
        if ([self isLiveDeviceResizeLocked] && _liveDeviceResizeRecoveryStarted == 0)
            _liveDeviceResizeRecoveryStarted = NSProcessInfo.processInfo.systemUptime;
        [self recordDesktopSwitchLocked:NSProcessInfo.processInfo.systemUptime];
    }
    if (pending && allowed && _coverageLayoutValid) {
        _virtualImageStarted = 0;
        _desktopResizeLayoutSeen = NO; _desktopResizeLayoutProbes = 0; _desktopResizeLayoutsAtWrite = _layoutMessages; _desktopResizeAwaiting = YES; _desktopResizeStarted = NSProcessInfo.processInfo.systemUptime; _desktopResizeLayoutMS = _desktopResizeCompleteMS = 0; _desktopResizeRequests++;
        _desktopResizeQueueMS = MAX(0, (_desktopResizeStarted - _desktopResizeAdmitted) * 1000);
        _desktopResizeRefreshRequests = _desktopResizePreLayoutRects = 0; _desktopResizePreLayoutCPU = 0;
        _desktopResizeMetricsReady = _desktopResizeProcessingClockAvailable = NO;
        _desktopResizeProcessingCPUMS = _desktopResizeCopyMS = _desktopResizeMainQueueMS = _desktopResizeFrameCallbackMS = 0;
        _desktopReadAtWrite = _desktopReadAtLayout = _desktopReadAtFrame = (CompanionVNCSwitchReadSnapshot){0};
        if (!_desktopResizeSelection) { _desktopResizePixelWidth = _desktopResizeSize.width * 2; _desktopResizePixelHeight = _desktopResizeSize.height * 2; }
    }
    BOOL send = pending && allowed && _coverageLayoutValid;
    CompanionVNCDesktopSize size = _desktopResizeSize; BOOL selection = _desktopResizeSelection; uint32_t identifier = _desktopResizeDisplayID;
    BOOL keepDelivery = send && selection && !_desktopResizeVirtualLayout && _automaticUpdatesActive;
    [_lock unlock];
    if (handoffTimedOut) return NO;
    if (cancel || timedOut) {
        if (![self resetBaseline:client]) return NO;
        _desktopRefreshPending = YES;
    }
    if (send) {
        // Physical selection reports its new geometry on the existing update
        // stream. Keep that stream alive; renew only after matching metadata.
        if ((!keepDelivery && ![self stopAutomaticUpdates:client]) || ![self resetBaseline:client]) return NO;
        uint8_t packet[CompanionVNCDesktopPacketBytes]; size_t length = selection ? 8 : CompanionVNCDesktopPacketBytes;
        if (selection) CompanionVNCDesktopSelectionPacket(identifier, packet);
        else if (!CompanionVNCDesktopDisplayPacket(size, packet, sizeof(packet))) return NO;
        CompanionVNCSwitchReadSnapshot readSnapshot = [self switchReadSnapshot];
        [_lock lock]; _desktopResizeUnreadAtWrite = UnreadRFBBytes(client); _desktopResizeRectsAtWrite = _updates; _desktopResizeCPUMSAtWrite = WorkerCPUTimeMS();
        _desktopReadAtWrite = readSnapshot;
        BOOL interrupted = _desktopResizeInterrupted, handoff = _desktopResizeHandoff;
        [_lock unlock];
        if (interrupted) return !handoff;
        if (!WriteToRFBServer(client, (char *)packet, (unsigned int)length)) return NO;
        [_lock lock];
        _desktopResizeRequestWritten = YES;
        _desktopResizeStarted = NSProcessInfo.processInfo.systemUptime;
        if (keepDelivery) _selectionDeliveryPreserved++;
        [_lock unlock];
        _desktopRefreshPending = YES;
    }
    return YES;
}

- (void)dealloc { CompanionVNCFrameSnapshotReset(&_frameSnapshot); free(_pixels); CompanionVNCCoverageFree(&_coverage); }
- (instancetype)init {
    if ((self = [super init])) {
        _lock = [NSLock new]; _events = [NSMutableArray new]; _heldKeys = [NSMutableSet new]; _desktopSwitchSamples = [NSMutableArray new];
#if TARGET_OS_IOS
        _composedTextReplies = [NSMutableDictionary new];
        _connectionIdentifier = NSUUID.UUID.UUIDString;
#endif
        _worker = dispatch_queue_create("media.jenny.maccompanion.rfb.owner", DISPATCH_QUEUE_SERIAL);
        _socket = -1; _wake = dispatch_semaphore_create(0);
        rfbClientLog = QuietLog; rfbClientErr = QuietLog;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ rfbClientRegisterExtension(&layoutExtension); });
    }
    return self;
}
- (BOOL)running { [_lock lock]; BOOL r = _running; [_lock unlock]; return r; }
- (BOOL)established { [_lock lock]; BOOL value = _running && _established && !_stopping; [_lock unlock]; return value; }
- (BOOL)connected { [_lock lock]; BOOL ready = _running && _inputReady && !_paused && !_stopping; [_lock unlock]; return ready; }
- (BOOL)desktopFrameReady {
    [_lock lock];
    BOOL ready = !_inputOnly && CompanionVNCConnectionReady(_running, _inputReady, _inputOnly,
        _paused, _stopping, _overflow, _awaitingResumeFrame, _baselinePresented);
    [_lock unlock]; return ready;
}
- (BOOL)displayHandoffInputBlocked { [_lock lock]; BOOL value = _displayHandoffInputBlocked; [_lock unlock]; return value; }
- (NSInteger)expiredVirtualDisplayHandoffStageAtTime:(NSTimeInterval)now {
    [_lock lock];
    NSInteger stage = 0;
    BOOL writtenHandoff = _desktopResizeHandoff && _desktopResizeRequestWritten
        && (_desktopResizeAwaiting || [self waitingForVirtualPresentationLocked]);
    BOOL replacementImage = _running && _established && [self waitingForReplacementVirtualImageLocked];
    if ((writtenHandoff || replacementImage) && _displayHandoffInputBlocked
        && !_desktopResizeInterrupted && !_paused && !_stopping) {
        if (_virtualImageStarted > 0) {
            if (CompanionVNCVirtualImageTimedOut(now - _virtualImageStarted, now - _virtualImageLastProgress)) stage = 120;
        } else if (CompanionVNCVirtualLayoutTimedOut(now - _desktopResizeStarted, false)) stage = 117;
    }
    [_lock unlock];
    return stage;
}
- (void)setDisplayHandoffInputBlocked:(BOOL)value {
    [_lock lock];
    if (_displayHandoffInputBlocked != value) {
        _displayHandoffInputBlocked = value; _inputEpoch++;
        if (!value) {
            _desktopResizeHandoff = NO;
            _virtualStartupDeadline = 0;
            _inputBlockedSinceStartup = NO;
        } else {
            [self retirePointerInteractionLocked]; [self retireNativeGesturesLocked];
            _releaseInputRequested = YES; [_events removeAllObjects]; _queuedPointerMask = 0;
#if TARGET_OS_IOS
            [self cancelComposedTextLocked];
#endif
        }
    }
    [_lock unlock]; dispatch_semaphore_signal(_wake);
}
- (BOOL)inputOnly { [_lock lock]; BOOL value = _inputOnly; [_lock unlock]; return value; }
- (BOOL)desktopFramebufferAvailable {
    [_lock lock]; size_t bytes;
    BOOL admitted = CompanionVNCFramebufferByteCount((int)_framebufferWidth, (int)_framebufferHeight, &bytes);
    [_lock unlock]; return admitted;
}
- (void)setInputOnly:(BOOL)value {
    [_lock lock]; size_t bytes;
    // A video request cannot take a working large-desktop input owner offline.
    if (_inputOnly && !value && _established && !CompanionVNCFramebufferByteCount((int)_framebufferWidth, (int)_framebufferHeight, &bytes)) {
        [_lock unlock]; return;
    }
    if (_inputOnly != value) {
        if (value) _virtualStartupDeadline = 0;
        [self retirePointerInteractionLocked]; [self retireNativeGesturesLocked]; _inputOnly = value; _modeChanged = YES; _presentationEpoch++; _inputEpoch++;
        if (_established) {
            // The owner releases the old mode before admitting input in the new one.
            _inputReady = NO; _awaitingResumeFrame = !value; _releaseInputRequested = YES;
            [_events removeAllObjects]; _queuedPointerMask = 0;
        }
#if TARGET_OS_IOS
        [self cancelComposedTextLocked];
#endif
    }
    [_lock unlock]; dispatch_semaphore_signal(_wake);
}
// Track gesture activity independently from incoming host observations.
- (BOOL)localPointerInteractionActive {
    [_lock lock]; BOOL active = _localPointerInteractionActive; [_lock unlock]; return active;
}
- (void)setLocalPointerInteractionActive:(BOOL)active {
    [_lock lock];
    active = active && [self canQueueInputLocked];
    if (_localPointerInteractionActive != active) { _localPointerInteractionActive = active; _pointerRevision++; }
    [_lock unlock];
}
- (void)retirePointerInteractionLocked { _localPointerInteractionActive = NO; _pointerRevision++; }

- (BOOL)nativeMagnificationSupported {
    [_lock lock]; BOOL supported = _appleGestureServer && _nativeGestureLayout; [_lock unlock]; return supported;
}
- (BOOL)nativeScrollingSupported { return self.nativeMagnificationSupported; }
// Lifecycle retirement invalidates every segment, including copied input sealed
// by an earlier shortcut boundary. Local recognizer cancellation is narrower.
- (void)retireNativeGesturesLocked {
    _gestureLifecycleEpoch++; _queuedMagnification = NO; _queuedScroll = NO;
    _admittedGestureOwner = nil;
    NSIndexSet *gestures = [_events indexesOfObjectsPassingTest:^BOOL(NSDictionary *event, NSUInteger index, BOOL *stop) { return event[@"magnifyPhase"] != nil || event[@"scrollPhase"] != nil; }];
    [_events removeObjectsAtIndexes:gestures];
    [self coalesceControlCleanupsLocked];
}
- (void)cancelActiveNativeGestureLocked {
    CompanionVNCGestureOwner *owner = _admittedGestureOwner;
    if (!owner) return; // Completed or boundary-sealed gestures are immutable.
    owner.cancelled = YES; _admittedGestureOwner = nil;
    _queuedMagnification = NO; _queuedScroll = NO;
    NSIndexSet *retired = [_events indexesOfObjectsPassingTest:^BOOL(NSDictionary *event, NSUInteger index, BOOL *stop) { return event[@"gestureOwner"] == owner; }];
    [_events removeObjectsAtIndexes:retired];
    [self coalesceControlCleanupsLocked];
}
- (void)cancelNativeGestures {
    [_lock lock];
    [self cancelActiveNativeGestureLocked];
    [_lock unlock]; dispatch_semaphore_signal(_wake);
}
- (BOOL)queueMagnification:(unsigned)phase delta:(double)delta x:(NSInteger)x y:(NSInteger)y {
    [_lock lock];
#if TARGET_OS_IOS
    if (_controlSequenceID) { [_lock unlock]; return NO; }
#endif
    BOOL ready = [self canQueueInputLocked] && _inputOnly
        && _appleGestureServer && _nativeGestureLayout;
    BOOL valid = isfinite(delta) && fabs(delta) <= .5 && (phase == 2 || delta == 0)
        && (phase == 1 ? !_queuedMagnification && !_queuedScroll && x >= 0 && y >= 0 && x < _framebufferWidth && y < _framebufferHeight : _queuedMagnification);
    BOOL room = [self inputQueueFitsLocked:1];
    BOOL accepted = ready && valid && room;
    if (accepted) {
        if (phase == CompanionVNCMagnifyBegan) _admittedGestureOwner = [CompanionVNCGestureOwner new];
        [_events addObject:@{@"magnifyPhase": @(phase), @"delta": @(delta), @"x": @(x), @"y": @(y), @"gestureLifecycleEpoch": @(_gestureLifecycleEpoch), @"gestureOwner": _admittedGestureOwner}];
        _queuedMagnification = phase != CompanionVNCMagnifyEnded;
        if (!_queuedMagnification) _admittedGestureOwner = nil;
    } else if (phase != CompanionVNCMagnifyBegan || (ready && !room)) {
        // End delivery cannot depend on finding space in a full input queue.
        [self cancelActiveNativeGestureLocked];
    }
    [_lock unlock]; dispatch_semaphore_signal(_wake); return accepted;
}
- (BOOL)beginMagnificationX:(NSInteger)x y:(NSInteger)y { return [self queueMagnification:1 delta:0 x:x y:y]; }
- (BOOL)changeMagnification:(double)delta { return [self queueMagnification:2 delta:delta x:0 y:0]; }
- (void)endMagnification { (void)[self queueMagnification:4 delta:0 x:0 y:0]; }
- (BOOL)releaseMagnification:(rfbClient *)client {
    _sentMagnificationOwner = nil;
    if (!_sentMagnification.active) return YES;
    uint8_t bytes[52]; size_t count = CompanionVNCMagnificationPacket(&_sentMagnification, 4, 0, 0, 0,
        _magnificationWidth, _magnificationHeight, bytes, sizeof(bytes));
    return count && WriteToRFBServer(client, (char *)bytes, (unsigned int)count);
}
- (BOOL)sendMagnificationEvent:(NSDictionary *)event client:(rfbClient *)client {
    CompanionVNCGestureOwner *owner = event[@"gestureOwner"];
    NSUInteger epoch = [event[@"gestureLifecycleEpoch"] unsignedIntegerValue];
    [_lock lock]; BOOL valid = owner && !owner.cancelled && epoch == _gestureLifecycleEpoch && _inputOnly && _inputReady && !_reviewInputSuspended && !_displayHandoffInputBlocked && !_interruptionInputSuspended && !_paused && !_stopping
        && _appleGestureServer && _nativeGestureLayout; [_lock unlock];
    if (!valid) return YES; // A discarded event cannot start or resume a gesture.
    unsigned phase = [event[@"magnifyPhase"] unsignedIntValue];
    if (phase == 1) {
        if (![self releaseRetiredNativeGestures:client]) return NO;
        if (![self releaseMagnification:client]) return NO;
        _magnificationWidth = client->width; _magnificationHeight = client->height; _sentMagnificationLifecycleEpoch = epoch; _sentMagnificationOwner = owner;
    } else if (!_sentMagnification.active || _sentMagnificationOwner != owner) return YES;
    uint8_t bytes[52]; size_t count = CompanionVNCMagnificationPacket(&_sentMagnification, phase, [event[@"delta"] doubleValue],
        [event[@"x"] intValue], [event[@"y"] intValue], _magnificationWidth, _magnificationHeight, bytes, sizeof(bytes));
    // The state marks begin before writing so even a failed partial group gets a release attempt.
    return count && WriteToRFBServer(client, (char *)bytes, (unsigned int)count);
}
- (BOOL)queueScroll:(unsigned)phase dx:(double)dx dy:(double)dy x:(NSInteger)x y:(NSInteger)y {
    [_lock lock];
#if TARGET_OS_IOS
    if (_controlSequenceID) { [_lock unlock]; return NO; }
#endif
    BOOL ready = [self canQueueInputLocked]
        && _appleGestureServer && _nativeGestureLayout;
    BOOL valid = (phase == 1 || phase == 2 || phase == 4) && isfinite(dx) && isfinite(dy)
        && fabs(dx) <= 2048 && fabs(dy) <= 2048 && (phase == 2 || (dx == 0 && dy == 0))
        && (phase == 1 ? !_queuedScroll && !_queuedMagnification && x >= 0 && y >= 0
            && x < _framebufferWidth && y < _framebufferHeight : _queuedScroll);
    BOOL room = [self inputQueueFitsLocked:1];
    BOOL accepted = ready && valid && room;
    if (accepted) {
        if (phase == 1) _admittedGestureOwner = [CompanionVNCGestureOwner new];
        [_events addObject:@{@"scrollPhase": @(phase), @"dx": @(dx), @"dy": @(dy), @"x": @(x), @"y": @(y), @"gestureLifecycleEpoch": @(_gestureLifecycleEpoch), @"gestureOwner": _admittedGestureOwner}];
        _queuedScroll = phase != 4;
        if (!_queuedScroll) _admittedGestureOwner = nil;
    } else if (phase != 1 || (ready && !room)) [self cancelActiveNativeGestureLocked];
    [_lock unlock]; dispatch_semaphore_signal(_wake); return accepted;
}
- (BOOL)beginScrollX:(NSInteger)x y:(NSInteger)y { return [self queueScroll:1 dx:0 dy:0 x:x y:y]; }
- (BOOL)changeScrollX:(double)dx y:(double)dy { return [self queueScroll:2 dx:dx dy:dy x:0 y:0]; }
- (void)endScroll { (void)[self queueScroll:4 dx:0 dy:0 x:0 y:0]; }
- (BOOL)releaseScroll:(rfbClient *)client {
    _sentScrollOwner = nil;
    if (!_sentScroll.active) return YES;
    uint8_t bytes[58]; size_t count = CompanionVNCScrollPacket(&_sentScroll, 4, 0, 0, 0, 0,
        _scrollWidth, _scrollHeight, bytes, sizeof(bytes));
    return count && WriteToRFBServer(client, (char *)bytes, (unsigned int)count);
}
- (BOOL)releaseRetiredNativeGestures:(rfbClient *)client {
    // Worker-only sent state, with cancellation/lifecycle decisions sampled
    // under the same lock used by producers. Never write while holding it.
    [_lock lock];
    BOOL magnification = _sentMagnificationOwner.cancelled || _sentMagnificationLifecycleEpoch != _gestureLifecycleEpoch;
    BOOL scroll = _sentScrollOwner.cancelled || _sentScrollLifecycleEpoch != _gestureLifecycleEpoch;
    [_lock unlock];
    return (!magnification || [self releaseMagnification:client]) && (!scroll || [self releaseScroll:client]);
}
- (BOOL)sendScrollEvent:(NSDictionary *)event client:(rfbClient *)client {
    CompanionVNCGestureOwner *owner = event[@"gestureOwner"];
    NSUInteger epoch = [event[@"gestureLifecycleEpoch"] unsignedIntegerValue];
    [_lock lock]; BOOL valid = owner && !owner.cancelled && epoch == _gestureLifecycleEpoch && _inputReady && !_reviewInputSuspended && !_displayHandoffInputBlocked && !_interruptionInputSuspended && !_paused && !_stopping
        && _appleGestureServer && _nativeGestureLayout; [_lock unlock];
    if (!valid) return YES;
    unsigned phase = [event[@"scrollPhase"] unsignedIntValue];
    if (phase == 1) {
        if (![self releaseRetiredNativeGestures:client]) return NO;
        if (![self releaseScroll:client]) return NO;
        _scrollWidth = client->width; _scrollHeight = client->height; _sentScrollLifecycleEpoch = epoch; _sentScrollOwner = owner;
    } else if (!_sentScroll.active || _sentScrollOwner != owner) return YES;
    uint8_t bytes[58]; size_t count = CompanionVNCScrollPacket(&_sentScroll, phase,
        [event[@"dx"] doubleValue], [event[@"dy"] doubleValue], [event[@"x"] intValue], [event[@"y"] intValue],
        _scrollWidth, _scrollHeight, bytes, sizeof(bytes));
    return count && WriteToRFBServer(client, (char *)bytes, (unsigned int)count);
}
- (BOOL)tryClickX:(NSInteger)x y:(NSInteger)y mask:(NSInteger)mask {
    [_lock lock]; BOOL accept = [self canQueueInputLocked] && [self inputQueueFitsLocked:2];
    if (accept) {
        [_events addObject:@{@"x": @(x), @"y": @(y), @"mask": @(mask), @"motion": @NO}];
        [_events addObject:@{@"x": @(x), @"y": @(y), @"mask": @0, @"motion": @NO}]; _queuedPointerMask = 0; _pointerRevision++;
    }
    [_lock unlock]; return accept;
}
- (BOOL)suspendInputForReview:(void (^)(void))completion {
    [_lock lock];
    if (_inputOnly || _displayHandoffInputBlocked || _reviewInputSuspended || _interruptionInputSuspended || !CompanionVNCConnectionReady(_running, _inputReady, _inputOnly,
        _paused, _stopping, _overflow, _awaitingResumeFrame, _baselinePresented)) {
        [_lock unlock]; return NO;
    }
    _desktopResizeLateEligible = NO;
    [self retirePointerInteractionLocked]; _reviewInputSuspended = YES; _releaseInputRequested = YES; _inputEpoch++;
#if TARGET_OS_IOS
    [self cancelComposedTextLocked];
#endif
    [self retireNativeGesturesLocked]; [_events removeAllObjects]; _queuedPointerMask = 0;
    _reviewReleaseCompletion = [completion copy];
    [_lock unlock]; dispatch_semaphore_signal(_wake); return YES;
}
- (void)resumeInputAfterReview {
    [_lock lock];
    // Review never pauses reception. The current baseline already incorporates
    // live updates; do not discard it or request every unchanged pixel again.
    // Real resize/replacement/background gates keep their existing readiness.
    _reviewInputSuspended = NO; _reviewReleaseCompletion = nil;
    [_lock unlock]; dispatch_semaphore_signal(_wake);
}
- (void)pauseWithCompletion:(void (^)(void))completion {
    [_lock lock];
    if (!_running || !_established || _stopping || _paused) { [_lock unlock]; if (completion) completion(); return; }
    [self retireNativeGesturesLocked];
    _desktopResizeLateEligible = NO;
    [self interruptDesktopResizeLocked];
    [self retirePointerInteractionLocked]; _paused = YES; _inputEpoch++; _pauses++; _inputReady = NO; _releaseInputRequested = YES; _presentationEpoch++;
    [_events removeAllObjects]; _queuedPointerMask = 0; _pauseCompletion = [completion copy];
#if TARGET_OS_IOS
    [self cancelComposedTextLocked];
#endif
    [_lock unlock]; dispatch_semaphore_signal(_wake);
}
- (void)suspendInputForInterruption {
    [_lock lock];
    if (_running && !_paused && !_stopping && !_interruptionInputSuspended) {
        _desktopResizeLateEligible = NO;
        [self interruptDesktopResizeLocked];
        [self retirePointerInteractionLocked]; _interruptionInputSuspended = YES; _releaseInputRequested = YES; _inputEpoch++;
#if TARGET_OS_IOS
        [self cancelComposedTextLocked];
#endif
        [self retireNativeGesturesLocked]; [_events removeAllObjects]; _queuedPointerMask = 0;
    }
    [_lock unlock]; dispatch_semaphore_signal(_wake);
}
- (void)interruptDesktopResizeLocked {
    if (((_desktopResizeHandoff && _displayHandoffInputBlocked) || [self isLiveDeviceResizeLocked])
        && (_desktopResizePending || _desktopResizeAwaiting || [self waitingForVirtualPresentationLocked]
            || [self isRecoveringLiveDeviceResizeLocked])) {
        _desktopResizeInterrupted = YES;
        _presentationEpoch++;
    }
}
- (void)resumeInputAfterInterruption {
    [_lock lock];
    // An interruption never owns the independent review gate or its refresh.
    // Pending releases still precede newly queued input on the socket owner.
    BOOL returning = _interruptionInputSuspended && !_paused && !_stopping;
    _interruptionInputSuspended = NO;
    if (returning) {
        if (_virtualStartupDeadline > 0) [self armVirtualStartupDeadlineLocked];
        [self resumeLiveDeviceResizeRecoveryLocked];
    }
    [_lock unlock]; dispatch_semaphore_signal(_wake);
}
- (void)resume {
    [_lock lock];
    if (_running && _paused && !_stopping) {
        _paused = NO; _interruptionInputSuspended = NO; _resumes++; _resumeRequested = YES; _awaitingResumeFrame = !_inputOnly; if (_inputOnly) _inputReady = YES; _presentationEpoch++;
        if (_virtualStartupDeadline > 0) [self armVirtualStartupDeadlineLocked];
        [self resumeLiveDeviceResizeRecoveryLocked];
    }
    [_lock unlock]; dispatch_semaphore_signal(_wake);
}
- (void)connectSocket:(int)socket username:(NSString *)username password:(NSString *)password {
    [self beginSocket:socket addresses:nil port:5900 user:username password:password];
}
- (void)connectHost:(NSString *)host username:(NSString *)username password:(NSString *)password {
    [self connectAddresses:@[host] port:5900 username:username password:password];
}
- (void)connectAddresses:(NSArray<NSString *> *)addresses port:(NSInteger)port username:(NSString *)username password:(NSString *)password {
    [self beginSocket:-1 addresses:[addresses copy] port:port user:username password:password];
}
- (BOOL)registerSocket:(int)socket {
    [_lock lock];
    BOOL accept = socket < 0 || !_stopping;
    // A separate descriptor keeps Stop's shutdown safe even when LibVNCClient
    // closes its descriptor internally on a failed handshake.
    if (accept) { if (_socket >= 0) close(_socket); _socket = socket >= 0 ? dup(socket) : -1; }
    if (socket < 0) _virtualStartupDeadline = 0;
    [_lock unlock]; return accept;
}
#if TARGET_OS_IOS && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
- (BOOL)awaitingMirrorGreeting {
    [_lock lock];
    BOOL pending = _running && !_stopping && !_established && !_credentialRequests && _socket < 0;
    [_lock unlock];
    return pending;
}
- (void)observeAuthenticatedFallback {
    void (^pending)(void) = self.fallbackHeaderPending;
    if (!pending) return;
    [_lock lock];
    NSInteger generation = _generation;
    BOOL eligible = _running && !_stopping && !_paused && !_established && _socket >= 0
        && _handshakeStage == 3 && _credentialRequests == 1;
    if (eligible) _handshakeStage = 4;
    [_lock unlock];
    if (!eligible) return;
    __weak CompanionVNCSession *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        CompanionVNCSession *owner = weakSelf;
        if (!owner) return;
        [owner->_lock lock];
        BOOL current = owner->_generation == generation && owner->_handshakeStage == 4 &&
            owner->_running && !owner->_stopping && !owner->_paused && !owner->_established && owner->_socket >= 0;
        [owner->_lock unlock];
        if (current) pending();
    });
}
#endif
- (void)beginSocket:(int)socket addresses:(NSArray<NSString *> *)addresses port:(NSInteger)port user:(NSString *)user password:(NSString *)password {
    [_lock lock];
    if (_running) { [_lock unlock]; if (socket >= 0) close(socket); return; }
    _inputBlockedSinceStartup = _displayHandoffInputBlocked;
    _activeNativeCatalogue = nil;
    _virtualStartupDeadline = 0;
    [self retirePointerInteractionLocked]; [self retireNativeGesturesLocked]; _appleGestureServer = NO; _nativeGestureLayout = NO;
    _sentMagnification = (CompanionVNCMagnification){0}; _sentScroll = (CompanionVNCScroll){0};
    _running = YES; _established = NO; _stopping = NO; _overflow = NO; _framePending = NO; _cursorPending = NO; _pendingCursorImage = nil; _inputReady = NO; _failureStage = _readFailure = 0;
    _desktopCatalogue = nil; _desktopResizeDisplays = nil; memset(&_desktopCatalogueLayout, 0, sizeof(_desktopCatalogueLayout));
    _desktopResizePending = _desktopResizeAwaiting = _desktopResizeSelection = _desktopResizeVirtualLayout = _desktopResizeLayoutSeen = NO;
    _desktopResizeRequests = _desktopResizeAccepted = _desktopResizeTimedOut = _desktopResizeOutcome = _desktopResizeLayoutResizes = _desktopResizeNoops = _desktopResizeMetadataRequests = 0;
    _desktopResizeRequiresOrientation = NO;
    _desktopResizeLayoutMS = _desktopResizeCompleteMS = 0;
    _desktopResizeLayoutProbes = _desktopResizeLayoutsAtWrite = _physicalLayoutAdoptions = _selectionDeliveryPreserved = 0;
    [_desktopSwitchSamples removeAllObjects]; _desktopResizeAdmitted = _desktopResizeQueueMS = 0;
    _desktopResizeSampleRecorded = YES; _routinePullPausedForSwitch = _baselineRequestSent = NO;
    _desktopResizeMetricsReady = _desktopResizeProcessingClockAvailable = _readMeasurementsInstalled = NO;
    _desktopReadAtWrite = _desktopReadAtLayout = _desktopReadAtFrame = (CompanionVNCSwitchReadSnapshot){0};
    _desktopResizeProcessingCPUMS = _desktopResizeCopyMS = _desktopResizeMainQueueMS = _desktopResizeFrameCallbackMS = 0;
    _fullRefreshRequests = _coalescedFullRefreshes = _routinePullRestarts = 0;
    _desktopResizeUnreadAtWrite = _desktopResizeRefreshRequests = _desktopResizePreLayoutRects = 0; _desktopResizePreLayoutCPU = 0;
    _desktopResizeDisplayID = 0; _desktopResizePixelWidth = _desktopResizePixelHeight = 0;
    _desktopResizeHandoff = _desktopResizeLateEligible = _physicalHandoffAtBoundary = NO;
    _desktopResizeRequestWritten = _desktopResizeInterrupted = _desktopResizeVerificationFailed = NO;
    _liveDeviceResizeRecoveryStarted = 0;
    _virtualImageStarted = 0;
    _readingVirtualImagePixels = NO;
    _handshakeStage = 0; _layoutDiagnostics = @{}; _layoutMessages = 0; _baselinePresented = NO; _coverageLayoutValid = NO; _metadataCallback = NO;
    _paused = NO; _reviewInputSuspended = NO; _interruptionInputSuspended = NO; _reviewReleaseCompletion = nil;
    _releaseInputRequested = NO; _resumeRequested = NO; _awaitingResumeFrame = NO; _presentationEpoch++;
    [_events removeAllObjects]; _queuedPointerMask = 0; _generation++; _connections++;
#if TARGET_OS_IOS
    _connectionIdentifier = NSUUID.UUID.UUIDString;
#endif
    [_lock unlock];
    [self report:@"Connecting"];
    [self runSocket:socket addresses:addresses port:port user:user password:password];
}
- (void)runSocket:(int)socket addresses:(NSArray<NSString *> *)addresses port:(NSInteger)port
             user:(NSString *)user password:(NSString *)password {
    dispatch_async(_worker, ^{
        @autoreleasepool {
            protocolFailure = 0; protocolStage = 0; readFailure = 0;
            NSData *u = [user dataUsingEncoding:NSUTF8StringEncoding], *p = [password dataUsingEncoding:NSUTF8StringEncoding];
            if (!CompanionVNCLoginBytes(u.bytes, u.length) || !CompanionVNCLoginBytes(p.bytes, p.length)) {
                if (socket >= 0) close(socket);
                [self finish:@"Enter a Mac login of 1–63 UTF-8 bytes per field"]; return;
            }
            int connection = socket;
            NSInteger routeFailure = 0;
            if (addresses) connection = CompanionVNCConnectAddresses(addresses, port, ^{
                [self->_lock lock]; BOOL stopped = self->_stopping; [self->_lock unlock]; return stopped;
            }, ^BOOL(int fd) { return [self registerSocket:fd]; }, ^(NSUInteger index, NSUInteger count) {
                [self report:count > 1 ? [NSString stringWithFormat:@"Contacting Mac · address %lu of %lu", (unsigned long)index, (unsigned long)count] : @"Contacting Mac"];
            }, &routeFailure, NULL);
            else if (![self registerSocket:connection]) { close(connection); [self finish:@"Disconnected"]; return; }
            if (connection < 0) {
                [self->_lock lock]; self->_failureStage = routeFailure; [self->_lock unlock];
                [self finish:routeFailure == 10 ? @"Address unavailable. Check the address, DNS or VPN connection." : @"Mac did not respond. Check Screen Sharing, VPN access and the port."]; return;
            }
            [self report:@"Signing in"];
            self->_cursorImage = nil; self->_cursorHotspot = CGPointZero; self->_cursorPosition = CGPointZero;
            self->_cursorPositionKnown = NO; self->_cursorPositionDirty = NO; self->_cursorDirty = YES;
            self->_extensionFailed = NO;
            self->_username = user; self->_password = password;
            rfbClient *client = rfbGetClient(8, 3, 4);
            if (!client) { [self->_lock lock]; self->_failureStage = 100; [self->_lock unlock]; [self registerSocket:-1]; close(connection); [self finish:@"Client allocation failed"]; return; }
            [self configureClient:client]; client->sock = connection;
            uint32_t schemes[] = {rfbARD};

            SetClientAuthSchemes(client, schemes, 1);
            // Both paths consume/clean up the client on failure; backing pixels are ours.
#if TARGET_OS_IOS && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
            fallbackOwner = !addresses && !self.inputOnly && self.fallbackHeaderPending ? self : nil;
#endif
            BOOL connected = [self initializeClient:client inputOnly:self.inputOnly];
#if TARGET_OS_IOS && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
            fallbackOwner = nil;
#endif
            self->_username = nil; self->_password = nil;
#if TARGET_OS_IOS && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
            void (^reopen)(void (^)(int)) = self.mirrorGreetingClosed;
            self.mirrorGreetingClosed = nil;
            // LibVNCClient suppresses the initial EOF log on preconnected
            // sockets. Confirm EOF on our duplicate before releasing it.
            BOOL greetingEOF = NO;
            if (!connected && reopen && !addresses && !protocolFailure &&
                (readFailure == 0 || readFailure == 2) &&
                (protocolStage == 0 || (protocolStage == 1 && appleGestureBanner))) {
                uint8_t byte;
                [self->_lock lock];
                greetingEOF = !self->_stopping && !self->_credentialRequests && self->_socket >= 0 &&
                    recv(self->_socket, &byte, 1, MSG_PEEK | MSG_DONTWAIT) == 0;
                [self->_lock unlock];
            }
#endif
            if (!connected) {
                [self registerSocket:-1];
                [self->_lock lock]; self->_failureStage = protocolFailure; [self->_lock unlock];
                NSArray *failures = @[@"Connection or handshake failed", @"Network read timed out",
                    @"Mac authentication method unsupported", @"ARD key generation failed",
                    @"ARD shared key failed", @"ARD key hashing failed", @"ARD credential encryption failed",
                    @"Credentials not supplied", @"Mac rejected login or Screen Sharing access", @"Desktop exceeds framebuffer limit"];
                NSString *failure = failures[MIN((NSUInteger)self->_failureStage, failures.count - 1)];
#if TARGET_OS_IOS && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                if (greetingEOF) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        reopen(^(int next) {
                            if (next < 0) {
                                dispatch_async(self->_worker, ^{ [self finish:failure]; });
                            } else {
                                // registerSocket checks Stop again on the worker.
                                [self runSocket:next addresses:nil port:port user:user password:password];
                            }
                        });
                    });
                    return;
                }
#endif
                [self finish:failure];
                return;
            }
            [self->_lock lock]; self->_appleGestureServer = appleGestureBanner; self->_established = !self->_stopping; self->_inputReady = self->_established; BOOL active = self->_established; [self->_lock unlock];
            if (active) [self report:self.inputOnly ? @"Connected" : @"Opening desktop"];
            [self processConnectedClient:client];
        }
    });
}
- (BOOL)initializeClient:(rfbClient *)client inputOnly:(BOOL)inputOnly {
#if TARGET_OS_OSX || TARGET_OS_IOS
    // LibVNCClient checks its read timeout only when a socket read would block.
    // The SSH tunnel hands us a blocking descriptor for the initial RFB greeting.
    if (!SetNonBlocking(client->sock)) { rfbClientCleanup(client); return NO; }
#else
    inputOnly = NO; // This target's managed library has no geometry-only decoder guard.
#endif
    if (!inputOnly) {
        int argc = 1; char *argv[] = {"MacCompanion", NULL};
        return rfbInitClient(client, &argc, argv);
    }
    // The socket is already connected. Reuse the library's complete authentication
    // and ServerInit exchange, omitting its viewer-only allocation/initial request.
    BOOL initialized = InitialiseRFBConnection(client);
    if (initialized) {
        client->width = client->si.framebufferWidth; client->height = client->si.framebufferHeight;
        initialized = [self admitInputOnlyGeometry:client] && SetFormatAndEncodings(client);
        if (initialized) [self configureFramebufferRequests:client];
    }
    if (!initialized) rfbClientCleanup(client);
    return initialized;
}
- (void)processConnectedClient:(rfbClient *)client {
    BOOL healthy = YES;
#if TARGET_OS_OSX || TARGET_OS_IOS
    // The optional hook is absent throughout the RFB authentication handshake.
    healthy = [self installDesktopReadService:client];
#endif
    while (healthy) {
        @autoreleasepool {
            [self->_lock lock]; BOOL stopping = self->_stopping || self->_overflow;
            BOOL paused = self->_paused, release = self->_releaseInputRequested, resume = self->_resumeRequested;
            BOOL inputOnly = self->_inputOnly, modeChanged = self->_modeChanged; self->_modeChanged = NO;
            self->_releaseInputRequested = NO; self->_resumeRequested = NO;
            void (^completion)(void) = release ? self->_pauseCompletion : nil;
            void (^reviewCompletion)(void) = release ? self->_reviewReleaseCompletion : nil;
            if (release) self->_reviewReleaseCompletion = nil;
            if (release) self->_pauseCompletion = nil;
            NSUInteger presentationEpoch = self->_presentationEpoch, inputEpoch = self->_inputEpoch;
            NSArray *events = [self->_events copy]; [self->_events removeAllObjects];
            [self->_lock unlock];
            if (stopping) break;
            if (resume || modeChanged) self->_automaticUpdatePending = YES;
            if (self->_sentMagnification.active && (release || paused || !inputOnly)) {
                healthy = [self releaseMagnification:client]; if (!healthy) break;
            }
            if (self->_sentScroll.active && (release || paused)) {
                healthy = [self releaseScroll:client]; if (!healthy) break;
            }
            healthy = [self releaseRetiredNativeGestures:client]; if (!healthy) break;
            if (release) healthy = [self releaseHeldKeysAndPointer:client];
            if (!healthy) break;
            // Release actually-sent input first, then disable server delivery
            // before acknowledging pause. A blocked subscription write cannot
            // take Stop's release budget away from held keys or buttons.
            // Cold input-only owners have no backing image. Allocate on this sole
            // owner before any video request or decoder can use the framebuffer.
            BOOL allocatedVideo = NO;
            if (!paused && !inputOnly && !client->frameBuffer) {
                if (![self allocate:client]) { healthy = NO; break; }
                allocatedVideo = YES; self->_desktopRefreshPending = YES;
            }
            healthy = [self processDesktopSizeChange:client]; if (!healthy) break;
            // Let the main-thread layout callback queue the preset before we start
            // streaming the physical desktop or block reading its next update.
            [self->_lock lock];
            BOOL physicalSource = !completion && !reviewCompletion && [self canQueueDesktopResizeLocked] && [self hasPhysicalHandoffSourceLocked];
            BOOL announcePhysicalSource = physicalSource && !self->_physicalHandoffAtBoundary;
            self->_physicalHandoffAtBoundary = physicalSource;
            BOOL awaitingVirtualRequest = physicalSource || (self->_desktopResizeHandoff && self->_desktopResizePending);
            [self->_lock unlock];
            if (announcePhysicalSource) [self report:@"Opening desktop"];
            if (awaitingVirtualRequest && !completion && !reviewCompletion) {
                dispatch_semaphore_wait(self->_wake, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC));
                continue;
            }
            healthy = [self configureDesktopUpdates:client]; if (!healthy) break;
            healthy = [self requestPendingDesktopLayout:client]; if (!healthy) break;
            if (completion) dispatch_async(dispatch_get_main_queue(), completion);
            if (reviewCompletion) dispatch_async(dispatch_get_main_queue(), reviewCompletion);
            if ((paused || inputOnly) && self->_frameSnapshot.provider)
                CompanionVNCFrameSnapshotReset(&self->_frameSnapshot);
            if (paused) {
                // No polling, decoding, or update requests while hidden. Stop/resume wake the owner.
                dispatch_semaphore_wait(self->_wake, DISPATCH_TIME_FOREVER); continue;
            }
            // LibVNCClient normally requests another frame automatically after every update.
            // On the sole socket owner, mask only update requests and use an empty rectangle
            // so even a server capability refresh cannot ask for desktop pixels in input-only.
            if (inputOnly) {
                if (resume || modeChanged) {
                    [self->_lock lock];
                    BOOL current = presentationEpoch == self->_presentationEpoch && self->_running && self->_established
                        && self->_inputOnly && !self->_paused && !self->_stopping && !self->_overflow;
                    if (current) { self->_inputReady = YES; self->_awaitingResumeFrame = NO; }
                    [self->_lock unlock];
                    if (current) [self report:@"Connected"];
                }
            }
            if (resume || modeChanged) { self->_cursorPositionKnown = NO; self->_cursorPositionDirty = NO; self->_cursorDirty = YES; }
            if (!inputOnly && (resume || modeChanged)) {
                if (!allocatedVideo && ![self resetBaseline:client]) { healthy = NO; break; }
                self->_desktopRefreshPending = YES;
            }
            if (!inputOnly && ![self maintainDesktopBaseline:client now:NSProcessInfo.processInfo.systemUptime]) { healthy = NO; break; }
            healthy = [self sendInputEvents:events client:client inputEpoch:inputEpoch];
            if (!healthy) break;
            if ([self shouldYieldForDisplayHandoff:client]) {
                // The frame callback can admit the resize or release the gate.
                // Stay at this message boundary until then, even with read-ahead.
                [self publishFrame:client];
                dispatch_semaphore_wait(self->_wake, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC));
                continue;
            }
            // ReadFromRFBServer can read ahead into LibVNCClient's own buffer.
            // WaitForMessage only selects the socket; it cannot see those bytes.
            BOOL buffered = client->buffered > 0;
            double waitStarted = NSProcessInfo.processInfo.systemUptime;
            int ready = buffered ? 1 : WaitForMessage(client, 10000);
            if (!buffered) self->_outerSocketWaitMS += MAX(0, (NSProcessInfo.processInfo.systemUptime - waitStarted) * 1000);
            if (buffered) { [self->_lock lock]; self->_bufferedReadDispatches++; [self->_lock unlock]; }
            if (ready < 0) { healthy = NO; break; }
            if (ready > 0) {
                if (![self handleServerMessage:client]) { healthy = NO; break; }
            }
            if (self->_extensionFailed) { healthy = NO; break; }
            [self publishFrame:client];
            [self publishCursor];
        }
    }
    // A disconnect cancels queued input and releases every gesture/key/button actually sent.
    [self releaseMagnification:client]; [self releaseScroll:client];
    [self releaseHeldKeysAndPointer:client];
    [self stopAutomaticUpdates:client];
#if TARGET_OS_OSX || TARGET_OS_IOS
    CompanionVNCSetReadService(client, NULL);
#endif
    [self registerSocket:-1]; rfbClientCleanup(client);
    if (self->_overflow) { [self->_lock lock]; self->_failureStage = 101; [self->_lock unlock]; }
    [self finish:self->_overflow ? @"Input queue full; disconnected safely" : self->_failureStage == 103 ? @"Desktop image could not be decoded — reconnect" : self->_failureStage == 102 || self->_failureStage == 120 ? @"Desktop did not finish loading — reconnect" : healthy ? @"Disconnected" : @"Connection ended — reconnect"];

}
// Installed by the sole owner only after the existing RFB handshake succeeds.
- (BOOL)installDesktopReadService:(rfbClient *)client {
#if TARGET_OS_OSX || TARGET_OS_IOS
    if (!SetNonBlocking(client->sock)) return NO;
    _socketReadMetrics = (CompanionVNCReadMetrics){0}; _outerSocketWaitMS = 0;
    _readService = (CompanionVNCReadService){.service = ServicePendingInput, .metrics = &_socketReadMetrics,
        .pixelRectangle = BeginPixelRectangle, .pixelProgress = RecordPixelProgress, .startupSize = HandleStartupSize};
    CompanionVNCSetReadService(client, &_readService);
    [_lock lock]; _readMeasurementsInstalled = YES; [_lock unlock];
#endif
    return YES;
}
// The raw descriptor is owner-only; the main thread uses captured snapshots.
- (CompanionVNCSwitchReadSnapshot)switchReadSnapshot {
    CompanionVNCSwitchReadSnapshot value = {0};
#if TARGET_OS_OSX || TARGET_OS_IOS
    value.socketBytes = _socketReadMetrics.socketBytes; value.deliveredBytes = _socketReadMetrics.deliveredBytes;
    value.waitMS = _socketReadMetrics.waitMS + _outerSocketWaitMS;
#endif
    return value;
}
- (BOOL)releaseHeldKeysAndPointer:(rfbClient *)client {
    BOOL released = YES;
    for (NSNumber *key in [_heldKeys copy]) {
#if TARGET_OS_IOS
        BOOL written = [self writeKeyEvent:key.unsignedIntValue down:NO client:client];
#else
        BOOL written = SendKeyEvent(client, key.unsignedIntValue, FALSE);
#endif
        if (written) [_heldKeys removeObject:key];
        else released = NO;
    }
    // A continuously gated Mirror or Virtual Display has no held pointer. A zero-button
    // event still carries an absolute position and can move the Mac's cursor.
    [_lock lock]; BOOL neverAdmittedInput = _inputBlockedSinceStartup; [_lock unlock];
    if (neverAdmittedInput) return released;
    BOOL pointerReleased = SendPointerEvent(client, (int)_lastX, (int)_lastY, 0);
    return released && pointerReleased;
}
- (BOOL)sendInputEvents:(NSArray<NSDictionary *> *)events client:(rfbClient *)client inputEpoch:(NSUInteger)inputEpoch {
    BOOL healthy = [self releaseRetiredNativeGestures:client];
    if (!healthy) return NO;
    for (NSUInteger index = 0; index < events.count; index++) {
        NSDictionary *event = events[index];
        NSUInteger sentCount = 1;
        [_lock lock];
        BOOL currentBatch = inputEpoch == _inputEpoch;
        BOOL acceptsInput = [self inputAdmissionLocked] == CompanionVNCInputAdmissionReady;
#if TARGET_OS_IOS
        NSString *textID = event[@"composedTextID"];
        if (textID) acceptsInput = acceptsInput && [self composedTextReadyLocked];
        BOOL retiredText = textID && !self->_composedTextReplies[textID];
#endif
        [self->_lock unlock];
        if (!currentBatch) break; // Never revive the copied batch after a quick return.
#if TARGET_OS_IOS
        // Pause can retire a group while this copied batch is blocked
        // in a write. Resume never makes that group eligible again.
        if (retiredText) continue;
        // A local queue barrier runs on the sole socket owner, after prior
        // accepted input and before the sequence. Cleanup is never user input.
        if ([event[@"controlCleanup"] boolValue]) {
            healthy = [self releaseMagnification:client] && [self releaseScroll:client];
            if (![self releaseHeldKeysAndPointer:client]) healthy = NO;
            if (!healthy) break;
            continue;
        }
#endif
        if (!acceptsInput) {
#if TARGET_OS_IOS
            [self cancelComposedText];
#endif
            break;
        }
        if (event[@"magnifyPhase"]) {
            healthy = [self sendMagnificationEvent:event client:client];
        } else if (event[@"scrollPhase"]) {
            healthy = [self sendScrollEvent:event client:client];
        } else if (event[@"key"]) {
            uint32_t key = [event[@"key"] unsignedIntValue]; BOOL down = [event[@"down"] boolValue];
#if TARGET_OS_IOS
            NSDictionary *release = index + 1 < events.count ? events[index + 1] : nil;
            BOOL pair = textID && down && [event[@"composedTextPair"] boolValue]
                && [release[@"composedTextID"] isEqual:textID]
                && [release[@"key"] isEqual:event[@"key"]] && ![release[@"down"] boolValue];
            if (pair) {
                healthy = [self writeKeyPair:key client:client];
                if (healthy) {
                    // Both messages have been written. Complete through the
                    // release event, preserving its group identity and end tag.
                    index++; event = release; down = NO; sentCount = 2;
                }
            } else healthy = [self writeKeyEvent:key down:down client:client];
#else
            healthy = SendKeyEvent(client, key, down);
#endif
            if (down) [_heldKeys addObject:@(key)];
            else if (healthy) [_heldKeys removeObject:@(key)];
        } else {
            self->_lastX = MAX(0, MIN(client->width - 1, [event[@"x"] integerValue]));
            self->_lastY = MAX(0, MIN(client->height - 1, [event[@"y"] integerValue]));
            healthy = SendPointerEvent(client, (int)self->_lastX, (int)self->_lastY, [event[@"mask"] intValue]);
        }
        [self->_lock lock]; self->_inputs += sentCount; [self->_lock unlock];
#if TARGET_OS_IOS
        if (healthy && [event[@"composedTextEnd"] boolValue]) [self completeComposedText:textID written:YES];
#endif
        if (!healthy) break;
    }
    return healthy;
}
- (BOOL)servicePendingInput:(rfbClient *)client {
    // Invoked synchronously by the existing parser on its sole socket owner.
    // Boundaries requiring release/reconfiguration remain on the outer loop.
    [_lock lock];
    if (_desktopResizeHandoff && _desktopResizeInterrupted) { [_lock unlock]; return NO; }
    BOOL waitingForVirtualLayout = (_desktopResizeHandoff || (_desktopResizeRequiresOrientation && !_desktopResizeSelection))
        && _desktopResizeAwaiting && !_desktopResizeInterrupted && !_paused && !_interruptionInputSuspended
        && _desktopResizeRequestWritten && _virtualImageStarted == 0;
    BOOL timingVirtualImage = !_desktopResizeInterrupted && !_paused && !_interruptionInputSuspended && [self virtualImagePendingLocked];
    BOOL timingLiveRecovery = [self isRecoveringLiveDeviceResizeLocked]
        || (_desktopResizeInterrupted && [self needsLiveDeviceResizeWatchdogLocked]);
    double now = NSProcessInfo.processInfo.systemUptime;
    BOOL timingStartup = _virtualStartupDeadline > 0;
    if (timingStartup && [self expireVirtualStartupIfNeededLocked:now]) { [_lock unlock]; return NO; }
    BOOL waitingForCorrection = !_paused && !_stopping && !_inputOnly && [self waitingForStartupSizeCorrectionLocked];
    if (!timingStartup && waitingForCorrection && CompanionVNCBaselineTimedOut(now - _baselineStarted)) {
        _failureStage = 102;
        [_lock unlock]; return NO;
    }
    if (waitingForVirtualLayout && CompanionVNCVirtualLayoutTimedOut(now - _desktopResizeStarted, false)) {
        [self recordVirtualLayoutTimeoutLocked];
        [_lock unlock]; return NO;
    }
    BOOL allowed = _established && [self inputAdmissionLocked] == CompanionVNCInputAdmissionReady
        && !_resumeRequested && !_modeChanged;
    NSArray *events = allowed && _events.count ? [_events copy] : nil;
    NSUInteger epoch = _inputEpoch, before = _inputs;
    if (events) [_events removeAllObjects];
    [_lock unlock];
    if (timingVirtualImage && ![self checkVirtualImageDeadline:NSProcessInfo.processInfo.systemUptime]) return NO;
    // The phase deadline replaces the library's cumulative read retry count.
    // Partial pixel reads update the image progress clock on this worker.
    if (waitingForVirtualLayout || timingVirtualImage || timingLiveRecovery || timingStartup || waitingForCorrection) client->readTimeout = 0;
    else if (_readingServerMessage) client->readTimeout = _ordinaryReadTimeout;
    if (!events) return allowed ? [self releaseRetiredNativeGestures:client] : YES;
    BOOL healthy = [self sendInputEvents:events client:client inputEpoch:epoch];
    [_lock lock]; _readServiceEvents += _inputs - before; [_lock unlock];
    return healthy;
}
- (void)beginPixelRectangle:(const rfbRectangle *)rect {
    _readingVirtualImagePixels = NO;
    if (_virtualImageStarted == 0 || !rect) return;
    [_lock lock];
    _readingVirtualImagePixels = _coverageLayoutValid && _desktopResizeVirtualLayout && _coverageLayout.count == 1
        && ([self waitingForReplacementVirtualImageLocked] ? [self matchesReplacementVirtualLayoutLocked]
            : [self matchesRequestedWidth:_coverageLayout.width height:_coverageLayout.height])
        && _coverage.width == _coverageLayout.width && _coverage.height == _coverageLayout.height
        && CompanionVNCCoverageNeedsRect(&_coverage, rect->x, rect->y, rect->w, rect->h);
    [_lock unlock];
}
- (void)recordPixelProgress {
    if (!_readingVirtualImagePixels) return;
    [_lock lock]; _virtualImageLastProgress = NSProcessInfo.processInfo.systemUptime; [_lock unlock];
}
- (BOOL)checkVirtualImageDeadline:(double)now {
    [_lock lock];
    BOOL expired = !_desktopResizeInterrupted && !_paused && !_interruptionInputSuspended && [self virtualImagePendingLocked]
        && CompanionVNCVirtualImageTimedOut(now - _virtualImageStarted, now - _virtualImageLastProgress);
    if (expired) [self recordVirtualImageTimeoutLocked];
    [_lock unlock];
    return !expired;
}
- (void)recordVirtualLayoutTimeoutLocked {
    if (_failureStage != 117) _desktopResizeTimedOut++;
    _desktopResizeVerificationFailed = YES;
    _failureStage = 117;
}
- (void)recordVirtualImageTimeoutLocked {
    NSInteger stage = _desktopResizeHandoff || [self waitingForReplacementVirtualImageLocked] ? 120 : 102;
    if (_failureStage == stage) return;
    _desktopResizeVerificationFailed = _desktopResizeRequestWritten;
    _failureStage = stage;
    _desktopResizeTimedOut++;
}
- (BOOL)matchesRequestedDesktopLayoutLocked {
    if (!_desktopResizeLayoutSeen || !_coverageLayoutValid) return NO;
    if (_desktopResizeSelection) {
        return _coverageLayout.width == _desktopResizePixelWidth && _coverageLayout.height == _desktopResizePixelHeight
            && CompanionVNCDesktopSelectionMatches(&_coverageLayout, &_desktopCatalogueLayout, _desktopResizeDisplayID);
    }
    return _coverageLayout.count == 1 && _desktopResizeVirtualLayout
        && [self matchesRequestedWidth:_coverageLayout.width height:_coverageLayout.height];
}
- (BOOL)framebufferMatchesRequestedDesktopLayoutLocked:(rfbClient *)client {
    BOOL layoutMatches = [self waitingForReplacementVirtualImageLocked]
        ? [self matchesReplacementVirtualLayoutLocked] : [self matchesRequestedDesktopLayoutLocked];
    return layoutMatches
        && client->width == _coverageLayout.width && client->height == _coverageLayout.height;
}
- (BOOL)waitingForVirtualPresentationLocked {
    return _desktopResizeHandoff && _displayHandoffInputBlocked && _desktopResizeOutcome == 2;
}
- (BOOL)verifyingReplacementVirtualDisplayLocked {
    return _replacementVirtualDisplayPreset > 0 && _desktopResizeRequests == 0 && _displayHandoffInputBlocked;
}
- (BOOL)waitingForReplacementVirtualImageLocked {
    return [self verifyingReplacementVirtualDisplayLocked] && !_baselinePresented && _virtualImageStarted > 0;
}
- (BOOL)waitingForReplacementVirtualImage {
    [_lock lock]; BOOL waiting = [self waitingForReplacementVirtualImageLocked]; [_lock unlock]; return waiting;
}
- (BOOL)matchesReplacementVirtualLayoutLocked {
    CompanionVNCDesktopSize size;
    return _coverageLayoutValid && _desktopResizeVirtualLayout && _coverageLayout.count == 1
        && [self resolveHandoffDesktopPreset:_replacementVirtualDisplayPreset size:&size]
        && CompanionVNCDesktopSizeMatches(_coverageLayout.width, _coverageLayout.height, size.width * 2, size.height * 2,
                                          [self handoffDesktopPresetRequiresOrientation:_replacementVirtualDisplayPreset]);
}
- (BOOL)virtualImagePendingLocked {
    return _virtualImageStarted > 0 && (_desktopResizeAwaiting || [self waitingForReplacementVirtualImageLocked]);
}
- (BOOL)shouldYieldForDisplayHandoff:(rfbClient *)client {
    if (!CompanionVNCCoverageReady(&_coverage)) return NO;
    [_lock lock];
    BOOL startupHandoff = [self verifyingVirtualStartupSourceLocked] && _appleGestureServer
        && [self handoffSourceGeometryMatchesLocked]
        && (![self waitingForReplacementVirtualImageLocked] || [self framebufferMatchesRequestedDesktopLayoutLocked:client]);
    BOOL targetReady = (_desktopResizeAwaiting || [self waitingForVirtualPresentationLocked]) && _virtualImageStarted > 0
        && [self framebufferMatchesRequestedDesktopLayoutLocked:client];
    BOOL yield = _coverageLayoutValid && (startupHandoff || targetReady)
        && _running && _established && !_stopping && !_paused && !_inputOnly && !_modeChanged && !_resumeRequested
        && !_reviewInputSuspended && !_interruptionInputSuspended;
    [_lock unlock];
    return yield;
}
// The decoder can issue several primitive writes for one completed update.
// Preserve its implementations and include each destination in snapshot damage.
// Only the completed update callback advances baseline coverage and readiness.
// The socket worker retains the session for the entire decode; individual
// tile callbacks can borrow its pointer without retaining it per fill.
static void FrameFill(rfbClient *client, int x, int y, int w, int h, uint32_t color) {
    __unsafe_unretained CompanionVNCSession *session = (__bridge CompanionVNCSession *)rfbClientGetClientData(client, &ownerTag);
    CompanionVNCFrameMarkRect(&session->_frameSnapshot, x, y, w, h);
    session->_decoderFill(client, x, y, w, h, color);
}
static void FrameBitmap(rfbClient *client, const uint8_t *pixels, int x, int y, int w, int h) {
    __unsafe_unretained CompanionVNCSession *session = (__bridge CompanionVNCSession *)rfbClientGetClientData(client, &ownerTag);
    CompanionVNCFrameMarkRect(&session->_frameSnapshot, x, y, w, h);
    session->_decoderBitmap(client, pixels, x, y, w, h);
}
static void FrameCopy(rfbClient *client, int srcX, int srcY, int w, int h, int destX, int destY) {
    __unsafe_unretained CompanionVNCSession *session = (__bridge CompanionVNCSession *)rfbClientGetClientData(client, &ownerTag);
    CompanionVNCFrameMarkRect(&session->_frameSnapshot, destX, destY, w, h);
    session->_decoderCopy(client, srcX, srcY, w, h, destX, destY);
}
- (void)configureClient:(rfbClient *)client {
    _automaticUpdatesActive = NO; _automaticUpdatePending = YES; _desktopRefreshPending = NO;
    _automaticUpdateWidth = _automaticUpdateHeight = 0;
    _appleCursorCache = [NSMutableDictionary new]; _appleCursorOrder = [NSMutableArray new]; _appleCursorBytes = 0;
    _cursorImage = nil; _cursorHotspot = CGPointZero; _cursorPositionKnown = NO; _cursorPositionDirty = NO; _cursorDirty = YES;
    [_lock lock]; _cursorImageAvailable = NO; [_lock unlock];
    decoderFailed = NO; appleGestureBanner = NO;
    rfbClientSetClientData(client, &ownerTag, (__bridge void *)self);
    free(client->serverHost);
    client->serverHost = strdup("selected-desktop"); client->listenSpecified = TRUE;
    client->MallocFrameBuffer = Allocate; client->GotFrameBufferUpdate = Updated;
    if (client->GotFillRect != FrameFill) {
        _decoderFill = client->GotFillRect; _decoderBitmap = client->GotBitmap; _decoderCopy = client->GotCopyRect;
        client->GotFillRect = FrameFill; client->GotBitmap = FrameBitmap; client->GotCopyRect = FrameCopy;
    }
    client->GetCredential = Credential;
    client->GotCursorShape = CursorShape; client->HandleCursorPos = CursorPosition;
    client->appData.useRemoteCursor = TRUE;
    client->canHandleNewFBSize = TRUE;
    client->connectTimeout = 8; client->readTimeout = 8;
    client->format.redShift = 16; client->format.greenShift = 8; client->format.blueShift = 0;
    client->format.bigEndian = FALSE; client->format.depth = 24;
    client->appData.encodingsString = "zlib hextile raw";
}
// Never let a server capability refresh turn an input-only update into pixels.
// Automatic delivery supplements response-driven incremental requests. Paused,
// input-only and switching owners temporarily suppress the routine pull chain.
- (void)configureFramebufferRequests:(rfbClient *)client {
    [_lock lock];
    BOOL switchBaseline = _appleGestureServer && _automaticUpdatesActive && (_desktopResizeAwaiting || _routinePullPausedForSwitch) && !_baselinePresented;
    if (switchBaseline) _routinePullPausedForSwitch = YES;
    BOOL suppress = _inputOnly || _paused || _desktopResizePending || (_desktopResizeAwaiting && !_desktopResizeLayoutSeen) || switchBaseline;
    BOOL stalePhysicalLayout = [self probingInitialPhysicalGeometryLocked]
        && (_coverageLayout.width != client->width || _coverageLayout.height != client->height);
    BOOL probeLayout = _prioritizeVirtualDisplayHandoff && _displayHandoffInputBlocked
        && (_established ? _appleGestureServer : appleGestureBanner)
        && (!_coverageLayoutValid || stalePhysicalLayout || [self waitingForStartupSizeCorrectionLocked]) && !_desktopResizeRequests;
    [_lock unlock];
    unsigned char *requests = &client->supportedMessages.client2server[rfbFramebufferUpdateRequest / 8];
    unsigned char bit = 1 << (rfbFramebufferUpdateRequest % 8);
    if (suppress) {
        *requests &= ~bit;
        rfbRectangle empty = {0, 0, 0, 0}; rfbClientSetUpdateRect(client, &empty);
    } else {
        rfbRectangle probe = {0, 0, 1, 1};
        *requests |= bit; rfbClientSetUpdateRect(client, probeLayout ? &probe : NULL);
    }
}
- (BOOL)maintainDesktopBaseline:(rfbClient *)client now:(double)now {
    if ([self waitingForDesktopLayout]) return YES;
    [_lock lock];
    if ([self expireVirtualStartupIfNeededLocked:now]) { [_lock unlock]; return NO; }
    BOOL timingStartup = _virtualStartupDeadline > 0;
    BOOL recovering = [self isRecoveringLiveDeviceResizeLocked];
    double recoveryStarted = recovering ? _liveDeviceResizeRecoveryStarted : 0;
    BOOL allowed = _running && _established && !_inputOnly && !_paused && !_stopping
        && !(_interruptionInputSuspended && recovering);
    BOOL presented = _baselinePresented;
    BOOL waitingForMatchingVirtual = _desktopResizeAwaiting && !_desktopResizeSelection && _virtualImageStarted == 0;
    BOOL virtualImage = [self virtualImagePendingLocked];
    BOOL wrongVirtualLayout = virtualImage && ![self framebufferMatchesRequestedDesktopLayoutLocked:client];
    BOOL waitingForCorrection = [self waitingForStartupSizeCorrectionLocked];
    BOOL probingSource = [self probingInitialPhysicalGeometryLocked];
    BOOL probeGeometry = _desktopRefreshPending && probingSource;
    // A late Apple layout can follow several updates from the old desktop.
    // One probe pixel alone is not evidence of a full image in progress.
    BOOL loadingSource = probingSource && !_baselinePresented && _receivedPixels > 1;
    [_lock unlock];
    if (!allowed) return YES;
    BOOL needsPixels = waitingForCorrection || wrongVirtualLayout || !CompanionVNCCoverageReady(&_coverage);
    double started = virtualImage ? _virtualImageStarted : MAX(_baselineStarted, recoveryStarted);
    double lastProgress = virtualImage ? _virtualImageLastProgress : _baselineLastProgress;
    int action = CompanionVNCBaselineWait;
    if (needsPixels && !waitingForMatchingVirtual) {
        double requestAge = now - _lastFullRefresh, progressAge = now - lastProgress;
        if (timingStartup) {
            action = CompanionVNCBaselineRetryAction(requestAge, progressAge, (unsigned)_fullRefreshRetries);
        } else if (loadingSource) {
            action = now - started >= VirtualStartupImageTimeoutSeconds || CompanionVNCBaselineTimedOut(progressAge)
                ? CompanionVNCBaselineExpired
                : CompanionVNCBaselineRetryAction(requestAge, progressAge, (unsigned)_fullRefreshRetries);
        } else {
            action = CompanionVNCBaselineRefreshAction(now - started, requestAge, progressAge, (unsigned)_fullRefreshRetries, virtualImage);
        }
    }
    if (action == CompanionVNCBaselineExpired) {
        [_lock lock];
        if (virtualImage) [self recordVirtualImageTimeoutLocked];
        else _failureStage = 102;
        [_lock unlock];
        return NO;
    }
    if (_desktopRefreshPending) {
        // A subscription rearm does not need another full copy of the same
        // incomplete baseline. Real reset/resize clears _baselineRequestSent.
        if (probeGeometry || waitingForCorrection) {
            // Keep reading for geometry without asking for the obsolete desktop.
            client->supportedMessages.client2server[rfbFramebufferUpdateRequest / 8] |= 1 << (rfbFramebufferUpdateRequest % 8);
            if (!SendFramebufferUpdateRequest(client, 0, 0, 1, 1, FALSE)) return NO;
        } else if (_baselineRequestSent && !presented) { [_lock lock]; _coalescedFullRefreshes++; [_lock unlock]; }
        else { if (![self requestFullDesktop:client]) return NO; _lastFullRefresh = now; action = CompanionVNCBaselineWait; }
        _desktopRefreshPending = NO;
    }
    if (action == CompanionVNCBaselineRetry && !waitingForCorrection) {
        if (![self requestFullDesktop:client]) return NO;
        [_lock lock]; _fullRefreshRetries++; [_lock unlock]; _lastFullRefresh = now;
    }
    return [self resumeDesktopPull:client];
}
- (BOOL)resumeDesktopPull:(rfbClient *)client {
    [_lock lock];
    BOOL send = _routinePullPausedForSwitch && _running && _established && _inputReady && _baselinePresented
        && !_desktopResizeAwaiting && !_desktopResizePending && ![self waitingForVirtualPresentationLocked]
        && !_paused && !_inputOnly && !_stopping && !_overflow;
    if (send) _routinePullPausedForSwitch = NO;
    [_lock unlock];
    if (!send) return YES;
    [self configureFramebufferRequests:client];
    BOOL sent = SendIncrementalFramebufferUpdateRequest(client);
    if (sent) { [_lock lock]; _routinePullRestarts++; [_lock unlock]; }
    return sent;
}
- (void)recordDesktopSwitchLocked:(double)now {
    if (_desktopResizeSampleRecorded || !_desktopResizeAdmitted || _desktopResizeStarted < _desktopResizeAdmitted) return;
    _desktopResizeSampleRecorded = YES;
    double complete = _desktopResizeCompleteMS > 0 ? _desktopResizeCompleteMS : MAX(0, (now - _desktopResizeStarted) * 1000);
    BOOL measured = _desktopResizeMetricsReady;
    NSDictionary *sample = @{@"sequence": @(_desktopResizeRequests), @"displayID": @(_desktopResizeSelection ? _desktopResizeDisplayID : 0),
        @"width": @(_desktopResizePixelWidth), @"height": @(_desktopResizePixelHeight), @"outcome": @(_desktopResizeOutcome),
        @"ownerQueueMS": @(_desktopResizeQueueMS), @"layoutMS": @(_desktopResizeLayoutMS), @"completeMS": @(complete),
        @"totalMS": @(_desktopResizeQueueMS + complete), @"freshImageMS": @(_desktopResizeLayoutSeen ? MAX(0, complete - _desktopResizeLayoutMS) : 0),
        @"metadataRequests": @(_desktopResizeLayoutProbes), @"layoutMessages": @(_layoutMessages - _desktopResizeLayoutsAtWrite),
        @"lastLayoutParsed": @([_layoutDiagnostics[@"parsed"] boolValue]), @"lastLayoutCurrentID": _layoutDiagnostics[@"currentDisplayID"] ?: @0,
        @"unreadBytesAtWrite": @(_desktopResizeUnreadAtWrite), @"pixelRectsBeforeLayout": @(_desktopResizePreLayoutRects),
        @"cpuBeforeLayoutMS": @(_desktopResizePreLayoutCPU), @"fullRefreshRequests": @(_desktopResizeRefreshRequests), @"retries": @(_fullRefreshRetries),
        @"readMeasurementsAvailable": @(measured), @"processingClockAvailable": @(_desktopResizeProcessingClockAvailable),
        @"rfbBytes": @(measured ? ReadCounterDelta(_desktopReadAtFrame.deliveredBytes, _desktopReadAtWrite.deliveredBytes) : 0),
        @"freshRfbBytes": @(measured ? ReadCounterDelta(_desktopReadAtFrame.deliveredBytes, _desktopReadAtLayout.deliveredBytes) : 0),
        @"socketReadBytes": @(measured ? ReadCounterDelta(_desktopReadAtFrame.socketBytes, _desktopReadAtWrite.socketBytes) : 0),
        @"socketWaitMS": @(measured ? MAX(0, _desktopReadAtFrame.waitMS - _desktopReadAtWrite.waitMS) : 0),
        @"freshSocketWaitMS": @(measured ? MAX(0, _desktopReadAtFrame.waitMS - _desktopReadAtLayout.waitMS) : 0),
        @"processingCPUMS": @(_desktopResizeProcessingCPUMS),
        @"freshProcessingCPUMS": @(_desktopResizeProcessingClockAvailable ? MAX(0, _desktopResizeProcessingCPUMS - _desktopResizePreLayoutCPU) : 0),
        @"frameCopyMS": @(_desktopResizeCopyMS), @"presentationQueueMS": @(_desktopResizeMainQueueMS), @"frameCallbackMS": @(_desktopResizeFrameCallbackMS)};
    while (_desktopSwitchSamples.count >= 12) [_desktopSwitchSamples removeObjectAtIndex:0];
    [_desktopSwitchSamples addObject:sample];
}
- (BOOL)requestPendingDesktopLayout:(rfbClient *)client {
    [_lock lock];
    double elapsed = NSProcessInfo.processInfo.systemUptime - _desktopResizeStarted;
    double nextAge = _desktopResizeLayoutProbes == 0 ? 0 : _desktopResizeLayoutProbes == 1 ? 0.5 : 1.5;
    BOOL needsLayout = !_desktopResizeLayoutSeen || (_desktopResizeRequiresOrientation && !_desktopResizeSelection
        && ![self matchesRequestedDesktopLayoutLocked]);
    BOOL send = _running && _established && !_paused && !_stopping && !_inputOnly
        && !_reviewInputSuspended && (!_displayHandoffInputBlocked || _desktopResizeHandoff) && !_interruptionInputSuspended
        && _desktopResizeAwaiting && _desktopResizeRequestWritten && !_desktopResizeInterrupted
        && needsLayout && _desktopResizeLayoutProbes < 3
        && isfinite(elapsed) && elapsed >= nextAge && elapsed < (_desktopResizeSelection ? 6 : 20);
    if (send) _desktopResizeLayoutProbes++;
    [_lock unlock];
    if (!send) return YES;
    // A host may consume the first tiny request before its asynchronous handoff.
    // Retry at bounded ages without selecting again or requesting old bulk pixels.
    client->supportedMessages.client2server[rfbFramebufferUpdateRequest / 8] |= 1 << (rfbFramebufferUpdateRequest % 8);
    BOOL sent = SendFramebufferUpdateRequest(client, 0, 0, 1, 1, FALSE);
    [self configureFramebufferRequests:client];
    if (sent) { [_lock lock]; _desktopResizeMetadataRequests++; [_lock unlock]; }
    return sent;
}
- (BOOL)waitingForDesktopLayout {
    [_lock lock]; BOOL waiting = _desktopResizePending || (_desktopResizeAwaiting && !_desktopResizeLayoutSeen); [_lock unlock]; return waiting;
}
- (BOOL)requestFullDesktop:(rfbClient *)client {
    [_lock lock]; BOOL permitted = _running && !_paused && !_inputOnly && !_stopping
        && !_desktopResizePending && (!_desktopResizeAwaiting || _desktopResizeLayoutSeen); [_lock unlock];
    if (!permitted) return YES;
    // The bit mask suppresses only the library's routine requests. An explicit
    // baseline refresh must reach the wire even in automatic-update mode.
    client->supportedMessages.client2server[rfbFramebufferUpdateRequest / 8] |= 1 << (rfbFramebufferUpdateRequest % 8);
    BOOL sent = SendFramebufferUpdateRequest(client, 0, 0, client->width, client->height, FALSE);
    [self configureFramebufferRequests:client];
    if (sent) {
        _baselineRequestSent = YES;
        [_lock lock]; _fullRefreshRequests++; if (_desktopResizeAwaiting) _desktopResizeRefreshRequests++; [_lock unlock];
    }
    return sent;
}
- (BOOL)stopAutomaticUpdates:(rfbClient *)client {
    if (!_automaticUpdatesActive) return YES;
    uint8_t packet[16];
    BOOL sent = CompanionVNCAppleUpdatePacket(_automaticUpdateWidth, _automaticUpdateHeight, false, packet)
        && WriteToRFBServer(client, (char *)packet, sizeof(packet));
    [_lock lock]; _automaticUpdatesActive = NO; if (sent) _automaticUpdateStops++; [_lock unlock];
    _automaticUpdatePending = YES;
    return sent;
}
- (BOOL)configureDesktopUpdates:(rfbClient *)client {
    [_lock lock];
    BOOL activeOwner = _running && _established && !_paused && !_inputOnly && !_stopping && _appleGestureServer
        && !(_interruptionInputSuspended && [self isRecoveringLiveDeviceResizeLocked]);
    BOOL waitingPhysicalSelection = activeOwner && !_desktopResizePending && _desktopResizeAwaiting
        && _desktopResizeSelection && !_desktopResizeVirtualLayout && !_desktopResizeLayoutSeen;
    BOOL keepDelivery = waitingPhysicalSelection && _automaticUpdatesActive && _coverageLayoutValid
        && _coverageLayout.width == client->width && _coverageLayout.height == client->height;
    BOOL permitted = activeOwner && !_desktopResizePending && (!_desktopResizeAwaiting || _desktopResizeLayoutSeen);
    [_lock unlock];
#if !(TARGET_OS_OSX || TARGET_OS_IOS)
    // Only clients advertising and rendering Apple cached cursors opt in.
    permitted = keepDelivery = NO;
#endif
    if (keepDelivery) {
        // Do not silence pending layout metadata, or arm a guessed/new rectangle.
        // The routine request chain remains masked and old pixels stay unusable.
        [self configureFramebufferRequests:client]; return YES;
    }
    BOOL eligible = permitted && _coverageLayoutValid && _coverageLayout.width == client->width
        && _coverageLayout.height == client->height;
    if (!eligible) {
        if (![self stopAutomaticUpdates:client]) return NO;
    } else if (!_automaticUpdatesActive || _automaticUpdatePending
               || _automaticUpdateWidth != client->width || _automaticUpdateHeight != client->height) {
        uint8_t packet[16];
        if (!CompanionVNCAppleUpdatePacket(client->width, client->height, true, packet)
            || !WriteToRFBServer(client, (char *)packet, sizeof(packet))) return NO;
        _automaticUpdateWidth = client->width; _automaticUpdateHeight = client->height;
        _automaticUpdatePending = NO; _desktopRefreshPending = YES;
        [_lock lock]; _automaticUpdatesActive = YES; _automaticUpdateStarts++; [_lock unlock];
    }
    [self configureFramebufferRequests:client]; return YES;
}
- (void)finish:(NSString *)state {
    [_lock lock];
    if (_desktopResizeAwaiting || _desktopResizePending) { _desktopResizeOutcome = 3; _desktopResizeAwaiting = NO; _desktopResizePending = NO; [self recordDesktopSwitchLocked:NSProcessInfo.processInfo.systemUptime]; }
    [_lock unlock];
    [self registerSocket:-1];
    CompanionVNCFrameSnapshotReset(&_frameSnapshot);
    free(_pixels); _pixels = NULL; CompanionVNCCoverageFree(&_coverage); _username = nil; _password = nil;
    _cursorImage = nil; _cursorPositionKnown = NO; _cursorPositionDirty = NO; _cursorDirty = NO;
    [_appleCursorCache removeAllObjects]; [_appleCursorOrder removeAllObjects]; _appleCursorBytes = 0;
    [_lock lock]; _cursorImageAvailable = NO; [self retirePointerInteractionLocked]; [self retireNativeGesturesLocked]; _appleGestureServer = NO; _nativeGestureLayout = NO; _running = NO; _established = NO; _inputReady = NO; _reviewInputSuspended = NO; _interruptionInputSuspended = NO; _reviewReleaseCompletion = nil; [_events removeAllObjects];
#if TARGET_OS_IOS
    [self cancelComposedTextLocked];
#endif
    [_lock unlock];
    [self report:state];
}
- (rfbCredential *)credential:(int)type {
    if (type != rfbCredentialTypeUser) return NULL;
#if TARGET_OS_IOS && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    BOOL (^authorize)(void) = self.authorizeFallbackLogin;
    if (authorize) {
        __block BOOL allowed = NO;
        if (NSThread.isMainThread) allowed = authorize();
        else dispatch_sync(dispatch_get_main_queue(), ^{ allowed = authorize(); });
        if (!allowed) return NULL;
    }
#endif
    [_lock lock];
    if (_stopping || !_running || _paused) { [_lock unlock]; return NULL; }
    protocolStage = 3;
    _handshakeStage = 3; _credentialRequests++;
    [_lock unlock];

    [self report:@"Authenticating with macOS"];
    rfbCredential *credential = calloc(1, sizeof(rfbCredential));
    if (credential) {
        credential->userCredential.username = strdup(_username.UTF8String ?: "");
        credential->userCredential.password = strdup(_password.UTF8String ?: "");
    }
    return credential;
}
- (BOOL)admitInputOnlyGeometry:(rfbClient *)client {
    if (!CompanionVNCInputGeometryValid(client->width, client->height)) { protocolFailure = 9; return NO; }
    CompanionVNCFrameSnapshotReset(&_frameSnapshot);
    free(_pixels); _pixels = NULL; client->frameBuffer = NULL; CompanionVNCCoverageFree(&_coverage);
    [_lock lock];
    [self retirePointerInteractionLocked]; [self retireNativeGesturesLocked];
    _framebufferWidth = client->width; _framebufferHeight = client->height;
    _baselinePresented = NO; _receivedPixels = _expectedPixels = 0; _presentationEpoch++;
    _nativeGestureLayout = CompanionVNCNativeGesturesSupported(YES, _coverageLayoutValid, client->width, client->height, _coverageLayout.width, _coverageLayout.height);
    if (_established) {
        _inputReady = NO; _releaseInputRequested = YES; _modeChanged = YES; _inputEpoch++;
        [_events removeAllObjects]; _queuedPointerMask = 0;
#if TARGET_OS_IOS
        [self cancelComposedTextLocked];
#endif
    }
    _handshakeStage = 5; [_lock unlock]; protocolStage = 5;
    _dirty = NO; _cursorPositionKnown = NO; _cursorPositionDirty = NO; _cursorDirty = YES;
    [self configureFramebufferRequests:client]; return YES;
}
- (rfbBool)allocate:(rfbClient *)client {
#if TARGET_OS_OSX || TARGET_OS_IOS
    if (self.inputOnly) return [self admitInputOnlyGeometry:client];
#endif
    [_lock lock];
    BOOL wasWaitingForCorrection = [self waitingForStartupSizeCorrectionLocked];
    NSDictionary *correction = [self correctsMirrorStartupLockedWidth:client->width height:client->height]
        ? _activeNativeCatalogue : nil;
    _framebufferWidth = client->width; _framebufferHeight = client->height;
    BOOL waitingForCorrection = [self waitingForStartupSizeCorrectionLocked];
    // A queued Connected callback must never see new dimensions with old pixels ready.
    [self retireBaselineLocked];
    NSInteger generation = _generation; NSUInteger epoch = _presentationEpoch;
    _automaticUpdatePending = YES; if (_established && !_inputOnly) _desktopRefreshPending = YES;
    _nativeGestureLayout = CompanionVNCNativeGesturesSupported(YES, _coverageLayoutValid, client->width, client->height, _coverageLayout.width, _coverageLayout.height);
    [_lock unlock];
    size_t bytes;
    if (!CompanionVNCFramebufferByteCount(client->width, client->height, &bytes)) { protocolFailure = 9; return FALSE; }
    uint8_t *pixels = calloc(1, (size_t)bytes);
    if (!pixels) return FALSE;
    if (![self resetBaseline:client continuingSizeCorrection:wasWaitingForCorrection && waitingForCorrection]) {
        free(pixels); return FALSE;
    }
    free(_pixels); _pixels = pixels; client->frameBuffer = pixels;
    // The old epoch's layout may still be queued. The server owes no repeat.
    if (correction) [self enqueueDisplayLayout:correction generation:generation epoch:epoch];
    protocolStage = 5;
    [_lock lock]; _handshakeStage = 5; _resizes++; [_lock unlock]; _dirty = NO;
    _cursorPositionKnown = NO; _cursorPositionDirty = NO; _cursorDirty = YES;
    // LibVNCClient writes its first update request immediately after this
    // authenticated allocation. Solicit the Apple layout before a full image.
    if (!_established && _prioritizeVirtualDisplayHandoff && appleGestureBanner)
        [self configureFramebufferRequests:client];
    [_lock lock];
    BOOL probeGeometry = [self probingInitialPhysicalGeometryLocked];
    // A changed startup geometry already schedules its own nonincremental probe.
    _startupSizeAnnouncementHandled = probeGeometry;
    [_lock unlock];
    if (probeGeometry || waitingForCorrection) {
        // LibVNCClient otherwise writes a full request for NewFBSize before
        // returning to the owner. Re-arm the probe at the message boundary.
        rfbRectangle probe = {0, 0, 1, 1}; rfbClientSetUpdateRect(client, &probe);
        client->supportedMessages.client2server[rfbFramebufferUpdateRequest / 8] &= ~(1 << (rfbFramebufferUpdateRequest % 8));
    }
    return TRUE;
}
- (BOOL)resetBaseline:(rfbClient *)client {
    [_lock lock]; [self retireBaselineLocked]; [_lock unlock];
    return [self resetBaseline:client continuingSizeCorrection:NO];
}
- (void)retireBaselineLocked {
    BOOL probeGeometry = [self probingInitialPhysicalGeometryLocked];
    [self retirePointerInteractionLocked]; _fullRefreshRetries = 0; _baselinePresented = NO; _presentationEpoch++;
    if (_established && !_inputOnly) {
        _releaseInputRequested = _releaseInputRequested || _inputReady;
        // This fresh owner's independent handoff gate already blocks all user input.
        // A startup geometry correction still allows a metadata-only resize request.
        if (!probeGeometry) { _inputReady = NO; _awaitingResumeFrame = YES; }
#if TARGET_OS_IOS
        [self cancelComposedTextLocked];
#endif
        [self retireNativeGesturesLocked]; [_events removeAllObjects]; _queuedPointerMask = 0;
    }
}
// The caller has retired input and presentation under the geometry lock.
- (BOOL)resetBaseline:(rfbClient *)client continuingSizeCorrection:(BOOL)continuingSizeCorrection {
    CompanionVNCFrameSnapshotReset(&_frameSnapshot);
    // Metadata may reset a cold input-only baseline; it must not allocate pixels or maps.
    if (self.inputOnly && !client->frameBuffer) {
        CompanionVNCCoverageFree(&_coverage); [self applyCoverageLayout:client]; return YES;
    }
    if (!CompanionVNCCoverageReset(&_coverage, client->width, client->height)) return NO;
    _lastFullRefresh = _baselineLastProgress = NSProcessInfo.processInfo.systemUptime;
    if (!continuingSizeCorrection) _baselineStarted = _lastFullRefresh;
    _baselineRequestSent = NO;
    _dirty = NO; _cursorPositionKnown = NO; _cursorPositionDirty = NO; _cursorDirty = YES;
    [self applyCoverageLayout:client]; return YES;
}
- (void)applyCoverageLayout:(rfbClient *)client {
    // Only exact backing geometry can omit gaps. Unknown/scaled layouts keep full coverage.
    CompanionVNCCoverageClearRequirements(&_coverage);
    if (_coverageLayoutValid && _coverageLayout.width == client->width && _coverageLayout.height == client->height) {
        for (NSUInteger i = 0; i < _coverageLayout.count; i++) {
            CompanionVNCDisplay d = _coverageLayout.displays[i];
            CompanionVNCCoverageRect(&_coverage, d.x, d.y, d.width, d.height, true);
        }
    } else { CompanionVNCCoverageRect(&_coverage,0,0,client->width,client->height,true); }
    [_lock lock]; _receivedPixels = _coverage.received; _expectedPixels = _coverage.expected; [_lock unlock];
}
- (void)updatedX:(int)x y:(int)y width:(int)width height:(int)height {
    if (decoderFailed) {
        decoderFailed = NO; _extensionFailed = YES;
        [_lock lock]; _decoderFailures++; _failureStage = 103; [_lock unlock];
        return;
    }
    if (_metadataCallback) { _metadataCallback = NO; return; }
    CompanionVNCFrameMarkRect(&_frameSnapshot, x, y, width, height);
    size_t before = _coverage.received;
    if (!CompanionVNCCoverageReady(&_coverage)) CompanionVNCCoverageRect(&_coverage, x, y, width, height, false);
    [_lock lock];
    if (_coverage.received > before) {
        _baselineLastProgress = NSProcessInfo.processInfo.systemUptime;
        BOOL matchingImageLayout = [self waitingForReplacementVirtualImageLocked]
            ? [self matchesReplacementVirtualLayoutLocked] : [self matchesRequestedDesktopLayoutLocked];
        if ([self virtualImagePendingLocked] && matchingImageLayout
            && _coverage.width == _coverageLayout.width && _coverage.height == _coverageLayout.height) {
            _virtualImageLastProgress = _baselineLastProgress;
        }
    }
    _dirty = YES;
    _updates++; _receivedPixels = _coverage.received; _expectedPixels = _coverage.expected; [_lock unlock];
}
- (BOOL)ignoreNativeSelectionLocked:(const CompanionVNCDisplayLayout *)layout {
    if (!_appleGestureServer || _inputOnly || (_desktopResizeSelection && _desktopResizeDisplayID)) return NO;
    // A monitor report isn't a request to leave the full desktop. This stays
    // true across size corrections, presentation and virtual display setup.
    if (_activeNativeCatalogue) return YES;
    // Some Macs only send a single monitor. Allow it to establish Mirror
    // when it describes the actual framebuffer, never an unrelated size.
    return !_coverageLayoutValid && _inputBlockedSinceStartup && !_prioritizeVirtualDisplayHandoff
        && !_desktopResizeRequests && (layout->width != _framebufferWidth || layout->height != _framebufferHeight);
}
- (rfbBool)displayLayout:(rfbClient *)client {
    return [self displayLayout:client encoding:1105];
}
- (rfbBool)displayLayout:(rfbClient *)client encoding:(int)encoding {
    _metadataCallback = YES;
    uint8_t prefix[2];
    if (!ReadFromRFBServer(client, (char *)prefix, 2)) { _extensionFailed = YES; return TRUE; }
    size_t length = CompanionVNCBE16(prefix);
    NSMutableData *body = [NSMutableData dataWithLength:length];
    if (length && !ReadFromRFBServer(client, body.mutableBytes, (unsigned int)length)) { _extensionFailed = YES; return TRUE; }
    CompanionVNCDisplayLayout decoded = {0};
    NSMutableArray *views = [NSMutableArray new];
    CGFloat aspect = 0;
    BOOL parsed = encoding == 1105 && CompanionVNCDecodeDisplayLayout(body.bytes, length, &decoded);
    BOOL selectedCatalogue = NO, retainedCurrentStream = NO;
    if (!parsed && encoding == 1105) {
        [_lock lock];
        if (_desktopResizeSelection && !_desktopResizePending && _desktopResizeDisplayID && _desktopResizeRequests > 0) {
            selectedCatalogue = CompanionVNCDecodeSelectedDisplayLayout(body.bytes, length, _desktopResizeDisplayID, &_desktopCatalogueLayout, &decoded);
            parsed = selectedCatalogue;
        }
        if (!parsed && _desktopResizeSelection && (_desktopResizePending || _desktopResizeAwaiting)
            && _coverageLayoutValid && !_desktopResizeVirtualLayout && _coverageLayout.count == 1) {
            // A packet already in flight can still name the proven old stream.
            // Validate all catalogue records, but never acknowledge the new target.
            CompanionVNCDisplay current = _coverageLayout.displays[0];
            CompanionVNCDisplayLayout previous = {0};
            retainedCurrentStream = current.id != _desktopResizeDisplayID
                && CompanionVNCDecodeSelectedDisplayLayout(body.bytes,length,current.id,&_desktopCatalogueLayout,&previous)
                && (CompanionVNCBE32((const uint8_t *)body.bytes + 14) & 1) == 0
                && previous.width == _coverageLayout.width && previous.height == _coverageLayout.height
                && current.x == 0 && current.y == 0
                && current.width == previous.displays[0].width && current.height == previous.displays[0].height;
        }
        [_lock unlock];
    }
    BOOL probeNewVirtual = parsed && length >= 18 && (CompanionVNCBE32((const uint8_t *)body.bytes + 14) & 1) != 0
        && !CompanionVNCIsHeadlessDesktop(body.bytes, length);
    // Retain only numeric geometry, never the opaque payload or framebuffer.
    const uint8_t *p = body.bytes;
    NSMutableDictionary *geometry = [@{@"encoding": @(encoding), @"bodyLength": @(length), @"parsed": @(parsed)} mutableCopy];
    if (length >= 20) {
        geometry[@"version"] = @(CompanionVNCBE16(p));
        geometry[@"scaledWidth"] = @(CompanionVNCBE16(p + 2));
        geometry[@"scaledHeight"] = @(CompanionVNCBE16(p + 4));
        geometry[@"backingWidth"] = @(CompanionVNCBE16(p + 6));
        geometry[@"backingHeight"] = @(CompanionVNCBE16(p + 8));
        geometry[@"declaredCount"] = @(CompanionVNCBE16(p + 18));
        geometry[@"currentDisplayID"] = @(CompanionVNCBE32(p + 10));
        geometry[@"normalizedSelectedStream"] = @(selectedCatalogue);
        NSMutableArray *records = [NSMutableArray new];
        for (NSUInteger i = 0; i < MIN((length - 20) / 56, 32); i++) {
            const uint8_t *r = p + 20 + i * 56;
            [records addObject:@{@"id": @(CompanionVNCBE32(r + 16)), @"rect20": @[@(CompanionVNCBE16(r + 20)), @(CompanionVNCBE16(r + 22)), @(CompanionVNCBE16(r + 24)), @(CompanionVNCBE16(r + 26))],
                @"rect28": @[@(CompanionVNCBE16(r + 28)), @(CompanionVNCBE16(r + 30)), @(CompanionVNCBE16(r + 32)), @(CompanionVNCBE16(r + 34))]}];
        }
        geometry[@"records"] = records;
    }
    if (retainedCurrentStream) { geometry[@"parsed"] = @YES; geometry[@"retainedCurrentStream"] = @YES; }
    [_lock lock]; _layoutMessages++; _layoutDiagnostics = geometry; [_lock unlock];
    if (retainedCurrentStream) return TRUE; // Preserve validated geometry and its live subscription.
    if (encoding == 1101) { [self report:@"Connected"]; return TRUE; }
    BOOL nativeLayout = parsed && !selectedCatalogue && !probeNewVirtual;
    BOOL nativeAllDisplays = nativeLayout && CompanionVNCBE32(p + 10) == UINT32_MAX;
    BOOL nativeCatalogue = nativeAllDisplays || (nativeLayout && CompanionVNCBE32(p + 10) == 0);
    [_lock lock];
    if (nativeLayout && !nativeCatalogue && [self ignoreNativeSelectionLocked:&decoded]) {
        [_lock unlock]; return TRUE;
    }
    // A same-geometry layout can signal an agent handoff that dropped arming.
    _automaticUpdatePending = YES;
    BOOL wasWaitingForCorrection = [self waitingForStartupSizeCorrectionLocked];
    // The previous catalogue must already match the framebuffer. Repeating
    // mismatched startup metadata cannot establish that match, even in Mirror.
    BOOL previousPhysicalCatalogue = _coverageLayoutValid && _desktopCatalogueLayout.count > 0 && !_desktopResizeVirtualLayout
        && _coverageLayout.width == _framebufferWidth && _coverageLayout.height == _framebufferHeight;
    BOOL physicalCatalogueRecovery = nativeAllDisplays && previousPhysicalCatalogue
        && _running && _established && _appleGestureServer && !_inputOnly && !_paused && !_stopping
        && !_desktopResizePending && !_desktopResizeAwaiting && (!_desktopResizeSelection || _desktopResizeDisplayID == 0);
    BOOL hadLayout = _coverageLayoutValid;
    // A native desktop and a virtual display can share an ID and backing
    // rectangle. Mirror must retire the old image even without a resize request.
    BOOL virtualStartup = [self verifyingVirtualStartupSourceLocked]
        && (_virtualStartupDeadline > 0 || (probeNewVirtual && (decoded.count == 1 || _receivedPixels > 0)));
    BOOL modeChanged = encoding == 1105 && _desktopResizeVirtualLayout != probeNewVirtual
        && (hadLayout || virtualStartup || _desktopResizeRequests > 0 || [self waitingForReplacementVirtualImageLocked]);
    if (encoding == 1105) _desktopResizeVirtualLayout = probeNewVirtual;
    BOOL changed = modeChanged || (hadLayout && (!parsed || _coverageLayout.width != decoded.width
        || _coverageLayout.height != decoded.height || _coverageLayout.count != decoded.count
        || memcmp(_coverageLayout.displays, decoded.displays, sizeof(CompanionVNCDisplay) * decoded.count) != 0));
    _coverageLayoutValid = parsed; if (parsed) _coverageLayout = decoded;
    _activeNativeCatalogue = nil;
    // A display-info response can announce a new canvas without DesktopSize.
    // Explicit changes, matching replacement layouts, and validated All Displays recovery may adopt it.
    BOOL lateResultAllowed = _desktopResizeSelection || (_desktopResizeLateEligible && NSProcessInfo.processInfo.systemUptime - _desktopResizeStarted <= 30
        && !_paused && !_stopping && !_reviewInputSuspended && !_interruptionInputSuspended);
    BOOL matchingVirtualSize = [self matchesRequestedWidth:decoded.width height:decoded.height];
    BOOL probeLayoutCandidate = _desktopResizeRequests > 0 && (_desktopResizeAwaiting || (lateResultAllowed && (_desktopResizeOutcome == 3 || _desktopResizeOutcome == 4)))
        && parsed
        && (_desktopResizeSelection ? CompanionVNCDesktopSelectionMatches(&decoded, &_desktopCatalogueLayout, _desktopResizeDisplayID)
            : (decoded.count == 1 && _desktopResizeVirtualLayout && (!_desktopResizeRequiresOrientation || matchingVirtualSize)))
        && (_desktopResizeSelection || (uint64_t)decoded.width * decoded.height <= 6000000);
    BOOL lateVirtual = probeLayoutCandidate && !_desktopResizeSelection && !_desktopResizeAwaiting
        && (_desktopResizeOutcome == 3 || _desktopResizeOutcome == 4) && _desktopResizeLateEligible && !_paused && !_stopping && !_reviewInputSuspended && !_interruptionInputSuspended
        && NSProcessInfo.processInfo.systemUptime - _desktopResizeStarted <= 30
        && matchingVirtualSize;
    if (lateVirtual) {
        _desktopResizeAwaiting = YES; _desktopResizeOutcome = 1; _desktopResizeSampleRecorded = NO;
    }
    BOOL firstMatchingLayout = probeLayoutCandidate && !_desktopResizeLayoutSeen;
    BOOL replacementLayout = [self verifyingReplacementVirtualDisplayLocked] && _appleGestureServer
        && [self matchesReplacementVirtualLayoutLocked];
    BOOL startsVirtualImage = _virtualImageStarted == 0 && (replacementLayout
        || (probeLayoutCandidate && !_desktopResizeSelection && matchingVirtualSize));
    if (startsVirtualImage && replacementLayout) _virtualStartupDeadline = 0;
    if (_virtualStartupDeadline == 0 && [self verifyingVirtualStartupSourceLocked] && !replacementLayout
        && ![self waitingForReplacementVirtualImageLocked]
        && !_desktopResizePending && !_desktopResizeAwaiting && _running && _established && !_stopping && !_inputOnly
        && probeNewVirtual && decoded.count == 1 && (changed || !_baselinePresented)) {
        [self armVirtualStartupDeadlineLocked];
    }
    if (modeChanged || (startsVirtualImage && replacementLayout)) {
        // Retire queued frames before another thread can see the new layout.
        _baselinePresented = NO; _presentationEpoch++;
    }
    if (startsVirtualImage) _virtualImageStarted = _virtualImageLastProgress = NSProcessInfo.processInfo.systemUptime;
    if (probeLayoutCandidate) {
        _desktopResizeLayoutSeen = YES;
        if (firstMatchingLayout) {
            _desktopResizeLayoutMS = (NSProcessInfo.processInfo.systemUptime - _desktopResizeStarted) * 1000;
            _desktopReadAtLayout = [self switchReadSnapshot];
            _desktopResizePreLayoutRects = _updates - _desktopResizeRectsAtWrite;
            double cpu = WorkerCPUTimeMS();
            _desktopResizePreLayoutCPU = cpu >= 0 && _desktopResizeCPUMSAtWrite >= 0 ? MAX(0, cpu - _desktopResizeCPUMSAtWrite) : 0;
        }
    }
    [_lock unlock];
    BOOL adoptedLayout = NO;
    if ((probeLayoutCandidate || replacementLayout || physicalCatalogueRecovery)
        && (client->width != decoded.width || client->height != decoded.height)) {
        size_t bytes;
        if (!CompanionVNCFramebufferByteCount(decoded.width, decoded.height, &bytes)
            || ![self stopAutomaticUpdates:client]) { _extensionFailed = YES; return TRUE; }
        client->width = decoded.width; client->height = decoded.height;
        if (![self allocate:client]) { _extensionFailed = YES; return TRUE; }
        rfbClientSetUpdateRect(client, NULL); _desktopRefreshPending = YES; adoptedLayout = YES;
        [_lock lock];
        if (probeLayoutCandidate) _desktopResizeLayoutResizes++;
        else if (physicalCatalogueRecovery) _physicalLayoutAdoptions++;
        [_lock unlock];
    }
    [_lock lock];
    BOOL gestureLayout = CompanionVNCNativeGesturesSupported(YES, parsed, client->width, client->height, parsed ? decoded.width : 0, parsed ? decoded.height : 0);
#if TARGET_OS_IOS
    if (_inputOnly && _established && (changed || hadLayout != parsed)) _controlInputRevision++;
#endif
    if (changed || _nativeGestureLayout != gestureLayout) [self retireNativeGesturesLocked];
    _nativeGestureLayout = gestureLayout;
    BOOL waitingForCorrection = [self waitingForStartupSizeCorrectionLocked];
    BOOL reset = (changed || firstMatchingLayout || startsVirtualImage) && _coverage.seen && !adoptedLayout;
    if (reset) [self retireBaselineLocked];
    [_lock unlock];
    if (reset) {
        // Hot-plug/rearrangement also retires the old baseline without blanking its image.
        if (![self resetBaseline:client continuingSizeCorrection:wasWaitingForCorrection && waitingForCorrection]) _extensionFailed = YES;
        else _desktopRefreshPending = YES;
    } else { [self applyCoverageLayout:client]; }
    if (parsed) {
        aspect = (CGFloat)decoded.width / decoded.height;
        for (NSUInteger i = 0; i < decoded.count; i++) {
            CompanionVNCDisplay d = decoded.displays[i];
            // The full parser preserves record order. Point coordinates are
            // signed and relative to the primary, unlike framebuffer pixels.
            const uint8_t *record = p + 20 + i * 56;
            [views addObject:@{@"id": @(d.id), @"title": [NSString stringWithFormat:@"Display %lu", (unsigned long)i + 1],
                @"pointX": @(selectedCatalogue ? 0 : (int16_t)CompanionVNCBE16(record + 22)),
                @"pointY": @(selectedCatalogue ? 0 : (int16_t)CompanionVNCBE16(record + 20)),
                @"pixelWidth": @(d.width), @"pixelHeight": @(d.height),
                @"x": @((double)d.x / decoded.width), @"y": @((double)d.y / decoded.height),
                @"width": @((double)d.width / decoded.width), @"height": @((double)d.height / decoded.height)}];
        }
    }
    CGFloat scale = parsed && CompanionVNCBE16(p + 2) > 0 ? (CGFloat)decoded.width / CompanionVNCBE16(p + 2) : 2;
    if (selectedCatalogue) {
        scale = 2;
        for (NSUInteger i = 0; i < CompanionVNCBE16(p + 18); i++) {
            const uint8_t *record = p + 20 + i * 56;
            if (CompanionVNCBE32(record + 16) != decoded.displays[0].id) continue;
            int32_t logicalWidth = (int16_t)CompanionVNCBE16(record + 26) - (int16_t)CompanionVNCBE16(record + 22);
            CGFloat candidate = logicalWidth > 0 ? (CGFloat)decoded.width / logicalWidth : 0;
            if (isfinite(candidate) && candidate >= 1 && candidate <= 4) scale = candidate;
        }
    }
    NSDictionary *layout = @{@"aspectRatio": @(aspect), @"backingScale": @(scale), @"views": [views copy],
        @"pixelWidth": @(decoded.width), @"pixelHeight": @(decoded.height), @"virtual": @(_desktopResizeVirtualLayout)};
    [self report:@"Connected"];
    [_lock lock]; NSInteger generation = _generation; NSUInteger epoch = _presentationEpoch;
    // The Apple current ID and the screen ID in ExtendedDesktopSize are independent.
    // A zero-current-ID catalogue can follow a separately authorized size change,
    // but only an explicit All Displays report can authorize screen ID zero.
    if (nativeCatalogue) {
        _activeNativeCatalogue = layout;
        _nativeCatalogueAllowsZeroScreenID = nativeAllDisplays;
    }
    // A selected stream has its own origin/geometry; keep the full catalogue for switching.
    if (parsed && (!_desktopCatalogue || (!_desktopResizeAwaiting && !_desktopResizePending
        && (!_desktopResizeSelection || _desktopResizeDisplayID == 0)))) {
        _desktopCatalogueLayout = decoded; _desktopCatalogue = layout; _desktopResizeDisplays = [views copy];
    }
    [_lock unlock];
    // The decoder sends its incremental request before the outer loop resumes.
    if (waitingForCorrection) [self configureFramebufferRequests:client];
    [self enqueueDisplayLayout:layout generation:generation epoch:epoch];
    return TRUE;
}
- (void)enqueueDisplayLayout:(NSDictionary *)layout generation:(NSInteger)generation epoch:(NSUInteger)epoch {
    // Each snapshot owns its connection and presentation version. Keep valid
    // same-epoch callbacks in order: a queued frame needs its preceding layout.
    dispatch_async(dispatch_get_main_queue(), ^{
        [self->_lock lock]; BOOL valid = generation == self->_generation && epoch == self->_presentationEpoch
            && self->_running && !self->_stopping && !self->_paused;
        [self->_lock unlock];
        if (valid && self.displayLayoutHandler) self.displayLayoutHandler(layout);
    });
}
- (void)cursorShape:(rfbClient *)client x:(int)x y:(int)y width:(int)width height:(int)height bytesPerPixel:(int)bytes {
    _cursorImage = nil; _cursorHotspot = CGPointZero; _cursorDirty = YES;
    [_lock lock]; _cursorImageAvailable = NO; _cursorShapes++; _standardCursorReports++; [_lock unlock];
    if (width <= 0 || height <= 0 || width > 256 || height > 256 || bytes != 4) return;
    NSUInteger count = (NSUInteger)width * height;
    NSMutableData *rgba = [NSMutableData dataWithLength:count * 4];
    if (!CompanionVNCCursorRGBA(width, height, bytes, x, y, client->rcSource, count * 4,
        client->rcMask, count, rgba.mutableBytes, rgba.length)) return;
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)rgba);
    CGColorSpaceRef colors = CGColorSpaceCreateDeviceRGB();
    CGImageRef image = CGImageCreate(width, height, 8, 32, width * 4, colors,
        (CGBitmapInfo)kCGBitmapByteOrder32Big | (CGBitmapInfo)kCGImageAlphaPremultipliedLast, provider, NULL, NO, kCGRenderingIntentDefault);
    if (image) { [_lock lock]; _cursorImageAvailable = YES; _visibleCursorImages++; [_lock unlock]; _cursorImage = PlatformImage(image); _cursorHotspot = CGPointMake(x, y); CGImageRelease(image); }
    CGColorSpaceRelease(colors); CGDataProviderRelease(provider);
}
- (rfbBool)appleCursor:(rfbClient *)client rect:(rfbFramebufferUpdateRectHeader *)rect {
    _metadataCallback = YES;
    uint8_t header[8];
    if (!ReadFromRFBServer(client, (char *)header, sizeof(header))) { _extensionFailed = YES; return FALSE; }
    uint32_t identifier = ((uint32_t)header[0] << 24) | ((uint32_t)header[1] << 16) | ((uint32_t)header[2] << 8) | header[3];
    uint32_t length = ((uint32_t)header[4] << 24) | ((uint32_t)header[5] << 16) | ((uint32_t)header[6] << 8) | header[7];
    NSNumber *key = @(identifier);
    if (length) {
        int width = rect->r.w, height = rect->r.h, x = rect->r.x, y = rect->r.y;
        if (length > 512 * 1024 || width < 1 || height < 1 || width > 256 || height > 256 || x >= width || y >= height) {
            _extensionFailed = YES; return FALSE;
        }
        NSMutableData *compressed = [NSMutableData dataWithLength:length];
        NSMutableData *rgba = [NSMutableData dataWithLength:(NSUInteger)width * height * 4];
        if (!ReadFromRFBServer(client, compressed.mutableBytes, length)
            || !CompanionVNCAppleCursorRGBA(width, height, x, y, compressed.bytes, length, rgba.mutableBytes, rgba.length)) {
            _extensionFailed = YES; return FALSE;
        }
        CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)rgba);
        CGColorSpaceRef colors = CGColorSpaceCreateDeviceRGB();
        CGImageRef cg = CGImageCreate(width, height, 8, 32, width * 4, colors,
            (CGBitmapInfo)kCGBitmapByteOrder32Big | (CGBitmapInfo)kCGImageAlphaPremultipliedLast, provider, NULL, NO, kCGRenderingIntentDefault);
        CompanionVNCImage *image = cg ? PlatformImage(cg) : nil;
        if (cg) CGImageRelease(cg); CGColorSpaceRelease(colors); CGDataProviderRelease(provider);
        if (!image) { _extensionFailed = YES; return FALSE; }
        _appleCursorBytes -= [_appleCursorCache[key][@"bytes"] unsignedIntegerValue];
        [_appleCursorOrder removeObject:key];
        while (_appleCursorOrder.count && (_appleCursorOrder.count >= 64 || _appleCursorBytes + rgba.length > 4 * 1024 * 1024)) {
            NSNumber *oldest = _appleCursorOrder.firstObject;
            _appleCursorBytes -= [_appleCursorCache[oldest][@"bytes"] unsignedIntegerValue];
            [_appleCursorCache removeObjectForKey:oldest]; [_appleCursorOrder removeObjectAtIndex:0];
        }
        _appleCursorCache[key] = @{@"image": image, @"x": @(x), @"y": @(y), @"bytes": @(rgba.length)};
        _appleCursorBytes += rgba.length;
        [_lock lock]; _appleCursorStores++; _visibleCursorImages++; [_lock unlock];
    } else { [_lock lock]; _appleCursorSelections++; [_lock unlock]; }
    NSDictionary *selected = _appleCursorCache[key];
    _cursorImage = selected[@"image"];
    _cursorHotspot = selected ? CGPointMake([selected[@"x"] doubleValue], [selected[@"y"] doubleValue]) : CGPointZero;
    if (selected) { [_appleCursorOrder removeObject:key]; [_appleCursorOrder addObject:key]; }
    else { [_lock lock]; _appleCursorMisses++; [_lock unlock]; }
    _cursorDirty = YES;
    [_lock lock]; _cursorImageAvailable = selected != nil; _cursorShapes++; [_lock unlock];
    return TRUE;
}
- (rfbBool)appleCursorPosition:(rfbClient *)client x:(int)x y:(int)y {
    _metadataCallback = YES;
    rfbBool handled = [self cursorPosition:client x:x y:y];
    if (handled) [self publishCursor];
    return handled;
}
- (BOOL)handleServerMessage:(rfbClient *)client {
    // A partial desktop message may finish after newer local movement. All of
    // its position rectangles retain the revision from before that read began.
    [_lock lock]; _serverMessagePointerRevision = _pointerRevision; _readingServerMessage = YES;
    BOOL interactive = _baselinePresented; NSUInteger updates = _updates, cursors = _cursorPositions + _cursorShapes; [_lock unlock];
    NSUInteger before = UnreadRFBBytes(client);
    double cpuStarted = WorkerCPUTimeMS(), started = NSProcessInfo.processInfo.systemUptime;
    _ordinaryReadTimeout = client->readTimeout;
    readFailure = 0;
    BOOL handled = HandleRFBServerMessage(client);
    client->readTimeout = _ordinaryReadTimeout; _readingVirtualImagePixels = NO;
    if (handled && !_extensionFailed) handled = [self checkVirtualImageDeadline:NSProcessInfo.processInfo.systemUptime];
    double elapsedMS = (NSProcessInfo.processInfo.systemUptime - started) * 1000, cpuEnded = WorkerCPUTimeMS();
    double cpuMS = cpuStarted >= 0 && cpuEnded >= cpuStarted ? cpuEnded - cpuStarted : 0;
    NSUInteger after = UnreadRFBBytes(client);
    [_lock lock]; _readingServerMessage = NO; _serverMessages++; _serverMessageTotalMS += elapsedMS;
    if (!handled || _extensionFailed) _readFailure = readFailure;
    _serverMessageMaxMS = MAX(_serverMessageMaxMS, elapsedMS);
    if (cpuStarted >= 0 && cpuEnded >= cpuStarted) { _workerCPUSamples++; _workerCPUTotalMS += cpuMS; _workerCPUMaxMS = MAX(_workerCPUMaxMS, cpuMS); }
    _unreadBytesLatest = after; _unreadBytesMax = MAX(_unreadBytesMax, MAX(before, after));
    if (interactive) {
        _interactiveMessages++; _interactiveWallMS += elapsedMS; _interactiveCPUMS += cpuMS;
        _interactiveMessageMaxMS = MAX(_interactiveMessageMaxMS, elapsedMS);
        _interactiveUnreadBytesMax = MAX(_interactiveUnreadBytesMax, MAX(before, after));
    }
    if (_updates != updates) { _pixelMessages++; _pixelMessageMaxMS = MAX(_pixelMessageMaxMS, elapsedMS); }
    else if (_cursorPositions + _cursorShapes != cursors) { _cursorOnlyMessages++; _cursorOnlyMessageMaxMS = MAX(_cursorOnlyMessageMaxMS, elapsedMS); }
    [_lock unlock]; return handled;
}
// Caller owns _lock. Fixed aggregates only; no packet, endpoint or input content.
- (NSDictionary *)pipelineCountersLocked {
    return @{@"bufferedReadDispatches": @(_bufferedReadDispatches), @"inputEventsDuringRead": @(_readServiceEvents), @"messageReadActive": @(_readingServerMessage), @"workerCPUSamples": @(_workerCPUSamples), @"workerCPUTotalMS": @(_workerCPUTotalMS), @"workerCPUMaxMS": @(_workerCPUMaxMS),
        @"interactiveMessages": @(_interactiveMessages), @"interactiveWallMS": @(_interactiveWallMS), @"interactiveCPUMS": @(_interactiveCPUMS),
        @"interactiveMessageMaxMS": @(_interactiveMessageMaxMS), @"unreadBytesLatest": @(_unreadBytesLatest), @"unreadBytesMax": @(_unreadBytesMax),
        @"interactiveUnreadBytesMax": @(_interactiveUnreadBytesMax), @"pixelMessages": @(_pixelMessages), @"pixelMessageMaxMS": @(_pixelMessageMaxMS),
        @"cursorOnlyMessages": @(_cursorOnlyMessages), @"cursorOnlyMessageMaxMS": @(_cursorOnlyMessageMaxMS),
        @"frameSnapshotCopiedBytes": @(_frameSnapshotCopiedBytes),
        @"frameCopyTotalMS": @(_frameCopyTotalMS), @"frameCopyMaxMS": @(_frameCopyMaxMS), @"frameMainQueueMaxMS": @(_frameMainQueueMaxMS),
        @"frameCallbackMaxMS": @(_frameCallbackMaxMS), @"localPointerInteractionActive": @(_localPointerInteractionActive)};
}
- (rfbBool)cursorPosition:(rfbClient *)client x:(int)x y:(int)y {
    _cursorPositionKnown = x >= 0 && y >= 0 && x < client->width && y < client->height;
    _cursorPosition = CGPointMake(x, y); _cursorPositionDirty = YES; _cursorDirty = YES;
    [_lock lock]; _cursorPositions++;
    _cursorPositionRevision = _readingServerMessage ? _serverMessagePointerRevision : _pointerRevision;
    [_lock unlock]; return TRUE;
}
- (void)publishCursor {
    if (!_cursorDirty) return;
    [_lock lock];
    if (_stopping || _paused || _resumeRequested || _modeChanged) { [_lock unlock]; return; }
    // Images can change without a position report. Keep an undelivered fresh
    // position while coalescing shapes, but never replay a consumed coordinate.
    if (!_cursorPending || _pendingCursorEpoch != _presentationEpoch) _pendingCursorPositionKnown = NO;
    _pendingCursorImage = _cursorImage; _pendingCursorHotspot = _cursorHotspot;
    if (_cursorPositionDirty) {
        _pendingCursorPosition = _cursorPosition; _pendingCursorPositionKnown = _cursorPositionKnown;
        _pendingCursorPositionRevision = _cursorPositionRevision; _cursorPositionDirty = NO;
    }
    _pendingCursorEpoch = _presentationEpoch; _pendingCursorReceivedAt = NSProcessInfo.processInfo.systemUptime; _cursorDirty = NO;
    if (_cursorPending) { [_lock unlock]; return; }
    _cursorPending = YES; NSInteger generation = _generation; [_lock unlock];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self->_lock lock];
        if (generation != self->_generation) { [self->_lock unlock]; return; }
        BOOL valid = self->_pendingCursorEpoch == self->_presentationEpoch && self->_running
            && !self->_stopping && !self->_paused && !self->_resumeRequested && !self->_modeChanged;
        CompanionVNCImage *image = self->_pendingCursorImage;
        CGPoint hotspot = self->_pendingCursorHotspot, position = self->_pendingCursorPosition;
        BOOL fresh = self->_pendingCursorPositionKnown;
        BOOL known = fresh && !self->_reviewInputSuspended && !self->_interruptionInputSuspended;
        // A read begun before newer local input cannot reconcile the pointer.
        // This rejects a local race; it does not establish host-report freshness.
        known = known && self->_pendingCursorPositionRevision == self->_pointerRevision && !self->_localPointerInteractionActive;
        self->_pendingCursorImage = nil; self->_pendingCursorPositionKnown = NO; self->_cursorPending = NO;
        if (valid && self.cursorHandler) {
            self->_cursorPublications++;
            if (known) self->_cursorPositionPublications++;
            else if (fresh) self->_cursorPositionsSuppressed++;
            self->_cursorQueueMaxMS = MAX(self->_cursorQueueMaxMS,
                (NSProcessInfo.processInfo.systemUptime - self->_pendingCursorReceivedAt) * 1000);
        }
        [self->_lock unlock];
        if (valid && self.cursorHandler) self.cursorHandler(image, hotspot, position, known);
    });
}
- (void)publishFrame:(rfbClient *)client {
    [_lock lock];
    BOOL probeCandidateFrame = [self framebufferMatchesRequestedDesktopLayoutLocked:client];
    BOOL probeHold = _desktopResizePending || ((_desktopResizeAwaiting || [self waitingForReplacementVirtualImageLocked]) && !probeCandidateFrame)
        || [self hasMismatchedVirtualStartupGeometryLocked]
        || ((_desktopResizeHandoff || _desktopResizeAwaiting) && _desktopResizeInterrupted);
    [_lock unlock];
    if (probeHold) return;
    double now = NSProcessInfo.processInfo.systemUptime;
    if (_extensionFailed || !_dirty || !CompanionVNCCoverageReady(&_coverage) || now - _lastFrame < 1.0 / 30) return;
    [_lock lock];
    // A frame arriving before the owner consumes the refresh request belongs to
    // the old baseline. It cannot reopen input after local review or background.
    if (_framePending || _stopping || _paused || _inputOnly || _resumeRequested) { [_lock unlock]; return; }
    _framePending = YES; NSInteger generation = _generation; NSUInteger epoch = _presentationEpoch; [_lock unlock];
    _dirty = NO; _lastFrame = now;
    double copyStarted = NSProcessInfo.processInfo.systemUptime, cpuAtFreshPixels = WorkerCPUTimeMS();
    CompanionVNCSwitchReadSnapshot readAtFreshPixels = [self switchReadSnapshot];
    size_t copiedBytes;
    CGDataProviderRef provider = CompanionVNCFrameUpdate(&_frameSnapshot, client->frameBuffer,
        client->width, client->height, &copiedBytes);
    if (!provider) {
        _dirty = YES;
        [_lock lock]; if (generation == _generation) _framePending = NO; [_lock unlock];
        return;
    }
    CGColorSpaceRef colors = CGColorSpaceCreateDeviceRGB();
    CGImageRef image = CGImageCreate(client->width, client->height, 8, 32, client->width * 4, colors,
        (CGBitmapInfo)kCGBitmapByteOrder32Little | (CGBitmapInfo)kCGImageAlphaNoneSkipFirst, provider, NULL, NO, kCGRenderingIntentDefault);
    CompanionVNCImage *frame = image ? PlatformImage(image) : nil;
    if (image) CGImageRelease(image); CGColorSpaceRelease(colors);
    if (!frame) _dirty = YES;
    double queuedAt = NSProcessInfo.processInfo.systemUptime, copyMS = (queuedAt - copyStarted) * 1000;
    [_lock lock]; _frameSnapshotCopiedBytes += copiedBytes; _frameCopyTotalMS += copyMS; _frameCopyMaxMS = MAX(_frameCopyMaxMS, copyMS);
    [_lock unlock];
    dispatch_async(dispatch_get_main_queue(), ^{
        double deliveredAt = NSProcessInfo.processInfo.systemUptime;
        [self->_lock lock];
        BOOL valid = generation == self->_generation && epoch == self->_presentationEpoch
            && self->_running && !self->_stopping && !self->_paused && !(self->_desktopResizeHandoff && self->_desktopResizeInterrupted);
        if (valid && frame && self->_virtualStartupDeadline > 0)
            valid = ![self expireVirtualStartupIfNeededLocked:deliveredAt];
        if (generation == self->_generation) self->_framePending = NO; [self->_lock unlock];
        if (valid && frame && self.frameHandler) self.frameHandler(frame);
        double callbackMS = (NSProcessInfo.processInfo.systemUptime - deliveredAt) * 1000;
        if (valid && frame) {
            [self->_lock lock];
            // The socket owner can reset the baseline while frameHandler lays out UI.
            valid = generation == self->_generation && epoch == self->_presentationEpoch
                && self->_running && !self->_stopping && !self->_paused && !(self->_desktopResizeHandoff && self->_desktopResizeInterrupted);
            if (valid && self->_virtualStartupDeadline > 0) {
                valid = ![self expireVirtualStartupIfNeededLocked:NSProcessInfo.processInfo.systemUptime];
                if (valid && self->_desktopResizeVirtualLayout && ![self hasMismatchedVirtualStartupGeometryLocked])
                    self->_virtualStartupDeadline = 0;
            }
            if (!valid) { [self->_lock unlock]; return; }
            self->_frameMainQueueMaxMS = MAX(self->_frameMainQueueMaxMS, (deliveredAt - queuedAt) * 1000);
            self->_frameCallbackMaxMS = MAX(self->_frameCallbackMaxMS, callbackMS);
            BOOL firstBaseline = !self->_baselinePresented; self->_baselinePresented = YES; self->_presentedFrames++;
            self->_liveDeviceResizeRecoveryStarted = 0;
            if (self->_desktopResizeAwaiting && probeCandidateFrame) {
                self->_desktopResizeAwaiting = NO; self->_desktopResizeAccepted++; self->_desktopResizeOutcome = 2;
                self->_desktopResizeCompleteMS = (deliveredAt - self->_desktopResizeStarted) * 1000;
                // Capture the metrics belonging to this accepted frame, even if
                // another frame was queued while frameHandler was presenting.
                self->_desktopReadAtFrame = readAtFreshPixels; self->_desktopResizeMetricsReady = self->_readMeasurementsInstalled;
                self->_desktopResizeCopyMS = copyMS;
                self->_desktopResizeProcessingClockAvailable = self->_desktopResizeCPUMSAtWrite >= 0 && cpuAtFreshPixels >= self->_desktopResizeCPUMSAtWrite;
                self->_desktopResizeProcessingCPUMS = self->_desktopResizeProcessingClockAvailable ? cpuAtFreshPixels - self->_desktopResizeCPUMSAtWrite : 0;
                self->_desktopResizeMainQueueMS = MAX(0, (deliveredAt - queuedAt) * 1000);
                self->_desktopResizeFrameCallbackMS = callbackMS;
                [self recordDesktopSwitchLocked:deliveredAt];
            }
            BOOL resumed = self->_awaitingResumeFrame;
            if (resumed) { self->_resumeFrames++; self->_awaitingResumeFrame = NO; self->_inputReady = YES; }
            [self->_lock unlock];
            if (resumed || firstBaseline) [self report:@"Connected"];
        }
    });
    if (_presentedFrames > 0 && _updates % 30 == 0) [self report:@"Connected"];
}
- (NSDictionary *)diagnosticCounters {
    [_lock lock];
    NSMutableDictionary *stats = [_reportedCounters mutableCopy] ?: [NSMutableDictionary new];
    [stats addEntriesFromDictionary:@{
        @"displayLayoutMessages": @(_layoutMessages), @"displayLayout": _layoutDiagnostics ?: @{},
        @"cursorShapeUpdates": @(_cursorShapes), @"cursorPositionUpdates": @(_cursorPositions),
        @"cursorPositionPublications": @(_cursorPositionPublications), @"cursorPositionsSuppressed": @(_cursorPositionsSuppressed),
        @"standardCursorReports": @(_standardCursorReports), @"decodedCursorImages": @(_visibleCursorImages),
        @"serverMessages": @(_serverMessages), @"serverMessageTotalMS": @(_serverMessageTotalMS),
        @"serverMessageMaxMS": @(_serverMessageMaxMS), @"cursorQueueMaxMS": @(_cursorQueueMaxMS),
        @"automaticDesktopUpdates": @(_automaticUpdatesActive),
        @"automaticUpdateStarts": @(_automaticUpdateStarts), @"automaticUpdateStops": @(_automaticUpdateStops),
        @"appleCursorStores": @(_appleCursorStores), @"appleCursorSelections": @(_appleCursorSelections),
        @"appleCursorCacheMisses": @(_appleCursorMisses), @"cursorPublications": @(_cursorPublications),
        @"cursorCachedImage": @(_cursorImageAvailable), @"inputEvents": @(_inputs),
        @"presentedFrames": @(_presentedFrames), @"backgroundPauses": @(_pauses), @"retainedResumes": @(_resumes),
        @"sessionInputReady": @(_inputReady), @"sessionReviewBlocked": @(_reviewInputSuspended), @"sessionDisplayHandoffBlocked": @(_displayHandoffInputBlocked),
        @"sessionInterruptionBlocked": @(_interruptionInputSuspended), @"sessionPaused": @(_paused)}];
    stats[@"sampleUptime"] = @(NSProcessInfo.processInfo.systemUptime);
    stats[@"appleDisplayProtocol"] = @(_appleGestureServer);
    stats[@"probeRequests"] = @(_desktopResizeRequests); stats[@"probeAccepted"] = @(_desktopResizeAccepted);
    stats[@"probeRequestWritten"] = @(_desktopResizeRequestWritten); stats[@"serverReadFailure"] = @(_readFailure);
    stats[@"probeVerificationFailed"] = @(_desktopResizeVerificationFailed);
    stats[@"probeInterrupted"] = @(_desktopResizeInterrupted);
    stats[@"switches"] = [_desktopSwitchSamples copy] ?: @[];
    stats[@"fullRefreshRequests"] = @(_fullRefreshRequests); stats[@"coalescedFullRefreshes"] = @(_coalescedFullRefreshes);
    stats[@"routinePullRestarts"] = @(_routinePullRestarts); stats[@"fullRefreshRetries"] = @(_fullRefreshRetries); stats[@"baselineReady"] = @(_baselinePresented);
    stats[@"probeNoops"] = @(_desktopResizeNoops); stats[@"probeMetadataRequests"] = @(_desktopResizeMetadataRequests); stats[@"probeLayoutMS"] = @(_desktopResizeLayoutMS); stats[@"probeCompleteMS"] = @(_desktopResizeCompleteMS);
    stats[@"probeLayoutSeen"] = @(_desktopResizeLayoutSeen); stats[@"probeDisplayID"] = @(_desktopResizeDisplayID);
    stats[@"probeTimedOut"] = @(_desktopResizeTimedOut); stats[@"probeAwaiting"] = @(_desktopResizeAwaiting || _desktopResizePending);
    stats[@"probeOutcome"] = @(_desktopResizeOutcome);
    stats[@"sessionRunning"] = @(_running); stats[@"sessionEstablished"] = @(_established);
    stats[@"probeWidth"] = @(_desktopResizePixelWidth); stats[@"probeHeight"] = @(_desktopResizePixelHeight);
    stats[@"framebufferWidth"] = @(_framebufferWidth); stats[@"framebufferHeight"] = @(_framebufferHeight);
    stats[@"framebufferAllocations"] = @(_resizes); stats[@"failureStage"] = @(_failureStage);
    stats[@"baselineReceivedPixels"] = @(_receivedPixels); stats[@"baselineExpectedPixels"] = @(_expectedPixels);
    stats[@"layoutWidth"] = @(_coverageLayoutValid ? _coverageLayout.width : 0); stats[@"layoutHeight"] = @(_coverageLayoutValid ? _coverageLayout.height : 0);
    stats[@"layoutCount"] = @(_coverageLayoutValid ? _coverageLayout.count : 0); stats[@"layoutVirtual"] = @(_desktopResizeVirtualLayout);
    stats[@"probeLayoutResizes"] = @(_desktopResizeLayoutResizes);
    stats[@"physicalLayoutAdoptions"] = @(_physicalLayoutAdoptions);
    stats[@"selectionDeliveryPreserved"] = @(_selectionDeliveryPreserved);
    stats[@"pipeline"] = [self pipelineCountersLocked];
    [_lock unlock]; return stats;
}
- (void)report:(NSString *)state {
    // No endpoints, names, credentials, pixels, or typed content in diagnostics.
    [_lock lock];
    if ([state isEqualToString:@"Connected"] && !CompanionVNCConnectionReady(
        _running, _inputReady, _inputOnly, _paused, _stopping, _overflow,
        _awaitingResumeFrame, _baselinePresented)) { [_lock unlock]; return; }
    NSInteger generation = _generation; NSUInteger epoch = _presentationEpoch; BOOL intermediate = _running;
    NSDictionary *stats = @{@"pipeline": [self pipelineCountersLocked], @"connectionStarts": @(_connections), @"updateRects": @(_updates),
        @"framebufferAllocations": @(_resizes), @"inputEvents": @(_inputs), @"viewChanges": @(_viewChanges), @"presentedFrames": @(_presentedFrames),
        @"baselineReady": @(_baselinePresented), @"baselineReceivedPixels": @(_receivedPixels), @"baselineExpectedPixels": @(_expectedPixels), @"fullRefreshRetries": @(_fullRefreshRetries),
        @"decoderFailures": @(_decoderFailures),
        @"failureStage": @(_failureStage), @"credentialRequests": @(_credentialRequests), @"handshakeStage": @(_handshakeStage),
        @"framebufferWidth": @(_framebufferWidth), @"framebufferHeight": @(_framebufferHeight),
        @"displayLayoutMessages": @(_layoutMessages), @"displayLayout": _layoutDiagnostics ?: @{},
        @"backgroundPauses": @(_pauses), @"retainedResumes": @(_resumes), @"resumeFrames": @(_resumeFrames),
        @"cursorShapeUpdates": @(_cursorShapes), @"cursorPositionUpdates": @(_cursorPositions),
        @"cursorPositionPublications": @(_cursorPositionPublications), @"cursorPositionsSuppressed": @(_cursorPositionsSuppressed),
        @"standardCursorReports": @(_standardCursorReports), @"decodedCursorImages": @(_visibleCursorImages),
        @"serverMessages": @(_serverMessages), @"serverMessageTotalMS": @(_serverMessageTotalMS),
        @"serverMessageMaxMS": @(_serverMessageMaxMS), @"cursorQueueMaxMS": @(_cursorQueueMaxMS),
        @"automaticDesktopUpdates": @(_automaticUpdatesActive),
        @"automaticUpdateStarts": @(_automaticUpdateStarts), @"automaticUpdateStops": @(_automaticUpdateStops),
        @"appleCursorStores": @(_appleCursorStores), @"appleCursorSelections": @(_appleCursorSelections),
        @"appleCursorCacheMisses": @(_appleCursorMisses), @"cursorPublications": @(_cursorPublications)};
    _reportedCounters = stats;
    [_lock unlock];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self->_lock lock]; BOOL current = generation == self->_generation && !(intermediate && (self->_stopping || epoch != self->_presentationEpoch)); [self->_lock unlock];
        if (current && self.stateHandler) self.stateHandler(state, stats);
    });
}
- (void)stop {
    [_lock lock]; _desktopResizeLateEligible = NO; [self retirePointerInteractionLocked]; [self retireNativeGesturesLocked]; _stopping = YES; _presentationEpoch++; _inputEpoch++; [_events removeAllObjects]; NSInteger generation = _generation;
    _virtualStartupDeadline = 0;
    void (^completion)(void) = _pauseCompletion; _pauseCompletion = nil;
    // A temporary input gate must not close an authenticated transport before
    // its owner releases sent input. Handshakes have no held input to release.
    if (!_established && _socket >= 0) shutdown(_socket, SHUT_RDWR);
#if TARGET_OS_IOS
    [self cancelComposedTextLocked];
#endif
    [_lock unlock];
    dispatch_semaphore_signal(_wake);
    if (completion) dispatch_async(dispatch_get_main_queue(), completion);
    // Give the owner a short opportunity to release sent keys, then unblock any
    // stalled partial-frame read. This never affects a newer connection.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [self->_lock lock];
        if (self->_generation == generation && self->_stopping && self->_socket >= 0) shutdown(self->_socket, SHUT_RDWR);
        [self->_lock unlock];
    });
}
- (void)enqueue:(NSDictionary *)event {
    [_lock lock];
    if ([self canQueueInputLocked]) {
        // Coalesce only motion with identical button state, preserving key/button ordering.
        NSDictionary *last = _events.lastObject;
        if (event[@"mask"]) {
            NSInteger mask = [event[@"mask"] integerValue];
            BOOL motion = mask == _queuedPointerMask;
            _queuedPointerMask = mask;
            NSMutableDictionary *annotated = [event mutableCopy]; annotated[@"motion"] = @(motion); event = annotated;
            if (motion && [last[@"motion"] boolValue] && [event[@"mask"] isEqual:last[@"mask"]]) [_events removeLastObject];
        }
        if (![self inputQueueFitsLocked:1]) _overflow = YES;
        else {
            [_events addObject:event];
            if (event[@"mask"]) {
                _pointerRevision++;
            }
        }
    }
    [_lock unlock];
}
- (void)pointerX:(NSInteger)x y:(NSInteger)y mask:(NSInteger)mask {
    [self enqueue:@{@"x": @(x), @"y": @(y), @"mask": @(mask)}];
}
- (void)key:(uint32_t)key down:(BOOL)down { [self enqueue:@{@"key": @(key), @"down": @(down)}]; }
- (void)keyEvents:(NSArray<NSDictionary *> *)events {
    [_lock lock];
    if ([self canQueueInputLocked]) {
        if (![self inputQueueFitsLocked:events.count]) _overflow = YES;
        else [_events addObjectsFromArray:events];
    }
    [_lock unlock];
}
- (void)viewChanged {
    [_lock lock]; _viewChanges++; [_lock unlock];
}
- (BOOL)tryKeyEvents:(NSArray<NSDictionary *> *)events {
    [_lock lock];
    BOOL allowed = [self canQueueInputLocked]
        && events.count > 0 && [self inputQueueFitsLocked:events.count];
    if (allowed) [_events addObjectsFromArray:events];
    [_lock unlock]; return allowed;
}
#if TARGET_OS_IOS
- (NSString *)connectionIdentifier { [_lock lock]; NSString *value = _connectionIdentifier; [_lock unlock]; return value; }
- (BOOL)writeKeyEvent:(uint32_t)key down:(BOOL)down client:(rfbClient *)client {
    return SendKeyEvent(client, key, down);
}
- (BOOL)writeKeyPair:(uint32_t)key client:(rfbClient *)client {
    if (!SupportsClient2Server(client, rfbKeyEvent)) return YES;
    rfbKeyEventMsg pair[2] = {0};
    pair[0].type = pair[1].type = rfbKeyEvent;
    pair[0].down = 1;
    pair[0].key = pair[1].key = rfbClientSwap32IfLE(key);
    return WriteToRFBServer(client, (const char *)pair, 2 * sz_rfbKeyEventMsg);
}
- (BOOL)composedTextReadyLocked {
    return !_reviewInputSuspended && !_displayHandoffInputBlocked && !_interruptionInputSuspended && CompanionVNCConnectionReady(_running, _inputReady, _inputOnly,
        _paused, _stopping, _overflow, _awaitingResumeFrame, _baselinePresented);
}
- (BOOL)composedTextReady {
    [_lock lock]; BOOL ready = [self composedTextReadyLocked]; [_lock unlock]; return ready;
}
- (BOOL)ordinaryControlInputAvailable {
    [_lock lock]; BOOL ready = [self ordinaryControlInputAllowedLocked] && [self composedTextReadyLocked]; [_lock unlock]; return ready;
}
- (NSUInteger)ordinaryControlInputRevision {
    // Layout metadata and exclusive reservations retire ordinary control owners
    // while leaving the worker's epoch for previously queued input intact.
    [_lock lock]; NSUInteger revision = _inputEpoch + _controlInputRevision; [_lock unlock]; return revision;
}
- (BOOL)performWithOrdinaryControlInputAtRevision:(NSUInteger)revision action:(NS_NOESCAPE void (^)(void))action {
    [_lock lock];
    BOOL allowed = revision == _inputEpoch + _controlInputRevision
        && [self ordinaryControlInputAllowedLocked] && [self composedTextReadyLocked];
    if (allowed) action();
    [_lock unlock]; return allowed;
}
- (BOOL)tryComposedTextEvents:(NSArray<NSDictionary *> *)events completion:(void (^)(BOOL))completion {
    [_lock lock];
    BOOL allowed = !_controlSequenceID && completion && [self composedTextReadyLocked]
        && events.count > 0 && [self inputQueueFitsLocked:events.count];
    if (allowed) [self enqueueComposedTextEventsLocked:events completion:completion];
    [_lock unlock]; return allowed;
}
- (NSString *)beginControlSequence {
    [_lock lock];
    NSString *identifier = !_controlSequenceID && !_composedTextReplies.count && [self composedTextReadyLocked] ? NSUUID.UUID.UUIDString : nil;
    if (identifier) { _controlSequenceID = identifier; _controlInputRevision++; [self enqueueControlCleanupLocked]; }
    [_lock unlock]; dispatch_semaphore_signal(_wake); return identifier;
}
- (BOOL)ownsControlSequence:(NSString *)identifier {
    [_lock lock]; BOOL current = [_controlSequenceID isEqual:identifier]; [_lock unlock]; return current;
}
- (BOOL)tryControlSequenceEvents:(NSArray<NSDictionary *> *)events identifier:(NSString *)identifier completion:(void (^)(BOOL))completion {
    [_lock lock];
    BOOL allowed = [_controlSequenceID isEqual:identifier] && completion && [self composedTextReadyLocked]
        && events.count > 0 && [self inputQueueFitsLocked:events.count];
    if (allowed) [self enqueueComposedTextEventsLocked:events completion:completion];
    [_lock unlock]; return allowed;
}
- (void)endControlSequence:(NSString *)identifier {
    [_lock lock]; if ([_controlSequenceID isEqual:identifier]) { _controlSequenceID = nil; [self enqueueControlCleanupLocked]; } [_lock unlock];
    dispatch_semaphore_signal(_wake);
}
- (void)cancelControlSequence:(NSString *)identifier {
    [_lock lock]; if ([_controlSequenceID isEqual:identifier]) [self cancelComposedTextLocked]; [_lock unlock];
    dispatch_semaphore_signal(_wake);
}
- (void)enqueueComposedTextEventsLocked:(NSArray<NSDictionary *> *)events completion:(void (^)(BOOL))completion {
        NSDictionary *press = events.firstObject, *release = events.lastObject;
        BOOL pair = events.count == 2 && press[@"key"] && [press[@"key"] isEqual:release[@"key"]]
            && [press[@"down"] boolValue] && ![release[@"down"] boolValue];
        NSString *identifier = NSUUID.UUID.UUIDString;
        _composedTextReplies[identifier] = [completion copy];
        NSMutableArray *group = [NSMutableArray arrayWithCapacity:events.count];
        for (NSDictionary *event in events) {
            NSMutableDictionary *annotated = [event mutableCopy]; annotated[@"composedTextID"] = identifier;
            // Preserve the pair boundary when the worker copies it together
            // with earlier input or the reservation's cleanup marker.
            annotated[@"composedTextPair"] = @(pair);
            [group addObject:annotated];
        }
        group.lastObject[@"composedTextEnd"] = @YES; [_events addObjectsFromArray:group];
}
- (void)completeComposedText:(NSString *)identifier written:(BOOL)written {
    [_lock lock]; void (^reply)(BOOL) = _composedTextReplies[identifier];
    [_composedTextReplies removeObjectForKey:identifier]; [_lock unlock];
    if (reply) dispatch_async(dispatch_get_main_queue(), ^{ reply(written); });
}
- (void)cancelComposedText {
    [_lock lock]; [self cancelComposedTextLocked]; [_lock unlock];
}
// Called under the queue lock so retiring input and its copied groups is atomic.
- (void)cancelComposedTextLocked {
    BOOL sequence = _controlSequenceID != nil;
    _controlSequenceID = nil;
    NSArray *replies = _composedTextReplies.allValues; [_composedTextReplies removeAllObjects];
    NSIndexSet *retired = [_events indexesOfObjectsPassingTest:^BOOL(NSDictionary *event, NSUInteger index, BOOL *stop) { return event[@"composedTextID"] != nil; }];
    [_events removeObjectsAtIndexes:retired];
    [self coalesceControlCleanupsLocked];
    if (sequence) [self enqueueControlCleanupLocked];
    // Sequence cleanup stays behind earlier accepted input. Do not request an
    // out-of-band release, or clear one independently requested by lifecycle.
    if (replies.count && !sequence) _releaseInputRequested = YES;
    for (void (^reply)(BOOL) in replies) dispatch_async(dispatch_get_main_queue(), ^{ reply(NO); });
}
- (void)enqueueControlCleanupLocked {
    [self retirePointerInteractionLocked];
    // Retire local admission without invalidating queued/copied native events.
    // The socket worker releases their sent state when it reaches this marker.
    _queuedMagnification = NO; _queuedScroll = NO; _admittedGestureOwner = nil;
    if (![_events.lastObject[@"controlCleanup"] boolValue]) [_events addObject:@{@"controlCleanup": @YES}];
    _queuedPointerMask = 0;
}
#endif
- (BOOL)inputQueueFitsLocked:(NSUInteger)incoming {
    // Derive occupancy so cancellation, pointer coalescing and worker drains
    // cannot desynchronize a second budget counter. The bounded queue contains
    // at most 512 user events and 513 non-adjacent cleanup markers.
    NSUInteger users = 0;
    for (NSDictionary *event in _events) if (![event[@"controlCleanup"] boolValue]) users++;
    return CompanionVNCKeyGroupFits(users, incoming, CompanionVNCInputCapacity);
}
- (void)coalesceControlCleanupsLocked {
    // Removing canceled input can bring formerly separate barriers together.
    // Both do the same idempotent cleanup; retaining the first preserves order.
    for (NSUInteger count = _events.count; count > 1; count--) {
        if ([_events[count - 1][@"controlCleanup"] boolValue] && [_events[count - 2][@"controlCleanup"] boolValue])
            [_events removeObjectAtIndex:count - 1];
    }
}
- (CompanionVNCInputAdmission)inputAdmissionLocked {
    if (!_running || _stopping || _overflow) return CompanionVNCInputAdmissionRetired;
    if (!_inputReady || _paused || _reviewInputSuspended || _displayHandoffInputBlocked || _interruptionInputSuspended)
        return CompanionVNCInputAdmissionBlocked;
    return _releaseInputRequested ? CompanionVNCInputAdmissionAwaitingRelease : CompanionVNCInputAdmissionReady;
}
- (BOOL)canQueueInputLocked {
    CompanionVNCInputAdmission admission = [self inputAdmissionLocked];
    return (admission == CompanionVNCInputAdmissionReady || admission == CompanionVNCInputAdmissionAwaitingRelease)
        && [self ordinaryControlInputAllowedLocked];
}
- (BOOL)ordinaryControlInputAllowedLocked {
#if TARGET_OS_IOS
    return _controlSequenceID == nil;
#else
    return YES;
#endif
}
@end
