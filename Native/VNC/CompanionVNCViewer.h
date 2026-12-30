#import <UIKit/UIKit.h>
#import "CompanionVNCSession.h"
#import "CompanionVNCDirectConnection.h"
@class DirectConnectionPanelHost;
@class CompanionVNCInterfaceFeedback;
NS_ASSUME_NONNULL_BEGIN

/// One main-thread presentation lifetime. A change of layout, owner or
/// protected generation requires a new object. Retiring it is irreversible.
@protocol CompanionDesktopVideoSurface <NSObject>
@property(nonatomic, readonly) CALayer *layer;
@property(nonatomic, readonly) CGSize pixelSize;
@property(nonatomic, readonly, getter=isPresented) BOOL presented;
@property(nonatomic, readonly, getter=isRetired) BOOL retired;
/// Pixel coordinates start at the top left. Zero requests the original size.
- (nullable UIImage *)snapshotForCrop:(CGRect)crop maximumDimension:(NSUInteger)limit;
/// A small, blurred copy with no reference to the decoded frame.
- (nullable UIImage *)returnBackdropForCrop:(CGRect)crop;
- (void)retire;
@end

@protocol CompanionDesktopVideoSession <CompanionDesktopSession>
@property(nonatomic, readonly, nullable) id<CompanionDesktopVideoSurface> videoSurface;
/// Called on the main thread for attachment, presentation and invalidation.
@property(nonatomic, copy, nullable) void (^videoSurfaceHandler)(id<CompanionDesktopVideoSurface> _Nullable surface);
@end

#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
@class CompanionVNCViewer;
/// The already-presented engine owns its one automatic return. A lost SSH
/// parent can hand off to the normal verified opener before desktop login.
@protocol CompanionDesktopVideoRecovery <CompanionDesktopVideoSession>
@property(nonatomic, readonly) BOOL hasPendingInput;
@property(nonatomic, readonly) BOOL videoChangeAvailable;
@property(nonatomic, readonly) NSInteger videoChangeFailureStage;
@property(nonatomic, readonly) BOOL requiresTrackpadConfirmation;
- (BOOL)consumeTrackpadRelease;
@property(nonatomic, readonly) BOOL supportsLiveVirtualResize;
/// A YES result is a presented replacement. NO authorizes one verified
/// reconnect after clean retirement. Other failures end the session.
- (BOOL)resizeVirtualDisplayInViewer:(CompanionVNCViewer *)viewer pixels:(CGSize)pixels
                          landscape:(BOOL)landscape completion:(void (^)(BOOL presented))completion
    NS_SWIFT_NAME(resizeVirtualDisplay(in:pixels:landscape:completion:));
/// Complete only after retirement. No login or new transport is supplied here.
- (BOOL)retireForVideoChangeToDesktop:(BOOL)desktop completion:(void (^)(BOOL))completion
    NS_SWIFT_NAME(retireForVideoChange(toDesktop:completion:));
- (void)willPauseVideo;
- (void)replaceInViewer:(CompanionVNCViewer *)viewer username:(NSString *)username password:(NSString *)password
    NS_SWIFT_NAME(replace(in:username:password:));
@end
#endif

typedef NS_ENUM(NSInteger, CompanionVNCDisplayHandoffPhase) {
    CompanionVNCDisplayHandoffPhaseIdle,
    CompanionVNCDisplayHandoffPhaseConnecting,
    CompanionVNCDisplayHandoffPhaseWaitingForCleanup,
    CompanionVNCDisplayHandoffPhaseVerifying,
    CompanionVNCDisplayHandoffPhaseWaitingForResize,
    CompanionVNCDisplayHandoffPhaseRetryScheduled,
    CompanionVNCDisplayHandoffPhaseFailed,
    CompanionVNCDisplayHandoffPhaseCompleted,
};

