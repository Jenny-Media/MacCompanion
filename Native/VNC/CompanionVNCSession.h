#import <TargetConditionals.h>
#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
typedef NSImage CompanionVNCImage;
#else
#import <UIKit/UIKit.h>
typedef UIImage CompanionVNCImage;
#endif

#if TARGET_OS_IOS
/// Viewer contract for one desktop attempt. Only the Standard adapter takes
/// ownership of the SSH-forwarded socket. Other adapters own their startup.
@protocol CompanionDesktopSession <NSObject>
#else
@interface CompanionVNCSession : NSObject
#endif
@property(nonatomic, copy) void (^frameHandler)(CompanionVNCImage *image);
/// A newly received host observation, never an acknowledgement of local input.
@property(nonatomic, copy) void (^cursorHandler)(CompanionVNCImage *image, CGPoint hotspot, CGPoint position, BOOL positionKnown);
@property(nonatomic, copy) void (^stateHandler)(NSString *state, NSDictionary *counters);
@property(nonatomic, copy) void (^displayLayoutHandler)(NSDictionary *layout);
@property(nonatomic, readonly) BOOL running;
/// Fresh numeric/boolean diagnostics; never includes screen or input content.
@property(nonatomic, readonly) NSDictionary *diagnosticCounters;
/// Authenticated transport, including paused or fresh-frame-waiting states.
@property(nonatomic, readonly) BOOL established;
@property(nonatomic, readonly) BOOL connected;
// A complete Desktop baseline presented by this owner, independent of retained UI pixels.
@property(nonatomic, readonly) BOOL desktopFrameReady;
@property(nonatomic) BOOL inputOnly;
/// Geometry admission for video, not an allocation or a presented-frame guarantee.
@property(nonatomic, readonly) BOOL desktopFramebufferAvailable;
/// Independent local gate while a display-mode handoff verifies host geometry.
/// Reception and fresh-baseline presentation continue while input is blocked.
@property(nonatomic) BOOL displayHandoffInputBlocked;
/// Set before connecting a fresh owner that will verify a Virtual Display handoff.
@property(nonatomic) BOOL prioritizeVirtualDisplayHandoff;
/// Requested preset carried by a replacement while it verifies its virtual desktop.
@property(nonatomic) NSInteger replacementVirtualDisplayPreset;
/// Exact verified geometry for a working-size retry, set before connecting.
@property(nonatomic) CGSize replacementVirtualDisplayPixels;
@property(nonatomic, readonly) BOOL waitingForReplacementVirtualImage;
@property(nonatomic, readonly) BOOL waitingForVirtualStartupImage;
/// The expired phase of a mode switch or its replacement, or zero while it can proceed.
- (NSInteger)expiredVirtualDisplayHandoffStageAtTime:(NSTimeInterval)now;
/// Tracks admitted local gestures independently from iOS host cursor observations.
@property(nonatomic) BOOL localPointerInteractionActive;
/// A ready foreground Apple desktop with validated display metadata.
@property(nonatomic, readonly) BOOL desktopSizeAvailable;
/// Viewport pixels captured by the viewer for a connection or explicit size request.
@property CGSize deviceLandscapeViewportPixels, devicePortraitViewportPixels;
- (BOOL)requestDesktopSizePreset:(NSInteger)preset;
/// Fresh-owner mode transition only; does not release the independent input gate.
- (BOOL)requestDesktopSizePresetForHandoff:(NSInteger)preset;
/// Validated catalogue retained while the host streams one monitor; scoped to this owner.
@property(nonatomic, readonly) NSDictionary *desktopDisplayLayout;
/// Zero requests All Displays. A nonzero ID must occur in the current catalogue.
- (BOOL)requestDesktopDisplayID:(uint32_t)identifier;