typedef NS_ENUM(NSInteger, CompanionVNCRecoveryPhase) {
    CompanionVNCRecoveryPhaseIdle,
    CompanionVNCRecoveryPhaseBackgroundResumable,
    CompanionVNCRecoveryPhaseProbing,
    CompanionVNCRecoveryPhaseReplacing,
};

@interface CompanionVNCViewer : UIViewController
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
@property(nonatomic, readonly) BOOL reopeningPausedDesktop;
@property(nonatomic, readonly) UIView *playbackHost;
@property(nonatomic, copy, nullable) NSDictionary<NSString *, id> *(^pictureInPictureMenuItem)(void);
@property(nonatomic, copy, nullable) void (^automaticPiPHandler)(BOOL);
@property(nonatomic, copy, nullable) BOOL (^returnBackdropAllowed)(void);
- (void)discardReturnBackdrop;
- (void)setInlineReturnPending:(BOOL)pending forSession:(id<CompanionDesktopVideoSession>)session
    NS_SWIFT_NAME(setInlineReturnPending(_:for:));
- (BOOL)restartPausedDesktop:(id<CompanionDesktopVideoRecovery>)owner
                     retire:(void (^)(void))retire NS_SWIFT_NAME(restartPausedDesktop(_:retire:));
- (void)cancelGesturesForVideoLossInSession:(id<CompanionDesktopSession>)session
    NS_SWIFT_NAME(cancelGesturesForVideoLoss(in:));
- (BOOL)canRenderVideoSurface:(id<CompanionDesktopVideoSurface>)surface
                   forSession:(id<CompanionDesktopVideoSession>)session
    NS_SWIFT_NAME(canRender(_:for:));
/// Recheck the actual canvas at Metal presentation and after revealing it.
- (BOOL)canPresentVideoSurface:(id<CompanionDesktopVideoSurface>)surface
                    forSession:(id<CompanionDesktopVideoSession>)session
               requiringReveal:(BOOL)revealed
    NS_SWIFT_NAME(canPresent(_:for:requiringReveal:));
#endif
@property(nonatomic, strong, nullable) DirectConnectionPanelHost *connectionPanelHost;
@property(nonatomic) BOOL preventsLoginRetention;
@property(nonatomic) NSInteger servicePort;
@property(nonatomic) NSInteger sshPort;
@property(nonatomic) BOOL fullscreen;
@property(nonatomic) BOOL inputOnly;
@property(nonatomic, copy) void (^presentationHandler)(BOOL fullscreen);
@property(nonatomic, strong) id<CompanionDesktopSession> session;
@property(nonatomic, copy, nullable) NSString *macName;
@property(nonatomic, copy, nullable) NSArray<NSString *> *connectionMacNames;
/// Configured fallback addresses for local connection-detail presentation.
@property(nonatomic, copy, nullable) NSArray<NSString *> *connectionAddresses;
/// Numeric peer of the current desktop SSH session, for explicit Copy Summary only.
@property(nonatomic, copy, nullable) NSString *connectionPeerIP;
@property(nonatomic, copy, nullable) NSString *preferenceID;
@property(nonatomic) CGFloat pointerSpeed;
@property(nonatomic) BOOL trackpadPrecisionAndReach;
@property(nonatomic, copy, nullable) void (^trackpadVolumeHandler)(NSInteger, void (^)(NSString * _Nullable));
@property(nonatomic, copy, nullable) void (^retireTrackpadVolumeHandler)(void);
@property(nonatomic) CGFloat scrollSpeed;
@property(nonatomic) BOOL showsTouchPoints;
@property(nonatomic) BOOL trackpadHapticsEnabled;
@property(nonatomic) BOOL preferredTrackpad;
@property(nonatomic) BOOL followCursorEnabled;
@property(nonatomic, copy, nullable) NSNumber *restoredDisplayID;
/// Device-local choice: zero mirrors the Mac; positive values select a virtual size.
@property(nonatomic) NSInteger restoredDesktopSizePreset;
@property(nonatomic) NSInteger preferredVirtualDesktopSizePreset;
@property(nonatomic) NSInteger verifiedVirtualDesktopSizePreset;
@property(nonatomic) CGSize verifiedVirtualDesktopPixels;
@property(nonatomic) NSInteger requestedVirtualDesktopSizePreset;
@property(nonatomic, copy, nullable) void (^desktopSizeSelectionHandler)(NSInteger preset);
@property(nonatomic, copy, nullable) void (^desktopSizeVerifiedHandler)(NSInteger preset, CGSize pixels);
@property(nonatomic, copy, nullable) void (^desktopSizeRejectedHandler)(NSInteger preset);
@property(nonatomic, copy) NSArray<NSDictionary *> *quickActions;
@property(nonatomic, copy, nullable) NSArray<NSDictionary *> * (^quickActionsProvider)(BOOL inputOnly);
@property(nonatomic, copy, nullable) void (^settingsHandler)(void);
@property(nonatomic, copy, nullable) void (^appSettingsHandler)(void);
@property(nonatomic, copy, nullable) void (^filesHandler)(void);
@property(nonatomic, copy, nullable) BOOL (^filesTransferActiveHandler)(void);
/// Retires the forwarded desktop stream while Files still owns the SSH connection.
@property(nonatomic, copy, nullable) void (^retireDesktopStreamHandler)(void);
@property(nonatomic, copy, nullable) void (^accessHandler)(void);
@property(nonatomic, copy, nullable) UIViewController * (^identityVerificationGuide)(void);
@property(nonatomic, copy, nullable) BOOL (^accessEditingAllowed)(void);
@property(nonatomic, copy, nullable) BOOL (^requestExitHandler)(void);
- (void)reloadAccessUsername:(NSString *)username password:(NSString *)password;
- (void)refreshAccessEditing;
@property(nonatomic, copy, nullable) NSString *filesStatus;
@property(nonatomic, copy, nullable) void (^displaySelectionHandler)(NSNumber * _Nullable);
@property(nonatomic, copy, nullable) void (^inputModeHandler)(BOOL);
@property(nonatomic, copy, nullable) NSString *savedUsername;
@property(nonatomic, copy, nullable) NSString *savedPassword;
@property(nonatomic) BOOL preventsAutomaticConnection;
@property(nonatomic, copy, nullable) NSDictionary *displayLayout;
@property(nonatomic, copy, nullable) void (^connectHandler)(NSString *, NSString *, BOOL);
@property(nonatomic, copy, nullable) void (^disconnectHandler)(void);
@property(nonatomic, copy, nullable) void (^macsHandler)(void);
@property(nonatomic, copy, nullable) void (^connectedHandler)(void);
@property(nonatomic, copy, nullable) void (^sessionPhaseHandler)(NSString *);
/// Local presentation only: the desktop canvas is visible instead of sign-in.
@property(nonatomic, copy, nullable) void (^chromeHandler)(BOOL);
@property(nonatomic, copy, nullable) void (^diagnosticHandler)(NSDictionary *);
@property(nonatomic, copy, nullable) void (^windowBoundsHandler)(CGPoint, CGSize, void (^)(CGRect));
/// Shared iOS keyboard presentation uses the existing connection-owned queue.
@property(nonatomic, readonly) NSUInteger controlsEpoch;
@property(nonatomic, readonly) NSString *controlsConnectionID;
@property(nonatomic, readonly) CompanionVNCInterfaceFeedback *controlsFeedback;
- (BOOL)controlsInputAvailable;
- (BOOL)trackpadVolumeInputAvailable;
- (BOOL)sendControlEvents:(NSArray<NSDictionary *> *)events completion:(void (^)(BOOL))completion;
- (nullable NSString *)beginControlSequence;
- (BOOL)sendControlSequenceEvents:(NSArray<NSDictionary *> *)events identifier:(NSString *)identifier completion:(void (^)(BOOL))completion;
- (void)endControlSequence:(NSString *)identifier;
- (void)cancelControlSequence:(NSString *)identifier;
- (void)sendOrdinaryControlEvents:(NSArray<NSDictionary *> *)events;
- (void)toggleControlsKeyboard;
/// Temporary shortcut presentation; never retires the connection input epoch.
- (BOOL)controlsSoftwareKeyboardVisible;
- (BOOL)controlsExecutionKeyboardCurrent;
- (BOOL)hideControlsExecutionKeyboard;
- (void)restoreControlsExecutionKeyboard;
- (void)beginKeyboardCustomization;
- (void)endKeyboardCustomization;
- (void)showControlsComposer;
- (void)showControlsComposerWithText:(NSString *)text title:(NSString *)title available:(BOOL (^)(void))available NS_SWIFT_NAME(showControlsComposer(text:title:available:));
- (void)showControlsSettings;
- (void)refreshControlsMenu;
- (BOOL)controlsCopyTextAvailable;
- (void)performSharedControlAction:(NSString *)kind;
- (void)stopViewer;
- (void)prepareConnection;
/// Install a fresh owner before its connection starts. The coordinator must
/// retire the previous transport first, including outstanding input writes.
- (void)prepareConnectionWithSession:(id<CompanionDesktopSession>)session;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
/// Positive only during the connection handler for a fresh virtual request.
@property(nonatomic, readonly) NSInteger freshVideoPreset;
@property(nonatomic, readonly) BOOL freshVideoMirror;
/// The user confirmed a size change on a protected virtual desktop.
@property(nonatomic, readonly) BOOL restartingProtectedVirtualDisplay;
/// Only during the synchronous retirement and restart of a confirmed mode change.
@property(nonatomic, readonly) BOOL switchingProtectedDisplayMode;
/// Guard automatic redials from the new dial, and ordinary High Performance
/// launches from the key query, through first presentation on either engine.
@property(nonatomic, copy, nullable) BOOL (^videoStartupCheck)(void);
- (BOOL)validateVideoStartup;
- (BOOL)canReplacePendingSession:(id<CompanionDesktopSession>)session preset:(NSInteger)preset
    NS_SWIFT_NAME(canReplacePending(_:preset:));