@property(nonatomic, readonly) BOOL nativeMagnificationSupported;
- (BOOL)beginMagnificationX:(NSInteger)x y:(NSInteger)y;
- (BOOL)changeMagnification:(double)delta;
- (void)endMagnification;
/// Cancel the active local gesture only; lifecycle retirement remains global.
- (void)cancelNativeGestures;
@property(nonatomic, readonly) BOOL nativeScrollingSupported;
- (BOOL)beginScrollX:(NSInteger)x y:(NSInteger)y;
- (BOOL)changeScrollX:(double)dx y:(double)dy;
- (void)endScroll;
- (BOOL)tryClickX:(NSInteger)x y:(NSInteger)y mask:(NSInteger)mask;
- (void)pauseWithCompletion:(void (^)(void))completion;
- (void)resume;
/// Local snapshot review closes input while the socket continues receiving.
- (BOOL)suspendInputForReview:(void (^)(void))completion;
/// End local input suspension without resetting the still-live Desktop baseline.
- (void)resumeInputAfterReview;
/// Brief inactivity releases held input without resetting an established baseline.
- (void)suspendInputForInterruption;
- (void)resumeInputAfterInterruption;
- (void)stop;
- (void)pointerX:(NSInteger)x y:(NSInteger)y mask:(NSInteger)mask;
- (void)key:(uint32_t)key down:(BOOL)down;
- (void)keyEvents:(NSArray<NSDictionary *> *)events;
- (BOOL)tryKeyEvents:(NSArray<NSDictionary *> *)events;
#if TARGET_OS_IOS
/// Changes only when this owner starts a new transport connection.
@property(nonatomic, readonly) NSString *connectionIdentifier;
/// Mode-specific input admission, including the current Desktop baseline.
@property(nonatomic, readonly) BOOL composedTextReady;
/// Connection/input readiness plus the current shortcut reservation. UI gesture
/// handlers must check this before changing local input state; cleanup is separate.
@property(nonatomic, readonly) BOOL ordinaryControlInputAvailable;
@property(nonatomic, readonly) NSUInteger ordinaryControlInputRevision;
- (BOOL)performWithOrdinaryControlInputAtRevision:(NSUInteger)revision action:(NS_NOESCAPE void (^)(void))action
    NS_SWIFT_NAME(performWithOrdinaryControlInput(atRevision:action:));
/// Completion acknowledges local writes only, never remote application consumption.
- (BOOL)tryComposedTextEvents:(NSArray<NSDictionary *> *)events completion:(void (^)(BOOL written))completion;
/// A local reservation keeps other input out while a timed shortcut yields.
- (nullable NSString *)beginControlSequence;
- (BOOL)ownsControlSequence:(NSString *)identifier;
- (BOOL)tryControlSequenceEvents:(NSArray<NSDictionary *> *)events identifier:(NSString *)identifier completion:(void (^)(BOOL written))completion;
- (void)endControlSequence:(NSString *)identifier;
- (void)cancelControlSequence:(NSString *)identifier;
#endif
- (void)viewChanged;

#if TARGET_OS_IOS
@end

@interface CompanionVNCSession : NSObject <CompanionDesktopSession>
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
@property(nonatomic, readonly) BOOL awaitingMirrorGreeting;
/// Optional admission check for a protected-to-Standard handoff. Invoked
/// on main, with no session lock held, before releasing the login to ARD.
@property(atomic, copy, nullable) BOOL (^authorizeFallbackLogin)(void);
/// Main-thread notification after a successful forwarded login if desktop
/// initialization is still pending. Never supplies another login or socket.
@property(atomic, copy, nullable) void (^fallbackHeaderPending)(void);
/// One-shot Mirror handoff only. Called on main for a greeting EOF. The
/// owner must verify the forwarded stream and reply once with a new fd or -1.
@property(atomic, copy, nullable) void (^mirrorGreetingClosed)(void (^ _Nonnull resume)(int));
#endif
#endif
- (void)connectSocket:(int)socket username:(NSString *)username password:(NSString *)password;
- (void)connectHost:(NSString *)host username:(NSString *)username password:(NSString *)password;
- (void)connectAddresses:(NSArray<NSString *> *)addresses port:(NSInteger)port username:(NSString *)username password:(NSString *)password;
@end