/// Use the original launch geometry across engine selection and fallback.
- (BOOL)replacePendingSession:(id<CompanionDesktopSession>)session
                  withSession:(id<CompanionDesktopSession>)next
                       preset:(NSInteger)preset NS_SWIFT_NAME(replacePending(_:with:preset:));
#endif
/// Snapshot before preparing the replacement; applied after joining SSH retirement.
@property(class, nonatomic, readonly) NSTimeInterval virtualDisplayReleaseDelay;
@property(nonatomic, readonly) NSTimeInterval mirrorRetirementDelay;
- (BOOL)beginPendingDisplayCleanupIfNeeded:(BOOL)needsPhysicalLayout;
@property(nonatomic, readonly) BOOL connectionForegroundAvailable;
- (void)showMirrorCleanupRemaining:(NSUInteger)seconds;
- (void)finishMirrorCleanup;
- (void)showConnectionFailure;
- (void)showConnectionFailureStage:(NSInteger)stage;
- (void)finishDeferredDisplayFailureAfterFiles;
- (void)showConnectionProgress:(NSString *)message;
- (void)showAttemptingAddress:(nullable NSString *)address;
- (void)recordRoute:(NSString *)address outcome:(CompanionVNCRouteResult)outcome elapsedMS:(NSInteger)elapsedMS;
- (void)showRecoveryStage:(NSInteger)stage;
- (void)showInvalidLogin;
- (void)showLoginRetentionFailure;
- (void)showMacSaveFailure:(BOOL)loginRequested;
- (void)background;
- (void)becameInactive;
- (void)backgroundWithCompletion:(nullable void (^)(void))completion;
/// Retire an interrupted Mirror replacement or a virtual source before a resize was admitted.
- (BOOL)retireDisplaySourceForBackgroundPause:(id<CompanionDesktopSession>)owner;
- (void)foregrounded;
@end
NS_ASSUME_NONNULL_END
