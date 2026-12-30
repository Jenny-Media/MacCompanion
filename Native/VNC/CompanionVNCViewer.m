#import <UIKit/UIKit.h>
#import "CompanionVNCSession.h"
#import "CompanionVNCViewer.h"
#import "CompanionVNCDesktopSize.h"
#import "CompanionVNCKeyboard.h"
#import "CompanionVNCViewport.h"
#import "CompanionVNCFramebufferBounds.h"
#import "CompanionVNCGestures.h"
#import "CompanionVNCAdaptiveLayout.h"
#import "CompanionVNCCursor.h"
#import "CompanionVNCDisplayPicker.h"
#import "CompanionVNCControls.h"
#import "CompanionVNCTapGesture.h"
#import "CompanionVNCTrackpadFeedback.h"
#import "CompanionVNCMenu.h"
#import "CompanionVNCTextReview.h"
#import "Mac_Companion-Swift.h"

static const CGFloat DesktopCanvasMargin = 8;
static const CGFloat DesktopToolbarBottomMargin = 4;

typedef NS_ENUM(NSInteger, DesktopRotationPhase) {
    DesktopRotationInactive,
    DesktopRotationAwaitingSpace,
    DesktopRotationOffered,
};

typedef NS_ENUM(NSInteger, DesktopPane) { DesktopFlat, DesktopBook, DesktopTabletop };
typedef struct {
    CGSize size;
    DesktopPane pane;
    NSInteger preset;
} DesktopWorkspace;

static BOOL DesktopWorkspaceResized(DesktopWorkspace from, DesktopWorkspace to) {
    // A quarter turn only swaps the axes. Ignore small safe-area adjustments.
    CGFloat shorter = MIN(from.size.width, from.size.height), longer = MAX(from.size.width, from.size.height);
    return from.pane != to.pane
        || fabs(MIN(to.size.width, to.size.height) - shorter) >= shorter * .12
        || fabs(MAX(to.size.width, to.size.height) - longer) >= longer * .12;
}

static CGRect CompanionVNCNormalizedDisplayRect(NSDictionary *display) {
    return CGRectMake([display[@"x"] doubleValue], [display[@"y"] doubleValue],
        [display[@"width"] doubleValue], [display[@"height"] doubleValue]);
}

// Marks typing menus so a temporary input pause does not retire local controls.
@interface CompanionVNCKeyMenu : CompanionVNCMenu
@end
@implementation CompanionVNCKeyMenu
@end

@interface CompanionRemoteTextInput : UITextView
@property(nonatomic, copy) void (^remoteDelete)(void);
@end
@implementation CompanionRemoteTextInput
- (void)deleteBackward {
    if (self.text.length || self.markedTextRange) [super deleteBackward];
    else if (self.remoteDelete) self.remoteDelete();
}
@end

@interface CompanionVNCDesktopOverview : UIView
@property CGRect visiblePortion;
@property UIImage *preview;
@property CGSize desktopSize;
@end

// Leave the preview and status text transparent to the desktop's gestures.
@interface CompanionVNCVisibilityBadge : UIVisualEffectView
@property UIButton *fit;
@end
@implementation CompanionVNCVisibilityBadge
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return !self.fit.hidden && self.fit.enabled
        && [self.fit pointInside:[self.fit convertPoint:point fromView:self] withEvent:event];
}
@end

@implementation CompanionVNCDesktopOverview
- (void)drawRect:(CGRect)rect {
    if (CGRectIsNull(self.visiblePortion) || self.desktopSize.width <= 0 || self.desktopSize.height <= 0) return;
    CGRect bounds = CGRectInset(self.bounds, 2, 2);
    CGFloat scale = MIN(bounds.size.width / self.desktopSize.width, bounds.size.height / self.desktopSize.height);
    CGSize size = CGSizeMake(self.desktopSize.width * scale, self.desktopSize.height * scale);
    CGRect desktop = CGRectMake(CGRectGetMidX(bounds) - size.width / 2, CGRectGetMidY(bounds) - size.height / 2,
        size.width, size.height);
    CGRect visible = self.visiblePortion;
    CGRect area = CGRectMake(desktop.origin.x + visible.origin.x * size.width, desktop.origin.y + visible.origin.y * size.height,
        visible.size.width * size.width, visible.size.height * size.height);
    [[UIColor.whiteColor colorWithAlphaComponent:.16] setFill]; UIRectFill(desktop);
    [self.preview drawInRect:desktop];
    [[UIColor.whiteColor colorWithAlphaComponent:self.preview ? .40 : .85] setFill]; UIRectFill(area);
    [[UIColor.whiteColor colorWithAlphaComponent:.55] setStroke]; [[UIBezierPath bezierPathWithRect:desktop] stroke];
}
@end

// One object owns the mode intent. An RFB owner and verification generation
// distinguish each connection attempt within it.
@interface CompanionVNCDisplayHandoff : NSObject
@property CompanionVNCDisplayHandoffPhase phase;
@property NSInteger targetPreset, previousPreset, fallbackFromPreset;
@property CGSize fallbackPixels;
@property BOOL fullRestart, automaticReturn, resumingStandard;
@property CGSize returnViewport;
@property(nonatomic, copy) NSDictionary *monitorTarget;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
@property BOOL requiresVerifiedVirtualLayout;
@property BOOL protectedSwitch;
#endif
@property NSUInteger attempts, outcome, cleanupRemaining, recoveryAttempts;
@property NSMutableArray<NSNumber *> *observedLayouts;
@property NSUInteger verificationGeneration;
@property NSNumber *verificationDeadline;
@property(nonatomic, readonly) BOOL active, requiresCleanup, retryScheduled, resizeRequested, verificationTimed;
@property(nonatomic, readonly) BOOL replacingStandardMirror;
@property(nonatomic, readonly) NSNumber *failedPreset;
- (void)prepareReplacement;
- (void)retireVerification;
- (void)finishWithOutcome:(NSUInteger)outcome;
@end

@implementation CompanionVNCDisplayHandoff
- (instancetype)init {
    if ((self = [super init])) _observedLayouts = [NSMutableArray new];
    return self;
}
- (BOOL)replacingStandardMirror {
    return self.resumingStandard && self.targetPreset == 0;
}
- (BOOL)active {
    switch (self.phase) {
        case CompanionVNCDisplayHandoffPhaseConnecting:
        case CompanionVNCDisplayHandoffPhaseWaitingForCleanup:
        case CompanionVNCDisplayHandoffPhaseVerifying:
        case CompanionVNCDisplayHandoffPhaseWaitingForResize:
        case CompanionVNCDisplayHandoffPhaseRetryScheduled:
            return YES;
        case CompanionVNCDisplayHandoffPhaseIdle:
        case CompanionVNCDisplayHandoffPhaseFailed:
        case CompanionVNCDisplayHandoffPhaseCompleted:
            return NO;
    }
    return NO;
}
- (BOOL)requiresCleanup { return self.phase == CompanionVNCDisplayHandoffPhaseWaitingForCleanup; }
- (BOOL)retryScheduled { return self.phase == CompanionVNCDisplayHandoffPhaseRetryScheduled; }
- (BOOL)resizeRequested { return self.phase == CompanionVNCDisplayHandoffPhaseWaitingForResize; }
- (BOOL)verificationTimed { return self.verificationDeadline != nil; }
- (NSNumber *)failedPreset { return self.phase == CompanionVNCDisplayHandoffPhaseFailed ? @(self.targetPreset) : nil; }
- (void)retireVerification {
    self.verificationDeadline = nil;
    self.verificationGeneration++;
}
- (void)prepareReplacement {
    [self retireVerification];
    if (!self.active) return;
    self.attempts++;
    if (!self.requiresCleanup) self.phase = CompanionVNCDisplayHandoffPhaseConnecting;
}
- (void)finishWithOutcome:(NSUInteger)outcome {
    if (self.active) self.phase = outcome <= 2 ? CompanionVNCDisplayHandoffPhaseCompleted : CompanionVNCDisplayHandoffPhaseFailed;
    self.cleanupRemaining = 0;
    self.outcome = outcome;
    [self retireVerification];
}
@end

typedef NS_ENUM(NSInteger, CompanionVNCDisplayConfirmationKind) {
    CompanionVNCDisplayConfirmationSwitchMode,
    CompanionVNCDisplayConfirmationInputOnly,
    CompanionVNCDisplayConfirmationResize,
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    CompanionVNCDisplayConfirmationVideoSize,
#endif
};

@interface CompanionVNCDisplayConfirmation : NSObject
@property CompanionVNCDisplayConfirmationKind kind;
@property NSInteger targetPreset;
@property(nonatomic, weak) id<CompanionDesktopSession> owner;
@property(nonatomic, weak) UIAlertController *alert;
@property CGSize targetPixels;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
@property CGSize confirmedViewport;
@property BOOL warnedFiles, interrupted, confirmingPhysicalScreen;
@property(nonatomic, copy) NSDictionary *monitorTarget;
#endif
@end

@implementation CompanionVNCDisplayConfirmation
@end

@interface CompanionVNCViewer () <UIScrollViewDelegate, UITextViewDelegate, UIGestureRecognizerDelegate>

@property UITextField *host, *username, *password;
@property DirectDesktopLoginState *credentialState;
@property(nonatomic, copy) NSString *attemptUsername;
@property UIViewController *recoveryController;
@property NSInteger recoveryStage;
@property BOOL macSaveFailureVisible;
@property(nonatomic, copy) NSString *loginIssueDetails;
@property UIViewController *loginBackdrop;
@property UIScrollView *recoveryPanel;
@property UIStackView *login;
@property UIScrollView *loginScroll;
@property UIViewController *loginPanelContent;
@property UIViewController *loginProgressContent;
@property DirectConnectionProgressState *connectionProgress;
@property NSObject *loginPanelOwner;
@property UIStackView *saveLoginRow;
@property UIStackView *loginFields, *loginNotice, *progressRow, *keyRow;
@property UIStackView *loginIntro, *loginIdentity, *credentialColumns;
@property UIStackView *loginActions;
@property CGFloat loginProgressHeight;
@property UILabel *loginSubtitle;
@property UILabel *loginPurpose;
@property DesktopLoginDetails *loginDetailsModel;
@property UIView *loginDetails;
@property(nonatomic, weak) UIViewController *connectionSheet;
@property UIButton *loginClose, *loginCancel;
@property UIImageView *loginIcon;
@property NSLayoutConstraint *loginIconHeight, *loginIconWidth, *loginTop, *loginBottom, *loginMaxWidth;
@property NSLayoutConstraint *loginContentTop;
@property BOOL foldedLogin;
@property UIView *toolbar;
@property RemoteMacControls *remoteControls;
@property BOOL controlsCustomization, restoresControlsKeyboard;
@property BOOL inlineReturnPending, restoreInlineKeyboard;
@property UIView *tabletopPad;
@property UILabel *tabletopLabel;
@property NSArray<UIGestureRecognizer *> *tabletopGestures;
@property NSLayoutConstraint *tabletopCanvasBottom;
@property BOOL tabletop, adaptingViewport;
@property CGFloat layoutZoomRatio;
@property CGPoint layoutCenter;
@property CGRect layoutCrop;
@property CGRect tabletopInputRegion;
@property UILabel *progressLabel;
@property UILabel *attemptAddressLabel;
@property UIActivityIndicatorView *spinner;
@property CompanionVNCControls *controls;
@property CompanionVNCInterfaceFeedback *keyFeedback;
@property BOOL keyGroupAccepted, admittingCustomKey;
@property(weak) UINavigationController *sessionMenu;
@property NSUInteger sessionMenuGeneration;
@property BOOL retiringPointerGestures;
@property BOOL preservingAcceptedGestures;
@property NSUInteger displaySelectionRejections, displaySelectionRejectMask;
@property BOOL initialDisplayApplied;
@property BOOL desktopSizeRestored;
@property NSInteger pendingDesktopSizePreset;
@property NSNumber *pendingStreamDisplayID;
@property CompanionVNCDisplayHandoff *displayHandoff;
@property NSInteger lateDesktopSizePreset;
@property CompanionVNCDisplayConfirmation *displayConfirmation;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
@property CompanionVNCDisplayConfirmation *closingVideo;
@property UIImageView *resizePreview;
@property CompanionVNCDisplayConfirmation *approvedVideoChange;
@property(nonatomic, readwrite) NSInteger freshVideoPreset;
@property(nonatomic, readwrite) BOOL freshVideoMirror;
@property BOOL replacingPendingSession;
@property NSInteger interruptedVideoStage;
@property BOOL waitingForInterruptedReturn;
#endif
@property BOOL restoringStreamViewport;
@property BOOL immersiveChrome;
@property CGPoint trackpadTranslation;
@property UISwitch *remember;
@property UILabel *status;
@property UIButton *connect, *views, *pan, *keyboardButton, *passwordVisibility;
@property UIScrollView *canvas;
@property UIImageView *image;
@property UIView *cursorOverlay, *cursorIndicator;
@property UIImageView *cursorImage;
@property CAShapeLayer *fallbackCursor;
@property UIImage *remoteCursorImage;
@property CGPoint cursorPosition, cursorHotspot;
@property BOOL cursorPositionKnown, hostCursorPositionKnown, localAimPinned;
@property CGPoint hostCursorPosition;
@property NSMutableOrderedSet<NSValue *> *localPointerTargets;
@property NSUInteger hostPositionsAdopted, hostPositionsFiltered;
@property NSTimeInterval lastLocalPointerInputAt;
@property BOOL cursorFollowingSuspended;
@property CompanionRemoteTextInput *input;
@property NSLayoutConstraint *toolbarBottom, *canvasToolbarBottom, *canvasFullscreenBottom;
@property NSLayoutConstraint *canvasTop;
@property NSLayoutConstraint *canvasLeading, *canvasTrailing, *toolbarLeading, *toolbarTrailing, *loginLeading, *loginTrailing, *statusCenter;
@property UIEdgeInsets previousCanvasInset;
@property UIStackView *trackpadTip;
@property NSLayoutConstraint *trackpadTipCenter, *trackpadTipWidth;
@property CompanionVNCTrackpadFeedback *trackpadFeedback, *tabletopFeedback;
@property UIGestureRecognizer *click;
@property UITapGestureRecognizer *secondaryTap, *smartTap, *tabletopSecondaryTap;
@property UIPanGestureRecognizer *drag, *remoteScroll;
@property UIPinchGestureRecognizer *remotePinch;
@property BOOL magnificationActive;
@property UILongPressGestureRecognizer *hold;
@property CGPoint trackpadOrigin, holdOrigin;
@property CGFloat scrollRemainder;
@property CGPoint scrollFraction;
@property BOOL scrollingActive, scrollUsesNative, scrollGestureActive;
@property NSArray *displayViews;
@property CGFloat displayAspect;
@property CGSize framebufferSize;
@property BOOL trackpadMode, foreground, fixtureExercised, starting;
@property BOOL waitingForAutomaticConnectionScene;
@property BOOL textSendInterrupted;
@property NSMutableArray<UIButton *> *modifiers;
@property CompanionVNCKeyboard *remoteKeyboard;
@property DirectTextComposer *textComposer;
@property NSUInteger textGeneration;
@property NSDictionary *selectedDisplay;
@property UIImage *lastFramebuffer;
@property id<CompanionDesktopVideoSurface> videoSurface;
@property NSObject *videoBinding;
@property CALayer *videoCover;
@property UIImageView *returnBackdrop;
@property NSDate *returnBackdropExpiry;
@property(nonatomic, weak) id<CompanionDesktopSession> returnBackdropOwner;
@property CFTimeInterval nextPreviewTime;
@property CGRect activeCrop, smartWindow;
@property CGSize previousCanvasSize;
@property CGFloat keyboardOverlap, keyboardSavedRatio, keyboardLayoutRatio;
@property CGPoint keyboardSavedCenter, keyboardLayoutCenter;
@property CGRect keyboardSavedCrop;
@property BOOL keyboardViewportSaved, keyboardLayoutPending;
@property CGPoint lastPointer;
@property BOOL pointerHeld, smartZoomed, smartZoomPending;
@property NSUInteger zoomGeneration, resumeGeneration;
@property CompanionVNCRecoveryPhase recoveryPhase;
@property(nonatomic, readonly) BOOL checkingResume, reconnectWhenReady;
@property BOOL exited, restoreViewportPending, inputInactive, awaitingReplacementLayout;
@property(nonatomic, weak) id<CompanionDesktopSession> backgroundRetiredDisplaySource;
@property UIImage *pendingRestorationFrame;
@property NSUInteger statusGeneration;
@property NSUInteger dueResumeGeneration;
@property(nonatomic, copy) NSString *dueResumeMessage;
@property UIStackView *statusRow;
@property CompanionVNCVisibilityBadge *desktopVisibilityBadge;
@property UILabel *desktopVisibilityLabel;
@property CompanionVNCDesktopOverview *desktopOverview;
@property CGRect lastVisibilityDesktopCrop;
@property CGSize lastVisibilityViewportSize;
@property(nonatomic, copy) NSDictionary<NSNumber *, NSValue *> *allDisplaysMonitorRectsByID;
@property(nonatomic, copy) NSDictionary<NSNumber *, NSValue *> *lastVisibilityMonitorRectsByID;
@property NSUInteger desktopVisibilityGeneration;
@property BOOL desktopVisibilityZooming;
@property UIButton *desktopRotationButton;
@property UIButton *dismissRotationButton;
@property NSInteger desktopRotationPreset;
@property DesktopWorkspace lastDesktopWorkspace, resizeOrigin;
@property BOOL desktopWorkspaceResize;
@property NSUInteger desktopRotationGeneration;
@property DesktopRotationPhase desktopRotationPhase;
@property UIVisualEffectView *statusBackdrop;
@property UIActivityIndicatorView *statusSpinner;
@property NSDictionary *latestCounters;
@property NSTimeInterval displayNoticeUntil;
@property NSNumber *resumeDisplayID;
@property CGSize resumeCropSize;
@property CGFloat resumeZoomRatio;
@property CGPoint resumeCenter;
@property CompanionVNCTextReview *textReview;
@property NSNumber *deferredTextReviewFailure;
@property NSNumber *deferredDisplayFailure;
@property NSInteger deferredDeviceResizePreset;
@property NSUInteger textReviewGeneration;
@property CGRect textReviewCrop;
@property CGSize textReviewFramebuffer;
@property CGFloat textReviewZoom;
@property CGPoint textReviewCenter;
@property BOOL textReviewViewportPending;
@property BOOL diagnosticScheduled;
@property NSUInteger diagnosticGeneration, diagnosticWrites;
@property NSDictionary *diagnosticFlags;
@property(nonatomic, copy) NSDictionary *lastConnectionFailure;
- (BOOL)hasDesktopContent;
- (BOOL)hasRenderedDesktop;
- (BOOL)currentFrameReady;
- (void)retireVideoSurface;
- (void)detachVideoOwner;
- (void)updateVideoSurface:(id<CompanionDesktopVideoSurface>)surface;
- (void)revealPendingVideoIfReady;
- (BOOL)composedTextAvailable;
- (BOOL)sessionKeyInputAvailable;
- (BOOL)remotePointerInputAvailable;
- (BOOL)resolveDesktopSizePreset:(NSInteger)preset size:(CompanionVNCDesktopSize *)size;
- (BOOL)desktopSizeMatchesPreset:(NSInteger)preset size:(CompanionVNCDesktopSize)size;
- (BOOL)canOfferDesktopRotationToPreset:(NSInteger)preset;
- (NSInteger)desktopSizeFallbackForPreset:(NSInteger)preset pixels:(CGSize *)pixels;
- (BOOL)deferDisplayFailureForFiles:(NSInteger)stage;
- (BOOL)deferDisplayFailureForFiles:(NSInteger)stage workingSizePreset:(NSInteger)preset;
- (void)recordVerifiedDesktopSize:(NSInteger)preset;
- (BOOL)retryWithWorkingSizeAfterPreset:(NSInteger)preset;
- (void)discardRequestedDesktopSize:(NSInteger)preset;
- (void)retireSessionMenu;
- (BOOL)acceptDisplayModeConfirmation:(CompanionVNCDisplayConfirmation *)confirmation;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
- (id<CompanionDesktopVideoRecovery>)protectedVideo;
- (UIAlertController *)videoSizeConfirmation:(NSInteger)preset pixels:(CGSize)pixels rotation:(BOOL)rotation;
- (void)finishVideoChange:(CompanionVNCDisplayConfirmation *)change released:(BOOL)released;
- (BOOL)beginVideoChange:(CompanionVNCDisplayConfirmation *)change;
#endif
@end

@implementation CompanionVNCViewer
- (UIStatusBarStyle)preferredStatusBarStyle {
    return self.immersiveChrome || self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? UIStatusBarStyleLightContent : UIStatusBarStyleDarkContent;
}
- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    if ((self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil])) {
        _displayHandoff = [CompanionVNCDisplayHandoff new];
        _followCursorEnabled = YES; _scrollSpeed = 1; _showsTouchPoints = YES; _trackpadHapticsEnabled = YES;
    }
    return self;
}
- (void)setDisplayLayout:(NSDictionary *)displayLayout {
    if (self.awaitingReplacementLayout && (!displayLayout || [displayLayout[@"aspectRatio"] doubleValue] <= 0 || ![displayLayout[@"views"] count])) return;
    // Re-arming delivery can repeat a catalogue. Re-selecting the same
    // monitor would discard the user's current zoom and pan.
    if (!self.awaitingReplacementLayout && self.selectedDisplay && [_displayLayout isEqual:displayLayout]) {
        [self restoreSavedDisplay];
        return;
    }
    _displayLayout = [displayLayout copy];
    self.displayViews = displayLayout[@"views"] ?: @[];
    self.displayAspect = [displayLayout[@"aspectRatio"] doubleValue];
    // Equal-size monitors can trade positions without changing the occupied rectangles.
    NSMutableDictionary<NSNumber *, NSValue *> *monitorRects = nil;
    if (self.displayViews.count > 1) {
        monitorRects = [NSMutableDictionary dictionaryWithCapacity:self.displayViews.count];
        for (NSDictionary *display in self.displayViews) {
            NSNumber *displayID = display[@"id"];
            if (displayID) monitorRects[displayID] = [NSValue valueWithCGRect:CompanionVNCNormalizedDisplayRect(display)];
        }
    }
    self.allDisplaysMonitorRectsByID = monitorRects;
    if (self.awaitingReplacementLayout) {
        self.awaitingReplacementLayout = NO;
        UIImage *pending = self.pendingRestorationFrame; self.pendingRestorationFrame = nil;
        if (pending) [self frame:pending];
        else if (self.videoSurface) [self updateVideoSurface:self.videoSurface];
        return;
    }
    [self restoreSavedDisplay];
    if (self.selectedDisplay) {
        if (self.displayHandoff.monitorTarget) {
            // The new layout arrives before its first framebuffer. Do not
            // discard a valid target by comparing it to the previous image.
            if (![self localMonitorLayoutAvailable] && self.displayViews.count &&
                [CompanionVNCDisplayPicker displayForTarget:self.displayHandoff.monitorTarget inDisplays:self.displayViews]) return;
            [self applyMonitorTarget]; return;
        }
        NSDictionary *replacement = nil;
        for (NSDictionary *display in self.displayViews) {
            if ([display[@"id"] isEqual:self.selectedDisplay[@"id"]]) { replacement = display; break; }
        }
        [self selectDisplay:replacement];
    }
}
- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline]; button.titleLabel.adjustsFontForContentSizeCategory = YES;
    button.backgroundColor = UIColor.secondarySystemBackgroundColor;
    button.layer.cornerRadius = 10;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    return button;
}
- (UITextField *)field:(NSString *)placeholder {
    UITextField *field = [UITextField new]; field.placeholder = placeholder;
    field.borderStyle = UITextBorderStyleNone;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody]; field.adjustsFontForContentSizeCategory = YES;
    [field.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    return field;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.connectionProgress = [DirectConnectionProgressState new];
    self.keyFeedback = [[CompanionVNCInterfaceFeedback alloc] initWithView:self.view];
    self.view.backgroundColor = UIColor.systemBackgroundColor; self.foreground = YES;
    self.modifiers = [NSMutableArray new];
    [self prepareConnection];
    __weak CompanionVNCViewer *weak = self;
    self.remoteKeyboard = [[CompanionVNCKeyboard alloc] initWithEvents:^(NSArray<NSDictionary *> *events) {
        if (events.count) [weak hideDesktopRotationShortcut];
        if (weak.admittingCustomKey) weak.keyGroupAccepted = [weak sessionKeyInputAvailable] && [weak.session tryKeyEvents:events];
        else if (weak && weak.foreground && !weak.inputInactive && !weak.exited && !weak.checkingResume && !weak.restoreViewportPending)
            [weak.session keyEvents:events]; // Ordinary system commits retain explicit overflow/failure handling.
    }];
    self.status = [UILabel new]; self.status.text = @"macOS Screen Sharing · over SSH";
    self.status.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleCaption1] scaledFontForFont:[UIFont systemFontOfSize:12]];
    self.status.adjustsFontForContentSizeCategory = YES;
    self.status.backgroundColor = UIColor.clearColor;
    self.status.textColor = UIColor.secondaryLabelColor; self.status.numberOfLines = 2;
    self.status.hidden = YES;
    self.statusSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.statusSpinner.hidden = YES;
    self.statusRow = [[UIStackView alloc] initWithArrangedSubviews:@[self.statusSpinner, self.status]];
    self.statusRow.spacing = 8; self.statusRow.alignment = UIStackViewAlignmentCenter;
    self.statusRow.layoutMarginsRelativeArrangement = YES; self.statusRow.layoutMargins = UIEdgeInsetsMake(9,14,9,14);
    self.statusRow.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusBackdrop = [[UIVisualEffectView alloc] initWithEffect:[UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular]];
    self.statusBackdrop.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusBackdrop.hidden = YES; self.statusBackdrop.userInteractionEnabled = NO;
    self.statusBackdrop.layer.cornerRadius = 20; self.statusBackdrop.clipsToBounds = YES;
    self.statusBackdrop.accessibilityIdentifier = @"desktop-resume-indicator";
    [self.statusBackdrop.contentView addSubview:self.statusRow];
    [NSLayoutConstraint activateConstraints:@[
        [self.statusRow.leadingAnchor constraintEqualToAnchor:self.statusBackdrop.contentView.leadingAnchor],
        [self.statusRow.trailingAnchor constraintEqualToAnchor:self.statusBackdrop.contentView.trailingAnchor],
        [self.statusRow.topAnchor constraintEqualToAnchor:self.statusBackdrop.contentView.topAnchor],
        [self.statusRow.bottomAnchor constraintEqualToAnchor:self.statusBackdrop.contentView.bottomAnchor]]];
    self.desktopVisibilityLabel = [UILabel new];
    self.desktopVisibilityLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    self.desktopVisibilityLabel.adjustsFontForContentSizeCategory = YES;
    self.desktopVisibilityLabel.adjustsFontSizeToFitWidth = YES;
    self.desktopVisibilityLabel.minimumScaleFactor = 0.75;
    self.desktopVisibilityLabel.textColor = UIColor.whiteColor;
    self.desktopVisibilityLabel.accessibilityIdentifier = @"desktop-viewport-visibility";
    self.desktopOverview = [CompanionVNCDesktopOverview new];
    self.desktopOverview.backgroundColor = UIColor.clearColor;
    self.desktopOverview.accessibilityElementsHidden = YES;
    self.desktopVisibilityBadge = [[CompanionVNCVisibilityBadge alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark]];
    self.desktopVisibilityBadge.layer.borderWidth = 1;
    self.desktopVisibilityBadge.layer.borderColor = [UIColor.whiteColor colorWithAlphaComponent:.2].CGColor;
    self.desktopVisibilityBadge.clipsToBounds = YES;
    self.desktopVisibilityBadge.userInteractionEnabled = NO;
    self.desktopVisibilityBadge.hidden = YES;
    [self.desktopVisibilityBadge.contentView addSubview:self.desktopOverview];
    [self.desktopVisibilityBadge.contentView addSubview:self.desktopVisibilityLabel];
    UIButtonConfiguration *fitStyle = UIButtonConfiguration.plainButtonConfiguration;
    fitStyle.title = @"Fit";
    fitStyle.baseForegroundColor = [UIColor colorWithRed:.63 green:.84 blue:1 alpha:1];
    fitStyle.contentInsets = NSDirectionalEdgeInsetsMake(0, 10, 0, 10);
    UIButton *fit = [UIButton buttonWithConfiguration:fitStyle primaryAction:nil];
    fit.accessibilityLabel = @"Fit to Window";
    fit.accessibilityIdentifier = @"desktop-viewport-fit";
    [fit addTarget:self action:@selector(fitCroppedDesktop) forControlEvents:UIControlEventTouchUpInside];
    self.desktopVisibilityBadge.fit = fit;
    [self.desktopVisibilityBadge.contentView addSubview:fit];
    self.desktopRotationButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *rotationStyle = UIButtonConfiguration.plainButtonConfiguration;
    UIBackgroundConfiguration *rotationBackground = UIBackgroundConfiguration.clearConfiguration;
    rotationBackground.backgroundColor = [UIColor colorWithRed:.15 green:.20 blue:.28 alpha:1];
    rotationBackground.strokeColor = [UIColor colorWithRed:.39 green:.48 blue:.62 alpha:1];
    rotationBackground.strokeWidth = 1;
    rotationBackground.cornerRadius = 13;
    rotationStyle.background = rotationBackground;
    rotationStyle.cornerStyle = UIButtonConfigurationCornerStyleFixed;
    rotationStyle.baseForegroundColor = UIColor.whiteColor;
    rotationStyle.contentInsets = NSDirectionalEdgeInsetsMake(8, 12, 8, 12);
    rotationStyle.imagePadding = 6;
    self.desktopRotationButton.configuration = rotationStyle;
    self.desktopRotationButton.titleLabel.adjustsFontForContentSizeCategory = YES;
    self.desktopRotationButton.titleLabel.adjustsFontSizeToFitWidth = YES;
    self.desktopRotationButton.titleLabel.minimumScaleFactor = .75;
    self.desktopRotationButton.accessibilityIdentifier = @"desktop-rotation-shortcut";
    self.desktopRotationButton.hidden = YES;
    [self.desktopRotationButton addTarget:self action:@selector(confirmDesktopRotationShortcut) forControlEvents:UIControlEventTouchUpInside];
    UIButtonConfiguration *closeStyle = [rotationStyle copy];
    closeStyle.image = [UIImage systemImageNamed:@"xmark"];
    closeStyle.contentInsets = NSDirectionalEdgeInsetsZero;
    self.dismissRotationButton = [UIButton buttonWithConfiguration:closeStyle primaryAction:nil];
    self.dismissRotationButton.accessibilityLabel = @"Dismiss display suggestion";
    self.dismissRotationButton.accessibilityIdentifier = @"desktop-rotation-dismiss";
    self.dismissRotationButton.hidden = YES;
    [self.dismissRotationButton addTarget:self action:@selector(hideDesktopRotationShortcut) forControlEvents:UIControlEventTouchUpInside];
    self.connect = [self button:@"Connect" action:@selector(connectionAction)];
    self.pan = [self button:@"Pointer" action:@selector(chooseInputMode)];
    self.controls = [CompanionVNCControls new]; self.controls.translatesAutoresizingMaskIntoConstraints = NO;
    self.controls.macName = self.macName ?: @"Mac";
    self.controls.quickActions = self.quickActions ?: [DirectConnectionBridge defaultQuickActionsForInputOnly:self.inputOnly];
    self.controls.actionHandler = ^(NSDictionary *action) { [weak performControlAction:action]; };
    self.controls.categoryActions = RemoteMacControls.navigationItems;
    self.controls.openingHandler = ^{
        [weak hideDesktopRotationShortcut];
        [weak.remoteControls closeVolumePanel];
        [weak retirePointerForMenu];
        if (weak.quickActionsProvider) weak.quickActions = weak.quickActionsProvider(weak.inputOnly);
        else [weak refreshControlsMenu];
        weak.controls.textCopyAvailable = [weak canCopyScreenText];
        NSMutableArray *snapshot = [NSMutableArray new];
        for (NSDictionary *item in weak.controls.quickActions) {
            NSMutableDictionary *choice = item.mutableCopy;
            NSString *kind = item[@"kind"];
            if ([kind isEqual:@"composeText"] || [kind isEqual:@"rightClick"] || [kind isEqual:@"shortcut"] || [kind isEqual:@"text"]
                || [kind isEqual:@"escape"] || [kind isEqual:@"tab"] || [kind isEqual:@"returnKey"])
                choice[@"disabled"] = @(![weak composedTextAvailable]);
            if ([kind isEqual:@"keys"] || [kind isEqual:@"functionKeys"]) choice[@"disabled"] = @(![weak sessionKeyInputAvailable]);
            [snapshot addObject:choice];
        }
        weak.controls.quickActions = snapshot;
    };
    self.views = self.controls.button;
    self.status.translatesAutoresizingMaskIntoConstraints = NO;
    self.canvas = [UIScrollView new]; self.canvas.delegate = self; self.canvas.backgroundColor = UIColor.blackColor;
    self.canvas.translatesAutoresizingMaskIntoConstraints = NO; self.canvas.maximumZoomScale = 5;
    self.canvas.bounces = NO;
    self.canvas.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    if (@available(iOS 26, *)) self.canvas.topEdgeEffect.style = UIScrollEdgeEffectStyle.automaticStyle;
    self.image = [UIImageView new]; self.image.userInteractionEnabled = YES;
    [self.canvas addSubview:self.image]; [self.view addSubview:self.canvas];
    self.cursorOverlay = [UIView new]; self.cursorOverlay.userInteractionEnabled = NO;
    self.cursorOverlay.clipsToBounds = YES; self.cursorOverlay.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.cursorOverlay];
    self.cursorIndicator = [UIView new]; self.cursorIndicator.userInteractionEnabled = NO; self.cursorIndicator.hidden = YES;
    [self.cursorOverlay addSubview:self.cursorIndicator];
    self.cursorImage = [UIImageView new]; [self.cursorIndicator addSubview:self.cursorImage];
    self.fallbackCursor = [CAShapeLayer layer];
    UIBezierPath *arrow = [UIBezierPath bezierPath];
    [arrow moveToPoint:CGPointMake(1, 1)]; [arrow addLineToPoint:CGPointMake(1, 23)];
    [arrow addLineToPoint:CGPointMake(7, 18)]; [arrow addLineToPoint:CGPointMake(12, 27)];
    [arrow addLineToPoint:CGPointMake(16, 25)]; [arrow addLineToPoint:CGPointMake(11, 16)];
    [arrow addLineToPoint:CGPointMake(20, 16)]; [arrow closePath];
    self.fallbackCursor.path = arrow.CGPath; self.fallbackCursor.fillColor = UIColor.blackColor.CGColor;
    self.fallbackCursor.strokeColor = UIColor.whiteColor.CGColor; self.fallbackCursor.lineWidth = 1.5;
    [self.cursorIndicator.layer addSublayer:self.fallbackCursor];
    self.click = [[CompanionVNCTapGesture alloc] initWithTarget:self action:@selector(clickAt:)];
    self.click.delegate = self;
    self.drag = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragAt:)];
    self.drag.maximumNumberOfTouches = 1;
    self.hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(holdAt:)];
    self.hold.minimumPressDuration = .35;
    [self.drag requireGestureRecognizerToFail:self.hold];
    [self.drag requireGestureRecognizerToFail:self.click];
    [self.canvas addGestureRecognizer:self.click]; [self.canvas addGestureRecognizer:self.drag];
    [self.canvas addGestureRecognizer:self.hold];
    self.remoteScroll = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(scrollRemote:)];
    self.remoteScroll.minimumNumberOfTouches = 2; self.remoteScroll.maximumNumberOfTouches = 2;
    self.remoteScroll.enabled = NO;
    [self.canvas addGestureRecognizer:self.remoteScroll];
    self.remotePinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinchRemote:)];
    self.remotePinch.enabled = self.inputOnly;
    [self.canvas addGestureRecognizer:self.remotePinch];
    self.smartTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(smartZoom:)];
    self.smartTap.numberOfTapsRequired = 2; self.smartTap.numberOfTouchesRequired = 2;
    self.smartTap.enabled = !self.inputOnly;
    [self.canvas addGestureRecognizer:self.smartTap];
    self.secondaryTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(secondaryClickAt:)];
    self.secondaryTap.numberOfTouchesRequired = 2;
    // Preserve Desktop's existing double-tap zoom. Input-only has no image
    // zoom, so its secondary tap need not wait for another tap.
    for (UIGestureRecognizer *gesture in @[self.secondaryTap, self.drag, self.hold, self.remoteScroll, self.remotePinch])
        gesture.delegate = self;
    [self.canvas addGestureRecognizer:self.secondaryTap];
    self.canvas.panGestureRecognizer.minimumNumberOfTouches = 2;
    [self.canvas.pinchGestureRecognizer addTarget:self action:@selector(desktopZoomGestureChanged:)];
    self.host = [self field:@"Paired Mac"]; self.host.hidden = YES;
    self.host.keyboardType = UIKeyboardTypeASCIICapable;
    self.username = [self field:@"Username"]; self.username.accessibilityLabel = @"Username";
    self.password = [self field:@"Password"]; self.password.accessibilityLabel = @"Password"; self.password.secureTextEntry = YES;
    self.password.textContentType = DirectConnectionBridge.remoteCredentialContentType;
    self.username.textContentType = DirectConnectionBridge.remoteCredentialContentType;
    self.username.accessibilityIdentifier = @"mac-login-username";
    self.password.accessibilityIdentifier = @"mac-login-password";
    UIButton *visibility = [self button:@"" action:@selector(togglePassword)];
    [visibility setPreferredSymbolConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20] forImageInState:UIControlStateNormal];
    [visibility setImage:[UIImage systemImageNamed:@"eye"] forState:UIControlStateNormal]; visibility.accessibilityLabel = @"Show Password";
    [visibility.widthAnchor constraintEqualToConstant:44].active = YES;
    visibility.accessibilityIdentifier = @"mac-login-visibility"; self.passwordVisibility = visibility;
    visibility.backgroundColor = UIColor.clearColor; visibility.tintColor = UIColor.secondaryLabelColor;
    self.remember = [UISwitch new];
    UILabel *rememberLabel = [UILabel new]; rememberLabel.text = @"Save Login";
    UIStackView *saveRow = [[UIStackView alloc] initWithArrangedSubviews:@[rememberLabel, self.remember]];
    saveRow.alignment = UIStackViewAlignmentCenter; self.saveLoginRow = saveRow;
    rememberLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    UIView *usernameInput = [DirectConnectionBridge credentialInputForField:self.username title:@"Username"];
    UIView *passwordInput = [DirectConnectionBridge credentialInputForField:self.password title:@"Password"];
    UIStackView *account = [[UIStackView alloc] initWithArrangedSubviews:@[usernameInput]];
    account.axis = UILayoutConstraintAxisHorizontal; account.alignment = UIStackViewAlignmentCenter;
    account.layoutMarginsRelativeArrangement = YES; account.layoutMargins = UIEdgeInsetsMake(4,14,4,14); account.backgroundColor = DirectConnectionBridge.fieldColor;
    UIStackView *passwordRow = [[UIStackView alloc] initWithArrangedSubviews:@[passwordInput, visibility]]; passwordRow.spacing = 4;
    UIStackView *password = [[UIStackView alloc] initWithArrangedSubviews:@[passwordRow]];
    password.axis = UILayoutConstraintAxisHorizontal; password.alignment = UIStackViewAlignmentCenter;
    password.layoutMarginsRelativeArrangement = YES; password.layoutMargins = UIEdgeInsetsMake(4,14,4,14); password.backgroundColor = DirectConnectionBridge.fieldColor;
    [usernameInput setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [passwordInput setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    UIView *separatorRow = [UIView new], *separator = [UIView new]; separator.backgroundColor = UIColor.separatorColor;
    separator.translatesAutoresizingMaskIntoConstraints = NO; [separatorRow addSubview:separator];
    [NSLayoutConstraint activateConstraints:@[[separatorRow.heightAnchor constraintEqualToConstant:1.0 / MAX(1, self.traitCollection.displayScale)],
        [separator.leadingAnchor constraintEqualToAnchor:separatorRow.leadingAnchor constant:14], [separator.trailingAnchor constraintEqualToAnchor:separatorRow.trailingAnchor],
        [separator.topAnchor constraintEqualToAnchor:separatorRow.topAnchor], [separator.bottomAnchor constraintEqualToAnchor:separatorRow.bottomAnchor]]];
    self.credentialColumns = [[UIStackView alloc] initWithArrangedSubviews:@[account, separatorRow, password]];
    self.credentialColumns.axis = UILayoutConstraintAxisVertical; self.credentialColumns.spacing = 0;
    self.credentialColumns.backgroundColor = DirectConnectionBridge.fieldColor; self.credentialColumns.layer.cornerRadius = 12; self.credentialColumns.clipsToBounds = YES;
    UIButton *cancel = [self button:@"Cancel" action:@selector(showMacs)]; cancel.accessibilityIdentifier = @"mac-login-cancel";
    self.loginCancel = cancel; cancel.backgroundColor = UIColor.clearColor; cancel.tintColor = UIColor.systemBlueColor;
    UIButtonConfiguration *cancelStyle = UIButtonConfiguration.plainButtonConfiguration;
    cancelStyle.title = @"Cancel"; cancelStyle.baseForegroundColor = UIColor.systemBlueColor;
    cancelStyle.background.cornerRadius = 16;
    cancelStyle.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *attributes) {
        NSMutableDictionary *result = [attributes mutableCopy];
        result[NSFontAttributeName] = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline]; return result;
    };
    cancel.configuration = cancelStyle;
    [cancel.heightAnchor constraintGreaterThanOrEqualToConstant:48].active = YES;
    self.connect.backgroundColor = UIColor.systemBlueColor; [self.connect setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.connect.layer.cornerRadius = 16; self.connect.accessibilityIdentifier = @"mac-login-connect";
    UIStackView *actions = [[UIStackView alloc] initWithArrangedSubviews:@[self.connect, cancel]];
    self.loginActions = actions;
    actions.axis = UILayoutConstraintAxisVertical; actions.spacing = 0;
    self.loginFields = [[UIStackView alloc] initWithArrangedSubviews:@[self.credentialColumns, saveRow]];
    self.loginFields.axis = UILayoutConstraintAxisVertical; self.loginFields.spacing = 14;
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"desktopcomputer"]];
    icon.contentMode = UIViewContentModeScaleAspectFit; icon.tintColor = UIColor.systemBlueColor;
    self.loginIcon = icon;
    UIView *tile = [UIView new]; tile.backgroundColor = [UIColor.systemBlueColor colorWithAlphaComponent:.10]; tile.layer.cornerRadius = 16;
    icon.translatesAutoresizingMaskIntoConstraints = NO; [tile addSubview:icon];
    [NSLayoutConstraint activateConstraints:@[[icon.centerXAnchor constraintEqualToAnchor:tile.centerXAnchor], [icon.centerYAnchor constraintEqualToAnchor:tile.centerYAnchor], [icon.widthAnchor constraintEqualToConstant:28], [icon.heightAnchor constraintEqualToConstant:28]]];
    self.loginIconHeight = [tile.heightAnchor constraintEqualToConstant:52]; self.loginIconHeight.active = YES;
    self.loginIconWidth = [tile.widthAnchor constraintEqualToConstant:52]; self.loginIconWidth.active = YES;
    UILabel *title = [UILabel new]; title.text = self.macName ?: @"Mac"; title.numberOfLines = 2;
    title.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleTitle3] scaledFontForFont:[UIFont systemFontOfSize:20 weight:UIFontWeightSemibold]]; title.textAlignment = NSTextAlignmentLeft;
    UILabel *subtitle = [UILabel new]; subtitle.text = @"Screen Sharing"; subtitle.textColor = UIColor.secondaryLabelColor; subtitle.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    subtitle.numberOfLines = 0; subtitle.accessibilityHint = @"View and control this Mac"; self.loginSubtitle = subtitle;
    UIStackView *identityText = [[UIStackView alloc] initWithArrangedSubviews:@[title, subtitle]]; identityText.axis = UILayoutConstraintAxisVertical; identityText.spacing = 4;
    self.loginClose = [self button:@"" action:@selector(showMacs)]; [self.loginClose setImage:[UIImage systemImageNamed:@"xmark"] forState:UIControlStateNormal];
    [self.loginClose setPreferredSymbolConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightMedium] forImageInState:UIControlStateNormal];
    self.loginClose.accessibilityLabel = @"Cancel connection"; self.loginClose.accessibilityIdentifier = @"mac-login-close"; self.loginClose.tintColor = UIColor.secondaryLabelColor;
    self.loginClose.layer.cornerRadius = 22; [self.loginClose.widthAnchor constraintEqualToConstant:44].active = YES;
    self.loginIdentity = [[UIStackView alloc] initWithArrangedSubviews:@[tile, identityText]]; self.loginIdentity.axis = UILayoutConstraintAxisHorizontal; self.loginIdentity.spacing = 12; self.loginIdentity.alignment = UIStackViewAlignmentCenter;
    self.loginPurpose = [UILabel new]; self.loginPurpose.text = @"Use your Mac account to connect.";
    self.loginPurpose.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote]; self.loginPurpose.textColor = UIColor.secondaryLabelColor; self.loginPurpose.numberOfLines = 0;
    self.loginIntro = [[UIStackView alloc] initWithArrangedSubviews:@[self.loginIdentity, self.loginPurpose]];
    self.loginIntro.axis = UILayoutConstraintAxisVertical; self.loginIntro.spacing = 16;
    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.progressLabel = [UILabel new]; self.progressLabel.numberOfLines = 0;
    self.progressLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline]; self.progressLabel.textAlignment = NSTextAlignmentCenter;
    self.attemptAddressLabel = [UILabel new];
    self.attemptAddressLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    self.attemptAddressLabel.adjustsFontForContentSizeCategory = YES;
    self.attemptAddressLabel.numberOfLines = 0;
    self.attemptAddressLabel.textAlignment = NSTextAlignmentCenter;
    self.attemptAddressLabel.textColor = UIColor.secondaryLabelColor;
    self.attemptAddressLabel.accessibilityIdentifier = @"connection-progress-address";
    self.attemptAddressLabel.hidden = YES;
    self.progressRow = [[UIStackView alloc] initWithArrangedSubviews:@[self.spinner, self.progressLabel, self.attemptAddressLabel]];
    self.progressRow.axis = UILayoutConstraintAxisVertical; self.progressRow.alignment = UIStackViewAlignmentCenter; self.progressRow.spacing = 16;
    self.progressRow.layoutMarginsRelativeArrangement = YES; self.progressRow.layoutMargins = UIEdgeInsetsMake(24,0,24,0);
    // Inserting a notice after a hidden progress row can leave both the
    // notice and the heading pinned to the top of the credential fields.
    self.loginNotice = [UIStackView new];
    self.loginNotice.axis = UILayoutConstraintAxisVertical;
    self.loginNotice.hidden = YES;
    self.login = [[UIStackView alloc] initWithArrangedSubviews:@[self.loginIntro, self.loginNotice, self.progressRow, self.loginFields, actions]];
    self.login.axis = UILayoutConstraintAxisVertical; self.login.spacing = 18;
    self.login.layoutMargins = UIEdgeInsetsMake(22, 22, 22, 22); self.login.layoutMarginsRelativeArrangement = YES;
    if (!self.connectionPanelHost) [DirectConnectionBridge styleCard:self.login];
    [self registerForTraitChanges:@[UITraitUserInterfaceStyle.class, UITraitUserInterfaceLevel.class, UITraitAccessibilityContrast.class]
                     withHandler:^(id<UITraitEnvironment> environment, UITraitCollection *previous) { if (!weak.connectionPanelHost) [DirectConnectionBridge styleCard:weak.login]; }];
    self.login.translatesAutoresizingMaskIntoConstraints = NO;
    self.loginScroll = [UIScrollView new]; self.loginScroll.translatesAutoresizingMaskIntoConstraints = NO;
    self.loginScroll.backgroundColor = UIColor.clearColor; self.loginScroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive; self.loginScroll.accessibilityIdentifier = @"mac-login-scroll";
    [self.loginScroll addSubview:self.login]; [self.view addSubview:self.loginScroll];
    self.loginBackdrop = [DirectConnectionBridge backgroundWithNames:self.connectionMacNames ?: @[self.macName ?: @"Mac"]];
    [self addChildViewController:self.loginBackdrop]; self.loginBackdrop.view.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view insertSubview:self.loginBackdrop.view belowSubview:self.loginScroll];
    [NSLayoutConstraint activateConstraints:@[[self.loginBackdrop.view.topAnchor constraintEqualToAnchor:self.view.topAnchor], [self.loginBackdrop.view.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor], [self.loginBackdrop.view.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [self.loginBackdrop.view.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]]];
    [self.loginBackdrop didMoveToParentViewController:self];
    [self.username addTarget:self action:@selector(loginEdited) forControlEvents:UIControlEventEditingChanged];
    [self.password addTarget:self action:@selector(loginEdited) forControlEvents:UIControlEventEditingChanged];
    self.remoteControls = [[RemoteMacControls alloc] initWithViewer:self];
    [self refreshControlsMenu];
    self.keyboardButton = self.remoteControls.keyboardButton;
    UIView *toolbar = self.remoteControls.bar; self.toolbar = toolbar;
    toolbar.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:toolbar];
    self.loginTop = [self.loginScroll.topAnchor constraintEqualToAnchor:self.view.topAnchor];
    self.loginBottom = [self.loginScroll.bottomAnchor constraintEqualToAnchor:self.view.topAnchor];
    self.loginMaxWidth = [self.login.widthAnchor constraintLessThanOrEqualToConstant:440];
    self.loginContentTop = [self.login.topAnchor constraintEqualToAnchor:self.loginScroll.contentLayoutGuide.topAnchor constant:12];
    self.toolbarBottom = [toolbar.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-DesktopToolbarBottomMargin];
    [self.view addSubview:self.desktopVisibilityBadge]; [self.view addSubview:self.desktopRotationButton];
    [self.view addSubview:self.dismissRotationButton];
    [self.view addSubview:self.statusBackdrop]; [self.view addSubview:self.controls];
    self.canvasToolbarBottom = [self.canvas.bottomAnchor constraintEqualToAnchor:toolbar.topAnchor constant:-DesktopCanvasMargin];
    self.canvasFullscreenBottom = [self.canvas.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor];
    self.tabletopCanvasBottom = [self.canvas.bottomAnchor constraintEqualToAnchor:self.view.topAnchor];
    self.canvasTop = [self.canvas.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:8];
    self.canvasLeading = [self.canvas.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor];
    self.canvasTrailing = [self.canvas.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor];
    self.toolbarLeading = [toolbar.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:6];
    self.toolbarTrailing = [toolbar.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-6];
    self.loginLeading = [self.loginScroll.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor];
    self.loginTrailing = [self.loginScroll.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor];
    self.statusCenter = [self.statusBackdrop.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [self.statusBackdrop.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:8],
        self.statusCenter,
        [self.statusBackdrop.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:16],
        [self.statusBackdrop.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-16],
        self.toolbarLeading, self.toolbarTrailing, self.toolbarBottom,
        self.canvasTop,
        self.canvasToolbarBottom,
        self.canvasLeading, self.canvasTrailing,
        [self.cursorOverlay.leadingAnchor constraintEqualToAnchor:self.canvas.leadingAnchor],
        [self.cursorOverlay.trailingAnchor constraintEqualToAnchor:self.canvas.trailingAnchor],
        [self.cursorOverlay.topAnchor constraintEqualToAnchor:self.canvas.topAnchor],
        [self.cursorOverlay.bottomAnchor constraintEqualToAnchor:self.canvas.bottomAnchor],
        [self.controls.topAnchor constraintEqualToAnchor:self.view.topAnchor], [self.controls.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.controls.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [self.controls.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        self.loginTop, self.loginBottom,
        self.loginLeading, self.loginTrailing,
        self.loginContentTop,
        [self.login.bottomAnchor constraintEqualToAnchor:self.loginScroll.contentLayoutGuide.bottomAnchor constant:self.connectionPanelHost ? -4 : -12],
        // scrollRectToVisible intersects the target with the content bounds.
        // Centering the form alone leaves the content guide at zero width.
        [self.loginScroll.contentLayoutGuide.widthAnchor constraintEqualToAnchor:self.loginScroll.frameLayoutGuide.widthAnchor],
        [self.login.centerXAnchor constraintEqualToAnchor:self.loginScroll.centerXAnchor],
        self.loginMaxWidth,
        [self.login.widthAnchor constraintLessThanOrEqualToAnchor:self.loginScroll.frameLayoutGuide.widthAnchor constant:-32]
    ]];
    NSLayoutConstraint *cardWidth = [self.login.widthAnchor constraintEqualToAnchor:self.loginScroll.frameLayoutGuide.widthAnchor constant:-32]; cardWidth.priority = 750; cardWidth.active = YES;
    if (self.connectionPanelHost) {
        self.loginPanelOwner = [NSObject new]; self.loginPanelContent = [UIViewController new];
        self.loginPanelContent.view.backgroundColor = UIColor.clearColor;
        NSMutableArray *outer = [NSMutableArray array];
        for (NSLayoutConstraint *constraint in self.view.constraints) {
            if (constraint.firstItem == self.loginScroll || constraint.secondItem == self.loginScroll) [outer addObject:constraint];
        }
        [NSLayoutConstraint deactivateConstraints:outer];
        [self.loginScroll removeFromSuperview]; [self.loginPanelContent.view addSubview:self.loginScroll];
        [self.login removeArrangedSubview:actions]; [actions removeFromSuperview];
        actions.translatesAutoresizingMaskIntoConstraints = NO;
        actions.layoutMarginsRelativeArrangement = YES; actions.layoutMargins = UIEdgeInsetsMake(8,8,8,8);
        [self.loginPanelContent.view addSubview:actions];
        [NSLayoutConstraint activateConstraints:@[
            [self.loginScroll.leadingAnchor constraintEqualToAnchor:self.loginPanelContent.view.leadingAnchor],
            [self.loginScroll.trailingAnchor constraintEqualToAnchor:self.loginPanelContent.view.trailingAnchor],
            [self.loginScroll.topAnchor constraintEqualToAnchor:self.loginPanelContent.view.safeAreaLayoutGuide.topAnchor],
            [self.loginScroll.bottomAnchor constraintEqualToAnchor:actions.topAnchor],
            [actions.bottomAnchor constraintEqualToAnchor:self.loginPanelContent.view.keyboardLayoutGuide.topAnchor],
            [actions.centerXAnchor constraintEqualToAnchor:self.loginPanelContent.view.centerXAnchor],
            [actions.widthAnchor constraintEqualToAnchor:self.login.widthAnchor]
        ]];
        self.login.backgroundColor = UIColor.clearColor; self.login.layer.borderWidth = 0; self.login.layer.shadowOpacity = 0;
        self.loginBackdrop.view.hidden = YES;
        self.saveLoginRow.hidden = self.preventsLoginRetention;
    }
    self.loginDetailsModel = [DesktopLoginDetails new];
    UIViewController *details = [self.loginDetailsModel controllerWithCopy:^BOOL{
        return [weak copyFailureSummary];
    } layoutChanged:^{ [weak loginDetailsLayoutChanged]; }];
    UIViewController *owner = self.loginPanelContent ?: self;
    [owner addChildViewController:details];
    self.loginDetails = details.view;
    self.loginDetails.hidden = YES;
    [self.login addArrangedSubview:self.loginDetails];
    [details didMoveToParentViewController:owner];
    self.input = [[CompanionRemoteTextInput alloc] initWithFrame:CGRectMake(0, 0, 1, 1)];
    self.input.alpha = 0.02; self.input.delegate = self;
    self.input.accessibilityLabel = @"Remote keyboard input";
    self.input.autocorrectionType = UITextAutocorrectionTypeNo;
    self.input.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.input.smartQuotesType = UITextSmartQuotesTypeNo; self.input.smartDashesType = UITextSmartDashesTypeNo;
    self.input.remoteDelete = ^{ [weak.remoteControls deleteBackward]; };
    [self.view addSubview:self.input];
    [self prepareTabletopPad];
    [self prepareTrackpadFeedback];
    CompanionVNCObserveDivision(self.view);
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(keyboardFrame:) name:UIKeyboardWillChangeFrameNotification object:nil];
    self.displayViews = self.displayLayout[@"views"] ?: @[];
    self.displayAspect = [self.displayLayout[@"aspectRatio"] doubleValue];
    self.credentialState = [[DirectDesktopLoginState alloc] initWithMacID:self.preferenceID username:self.savedUsername ?: @"" password:self.savedPassword ?: @""];
    [self renderCredentialForm];
    [self.remember addTarget:self action:@selector(loginEdited) forControlEvents:UIControlEventValueChanged];
    self.savedPassword = nil;
    [self refreshAccessEditing];
    [self prepareTrackpadTip];
    for (UILabel *label in @[title, subtitle, rememberLabel, self.progressLabel]) {
        label.adjustsFontForContentSizeCategory = YES; label.numberOfLines = 0;
        if (!label.font || label.font.pointSize == 17) label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    }
    [self applyPresentation];
    [self setTrackpadModeEnabled:self.preferredTrackpad || self.inputOnly]; [self updateConnectionChrome];
    if (self.password.text.length && !self.preventsAutomaticConnection) {
        dispatch_async(dispatch_get_main_queue(), ^{ [weak startAutomatically]; });
    }
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self revealPendingVideoIfReady];
    if (self.waitingForAutomaticConnectionScene) [self startAutomatically];
}
- (NSInteger)desktopPresetForNewConnection {
    return self.restoredDesktopSizePreset > 0 && self.requestedVirtualDesktopSizePreset > 0
        ? self.requestedVirtualDesktopSizePreset : self.restoredDesktopSizePreset;
}
- (void)startAutomatically {
    if (self.exited || self.starting || self.session.running || self.preventsAutomaticConnection) return;
    // A preloaded viewer has not yet joined a window scene. Its chosen screen
    // is known when it appears, including when presented on an external display.
    if (!self.inputOnly && CompanionVNCDesktopUsesDeviceSize((int)[self desktopPresetForNewConnection])
        && !self.view.window.windowScene.screen) {
        self.waitingForAutomaticConnectionScene = YES;
        return;
    }
    [self start];
}
- (BOOL)resumingDesktop {
    // Explicit display changes also use Replacing. Only a background return
    // can replace the desktop without a handoff or reopen it on fresh SSH.
    return !self.inputOnly && (self.checkingResume ||
        (self.recoveryPhase == CompanionVNCRecoveryPhaseReplacing &&
         (!self.displayHandoff.active || self.displayHandoff.automaticReturn || self.displayHandoff.resumingStandard)));
}
- (NSString *)connectionProgressMessage {
    if (self.resumingDesktop) return @"Resuming desktop…";
    if (self.displayHandoff.active && self.displayHandoff.fallbackFromPreset) return @"Connecting with a supported desktop size…";
    if (self.displayHandoff.active && self.displayHandoff.fullRestart) return @"Switching display mode…";
    return self.inputOnly ? @"Connecting to Trackpad & Keyboard…" : @"Connecting to Screen Sharing…";
}
+ (NSTimeInterval)virtualDisplayReleaseDelay { return 16; }
- (NSTimeInterval)mirrorRetirementDelay {
    if (!self.displayHandoff.requiresCleanup) return 0;
    // A physical monitor switch only needs the Mirror viewer release window.
    // Virtual displays still need the full no-viewer cleanup interval.
    return self.displayHandoff.monitorTarget ? 1 : CompanionVNCViewer.virtualDisplayReleaseDelay;
}
- (BOOL)beginPendingDisplayCleanupIfNeeded:(BOOL)needsPhysicalLayout {
    if (!self.starting || self.inputOnly || !self.displayHandoff.active
        || self.displayHandoff.phase != CompanionVNCDisplayHandoffPhaseConnecting
        || (self.displayHandoff.targetPreset != 0 && !needsPhysicalLayout)) return NO;
    self.displayHandoff.phase = CompanionVNCDisplayHandoffPhaseWaitingForCleanup;
    [self.connectionProgress beginWaitingForDisplays:YES];
    return YES;
}
- (BOOL)connectionForegroundAvailable { return self.foreground && !self.inputInactive && !self.exited; }
- (void)showMirrorCleanupRemaining:(NSUInteger)seconds {
    if (!self.displayHandoff.requiresCleanup || !self.starting || !self.connectionForegroundAvailable) return;
    self.displayHandoff.cleanupRemaining = seconds; self.statusGeneration++;
    NSString *message = @"Switching display mode…";
    self.progressLabel.text = message; self.status.text = message; self.status.hidden = NO;
    [self updateConnectionChrome]; [self reportDiagnostics:self.latestCounters];
}
- (void)finishMirrorCleanup {
    if (!self.displayHandoff.requiresCleanup) return;
    self.displayHandoff.phase = CompanionVNCDisplayHandoffPhaseConnecting;
    self.displayHandoff.cleanupRemaining = 0;
    [self.connectionProgress finishedRestoringDisplays];
    [self showConnectionProgress:@"Switching display mode…"];
}
- (void)prepareConnection {
    [self closeConnectionSheet];
    [self prepareConnectionWithSession:[CompanionVNCSession new]];
}
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
- (BOOL)reopeningPausedDesktop { return self.displayHandoff.automaticReturn; }
- (UIView *)playbackHost { return self.canvas; }

- (void)setInlineReturnPending:(BOOL)pending forSession:(id<CompanionDesktopVideoSession>)session {
    if (self.session != session || self.exited || pending == self.inlineReturnPending) return;
    self.inlineReturnPending = pending;
    [self.textComposer waitForPicture:pending];
    if (pending) {
        [self retirePointerForControlSequence];
        self.restoreInlineKeyboard = self.input.isFirstResponder;
        if (self.restoreInlineKeyboard) [self.input resignFirstResponder];
    } else {
        BOOL restore = self.restoreInlineKeyboard;
        self.restoreInlineKeyboard = NO;
        if (self.textSendInterrupted) [self showTextSendWarning];
        else if (restore && self.connectionForegroundAvailable && !self.presentedViewController)
            [self.input becomeFirstResponder];
    }
    [self updateRemoteKeyAvailability];
}

- (BOOL)restartingProtectedVirtualDisplay {
    return self.displayHandoff.active && self.displayHandoff.protectedSwitch &&
        self.displayHandoff.previousPreset > 0 && self.displayHandoff.targetPreset > 0;
}
- (BOOL)switchingProtectedDisplayMode {
    CompanionVNCDisplayConfirmation *change = self.approvedVideoChange;
    return change && change.owner == self.session && !change.monitorTarget &&
        change.kind != CompanionVNCDisplayConfirmationInputOnly &&
        self.displayHandoff.fullRestart && self.displayHandoff.protectedSwitch &&
        self.displayHandoff.targetPreset == change.targetPreset &&
        (self.displayHandoff.previousPreset > 0) != (change.targetPreset > 0);
}
- (BOOL)validateVideoStartup {
    if (!self.videoStartupCheck || self.videoStartupCheck()) return YES;
    self.videoStartupCheck = nil;
    [self retireDisplayModeOwner];
    [self showConnectionFailureStage:113];
    return NO;
}
- (BOOL)canReplacePendingSession:(id<CompanionDesktopSession>)session preset:(NSInteger)preset {
    return self.connectionForegroundAvailable && !self.inputOnly && self.starting && self.session == session
        && self.displayHandoff.active && self.displayHandoff.targetPreset == preset && preset >= 0
        && !self.displayHandoff.resizeRequested && !self.displayHandoff.fallbackFromPreset
        && !self.replacingPendingSession && !self.currentFrameReady;
}
- (BOOL)replacePendingSession:(id<CompanionDesktopSession>)session
                  withSession:(id<CompanionDesktopSession>)next preset:(NSInteger)preset {
    if (![self canReplacePendingSession:session preset:preset]) return NO;
    // A protected launch must not complete on a legacy physical framebuffer
    // without the requested virtual layout, even after switching to Standard.
    if (self.protectedVideo && preset > 0) self.displayHandoff.requiresVerifiedVirtualLayout = YES;
    next.deviceLandscapeViewportPixels = session.deviceLandscapeViewportPixels;
    next.devicePortraitViewportPixels = session.devicePortraitViewportPixels;
    // A deliberate change gets the new desktop's viewport. A prior
    // physical monitor must not keep a virtual image waiting for its ID.
    self.restoreViewportPending = self.awaitingReplacementLayout = NO;
    self.resumeDisplayID = nil;
    self.pendingRestorationFrame = nil;
    self.replacingPendingSession = YES;
    [self prepareConnectionWithSession:next];
    self.replacingPendingSession = NO;
    return self.session == next && self.connectionForegroundAvailable && self.starting;
}
#endif
- (void)prepareConnectionWithSession:(id<CompanionDesktopSession>)session {
    if (!self.resumingDesktop) [self discardReturnBackdrop];
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    CompanionVNCDisplayConfirmation *approved = self.approvedVideoChange;
    self.closingVideo = self.approvedVideoChange = nil;
#endif
    [self retireSessionMenu];
    if (self.displayConfirmation.kind == CompanionVNCDisplayConfirmationResize) [self cancelDisplayModeConfirmation];
    [self hideDesktopRotationShortcut];
    [self hideDesktopVisibilityBadge];
    self.lastVisibilityDesktopCrop = CGRectNull;
    self.lastVisibilityViewportSize = CGSizeZero;
    self.lastVisibilityMonitorRectsByID = nil;
    self.lastDesktopWorkspace = (DesktopWorkspace){0};
    BOOL newAttempt = YES;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    newAttempt = !self.replacingPendingSession;
    self.videoStartupCheck = nil;
    self.interruptedVideoStage = 0;
    self.waitingForInterruptedReturn = NO;
#endif
    if (newAttempt) [self.displayHandoff prepareReplacement];
    self.backgroundRetiredDisplaySource = nil;
    self.desktopSizeRestored = self.displayHandoff.active || self.inputOnly; self.pendingDesktopSizePreset = 0; self.pendingStreamDisplayID = nil;
    self.lateDesktopSizePreset = 0;
    self.displaySelectionRejections = self.displaySelectionRejectMask = 0;
    // The coordinator may have reloaded a saved Standard ID. The explicit
    // monitor intent always wins, including on a fallback or resume.
    self.initialDisplayApplied = self.displayHandoff.monitorTarget != nil
        || (self.displayHandoff.resumingStandard && self.displayHandoff.targetPreset > 0);
    if (self.initialDisplayApplied) self.restoredDisplayID = nil;
    self.restoringStreamViewport = NO;
    self.deferredTextReviewFailure = self.deferredDisplayFailure = nil;
    self.deferredDeviceResizePreset = 0;
    self.diagnosticGeneration++; self.diagnosticScheduled = NO; self.diagnosticFlags = nil;
    [self retireTextDraft];
    [self invalidateTextReview:NO]; self.textReviewViewportPending=NO;
    [self detachVideoOwner];
    self.session = session;
    self.session.inputOnly = self.inputOnly;
    if (newAttempt && self.view.window && !self.inputOnly) {
        [self.view layoutIfNeeded];
        self.session.deviceLandscapeViewportPixels = [self deviceDesktopViewportPixelsForPreset:CompanionVNCDesktopMatchDevice];
        self.session.devicePortraitViewportPixels = [self deviceDesktopViewportPixelsForPreset:CompanionVNCDesktopPortrait];
    }
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    // The initial owner passes these raw pixels to both engines. Standard
    // must resolve its own layout, without High Performance alignment.
    if (newAttempt && self.displayHandoff.automaticReturn && !CGSizeEqualToSize(self.displayHandoff.returnViewport, CGSizeZero)) {
        [self captureDesktopViewportPixels:self.displayHandoff.returnViewport forPreset:self.displayHandoff.targetPreset];
    } else if (newAttempt && approved && !CGSizeEqualToSize(approved.confirmedViewport, CGSizeZero)) {
        [self captureDesktopViewportPixels:approved.confirmedViewport forPreset:approved.targetPreset];
    }
#endif
    CompanionVNCDisplayHandoff *handoff = self.displayHandoff;
    CompanionVNCDesktopSize requestedSize;
    if (handoff.active && CompanionVNCDesktopUsesDeviceSize((int)handoff.targetPreset)
        && CGSizeEqualToSize(handoff.fallbackPixels, CGSizeZero)
        && ![self resolveDesktopSizePreset:handoff.targetPreset size:&requestedSize]) {
        [self discardRequestedDesktopSize:handoff.targetPreset];
        handoff.fallbackFromPreset = handoff.targetPreset;
        CGSize pixels;
        handoff.targetPreset = [self desktopSizeFallbackForPreset:handoff.fallbackFromPreset pixels:&pixels];
        handoff.fallbackPixels = pixels;
    }
    if (self.inputOnly) [self discardInputOnlyPresentation];
    self.session.displayHandoffInputBlocked = self.displayHandoff.active;
    self.session.prioritizeVirtualDisplayHandoff = self.displayHandoff.active && self.displayHandoff.targetPreset > 0;
    if (self.session.prioritizeVirtualDisplayHandoff && (handoff.recoveryAttempts > 0 || handoff.fallbackFromPreset)) {
        self.session.replacementVirtualDisplayPreset = handoff.targetPreset;
        self.session.replacementVirtualDisplayPixels = handoff.fallbackPixels;
    }
    [self clearCursor];
    self.latestCounters = @{};
    __weak CompanionVNCViewer *weak = self;
    __weak id<CompanionDesktopSession> owner = self.session;
    if ([session conformsToProtocol:@protocol(CompanionDesktopVideoSession)]) {
        session.frameHandler = nil;
        // A layer owner never consumes an image retained by a different session.
        self.image.image = nil;
        self.lastFramebuffer = nil;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
        id<CompanionDesktopVideoSession> video = (id)session;
        NSObject *binding = [NSObject new];
        self.videoBinding = binding;
        video.videoSurfaceHandler = ^(id<CompanionDesktopVideoSurface> surface) {
            if (owner && weak.session == owner && weak.videoBinding == binding && owner.stateHandler)
                [weak updateVideoSurface:surface];
        };
#endif
    } else {
        self.session.frameHandler = ^(UIImage *image) { if (owner && weak.session == owner) [weak frame:image]; };
    }
    self.session.cursorHandler = ^(UIImage *image, CGPoint hotspot, CGPoint position, BOOL known) {
        if (owner && weak.session == owner) [weak receivedCursor:image hotspot:hotspot position:position known:known];
    };
    self.session.displayLayoutHandler = ^(NSDictionary *layout) { if (owner && weak.session == owner) weak.displayLayout = layout; };
    if (!self.inputOnly && self.reconnectWhenReady) self.restoreViewportPending = YES;
    self.awaitingReplacementLayout = self.restoreViewportPending && self.hasDesktopContent && self.resumeDisplayID != nil;
    self.pendingRestorationFrame = nil;
    if (!self.awaitingReplacementLayout) self.displayLayout = nil;
    if (self.awaitingReplacementLayout) {
        NSUInteger generation = self.resumeGeneration;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 9000 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (owner && weak.session == owner && weak.resumeGeneration == generation
                && weak.foreground && !weak.exited && weak.restoreViewportPending) {
                [owner stop]; if (weak.disconnectHandler) weak.disconnectHandler();
                [weak showConnectionFailureStage:102];
            }
        });
    }
    // A native session can report Connected again on layout and progress
    // changes. Continue publishing freshness, but make one save decision.
    // A verified replacement publishes readiness without repeating the
    // original user's Keychain or Quick Connect save request.
    __block BOOL deliveredReadiness = handoff.automaticReturn || handoff.resumingStandard;
    self.session.stateHandler = ^(NSString *state, NSDictionary *stats) {
        CompanionVNCViewer *strong = weak; if (!strong || !owner || strong.session != owner) return;
        strong.latestCounters = stats;
        if (strong.exited || strong.displayHandoff.failedPreset || strong.backgroundRetiredDisplaySource == owner) return;
        if (strong.displayHandoff.resizeRequested && !strong.connectionForegroundAvailable
            && [strong.session.diagnosticCounters[@"probeInterrupted"] boolValue]) return;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
        if (!owner.running && strong.closingVideo.owner == owner && [state isEqualToString:@"Disconnected"]) {
            [strong clearResizePreview];
            strong.closingVideo = nil;
        }
        if (![strong validateVideoStartup]) return;
        if (strong.waitingForInterruptedReturn && !owner.running && [state isEqualToString:@"Disconnected"]) {
            // Recovery has joined the wake and close. End the SSH owner
            // exactly once, even if foregrounding beat that completion.
            strong.waitingForInterruptedReturn = NO;
            [strong retireDisplayModeOwner];
            if (strong.foreground) {
                NSInteger stage = strong.interruptedVideoStage;
                strong.interruptedVideoStage = 0;
                [strong showConnectionFailureStage:stage];
            }
            return;
        }
        if (!owner.running && strong.protectedVideo && [stats[@"failureStage"] integerValue] == 142
            && [strong deferDisplayFailureForFiles:142 workingSizePreset:0]) return;
#endif
        if (!strong.session.running) [strong retireSessionMenu];
        [strong.connectionProgress recordNativeState:state];
        if (strong.displayHandoff.active && strong.foreground && !strong.inputInactive) [strong updateDisplayModeRestoration];
        if (strong.session != owner || !owner.stateHandler) return;
        if (strong.displayHandoff.retryScheduled || strong.displayHandoff.failedPreset) { [strong reportDiagnostics:stats]; return; }
        CompanionVNCDisplayHandoff *handoff = strong.displayHandoff;
        NSInteger preset = handoff.active ? handoff.targetPreset : strong.pendingDesktopSizePreset;
        if (preset > 0) {
            NSDictionary *current = owner.diagnosticCounters;
            NSInteger outcome = [current[@"probeOutcome"] integerValue];
            NSInteger stage = [current[@"failureStage"] integerValue];
            BOOL deviceSize = CompanionVNCDesktopUsesDeviceSize((int)preset);
            BOOL interrupted = [current[@"probeInterrupted"] boolValue];
            BOOL verificationFailed = [current[@"probeVerificationFailed"] boolValue];
            if (!handoff.active && verificationFailed && !interrupted
                && (outcome == 3 || outcome == 4 || stage == 102)) {
                if ([strong retryWithWorkingSizeAfterPreset:preset]) return;
                if (deviceSize && [strong deferDisplayFailureForFiles:stage ?: 117 workingSizePreset:preset]) return;
            } else if (deviceSize && (!handoff.active || !handoff.fallbackFromPreset) && !verificationFailed
                && !interrupted && !owner.running && outcome == 3 && [current[@"probeRequestWritten"] boolValue]) {
                // A lost desktop stream does not establish that the Mac rejected the size.
                if ([strong deferDisplayFailureForFiles:stage workingSizePreset:0]) return;
            }
        }
        if (strong.displayHandoff.active) {
            if (!strong.session.running) {
                NSInteger failure = [stats[@"failureStage"] integerValue];
                if (strong.displayHandoff.targetPreset > 0) {
                    NSDictionary *current = strong.session.diagnosticCounters;
                    if (failure == 0 && [stats[@"handshakeStage"] integerValue] >= 5 && ![current[@"probeRequestWritten"] boolValue]) failure = 119;
                    else if (failure == 102 && !CompanionVNCDesktopUsesDeviceSize((int)strong.displayHandoff.targetPreset)) failure = 117;
                }
                [strong finishDisplayModeAttemptWithFailure:failure]; return;
            } else {
                strong.status.text = [strong connectionProgressMessage];
                if (!strong.resumingDesktop) strong.status.hidden = NO;
                [strong updateConnectionChrome];
            }
            [strong reportDiagnostics:stats]; return;
        }
        if (strong.inputOnly && strong.session.established) [strong updateInputOnlyGeometry];
        BOOL running = strong.session.running, connected = [state isEqualToString:@"Connected"] && strong.session.connected
            && (!strong.videoSurface || strong.currentFrameReady)
            && (strong.inputOnly || (strong.hasDesktopContent && !strong.restoreViewportPending)) && !strong.displayHandoff.active;
        if (!running && ![state isEqualToString:@"Disconnected"] && [stats[@"handshakeStage"] integerValue] >= 5) {
            // Session counters contain only bounded numeric aggregates/geometry.
            // Keep one failure across replacement owners, before teardown clears it.
            NSMutableDictionary *failure = [stats mutableCopy];
            [failure addEntriesFromDictionary:strong.session.diagnosticCounters ?: @{}];
            strong.lastConnectionFailure = [failure copy];
        }
        if (!running && strong.textReview) {
            [strong retireTextDraft];
            if (strong.disconnectHandler) strong.disconnectHandler();
            [strong showConnectionFailureStage:[stats[@"failureStage"] integerValue]];
            [strong reportDiagnostics:stats]; return;
        }
        if (!strong.foreground) {
            strong.status.text = @"Paused · Return to resume";
            if (!running) { if (strong.sessionPhaseHandler) strong.sessionPhaseHandler(@"ended"); if (strong.disconnectHandler) strong.disconnectHandler(); }
            [strong reportDiagnostics:stats];
            return;
        }
        BOOL displayNotice = NSProcessInfo.processInfo.systemUptime < strong.displayNoticeUntil;
        if (!displayNotice) strong.status.text = connected ? @"" : [strong connectionProgressMessage];
        if (connected && !displayNotice) strong.status.hidden = YES;
        strong.progressLabel.text = connected ? @"" : [strong connectionProgressMessage];
        if (connected) {
            strong.session.inputOnly = strong.inputOnly;
            if (strong.textSendInterrupted) [strong showTextSendWarning];
            else if (!strong.macSaveFailureVisible) { [strong clearRecovery]; strong.image.alpha = 1; }
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
            if (![strong validateVideoStartup]) return;
            strong.videoStartupCheck = nil;
#endif
            BOOL firstReady = !deliveredReadiness;
            deliveredReadiness = YES;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
            if (strong.recoveryPhase == CompanionVNCRecoveryPhaseReplacing
                && [owner conformsToProtocol:@protocol(CompanionDesktopVideoRecovery)]) firstReady = NO;
#endif
            strong.displayHandoff.automaticReturn = NO;
            [strong completeResumeReadiness];
            [strong updateCursor];
            if (strong.sessionPhaseHandler) strong.sessionPhaseHandler(@"connected");
            if (firstReady && strong.session == owner && strong.connectedHandler) strong.connectedHandler();
            [strong.credentialState authenticated]; [strong renderCredentialForm];
        }
        if (connected || !running) { strong.connect.enabled = YES; strong.starting = NO; }
        // A disconnect during the refresh can still recover automatically.
        // Keep the viewer in place until login or failure UI is needed.
        if (connected) strong.login.hidden = YES;
        else if (!running && !strong.resumingDesktop) strong.login.hidden = NO;
        [strong.connect setTitle:@"Connect" forState:UIControlStateNormal];
        UIApplication.sharedApplication.idleTimerDisabled = running;
        if (!running) {
            [strong detachVideoOwner];
            [strong invalidateTextReview:NO];
            [strong retireTextDraft];
            [strong clearCursor]; [strong resetModifiers];
            if (strong.disconnectHandler) strong.disconnectHandler();
            if (strong.checkingResume) [strong reconnectAfterFailedResume];
            else { [strong finishCredentialSession]; [strong showRecoveryStage:[stats[@"failureStage"] integerValue]]; if (strong.sessionPhaseHandler) strong.sessionPhaseHandler(@"ended"); }
        }
        [strong updateConnectionChrome];
        [strong updateDesktopSizeState];
        [strong reportDiagnostics:stats];
    };
}
- (BOOL)checkingResume { return self.recoveryPhase == CompanionVNCRecoveryPhaseProbing; }
- (BOOL)reconnectWhenReady { return self.recoveryPhase != CompanionVNCRecoveryPhaseIdle; }
- (void)advanceRecoveryTo:(CompanionVNCRecoveryPhase)phase {
    self.recoveryPhase = phase;
    self.resumeGeneration++;
}
- (void)completeResumeReadiness {
    [self discardReturnBackdrop];
    [self advanceRecoveryTo:CompanionVNCRecoveryPhaseIdle];
    self.statusGeneration++;
    if (!self.inputOnly) [self restoreSavedDisplay];
}
- (void)reportDiagnostics:(NSDictionary *)stats {
    if (!self.diagnosticHandler) return;
    NSMutableDictionary *diagnostics = [stats mutableCopy] ?: [NSMutableDictionary new];
    [diagnostics addEntriesFromDictionary:self.session.diagnosticCounters ?: @{}];
    diagnostics[@"cursorPresentation"] = [self cursorDiagnosticFlags];
    diagnostics[@"mirrorHandoff"] = @{@"attempts":@(self.displayHandoff.attempts), @"outcome":@(self.displayHandoff.outcome),
        @"awaitingPhysical":@(self.displayHandoff.active), @"retryScheduled":@(self.displayHandoff.retryScheduled),
        @"fullRestartUsed":@(self.displayHandoff.fullRestart), @"cleanupRequired":@(self.displayHandoff.requiresCleanup),
        @"cleanupRemainingSeconds":@(self.displayHandoff.cleanupRemaining), @"observedVirtual":self.displayHandoff.observedLayouts ?: @[],
        @"targetPreset":@(self.displayHandoff.targetPreset), @"recoveryAttempts":@(self.displayHandoff.recoveryAttempts), @"resizeRequested":@(self.displayHandoff.resizeRequested)};
    if (self.lastConnectionFailure) diagnostics[@"lastConnectionFailure"] = self.lastConnectionFailure;
    diagnostics[@"diagnosticWrites"] = @(++self.diagnosticWrites);
    diagnostics[@"viewer"] = @{@"canvasWidth": @(self.canvas.bounds.size.width), @"canvasHeight": @(self.canvas.bounds.size.height),
        @"imageWidth": @(self.image.bounds.size.width), @"imageHeight": @(self.image.bounds.size.height),
        @"imageFrameX": @(self.image.frame.origin.x), @"imageFrameY": @(self.image.frame.origin.y),
        @"imageFrameWidth": @(self.image.frame.size.width), @"imageFrameHeight": @(self.image.frame.size.height),
        @"zoom": @(self.canvas.zoomScale), @"minimumZoom": @(self.canvas.minimumZoomScale),
        @"offsetX": @(self.canvas.contentOffset.x), @"offsetY": @(self.canvas.contentOffset.y),
        @"canvasHidden": @(self.canvas.hidden), @"imageHidden": @(self.image.hidden), @"hasImage": @(self.hasRenderedDesktop)};
    self.diagnosticHandler(diagnostics);
}
- (void)renderCredentialForm {
    self.username.text = self.credentialState.username;
    self.password.text = self.credentialState.password;
    [DirectConnectionBridge refreshCredentialInputForField:self.username];
    [DirectConnectionBridge refreshCredentialInputForField:self.password];
    self.remember.on = !self.preventsLoginRetention && self.credentialState.remember;
}
- (void)finishCredentialSession {
    [self.credentialState endedWithActive:self.foreground allowed:self.credentialState.accessAllowed];
    [self renderCredentialForm];
}
- (void)start {
    self.waitingForAutomaticConnectionScene = NO;
    [self startResuming:NO];
}
- (void)startResuming:(BOOL)resuming {
    [self startResuming:resuming retryingStoppedVideo:NO];
}
- (void)startResuming:(BOOL)resuming retryingStoppedVideo:(BOOL)retryingStoppedVideo {
    [self startResuming:resuming retryingStoppedVideo:retryingStoppedVideo freshReturn:NO];
}
- (void)startResuming:(BOOL)resuming retryingStoppedVideo:(BOOL)retryingStoppedVideo freshReturn:(BOOL)freshReturn {
    if (!resuming) [self discardReturnBackdrop];
    if (self.deferredDisplayFailure) return;
    NSDictionary *login;
    if (resuming) login = [self.credentialState loginForResume];
    else {
        [self.credentialState editWithUsername:self.username.text ?: @"" password:self.password.text ?: @"" remember:self.remember.on];
        login = [self.credentialState beginLogin];
    }
    if (!login || ![login[@"username"] length] || ![login[@"password"] length]) {
        [self discardReturnBackdrop];
        [self finishCredentialSession]; self.login.hidden = NO; self.starting = NO; [self updateConnectionChrome]; return;
    }
    if (!resuming || freshReturn) {
        self.displayHandoff = [CompanionVNCDisplayHandoff new];
        self.displayHandoff.previousPreset = self.restoredDesktopSizePreset;
        // A replacement restores the confirmed desktop. A pending choice
        // still belongs to the next explicit Virtual Display request.
        self.displayHandoff.targetPreset = freshReturn ? self.restoredDesktopSizePreset : [self desktopPresetForNewConnection];
        if (freshReturn) {
            self.displayHandoff.automaticReturn = YES;
            NSInteger preset = self.displayHandoff.targetPreset;
            if (!preset) {
                self.displayHandoff.monitorTarget = @{@"main": @YES};
                self.resumeDisplayID = nil;
            } else if (CompanionVNCDesktopUsesDeviceSize((int)preset)) {
                self.displayHandoff.returnViewport = [self capturedDesktopViewportPixelsForPreset:preset];
            }
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
            self.displayHandoff.requiresVerifiedVirtualLayout = preset > 0;
#endif
        }
        if (!self.inputOnly) self.displayHandoff.phase = CompanionVNCDisplayHandoffPhaseConnecting;
    }
    [self invalidateTextReview:NO]; self.textReviewViewportPending=NO; self.deferredTextReviewFailure=nil;
    [self retireTextDraft];
    [self clearRecovery];
    if (!self.inputOnly && self.hasDesktopContent) { [self rememberViewport]; self.restoreViewportPending = YES; self.image.alpha = .45; }
    if (self.inputOnly) { self.restoreViewportPending = self.awaitingReplacementLayout = NO; self.pendingRestorationFrame = nil; }
    self.starting = YES; self.exited = NO;
    // The form can be cleared or repopulated before the user asks to copy.
    // Keep only the submitted account name alongside this attempt's route.
    self.attemptUsername = login[@"username"];
    BOOL sameParent = NO;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    sameParent = resuming && !freshReturn && !retryingStoppedVideo && self.protectedVideo && self.approvedVideoChange.owner != self.session;
#endif
    if (!sameParent) [self.connectionProgress beginWaitingForDisplays:self.mirrorRetirementDelay > 0];
    self.connectionProgress.submittedUsername = self.attemptUsername;
    // The foreground transition owns one delayed indicator. Replacing the
    // connection must not restart its timer or hide an already visible pill.
    BOOL returning = self.resumingDesktop;
    if (!returning && (self.hasDesktopContent || sameParent))
        [self scheduleResumeIndicator:self.displayHandoff.active && self.displayHandoff.fullRestart
            ? [self connectionProgressMessage] : @"Reconnecting…"];
    if (self.sessionPhaseHandler) self.sessionPhaseHandler(@"reconnecting");
    [self.view endEditing:YES]; [self.loginScroll endEditing:YES]; self.status.text = [self connectionProgressMessage];
    self.connect.enabled = NO; self.progressLabel.text = returning ? self.status.text : @"Contacting Mac…";
    if (!returning) self.status.hidden = YES;
    [self updateConnectionChrome];
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (sameParent) {
        [(id<CompanionDesktopVideoRecovery>)self.session replaceInViewer:self
            username:login[@"username"] password:login[@"password"]];
        return;
    }
    BOOL fresh = !resuming || freshReturn || (self.displayHandoff.fullRestart && self.displayHandoff.attempts == 0);
    BOOL eligible = fresh && !self.inputOnly && self.displayHandoff.active
        && !self.displayHandoff.fallbackFromPreset && !self.displayHandoff.recoveryAttempts
        && (freshReturn || !self.reconnectWhenReady);
    NSDictionary *monitor = self.displayHandoff.monitorTarget;
    self.freshVideoMirror = eligible && self.displayHandoff.targetPreset == 0 && (!monitor || [monitor[@"main"] boolValue]);
    self.freshVideoPreset = eligible ? self.displayHandoff.targetPreset : 0;
#endif
    // A protected resume above reuses the same SSH parent. A new opener must
    // supply its own peer, even when the requested hostname hasn't changed.
    self.connectionPeerIP = nil;
    if (self.connectHandler) self.connectHandler(login[@"username"], login[@"password"], self.credentialState.remember);
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    self.freshVideoPreset = 0;
    self.freshVideoMirror = NO;
#endif
}
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
- (BOOL)restartPausedDesktop:(id<CompanionDesktopVideoRecovery>)owner retire:(void (^)(void))retire {
    if (self.session != owner || owner.running || !self.connectionForegroundAvailable || self.exited ||
        self.recoveryPhase != CompanionVNCRecoveryPhaseReplacing || self.displayHandoff.active ||
        self.inputOnly || !self.connectHandler || !self.credentialState.accessAllowed ||
        !self.credentialState.loginForResume) return NO;
    // Consume this return before opening another route. Keep the bounded
    // session login and the last confirmed mode, never read the editing fields.
    // Keep Replacing through the SSH dial and any Standard fallback.
    if (CompanionVNCDesktopUsesDeviceSize((int)self.restoredDesktopSizePreset) &&
        CGSizeEqualToSize([self capturedDesktopViewportPixelsForPreset:self.restoredDesktopSizePreset], CGSizeZero)) return NO;
    retire();
    [self startResuming:YES retryingStoppedVideo:NO freshReturn:YES];
    return YES;
}
#endif
- (void)connectionAction {
    if (!self.session.running && !self.starting) {
        if (self.recoveryStage == 112) [self showRecoveryVerification];
        else [self retryConnection];
    }
}
- (void)retryConnection {
    CompanionVNCDisplayHandoff *handoff = self.displayHandoff;
    if (!handoff.failedPreset) { [self start]; return; }
    if (!handoff.replacingStandardMirror || [handoff.observedLayouts containsObject:@YES]) {
        [self restartDisplayModePreset:handoff.targetPreset];
        return;
    }
    // No virtual desktop to retire. Transport failures use the login form.
    // A verification timeout still owns the private, bounded retry login.
    if (![self.credentialState loginForResume]) { [self start]; return; }
    handoff.phase = CompanionVNCDisplayHandoffPhaseConnecting;
    [self startResuming:YES];
}
- (void)updateLoginPanelHeight {
    if (!self.connectionPanelHost) return;
    CGFloat width = MIN(520, MAX(0, self.loginPanelContent.view.bounds.size.width - 32));
    if (width > 0) {
        CGSize fitting = [self.login systemLayoutSizeFittingSize:CGSizeMake(width, UILayoutFittingCompressedSize.height) withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
        CGSize footer = [self.loginActions systemLayoutSizeFittingSize:CGSizeMake(width, UILayoutFittingCompressedSize.height) withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
        [self.connectionPanelHost setContentHeight:ceil(fitting.height + footer.height + 16) owner:self.loginPanelOwner];
    }
}
- (void)loginDetailsLayoutChanged {
    if (self.loginDetails.hidden || self.login.hidden || !self.loginDetails.window) return;
    [self updateLoginPanelHeight];
    if (self.loginDetailsModel.expanded) {
        [self.loginScroll layoutIfNeeded];
        CGRect rect = [self.loginDetails convertRect:self.loginDetails.bounds toView:self.loginScroll];
        rect.size.height += 8;
        rect.size.height = MIN(rect.size.height, self.loginScroll.bounds.size.height);
        [self.loginScroll scrollRectToVisible:rect animated:!UIAccessibilityIsReduceMotionEnabled()];
    }
}
- (nullable NSString *)activeConnectionAddress {
    return self.session.connected ? self.connectionProgress.routeAddress : nil;
}
- (void)loginEdited {
    self.attemptUsername = nil; self.connectionProgress.submittedUsername = nil; self.connectionPeerIP = nil;
    [self.credentialState discardSessionRecovery];
    [self.credentialState editWithUsername:self.username.text ?: @"" password:self.password.text ?: @"" remember:self.remember.on];
    [self clearRecovery]; self.progressLabel.text = @""; [self updateConnectionChrome];
}
- (void)showMacs {
    if (self.requestExitHandler && self.requestExitHandler()) return;
    if (self.session.connected) CompanionVNCPlayInterfaceFeedback(@"end");
    [self stopViewer]; if (self.macsHandler) self.macsHandler();
}
- (void)showAccessSettings { if (self.accessHandler) self.accessHandler(); }
- (void)refreshAccessEditing {
    BOOL allowed = !self.accessEditingAllowed || self.accessEditingAllowed();
    self.username.enabled = allowed; self.password.enabled = allowed; self.remember.enabled = allowed;
}
- (void)reloadAccessUsername:(NSString *)username password:(NSString *)password {
    [self.credentialState replaceWithUsername:username password:password]; [self renderCredentialForm];
    [self loginEdited]; [self refreshAccessEditing];
}
- (void)stopViewer {
    [self discardReturnBackdrop];
    [self closeConnectionSheet];
    self.attemptUsername = nil; self.connectionProgress.submittedUsername = nil; self.connectionPeerIP = nil;
    [self.loginDetailsModel reset:nil];
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    self.closingVideo = self.approvedVideoChange = nil;
    self.videoStartupCheck = nil;
    self.interruptedVideoStage = 0;
#endif
    [self retireSessionMenu];
    [self cancelDisplayModeConfirmation];
    self.displayHandoff = [CompanionVNCDisplayHandoff new];
    self.deferredTextReviewFailure = self.deferredDisplayFailure = nil;
    self.deferredDeviceResizePreset = 0;
    [self.credentialState invalidate]; [self renderCredentialForm];
    self.status.hidden = YES; [self updateStatusPresentation];
    [self invalidateTextReview:NO]; self.textReviewViewportPending=NO;
    [self retireTextDraft];
    [self.controls close]; self.starting = NO; self.exited = YES;
    [self hideDesktopVisibilityBadge];
    [self hideDesktopRotationShortcut];
    [self advanceRecoveryTo:CompanionVNCRecoveryPhaseIdle]; self.statusGeneration++; self.restoreViewportPending = NO; self.awaitingReplacementLayout = NO; self.pendingRestorationFrame = nil; self.resumeDisplayID = nil;
    self.keyboardViewportSaved = NO; self.keyboardLayoutPending = NO;
    if (self.sessionPhaseHandler) self.sessionPhaseHandler(@"ended");
    [self releasePointer]; self.zoomGeneration++; self.smartZoomed = NO; self.smartZoomPending = NO;
    [self updateTrackpadFeedback];
    [self clearCursor];
    [self.view endEditing:YES]; [self.loginScroll endEditing:YES]; [self.session stop]; [self resetModifiers];
    [self detachVideoOwner];
    self.image.image = nil; self.lastFramebuffer = nil; self.activeCrop = CGRectNull;
    UIApplication.sharedApplication.idleTimerDisabled = NO;
}
- (void)clearRecovery {
    self.macSaveFailureVisible = NO;
    self.recoveryStage = 0;
    self.loginIssueDetails = nil;
    [self.loginDetailsModel reset:nil];
    if (!self.recoveryController) return;
    [self.recoveryController willMoveToParentViewController:nil];
    [self.recoveryController.view removeFromSuperview];
    self.loginNotice.hidden = YES;
    [self.recoveryController removeFromParentViewController];
    self.recoveryController = nil; [self.recoveryPanel removeFromSuperview]; self.recoveryPanel = nil;
}
- (void)showRecoveryController:(UIViewController *)controller overFrame:(BOOL)overFrame {
    [self showRecoveryController:controller overFrame:overFrame stage:0 details:nil];
}
- (void)showRecoveryController:(UIViewController *)controller overFrame:(BOOL)overFrame stage:(NSInteger)stage details:(NSString *)details {
    [self discardReturnBackdrop];
    [self clearRecovery]; self.recoveryController = controller;
    self.recoveryStage = stage; self.loginIssueDetails = details;
    if (!overFrame && details.length) [self.loginDetailsModel reset:self.connectionSnapshot];
    UIViewController *parent = !overFrame && self.connectionPanelHost ? self.loginPanelContent : self;
    [parent addChildViewController:controller];
    controller.view.translatesAutoresizingMaskIntoConstraints = NO;
    if (overFrame) {
        self.login.hidden = YES; self.image.alpha = .4;
        UIScrollView *panel = [UIScrollView new]; self.recoveryPanel = panel;
        panel.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        panel.translatesAutoresizingMaskIntoConstraints = NO;
        // The open session menu must receive touches above the recovery card.
        [self.view insertSubview:panel belowSubview:self.controls];
        [panel addSubview:controller.view];
        NSLayoutConstraint *preferredWidth = [panel.widthAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.widthAnchor constant:-32];
        preferredWidth.priority = UILayoutPriorityDefaultHigh;
        // Fit the card when it fits the safe area. Otherwise leave the content
        // at its natural height so the panel can scroll instead of compressing it.
        NSLayoutConstraint *contentHeight = [panel.heightAnchor constraintEqualToAnchor:panel.contentLayoutGuide.heightAnchor];
        contentHeight.priority = UILayoutPriorityDefaultLow;
        [NSLayoutConstraint activateConstraints:@[
            [panel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:16],
            [panel.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-16],
            [panel.centerXAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.centerXAnchor],
            [panel.widthAnchor constraintLessThanOrEqualToConstant:520], preferredWidth,
            [panel.topAnchor constraintGreaterThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:16],
            [panel.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-72],
            contentHeight,
            [controller.view.leadingAnchor constraintEqualToAnchor:panel.contentLayoutGuide.leadingAnchor],
            [controller.view.trailingAnchor constraintEqualToAnchor:panel.contentLayoutGuide.trailingAnchor],
            [controller.view.topAnchor constraintEqualToAnchor:panel.contentLayoutGuide.topAnchor],
            [controller.view.bottomAnchor constraintEqualToAnchor:panel.contentLayoutGuide.bottomAnchor],
            [controller.view.widthAnchor constraintEqualToAnchor:panel.frameLayoutGuide.widthAnchor]]];
    } else {
        self.login.hidden = NO;
        [self.loginNotice addArrangedSubview:controller.view];
        self.loginNotice.hidden = NO;
    }
    [controller didMoveToParentViewController:parent]; self.progressLabel.text = @"";
    self.statusGeneration++; self.status.hidden = YES;
    [self updateConnectionChrome];
}
- (void)editRecoveryLogin { [self finishCredentialSession]; [self clearRecovery]; self.login.hidden = NO; self.starting = NO; [self updateConnectionChrome]; [self.username becomeFirstResponder]; }
- (void)showRecoveryVerification {
    if (self.recoveryStage != 112 || !self.connectionForegroundAvailable) return;
    UIViewController *guide = self.identityVerificationGuide ? self.identityVerificationGuide()
        : [DirectRecoveryBridgeV1 verificationGuideWithMacName:self.macName ?: @"Mac"];
    if (self.connectionPanelHost && !self.login.hidden) [self.connectionPanelHost presentSecondary:guide];
    else if (!self.presentedViewController) [self presentViewController:guide animated:YES completion:nil];
}
- (DesktopStartupWait)startupWaitForStage:(NSInteger)stage {
    if (stage == 110) return self.connectionProgress.sshStartupWait;
    // A lifecycle interruption may also report 102. Only classify a timeout
    // recorded by this Standard owner, never a previous attempt's diagnostics.
    if (stage != 102 || self.hasDesktopContent || ![self.session isKindOfClass:CompanionVNCSession.class])
        return DesktopStartupWaitUnknown;
    NSDictionary *stats = self.session.diagnosticCounters;
    if ([stats[@"failureStage"] integerValue] != stage || [stats[@"presentedFrames"] integerValue] > 0)
        return DesktopStartupWaitUnknown;
    if (![stats[@"layoutCount"] integerValue] && self.session.prioritizeVirtualDisplayHandoff)
        return DesktopStartupWaitLayout;
    if ([stats[@"layoutCount"] integerValue] > 0 &&
        (![stats[@"layoutWidth"] isEqual:stats[@"framebufferWidth"]] ||
         ![stats[@"layoutHeight"] isEqual:stats[@"framebufferHeight"]])) return DesktopStartupWaitSize;
    NSUInteger expected = [stats[@"baselineExpectedPixels"] unsignedIntegerValue];
    NSUInteger received = [stats[@"baselineReceivedPixels"] unsignedIntegerValue];
    if (!expected || received > expected) return DesktopStartupWaitUnknown;
    if (!received) return DesktopStartupWaitFirstPixels;
    return received < expected ? DesktopStartupWaitRemainingPixels : DesktopStartupWaitPresentation;
}
- (void)showRecoveryStage:(NSInteger)stage {
    [self closeConnectionSheet];
    __weak CompanionVNCViewer *weak = self;
    BOOL hadFrame = self.hasDesktopContent;
    NSInteger port = (stage == 10 || stage == 11 || (stage >= 110 && stage <= 115)) ? self.sshPort ?: 22 : self.servicePort ?: 5900;
    DesktopStartupWait wait = [self startupWaitForStage:stage];
    DesktopConnectionSnapshot *snapshot = [self connectionSnapshotForStage:@(stage)];
    UIViewController *card = [DirectRecoveryBridgeV1 desktopWithStage:stage hadFrame:hadFrame port:port startupWait:wait textInterrupted:self.textSendInterrupted snapshot:snapshot copySummary:^BOOL{
        return weak.recoveryStage == stage && [weak copyFailureSummary];
    } retry:^{
        [weak retryConnection];
    } edit:^{ [weak editRecoveryLogin]; } verify:^{ [weak showRecoveryVerification]; }];
    NSString *details = [DirectRecoveryBridgeV1 desktopDetailsWithStage:stage hadFrame:hadFrame port:port startupWait:wait snapshot:snapshot];
    [self showRecoveryController:card overFrame:hadFrame stage:stage details:details];
}
- (void)recordRoute:(NSString *)address outcome:(CompanionVNCRouteResult)outcome elapsedMS:(NSInteger)elapsedMS {
    [self.connectionProgress recordRoute:address outcome:outcome elapsedMS:elapsedMS];
}
- (void)showAttemptingAddress:(NSString *)address {
    [self.connectionProgress recordRouteAddress:address];
    [self updateAttemptAddressLabel];
}
- (void)updateAttemptAddressLabel {
    self.attemptAddressLabel.text = self.starting ? self.connectionProgress.tryingAddressText : nil;
    self.attemptAddressLabel.hidden = !self.attemptAddressLabel.text.length;
}
- (void)showConnectionProgress:(NSString *)message {
    if (!self.starting || self.exited) return;
    [self.connectionProgress recordTransportMessage:message];
    BOOL returning = self.resumingDesktop;
    BOOL displayRestart = self.displayHandoff.active && self.displayHandoff.fullRestart;
    if (returning || displayRestart) message = [self connectionProgressMessage];
    self.progressLabel.text = returning || displayRestart ? message : @"Connecting…";
    if (self.displayHandoff.active && !returning) { self.statusGeneration++; self.status.text = message; self.status.hidden = NO; }
    [self updateConnectionChrome];
}
- (void)showConnectionFailure { [self showConnectionFailureStage:0]; }
- (void)showConnectionFailureStage:(NSInteger)stage {
    [self discardReturnBackdrop];
    if (self.exited) return;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    self.videoStartupCheck = nil;
#endif
    [self detachVideoOwner];
    if (self.displayHandoff.active) {
        NSMutableDictionary *failure = [self.session.diagnosticCounters mutableCopy] ?: [NSMutableDictionary new];
        failure[@"displayModeTargetPreset"] = @(self.displayHandoff.targetPreset); failure[@"displayModeFailureStage"] = @(stage);
        failure[@"displayModeAttempts"] = @(self.displayHandoff.attempts); self.lastConnectionFailure = failure;
        self.session.stateHandler = nil; self.session.frameHandler = nil; self.session.cursorHandler = nil; self.session.displayLayoutHandler = nil;
        self.restoredDesktopSizePreset = self.displayHandoff.previousPreset; self.desktopSizeRestored = YES;
    }
    self.displayHandoff.automaticReturn = NO;
    [self.displayHandoff finishWithOutcome:stage == 116 ? 3 : stage == 117 || stage == 120 ? 5 : 4];
    UIApplication.sharedApplication.idleTimerDisabled = NO;
    BOOL rejectedLoginOrTrust = [@[@2,@7,@8,@111,@112,@113,@115] containsObject:@(stage)];
    BOOL retryableModeFailure = (stage >= 116 && stage <= 121) || (self.displayHandoff.fullRestart && !rejectedLoginOrTrust);
    if (self.displayHandoff.failedPreset && retryableModeFailure) {
        // Keep only the existing bounded session recovery for explicit retry.
        // Visible unremembered fields stay empty; exit/edit still invalidate it.
        [self.credentialState suspendForModeRetry]; [self renderCredentialForm];
    } else [self finishCredentialSession];
    [self retireTextDraft];
    self.starting = NO; [self advanceRecoveryTo:CompanionVNCRecoveryPhaseIdle]; self.statusGeneration++; self.awaitingReplacementLayout = NO; self.pendingRestorationFrame = nil; self.restoreViewportPending = NO;
    if (self.sessionPhaseHandler) self.sessionPhaseHandler(@"ended");
    [self clearCursor]; [self resetModifiers]; self.connect.enabled = YES;
    // A disconnect can cancel the release callback before it presents the
    // review. Only an attached review has a Back action to reveal recovery.
    if (self.textReview && !self.textReview.presentingViewController
        && ![self.navigationController.viewControllers containsObject:self.textReview]) {
        [self invalidateTextReview:NO];
    }
    if (self.textReview) {
        self.deferredTextReviewFailure = @(stage);
        return; // Local image, draft, Copy and Share remain usable.
    }
    self.deferredTextReviewFailure = nil;
    [self showRecoveryStage:stage];
}
- (void)revealDeferredTextReviewFailure {
    if (!self.deferredTextReviewFailure || self.textReview || !self.foreground || self.inputInactive || self.exited) return;
    NSInteger stage = self.deferredTextReviewFailure.integerValue; self.deferredTextReviewFailure = nil;
    [self showRecoveryStage:stage];
}
- (void)showInvalidLogin {
    [self clearRecovery]; self.starting = NO; self.connect.enabled = YES; self.login.hidden = NO;
    [self showRecoveryController:[DirectConnectionBridge validation] overFrame:NO];
}
- (void)showLoginRetentionFailure {
    __weak CompanionVNCViewer *weak = self;
    if (!self.session.connected) { self.starting = NO; self.connect.enabled = YES; }
    [self showRecoveryController:[DirectRecoveryBridgeV1 savedLoginWithConnected:self.session.connected done:^{ [weak clearRecovery]; weak.image.alpha = 1; [weak updateConnectionChrome]; }] overFrame:self.session.connected];
}
- (void)showMacSaveFailure:(BOOL)loginRequested {
    __weak CompanionVNCViewer *weak = self;
    [self showRecoveryController:[DirectRecoveryBridgeV1 macSaveFailedWithLoginRequested:loginRequested done:^{ [weak clearRecovery]; weak.image.alpha = 1; [weak updateConnectionChrome]; }] overFrame:YES];
    self.macSaveFailureVisible = YES;
}
- (void)rememberViewport {
    // The background transition already captured the last presented crop.
    if (self.displayHandoff.active && self.displayHandoff.resumingStandard) return;
    if (self.displayHandoff.active) {
        self.resumeDisplayID = nil; self.resumeCropSize = CGSizeZero; self.resumeZoomRatio = 1; self.resumeCenter = CGPointMake(.5,.5); return;
    }
    self.resumeDisplayID = self.selectedDisplay[@"id"];
    self.resumeCropSize = self.activeCrop.size;
    self.resumeZoomRatio = self.canvas.minimumZoomScale > 0 ? self.canvas.zoomScale / self.canvas.minimumZoomScale : 1;
    self.resumeCenter = CGRectIsEmpty(self.activeCrop) || CGRectIsNull(self.activeCrop) ? CGPointMake(.5, .5) : [self viewportCenter];
}
- (void)discardPendingDisplayPreferences {
    self.pendingDesktopSizePreset = self.lateDesktopSizePreset = 0;
    self.pendingStreamDisplayID = nil; self.restoringStreamViewport = NO;
}
- (void)discardReturnBackdrop {
    [self.returnBackdrop removeFromSuperview];
    self.returnBackdrop = nil;
    self.returnBackdropExpiry = nil;
    self.returnBackdropOwner = nil;
}
- (void)didReceiveMemoryWarning {
    [super didReceiveMemoryWarning];
    [self discardReturnBackdrop];
}
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
- (void)prepareReturnBackdrop {
    if (!self.foreground || !self.inputInactive || self.exited || !self.returnBackdropAllowed || !self.returnBackdropAllowed()
        || !self.session.connected || self.inlineReturnPending || !self.hasRenderedDesktop) return;
    // Convert the visible viewport back into the selected monitor's pixel
    // coordinates. Keep neither the full desktop nor a live surface.
    CGRect viewport = [self.image convertRect:self.canvas.bounds fromView:self.canvas];
    CGRect visible = CGRectIntersection(CGRectIntegral(viewport), self.image.bounds);
    if (CGRectIsEmpty(visible)) return;
    CGRect crop = CGRectOffset(visible, self.activeCrop.origin.x, self.activeCrop.origin.y);
    UIImage *image = [self.videoSurface returnBackdropForCrop:crop];
    if (!image) return;
    UIImageView *backdrop = [[UIImageView alloc] initWithImage:image];
    backdrop.frame = visible;
    backdrop.alpha = .55;
    backdrop.layer.zPosition = 1;
    backdrop.accessibilityElementsHidden = YES;
    self.returnBackdrop = backdrop;
    self.returnBackdropOwner = self.session;
    self.returnBackdropExpiry = [NSDate dateWithTimeIntervalSinceNow:60];
    __weak CompanionVNCViewer *weak = self;
    __weak UIImageView *pending = backdrop;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (pending && weak.returnBackdrop == pending) [weak discardReturnBackdrop];
    });
}
- (void)showReturnBackdrop {
    if (!self.returnBackdrop) return;
    if (self.returnBackdropOwner != self.session || !self.returnBackdropAllowed || !self.returnBackdropAllowed()
        || !self.credentialState.accessAllowed || self.returnBackdropExpiry.timeIntervalSinceNow <= 0) {
        [self discardReturnBackdrop]; return;
    }
    // This overlay never participates in frame readiness, copy or input.
    [self.image addSubview:self.returnBackdrop];
}
#endif
- (void)becameInactive {
    if (!self.foreground || self.exited || self.inputInactive) return;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    [self discardReturnBackdrop];
    // Check before suspension enqueues its own input barrier. A held key or
    // in-flight write needs the main actor to send releases before any blur.
    id<CompanionDesktopVideoSurface> visibleSurface = self.videoSurface;
    if (visibleSurface && (self.protectedVideo.hasPendingInput || ![self canShowDesktopVisibility])) visibleSurface = nil;
#endif
    [self closeConnectionSheet];
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    self.closingVideo.interrupted = YES;
    [self clearResizePreview];
#endif
    if (self.videoSurface) [self hideDesktopVisibilityBadge];
    [self retireTrackpadVolume];
    [self retireSessionMenu];
    [self hideDesktopRotationShortcut];
    self.lastDesktopWorkspace = (DesktopWorkspace){0};
    self.controlsCustomization = NO; self.restoresControlsKeyboard = NO;
    self.inputInactive = YES; [self.displayHandoff retireVerification];
    [self discardPendingDisplayPreferences];
    [self cancelDisplayModeConfirmation];
    [self.controls close]; [self releasePointer]; [self resetModifiers]; [self cancelTrackpadTouches];
    [self invalidateTextReview:YES];
    [self.session suspendInputForInterruption];
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (visibleSurface && self.videoSurface == visibleSurface) [self prepareReturnBackdrop];
#endif
    [self updateCursor]; [self updateTrackpadFeedback]; [self updateRemoteKeyAvailability];
}
- (void)background { [self backgroundWithCompletion:nil]; }
- (void)backgroundWithCompletion:(void (^)(void))completion {
    [self closeConnectionSheet];
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    // Capture intent before cancelling any owned confirmation. A change
    // already draining its old session cannot be resumed or replayed.
    if (self.closingVideo) {
        [self clearResizePreview];
        self.interruptedVideoStage = 123;
        self.closingVideo = nil;
        self.starting = NO;
    }
    if (self.protectedVideo) [self cancelDisplayModeConfirmation];
#endif
    [self retireSessionMenu];
    if (self.displayConfirmation.kind == CompanionVNCDisplayConfirmationResize) [self cancelDisplayModeConfirmation];
    [self retireTextDraft];
    self.controlsCustomization = NO; self.restoresControlsKeyboard = NO;
    if (!self.foreground || self.exited) { if (completion) completion(); return; }
    [self discardPendingDisplayPreferences];
    [self advanceRecoveryTo:self.session.running || self.starting
        ? CompanionVNCRecoveryPhaseBackgroundResumable : CompanionVNCRecoveryPhaseIdle];
    [self.credentialState suspend]; [self renderCredentialForm];
    [self.displayHandoff retireVerification];
    self.foreground = NO; self.inputInactive = YES; self.statusGeneration++; self.image.alpha = 1;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if ([self.session conformsToProtocol:@protocol(CompanionDesktopVideoRecovery)])
        [(id<CompanionDesktopVideoRecovery>)self.session willPauseVideo];
#endif
    [self retireVideoSurface];
    self.pendingRestorationFrame = nil;
    self.status.hidden = YES; [self updateStatusPresentation];
    [self invalidateTextReview:NO]; self.textReviewViewportPending=NO;
    [self updateTrackpadFeedback];
    [self.controls close]; [self rememberViewport]; [self releasePointer]; [self resetModifiers]; [self invalidateCursorPosition];
    self.zoomGeneration++; self.smartZoomPending = NO;
    [self.view endEditing:YES]; [self.loginScroll endEditing:YES]; UIApplication.sharedApplication.idleTimerDisabled = NO;
    self.status.text = @"Paused · Return to resume";
    if (self.reconnectWhenReady && self.sessionPhaseHandler) self.sessionPhaseHandler(@"paused");
    if (self.deferredDisplayFailure) { if (completion) completion(); return; }
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    // The placeholder may still own a key query, or a Standard child may
    // have taken over. Neither can cross an interruption before admission.
    if (self.displayHandoff.automaticReturn) self.interruptedVideoStage = 102;
    else if (self.displayHandoff.active && self.displayHandoff.protectedSwitch) self.interruptedVideoStage = 123;
    if (self.interruptedVideoStage || self.videoStartupCheck || (self.protectedVideo && self.displayHandoff.active)) {
        if (!self.interruptedVideoStage) self.interruptedVideoStage = 102;
        self.videoStartupCheck = nil;
        self.backgroundRetiredDisplaySource = self.session;
        [self retireDisplayModeOwner];
        if (completion) completion();
        return;
    }
    if (self.protectedVideo && self.recoveryPhase == CompanionVNCRecoveryPhaseBackgroundResumable && self.starting) {
        self.interruptedVideoStage = 102;
        self.waitingForInterruptedReturn = self.session.established;
    }
#endif
    if (self.session.established) { [self.session pauseWithCompletion:completion]; [self.session resumeInputAfterReview]; }
    else {
        if (![self retireDisplaySourceForBackgroundPause:self.session]) {
            [self.session stop]; if (self.disconnectHandler) self.disconnectHandler();
        }
        if (completion) completion();
    }
}
- (BOOL)retireDisplaySourceForBackgroundPause:(id<CompanionDesktopSession>)owner {
    CompanionVNCDisplayHandoff *handoff = self.displayHandoff;
    if (!owner || self.session != owner || self.foreground || self.exited || !handoff.active
        || (!handoff.replacingStandardMirror && handoff.targetPreset <= 0) || handoff.resizeRequested) return NO;
    // A deliberate stop during a second pause must not consume the resume
    // login, even if a terminal callback is already on the main queue.
    if (self.backgroundRetiredDisplaySource == owner) return YES;
    self.backgroundRetiredDisplaySource = owner;
    [self retireDisplayModeOwner];
    return YES;
}
- (void)foregrounded {
    if (self.exited) return;
    if (self.foreground) {
        BOOL returning = self.inputInactive;
        if (returning) [self discardReturnBackdrop];
        if (self.inputInactive) { self.inputInactive = NO; [self.session resumeInputAfterInterruption]; [self updateCursor]; [self updateTrackpadFeedback]; }
        [self revealPendingVideoIfReady];
        if (self.deferredDisplayFailure) { [self finishDeferredDisplayFailureAfterFiles]; return; }
        if (self.displayHandoff.active) [self updateDisplayModeRestoration];
        if (returning) [self showDueResumeIndicator];
        // An unchanged desktop has no inline receipt or reconnect callback.
        if (returning && self.textSendInterrupted && !self.inlineReturnPending && self.session.connected
            && !self.displayHandoff.active && !self.checkingResume) [self showTextSendWarning];
        [self updateRemoteKeyAvailability]; [self revealDeferredTextReviewFailure]; return;
    }
    self.foreground = YES; self.inputInactive = NO;
    [self.credentialState resumeWithActive:YES allowed:self.credentialState.accessAllowed]; [self renderCredentialForm];
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (self.waitingForInterruptedReturn) return;
    if (self.interruptedVideoStage) {
        NSInteger stage = self.interruptedVideoStage;
        self.interruptedVideoStage = 0;
        self.backgroundRetiredDisplaySource = nil;
        [self showConnectionFailureStage:stage];
        return;
    }
#endif
    if (self.deferredDisplayFailure) { [self finishDeferredDisplayFailureAfterFiles]; return; }
    if (self.displayHandoff.resizeRequested && [self.session.diagnosticCounters[@"probeInterrupted"] boolValue]) {
        [self updateDisplayModeRestoration]; return;
    }
    if (self.deferredTextReviewFailure) {
        [self advanceRecoveryTo:CompanionVNCRecoveryPhaseIdle];
        [self revealDeferredTextReviewFailure];
        return;
    }
    if (self.recoveryPhase != CompanionVNCRecoveryPhaseBackgroundResumable) { [self updateRemoteKeyAvailability]; return; }
    [self advanceRecoveryTo:CompanionVNCRecoveryPhaseProbing];
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    [self showReturnBackdrop];
#endif
    [self scheduleResumeIndicator:self.inputOnly ? @"Resuming Trackpad & Keyboard…" : [self connectionProgressMessage]];
    self.image.alpha = 1;
    if (self.backgroundRetiredDisplaySource == self.session || !self.session.running) {
        [self reconnectAfterFailedResume]; return;
    }
    [self.session resume];
    id<CompanionDesktopSession> owner = self.session; NSUInteger generation = self.resumeGeneration;
    __weak CompanionVNCViewer *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 9000 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        CompanionVNCViewer *strong = weak;
        if (strong.foreground && !strong.exited && strong.checkingResume && strong.session == owner && strong.resumeGeneration == generation) {
            [owner stop]; if (strong.disconnectHandler) strong.disconnectHandler(); [strong reconnectAfterFailedResume];
        }
    });
}
- (void)reconnectAfterFailedResume {
    if (!self.foreground || self.exited || !self.checkingResume) return;
    [self advanceRecoveryTo:CompanionVNCRecoveryPhaseReplacing];
    // A successful fallback keeps the user's preference, which may still be
    // Mirror. Recover the verified desktop, never the failed device-size draft.
    CompanionVNCDisplayHandoff *previous = self.displayHandoff;
    BOOL fallback = previous.phase == CompanionVNCDisplayHandoffPhaseCompleted
        && previous.fallbackFromPreset && previous.targetPreset > 0
        && previous.targetPreset == self.verifiedVirtualDesktopSizePreset;
    if (!self.inputOnly && !previous.active && (self.restoredDesktopSizePreset == 0 || fallback)
        && ![self.session conformsToProtocol:@protocol(CompanionDesktopVideoSession)]) {
        CompanionVNCDisplayHandoff *replacement = [CompanionVNCDisplayHandoff new];
        replacement.previousPreset = self.restoredDesktopSizePreset;
        replacement.resumingStandard = YES;
        replacement.phase = CompanionVNCDisplayHandoffPhaseConnecting;
        if (fallback) {
            replacement.targetPreset = previous.targetPreset;
            replacement.fallbackFromPreset = previous.fallbackFromPreset;
            replacement.fallbackPixels = self.verifiedVirtualDesktopPixels;
        } else replacement.monitorTarget = previous.monitorTarget;
        self.displayHandoff = replacement;
    }
    // One replacement attempt. The Swift connection owner awaits retirement first.
    self.restoreViewportPending = YES; [self startResuming:YES];
}
- (void)restoreViewport {
    if (!self.restoreViewportPending || self.awaitingReplacementLayout || !self.hasDesktopContent) return;
    self.restoreViewportPending = NO;
    NSDictionary *display = nil;
    for (NSDictionary *candidate in self.displayViews) if ([candidate[@"id"] isEqual:self.resumeDisplayID]) { display = candidate; break; }
    BOOL missing = self.resumeDisplayID && !display;
    if (self.displayHandoff.monitorTarget && (!self.displayHandoff.active || self.displayHandoff.resumingStandard)) {
        [self applyMonitorTarget];
        missing = self.resumeDisplayID && !self.selectedDisplay;
    } else [self selectDisplay:display];
    BOOL selectionValid = !self.resumeDisplayID || [self.selectedDisplay[@"id"] isEqual:self.resumeDisplayID];
    if (display && !self.displayHandoff.monitorTarget && self.restoredDesktopSizePreset == 0 && [self.session.desktopDisplayLayout[@"views"] count]) {
        self.restoredDisplayID = display[@"id"]; self.initialDisplayApplied = NO; self.restoringStreamViewport = YES;
    }
    self.resumeDisplayID = nil;
    if (missing && !self.displayHandoff.monitorTarget) [self showMissingDisplayNotice];
    if (missing || !selectionValid || CGRectIsNull(self.activeCrop) || CGRectIsEmpty(self.activeCrop)
        || !CGSizeEqualToSize(self.activeCrop.size, self.resumeCropSize)) return;
    [self applyViewportRatio:self.resumeZoomRatio center:self.resumeCenter];
}
- (void)applyMonitorTarget {
    NSDictionary *target = self.displayHandoff.monitorTarget;
    NSDictionary *display = [self localMonitorLayoutAvailable]
        ? [CompanionVNCDisplayPicker displayForTarget:target inDisplays:self.displayViews] : nil;
    [self selectDisplay:display];
    if (!self.selectedDisplay && ![target[@"all"] boolValue]) {
        self.displayHandoff.monitorTarget = @{@"all": @YES};
        [self showMissingDisplayNotice];
    }
}
- (void)showMissingDisplayNotice {
    self.displayNoticeUntil = NSProcessInfo.processInfo.systemUptime + 3;
    self.status.text = @"Selected display is unavailable. Showing all displays."; self.status.hidden = NO; [self updateStatusPresentation];
    __weak CompanionVNCViewer *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (NSProcessInfo.processInfo.systemUptime >= weak.displayNoticeUntil && !weak.checkingResume && !weak.starting) { weak.status.hidden = YES; [weak updateStatusPresentation]; }
    });
}
- (void)resetModifiers {
    [self.remoteControls reset];
    [self.remoteKeyboard reset]; [self refreshModifiers];
}
- (void)clearControlModifiers {
    [self.remoteControls clearModifiers];
    [self.remoteKeyboard reset]; [self refreshModifiers];
}
- (void)refreshModifiers {
    if (self.remoteControls) { [self.remoteControls refresh]; return; }
    for (UIButton *key in self.modifiers) {
        key.selected = [self.remoteKeyboard.armedModifiers containsObject:@(key.tag)];
        key.backgroundColor = key.selected ? UIColor.systemBlueColor : UIColor.secondarySystemBackgroundColor;
    }
}
- (BOOL)hasDesktopContent {
    if (!self.videoSurface) return self.lastFramebuffer != nil;
    return self.hasRenderedDesktop;
}
- (BOOL)hasRenderedDesktop {
    id<CompanionDesktopVideoSurface> surface = self.videoSurface;
    if (!surface) return self.image.image != nil;
    return self.videoBinding && self.session.running && !self.videoCover && surface.presented && !surface.retired && surface.layer.superlayer == self.image.layer
        && [self.session conformsToProtocol:@protocol(CompanionDesktopVideoSession)]
        && ((id<CompanionDesktopVideoSession>)self.session).videoSurface == surface;
}
- (BOOL)currentFrameReady {
    if (!self.session.desktopFrameReady) return NO;
    return ![self.session conformsToProtocol:@protocol(CompanionDesktopVideoSession)]
        || (self.connectionForegroundAvailable && self.image.window && self.videoSurface && self.hasRenderedDesktop);
}
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
- (BOOL)canRenderVideoSurface:(id<CompanionDesktopVideoSurface>)surface
                   forSession:(id<CompanionDesktopVideoSession>)session {
    UIWindow *window = self.image.window;
    if (!self.videoBinding || !self.connectionForegroundAvailable || self.inputOnly
        || self.session != session || !session.running || !session.videoSurfaceHandler
        || !surface || surface != self.videoSurface || surface != session.videoSurface
        || surface.retired || surface.layer.superlayer != self.image.layer
        || surface.layer.hidden || surface.layer.opacity <= 0 || self.awaitingReplacementLayout
        || !window || window.windowScene.activationState != UISceneActivationStateForegroundActive
        || CGRectIsEmpty(self.image.bounds)) return NO;
    for (UIView *view = self.image; view; view = view.superview)
        if (view.hidden || view.alpha <= 0) return NO;
    if (self.protectedVideo && self.displayHandoff.active && self.displayHandoff.targetPreset > 0) {
        CompanionVNCDesktopSize requested;
        if (![self resolveDesktopSizePreset:self.displayHandoff.targetPreset size:&requested]
            || !CGSizeEqualToSize(surface.pixelSize, CGSizeMake(requested.width * 2, requested.height * 2))) return NO;
    }
    return YES;
}
- (BOOL)canPresentVideoSurface:(id<CompanionDesktopVideoSurface>)surface
                    forSession:(id<CompanionDesktopVideoSession>)session
               requiringReveal:(BOOL)revealed {
    if (!surface.presented || ![self canRenderVideoSurface:surface forSession:session]) return NO;
    return !revealed || (self.currentFrameReady && !self.restoreViewportPending
        && CGSizeEqualToSize(surface.pixelSize, self.framebufferSize));
}
#endif
- (void)detachVideoOwner {
    self.videoBinding = nil;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    [self clearResizePreview];
#endif
    if ([self.session conformsToProtocol:@protocol(CompanionDesktopVideoSession)])
        ((id<CompanionDesktopVideoSession>)self.session).videoSurfaceHandler = nil;
    [self retireVideoSurface];
}
- (void)retireVideoSurface {
    self.inlineReturnPending = self.restoreInlineKeyboard = NO;
    id<CompanionDesktopVideoSurface> old = self.videoSurface;
    if (!old) return;
    self.videoSurface = nil;
    [old retire];
    [self.videoCover removeFromSuperlayer];
    self.videoCover = nil;
    self.image.layer.masksToBounds = NO;
    [self hideDesktopVisibilityBadge];
    [self invalidateCursorPosition];
}
- (void)layoutVideoSurfaceForCrop:(CGRect)crop {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.videoSurface.layer.frame = (CGRect){CGPointMake(-crop.origin.x, -crop.origin.y), self.videoSurface.pixelSize};
    self.videoCover.frame = (CGRect){CGPointZero, crop.size};
    [CATransaction commit];
}
- (void)revealPendingVideoIfReady {
    // A receipt can arrive while the viewer is joining its window or inactive.
    if (!self.videoCover || !self.videoBinding || !self.connectionForegroundAvailable) return;
    BOOL restoring = self.restoreViewportPending;
    [self updateVideoSurface:self.videoSurface];
    if (!restoring && self.currentFrameReady && self.session.connected && self.session.stateHandler)
        self.session.stateHandler(@"Connected", self.latestCounters ?: @{});
}
- (void)updateVideoSurface:(id<CompanionDesktopVideoSurface>)surface {
    id<CompanionDesktopVideoSession> owner = (id)self.session;
    if (!self.videoBinding || owner.videoSurface != surface) return;
    if (self.videoSurface != surface || surface.retired) [self retireVideoSurface];
    if (!surface || surface.retired || !self.connectionForegroundAvailable || self.inputOnly || !owner.running) return;
    CGSize size = surface.pixelSize;
    size_t bytes;
    if (!(size.width > 0 && size.width <= 16384 && size.height > 0 && size.height <= 16384)
        || trunc(size.width) != size.width || trunc(size.height) != size.height
        || !CompanionVNCFramebufferByteCount((int)size.width, (int)size.height, &bytes)) return;
    if (!self.videoSurface) {
        if (surface.presented || surface.layer.superlayer) return;
        self.videoSurface = surface;
        self.videoCover = [CALayer layer];
        self.videoCover.backgroundColor = UIColor.blackColor.CGColor;
        self.image.layer.masksToBounds = YES;
        if (CGRectIsEmpty(self.image.bounds)) self.image.frame = (CGRect){CGPointZero, size};
        self.canvas.hidden = NO;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [self.image.layer addSublayer:surface.layer];
        [self.image.layer addSublayer:self.videoCover];
        [self layoutVideoSurfaceForCrop:(CGRect){CGPointZero, size}];
        [CATransaction commit];
        return;
    }
    if (!surface.presented || !owner.desktopFrameReady || !self.image.window
        || surface.layer.superlayer != self.image.layer || self.awaitingReplacementLayout) return;
    if (self.videoCover) {
        if (self.restoreViewportPending && self.resumeDisplayID && (self.displayAspect <= 0
            || fabs(size.width / size.height - self.displayAspect) / self.displayAspect >= .03)) {
            self.awaitingReplacementLayout = YES;
            return;
        }
        [self.videoCover removeFromSuperlayer];
        self.videoCover = nil;
        [self applyDesktopPixels:size restoring:self.restoreViewportPending];
    }
    [self refreshVideoPreview];
}
- (void)refreshVideoPreview {
    if (!self.videoSurface || self.desktopVisibilityBadge.hidden || ![self canShowDesktopVisibility]) return;
    CFTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (now < self.nextPreviewTime) return;
    self.nextPreviewTime = now + 0.25;
    self.desktopOverview.preview = [self.videoSurface snapshotForCrop:self.activeCrop maximumDimension:80];
    [self.desktopOverview setNeedsDisplay];
}
- (UIImage *)desktopSnapshot {
    if (![self canCopyScreenText]) return nil;
    if (self.videoSurface) return [self.videoSurface snapshotForCrop:self.activeCrop maximumDimension:0];
    CGImageRef image = CGImageCreateWithImageInRect(self.lastFramebuffer.CGImage, self.activeCrop);
    if (!image) return nil;
    UIImage *snapshot = [UIImage imageWithCGImage:image];
    CGImageRelease(image);
    return snapshot;
}
- (void)frame:(UIImage *)frame {
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (![self validateVideoStartup]) return;
#endif
    if (self.awaitingReplacementLayout) { self.pendingRestorationFrame = frame; return; }
    BOOL restoring = self.restoreViewportPending;
    CGSize pixels = CGSizeMake(CGImageGetWidth(frame.CGImage), CGImageGetHeight(frame.CGImage));
    if (restoring && self.displayHandoff.active && self.displayHandoff.replacingStandardMirror) {
        // All Displays has no saved monitor ID, but also needs the replacement
        // owner's layout before an image can consume the cached viewport.
        if (!self.displayViews.count && [self.session.diagnosticCounters[@"appleDisplayProtocol"] boolValue]) {
            self.awaitingReplacementLayout = YES; self.pendingRestorationFrame = frame; return;
        }
        // Compare with the delivered snapshot. The decoder may already be on
        // another layout. Discard a stale image without waiting for a repeat.
        NSInteger width = [self.displayLayout[@"pixelWidth"] integerValue], height = [self.displayLayout[@"pixelHeight"] integerValue];
        if (width > 0 && height > 0 && (width != pixels.width || height != pixels.height)) return;
    }
    if (restoring && self.resumeDisplayID && (self.displayAspect <= 0 || fabs(pixels.width / pixels.height - self.displayAspect) / self.displayAspect >= .03)) {
        self.awaitingReplacementLayout = YES; self.pendingRestorationFrame = frame; return;
    }
    self.lastFramebuffer = frame;
    [self applyDesktopPixels:pixels restoring:restoring];
}
- (void)applyDesktopPixels:(CGSize)pixels restoring:(BOOL)restoring {
    BOOL resized = !CGSizeEqualToSize(self.framebufferSize, pixels);
    if (resized) { [self.localPointerTargets removeAllObjects]; [self releasePointer]; self.zoomGeneration++; self.smartZoomed = NO; self.smartZoomPending = NO; [self invalidateCursorPosition]; }
    self.framebufferSize = pixels;
    if (restoring) [self restoreViewport];
    else if (resized && self.selectedDisplay && self.displayHandoff.monitorTarget &&
             !self.displayHandoff.active && [self localMonitorLayoutAvailable]) [self applyMonitorTarget];
    else { [self restoreSavedDisplay]; [self renderFramebuffer:resized]; }
    if (restoring && !self.restoreViewportPending && self.session.connected && self.currentFrameReady && self.session.stateHandler) {
        self.session.stateHandler(@"Connected", self.latestCounters ?: @{});
    }
    if (self.textReviewViewportPending) {
        self.textReviewViewportPending = NO;
        if (CGSizeEqualToSize(self.framebufferSize,self.textReviewFramebuffer) && CGRectEqualToRect(self.activeCrop,self.textReviewCrop))
            [self applyViewportRatio:self.textReviewZoom center:self.textReviewCenter];
    }
}
- (void)scheduleResumeIndicator:(NSString *)message {
    NSUInteger generation = ++self.statusGeneration;
    self.dueResumeMessage = nil;
    self.status.hidden = YES; [self updateStatusPresentation];
    __weak CompanionVNCViewer *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1000 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        CompanionVNCViewer *viewer = weak;
        if (!viewer || viewer.statusGeneration != generation) return;
        viewer.dueResumeGeneration = generation;
        viewer.dueResumeMessage = message;
        [viewer showDueResumeIndicator];
    });
}
- (void)showDueResumeIndicator {
    // A brief interruption can span the deadline. Consume it once on
    // activation, unless readiness, cancellation or another status won.
    if (!self.dueResumeMessage || !self.connectionForegroundAvailable) return;
    NSString *message = self.dueResumeMessage;
    self.dueResumeMessage = nil;
    if (self.dueResumeGeneration != self.statusGeneration
        || !(self.checkingResume || self.starting || self.restoreViewportPending)) return;
    self.status.text = message; self.status.hidden = NO; [self updateStatusPresentation];
}
- (BOOL)desktopPresentationBusy {
    return self.displayHandoff.active || self.checkingResume || self.starting || self.restoreViewportPending
        || self.pendingDesktopSizePreset != 0 || self.pendingStreamDisplayID != nil;
}
- (BOOL)canShowDesktopVisibility {
    return self.connectionForegroundAvailable && !self.inputOnly && self.login.hidden && !self.recoveryPanel && !self.textReview
        && !self.desktopPresentationBusy && self.hasRenderedDesktop && self.currentFrameReady;
}
- (BOOL)desktopVisibilityGeometryChangedForViewportSize:(CGSize)viewportSize {
    NSDictionary<NSNumber *, NSValue *> *monitorRects = self.selectedDisplay ? nil : self.allDisplaysMonitorRectsByID;
    return !CGSizeEqualToSize(self.lastVisibilityViewportSize, viewportSize)
        || !CGRectEqualToRect(self.lastVisibilityDesktopCrop, self.activeCrop)
        || (self.lastVisibilityMonitorRectsByID != monitorRects && ![self.lastVisibilityMonitorRectsByID isEqual:monitorRects]);
}
- (void)updateStatusPresentation {
    [self updateRemoteKeyAvailability];
    self.statusBackdrop.hidden = self.status.hidden;
    self.statusSpinner.hidden = !self.desktopPresentationBusy || self.status.hidden;
    if (!self.statusSpinner.hidden) [self.statusSpinner startAnimating]; else [self.statusSpinner stopAnimating];
    if (self.desktopRotationPreset && ![self canOfferDesktopRotationToPreset:self.desktopRotationPreset])
        [self hideDesktopRotationShortcut];
    if (self.displayConfirmation.kind == CompanionVNCDisplayConfirmationResize
        && ![self canOfferDesktopRotationToPreset:self.displayConfirmation.targetPreset]) [self cancelDisplayModeConfirmation];
    if (![self canShowDesktopVisibility]) [self hideDesktopVisibilityBadge];
    else if ([self desktopVisibilityGeometryChangedForViewportSize:[self canvasViewportBounds].size]) [self.view setNeedsLayout];
}
- (void)renderFramebuffer:(BOOL)reset {
    if (!self.hasDesktopContent || self.restoreViewportPending) return;
    NSDictionary *display = self.selectedDisplay;
    CGRect normalized = CompanionVNCNormalizedDisplayRect(display);
    CGRect crop = CompanionVNCViewportRect(self.framebufferSize, normalized, display != nil, self.displayAspect);
    if (CGRectIsNull(crop)) {
        [self releasePointer]; self.activeCrop = CGRectNull; self.image.image = nil;
        // Old display bounds must not blank the working desktop after a resize.
        self.selectedDisplay = nil;
        crop = (CGRect){CGPointZero, self.framebufferSize};
        self.status.text = @"Display layout changed. Showing all displays.";
    }
    BOOL changed = !CGRectEqualToRect(crop, self.activeCrop); self.activeCrop = crop;
    if (changed) [self.localPointerTargets removeAllObjects];
    if (!self.cursorPositionKnown || ((self.trackpadMode || self.tabletop) && !CGRectContainsPoint(crop,self.cursorPosition))) {
        self.cursorPosition = CGPointMake(CGRectGetMidX(crop),CGRectGetMidY(crop)); self.cursorPositionKnown = YES;
    }
    if (changed) {
        self.keyboardViewportSaved = NO; self.keyboardLayoutPending = NO;
        self.desktopOverview.preview = nil;
    }
    if (self.videoSurface) {
        [self layoutVideoSurfaceForCrop:crop];
    } else {
        CGImageRef image = CGImageCreateWithImageInRect(self.lastFramebuffer.CGImage, crop);
        self.image.image = image ? [UIImage imageWithCGImage:image] : nil;
        if (image) CGImageRelease(image);
    }
    if (reset || changed) {
        self.canvas.zoomScale = 1; self.image.frame = (CGRect){CGPointZero, crop.size};
        self.canvas.contentSize = crop.size; [self fitDesktop];
        [self.view setNeedsLayout];
    }
    [self updateCursor];
}
- (void)selectDisplay:(NSDictionary *)display {
    [self releasePointer]; self.zoomGeneration++; self.smartZoomed = NO; self.smartZoomPending = NO;
    NSNumber *previousID = self.selectedDisplay[@"id"], *displayID = display[@"id"];
    if (previousID != displayID && ![previousID isEqual:displayID]) self.lastVisibilityDesktopCrop = CGRectNull;
    self.selectedDisplay = display;
    self.views.accessibilityValue = display ? display[@"title"] : @"All Displays";
    [self.session viewChanged]; [self renderFramebuffer:YES];
}
// The hidden keyboard UITextView shares this delegate. Its first-responder
// restoration must never zoom the desktop image or record a desktop viewport.
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView { return scrollView == self.canvas ? self.image : nil; }
- (CGRect)canvasViewportBounds {
    // The canvas reaches behind system chrome; Fit and automatic cursor following
    // use only the unobscured region. Panning remains owned by UIScrollView.
    return UIEdgeInsetsInsetRect(self.canvas.bounds, self.canvas.contentInset);
}
- (CGRect)canvasViewportFrame {
    return [self.canvas convertRect:[self canvasViewportBounds] toView:self.view];
}
- (void)layoutDesktopVisibilityBadge {
    if (self.desktopVisibilityBadge.hidden || !self.hasRenderedDesktop) return;
    CGRect visible = CompanionVNCVisibleDesktop(self.image.frame, [self canvasViewportBounds], 0.5);
    BOOL full = CGRectEqualToRect(visible, CGRectMake(0, 0, 1, 1));
    NSString *fullTitle = @"Full desktop visible", *croppedTitle = @"Cropped view";
    UILabel *label = self.desktopVisibilityLabel;
    label.text = full ? fullTitle : croppedTitle;
    NSDictionary *attributes = @{NSFontAttributeName: label.font};
    CGFloat fullWidth = ceil([fullTitle sizeWithAttributes:attributes].width);
    CGFloat croppedWidth = ceil([croppedTitle sizeWithAttributes:attributes].width);
    CGRect viewport = [self canvasViewportFrame];
    CGFloat previewWidth = 26, padding = 8, labelStart = padding + previewWidth + 6;
    UIButton *fit = self.desktopVisibilityBadge.fit;
    CGFloat fitWidth = MAX(44, ceil(fit.intrinsicContentSize.width));
    CGFloat available = MAX(0, viewport.size.width - 2 * padding);
    // Reserve the larger of the two layouts even while crossing the fit threshold.
    // Only the viewport and text size can change the badge's footprint.
    BOOL roomForFit = viewport.size.height >= 44 + 2 * padding
        && available >= labelStart + ceil(croppedWidth * label.minimumScaleFactor) + fitWidth + padding;
    CGFloat trailing = roomForFit ? fitWidth : padding;
    CGFloat width = MIN(labelStart + MAX(fullWidth + padding, croppedWidth + trailing), available);
    CGFloat height = MIN(MAX(roomForFit ? 44 : 28, ceil(label.font.lineHeight) + 8), MAX(0, viewport.size.height - 2 * padding));
    fit.hidden = full || !roomForFit;
    fit.enabled = !fit.hidden && !self.desktopVisibilityZooming;
    self.desktopVisibilityBadge.userInteractionEnabled = fit.enabled;
    CGRect frame = CGRectMake(CGRectGetMaxX(viewport) - width - padding, CGRectGetMinY(viewport) + padding, width, height);
    if (!self.statusBackdrop.hidden && CGRectIntersectsRect(frame, self.statusBackdrop.frame))
        frame.origin.y = MIN(CGRectGetMaxY(self.statusBackdrop.frame) + padding, CGRectGetMaxY(viewport) - height - padding);
    self.desktopVisibilityBadge.frame = frame;
    self.desktopVisibilityBadge.layer.cornerRadius = MIN(12, height / 2);
    self.desktopOverview.frame = CGRectMake(padding, (height - 20) / 2, previewWidth, 20);
    self.desktopOverview.desktopSize = self.activeCrop.size;
    self.desktopOverview.visiblePortion = visible;
    [self refreshVideoPreview];
    [self.desktopOverview setNeedsDisplay];
    label.frame = CGRectMake(labelStart, 0, MAX(0, width - labelStart - (fit.hidden ? padding : fitWidth)), height);
    if (roomForFit) fit.frame = CGRectMake(width - fitWidth, 0, fitWidth, height);
}
- (void)fitCroppedDesktop {
    if (self.desktopVisibilityBadge.hidden || self.desktopVisibilityBadge.fit.hidden || self.desktopVisibilityZooming
        || ![self canShowDesktopVisibility] || self.presentedViewController || self.pointerHeld) return;
    [self hideDesktopRotationShortcut];
    [self fitDesktop];
    [self showDesktopVisibilityBadge];
}
- (void)hideDesktopVisibilityBadge {
    self.desktopVisibilityZooming = NO;
    if (self.desktopOverview.preview) {
        self.desktopOverview.preview = nil;
        [self.desktopOverview setNeedsDisplay];
    }
    if (self.desktopVisibilityBadge.hidden) return;
    self.desktopVisibilityGeneration++;
    self.desktopVisibilityBadge.hidden = YES;
    [self.desktopVisibilityBadge.layer removeAllAnimations];
}
- (void)showDesktopVisibilityForViewportSize:(CGSize)viewportSize {
    if (![self canShowDesktopVisibility]) { [self hideDesktopVisibilityBadge]; return; }
    if (![self desktopVisibilityGeometryChangedForViewportSize:viewportSize]) {
        [self layoutDesktopVisibilityBadge];
        return;
    }
    self.lastVisibilityViewportSize = viewportSize;
    self.lastVisibilityDesktopCrop = self.activeCrop;
    self.lastVisibilityMonitorRectsByID = self.selectedDisplay ? nil : self.allDisplaysMonitorRectsByID;
    [self showDesktopVisibilityBadge];
}
- (void)showDesktopVisibilityBadge {
    if (![self canShowDesktopVisibility]) return;
    BOOL wasHidden = self.desktopVisibilityBadge.hidden;
    [self.desktopVisibilityBadge.layer removeAllAnimations];
    self.desktopVisibilityBadge.hidden = NO;
    self.desktopVisibilityBadge.alpha = 1;
    [self layoutDesktopVisibilityBadge];
    if (wasHidden && UIAccessibilityIsVoiceOverRunning())
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, self.desktopVisibilityLabel.text);
    if (self.desktopVisibilityZooming) self.desktopVisibilityGeneration++;
    else [self scheduleDesktopVisibilityHide];
}
- (void)scheduleDesktopVisibilityHide {
    NSUInteger generation = ++self.desktopVisibilityGeneration;
    __weak typeof(self) weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        typeof(self) viewer = weak;
        if (!viewer || viewer.desktopVisibilityGeneration != generation) return;
        NSTimeInterval duration = UIAccessibilityIsReduceMotionEnabled() ? 0 : 0.2;
        [UIView animateWithDuration:duration animations:^{ viewer.desktopVisibilityBadge.alpha = 0; } completion:^(BOOL finished) {
            if (viewer.desktopVisibilityGeneration == generation) [viewer hideDesktopVisibilityBadge];
        }];
    });
}
- (void)desktopZoomGestureChanged:(UIPinchGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        if (![self canShowDesktopVisibility]) return;
        self.desktopVisibilityZooming = YES;
        [self showDesktopVisibilityBadge];
    } else if (self.desktopVisibilityZooming && (gesture.state == UIGestureRecognizerStateEnded
        || gesture.state == UIGestureRecognizerStateCancelled || gesture.state == UIGestureRecognizerStateFailed)) {
        self.desktopVisibilityZooming = NO;
        [self layoutDesktopVisibilityBadge];
        [self scheduleDesktopVisibilityHide];
    }
}
- (NSInteger)devicePresetForSceneOrientation {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return 0;
    UIInterfaceOrientation orientation = self.view.window.windowScene.effectiveGeometry.interfaceOrientation;
    if (UIInterfaceOrientationIsLandscape(orientation)) return CompanionVNCDesktopMatchDevice;
    return UIInterfaceOrientationIsPortrait(orientation) ? CompanionVNCDesktopPortrait : 0;
}
// Observe the screen or the usable side of a division. The canvas also
// changes with keyboard, toolbar and zoom, none of which is a fold.
- (DesktopWorkspace)desktopWorkspace {
    NSInteger orientation = [self devicePresetForSceneOrientation];
    if (!orientation) return (DesktopWorkspace){0};
    CGRect safe = UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets);
    CGRect region = [self activeDivision], content, input;
    DesktopPane pane;
    if (CompanionVNCBookRegions(safe, region, &content, &input)) pane = DesktopBook;
    else if (CompanionVNCTabletopRegions(safe, region, &content, &input)) pane = DesktopTabletop;
    else return (DesktopWorkspace){self.view.bounds.size, DesktopFlat, orientation};
    NSInteger preset = content.size.height > content.size.width ? CompanionVNCDesktopPortrait : CompanionVNCDesktopMatchDevice;
    return (DesktopWorkspace){content.size, pane, preset};
}
- (BOOL)canOfferDesktopRotationToPreset:(NSInteger)preset {
    NSInteger current = self.verifiedVirtualDesktopSizePreset;
    CompanionVNCDesktopSize size;
    if (preset && preset == current) {
        if (![self resolveDesktopSizePreset:preset viewportPixels:[self deviceDesktopViewportPixelsForPreset:preset] size:&size]
            || CGSizeEqualToSize(self.verifiedVirtualDesktopPixels, CGSizeMake(size.width * 2, size.height * 2))) return NO;
    }
    return preset && CompanionVNCDesktopUsesDeviceSize((int)current)
        && [self displayChangeAllowed] && [self canShowDesktopVisibility]
        && [self resolveDesktopSizePreset:current viewportPixels:self.verifiedVirtualDesktopPixels size:&size]
        && [self desktopSizeMatchesPreset:current size:size];
}
- (void)hideDesktopRotationShortcut {
    if (!self.desktopRotationPreset) return;
    self.desktopRotationGeneration++;
    self.desktopRotationPreset = 0;
    self.desktopWorkspaceResize = NO;
    self.desktopRotationPhase = DesktopRotationInactive;
    self.desktopRotationButton.hidden = YES;
    self.dismissRotationButton.hidden = YES;
}
- (void)scheduleDesktopRotationHide {
    NSUInteger generation = ++self.desktopRotationGeneration;
    __weak typeof(self) weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        typeof(self) viewer = weak;
        if (viewer && viewer.desktopRotationGeneration == generation) [viewer hideDesktopRotationShortcut];
    });
}
- (void)layoutDesktopRotationShortcut {
    if (self.desktopRotationPhase == DesktopRotationInactive) return;
    CGRect viewport = [self canvasViewportFrame];
    CGSize size = self.desktopRotationButton.intrinsicContentSize;
    CGFloat closeWidth = 44, gap = 6;
    CGFloat width = MIN(ceil(size.width), viewport.size.width - 16 - closeWidth - gap);
    CGFloat margin = MIN(8, MAX(0, (viewport.size.height - 44) / 2));
    CGFloat height = MIN(MAX(44, ceil(size.height)), viewport.size.height - 2 * margin);
    // The scene can rotate before UIKit has replaced the portrait keyboard
    // frame. A temporary lack of room is not a dismissal.
    if (width < 44 || height < 44) {
        self.desktopRotationButton.hidden = self.dismissRotationButton.hidden = YES;
        return;
    }
    if (self.desktopRotationButton.hidden && ![self canOfferDesktopRotationToPreset:self.desktopRotationPreset]) {
        [self hideDesktopRotationShortcut]; return;
    }
    CGFloat x = CGRectGetMidX(viewport) - (width + gap + closeWidth) / 2;
    CGFloat y = CGRectGetMaxY(viewport) - height - margin;
    self.desktopRotationButton.frame = CGRectMake(x, y, width, height);
    self.dismissRotationButton.frame = CGRectMake(x + width + gap, y, closeWidth, height);
    self.desktopRotationButton.hidden = self.dismissRotationButton.hidden = NO;
    if (self.desktopRotationPhase == DesktopRotationAwaitingSpace) {
        self.desktopRotationPhase = DesktopRotationOffered;
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, self.desktopRotationButton.configuration.title);
        [self scheduleDesktopRotationHide];
    }
}
- (void)showDesktopRotationShortcutForGeneration:(NSUInteger)generation {
    if (self.desktopRotationGeneration != generation) return;
    NSInteger preset = self.desktopRotationPreset;
    if (self.desktopWorkspace.preset != preset || ![self canOfferDesktopRotationToPreset:preset]) {
        [self hideDesktopRotationShortcut]; return;
    }
    NSString *title = preset == CompanionVNCDesktopPortrait ? @"Switch to Portrait" : @"Switch to Landscape";
    if (self.desktopWorkspaceResize) title = @"Resize Desktop";
    UIButtonConfiguration *style = self.desktopRotationButton.configuration;
    style.title = title;
    style.image = [UIImage systemImageNamed:[DirectDesktopSizeOption optionForPreset:preset].symbol];
    self.desktopRotationButton.configuration = style;
    self.desktopRotationPhase = DesktopRotationAwaitingSpace;
    [self layoutDesktopRotationShortcut];
    // Bound a pending suggestion too. If the keyboard settles, the first
    // usable layout starts the visible lifetime and invalidates this timer.
    if (self.desktopRotationPhase == DesktopRotationAwaitingSpace) [self scheduleDesktopRotationHide];
}
- (void)updateDesktopRotationShortcut {
    DesktopWorkspace workspace = self.desktopWorkspace, last = self.lastDesktopWorkspace;
    NSInteger preset = workspace.preset;
    if (!preset || workspace.size.width <= 0 || workspace.size.height <= 0) return;
    BOOL settling = self.desktopWorkspaceResize && self.desktopRotationPhase == DesktopRotationInactive;
    if (preset == last.preset && !DesktopWorkspaceResized(last, workspace)
        && !(settling && !CGSizeEqualToSize(workspace.size, last.size))) {
        [self layoutDesktopRotationShortcut]; return;
    }
    self.lastDesktopWorkspace = workspace;
    if (self.displayConfirmation.kind == CompanionVNCDisplayConfirmationResize) [self cancelDisplayModeConfirmation];
    [self hideDesktopRotationShortcut];
    if (!last.preset) return;
    DesktopWorkspace origin = settling ? self.resizeOrigin : last;
    BOOL resize = DesktopWorkspaceResized(origin, workspace);
    if (!resize && (preset == origin.preset || preset == self.verifiedVirtualDesktopSizePreset)) return;
    if (![self canOfferDesktopRotationToPreset:preset]) return;

    self.desktopRotationPreset = preset;
    NSUInteger generation = ++self.desktopRotationGeneration;
    __weak typeof(self) weak = self;
    if (resize) {
        self.resizeOrigin = origin;
        self.desktopWorkspaceResize = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [weak showDesktopRotationShortcutForGeneration:generation];
        });
        return;
    }
    if (![self.transitionCoordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        CompanionVNCViewer *viewer = weak;
        if (context.isCancelled && viewer.desktopRotationGeneration == generation) [viewer hideDesktopRotationShortcut];
        else [viewer showDesktopRotationShortcutForGeneration:generation];
    }]) [self showDesktopRotationShortcutForGeneration:generation];
}
- (void)confirmDesktopRotationShortcut {
    if (self.desktopRotationButton.hidden || self.presentedViewController) return;
    NSInteger preset = self.desktopRotationPreset;
    if (self.desktopWorkspace.preset != preset || ![self canOfferDesktopRotationToPreset:preset]) return;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (self.protectedVideo) {
        CompanionVNCDesktopSize size;
        if (![self resolveDesktopSizePreset:preset viewportPixels:[self deviceDesktopViewportPixelsForPreset:preset] size:&size]) return;
        UIAlertController *change = [self videoSizeConfirmation:preset pixels:CGSizeMake(size.width * 2, size.height * 2) rotation:YES];
        if (change) [self presentViewController:change animated:YES completion:nil];
        return;
    }
#endif
    CompanionVNCDesktopSize size;
    if (![self resolveDesktopSizePreset:preset viewportPixels:[self deviceDesktopViewportPixelsForPreset:preset] size:&size]) return;
    NSString *title = preset == CompanionVNCDesktopPortrait ? @"Switch to Portrait?" : @"Switch to Landscape?";
    if (self.desktopWorkspaceResize) title = @"Resize Desktop?";
    UIAlertController *sheet = [self displayConfirmation:CompanionVNCDisplayConfirmationResize preset:preset title:title
        message:@"Screen sharing may pause while your Mac resizes. Open windows may move." action:@"Switch Display"];
    self.displayConfirmation.targetPixels = CGSizeMake(size.width * 2, size.height * 2);
    sheet.overrideUserInterfaceStyle = self.overrideUserInterfaceStyle;
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = self.desktopRotationButton.frame;
    [self presentViewController:sheet animated:YES completion:nil];
}
- (CGPoint)clampedCanvasOffset:(CGPoint)offset {
    UIEdgeInsets inset = self.canvas.contentInset;
    CGFloat minX = -inset.left, minY = -inset.top;
    return CGPointMake(MAX(minX, MIN(MAX(minX, self.canvas.contentSize.width - self.canvas.bounds.size.width + inset.right), offset.x)),
                       MAX(minY, MIN(MAX(minY, self.canvas.contentSize.height - self.canvas.bounds.size.height + inset.bottom), offset.y)));
}
- (void)scrollViewDidZoom:(UIScrollView *)scrollView {
    if (scrollView != self.canvas) return;
    CGSize visible = [self canvasViewportBounds].size;
    CGFloat x = MAX(0, (visible.width - self.image.frame.size.width) / 2);
    CGFloat y = MAX(0, (visible.height - self.image.frame.size.height) / 2);
    self.image.center = CGPointMake(self.image.frame.size.width / 2 + x, self.image.frame.size.height / 2 + y);
    [self updateCursor]; [self rememberLayoutViewport];
    [self layoutDesktopVisibilityBadge];
}
- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != self.canvas) return;
    [self updateCursor]; [self rememberLayoutViewport];
    [self layoutDesktopVisibilityBadge];
}
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView { if (scrollView == self.canvas) self.cursorFollowingSuspended = YES; }
- (void)scrollViewWillBeginZooming:(UIScrollView *)scrollView withView:(UIView *)view { if (scrollView == self.canvas) self.cursorFollowingSuspended = YES; }
- (void)fitDesktop {
    if (CGRectIsNull(self.activeCrop) || CGRectIsEmpty(self.activeCrop) || self.canvas.bounds.size.width <= 0 || self.canvas.bounds.size.height <= 0) return;
    self.smartZoomed = NO; self.smartZoomPending = NO; self.zoomGeneration++;
    CGSize visible = [self canvasViewportBounds].size;
    if (visible.width <= 0 || visible.height <= 0) return;
    CGFloat fit = MIN(visible.width / self.activeCrop.size.width, visible.height / self.activeCrop.size.height);
    self.canvas.minimumZoomScale = fit; [self.canvas setZoomScale:fit animated:NO];
    self.canvas.contentOffset = CGPointMake(-self.canvas.contentInset.left, -self.canvas.contentInset.top); [self scrollViewDidZoom:self.canvas];
    self.previousCanvasSize = self.canvas.bounds.size;
    self.previousCanvasInset = self.canvas.contentInset;
    if (!self.adaptingViewport) [self rememberLayoutViewport];
}
- (CGPoint)viewportCenter {
    CGRect visible = [self canvasViewportBounds];
    CGPoint point = [self.image convertPoint:CGPointMake(CGRectGetMidX(visible), CGRectGetMidY(visible)) fromView:self.canvas];
    return CGPointMake(MAX(0, MIN(1, point.x / self.activeCrop.size.width)), MAX(0, MIN(1, point.y / self.activeCrop.size.height)));
}
- (void)applyViewportRatio:(CGFloat)ratio center:(CGPoint)center {
    if (ratio <= 1.01) { [self fitDesktop]; return; }
    CGFloat scale = MIN(self.canvas.maximumZoomScale, self.canvas.minimumZoomScale * MAX(1, ratio));
    [self.canvas setZoomScale:scale animated:NO]; [self scrollViewDidZoom:self.canvas];
    CGPoint point = [self.image convertPoint:CGPointMake(center.x * self.activeCrop.size.width, center.y * self.activeCrop.size.height) toView:self.canvas];
    CGSize visible = [self canvasViewportBounds].size;
    CGPoint offset = CGPointMake(point.x - self.canvas.contentInset.left - visible.width / 2,
                                point.y - self.canvas.contentInset.top - visible.height / 2);
    [self.canvas setContentOffset:[self clampedCanvasOffset:offset] animated:NO];
}
- (void)rememberLayoutViewport {
    if (self.adaptingViewport || !CGSizeEqualToSize(self.canvas.bounds.size, self.previousCanvasSize)
        || !UIEdgeInsetsEqualToEdgeInsets(self.canvas.contentInset, self.previousCanvasInset)
        || CGRectIsEmpty(self.activeCrop) || CGRectIsNull(self.activeCrop) || self.canvas.minimumZoomScale <= 0) return;
    self.layoutZoomRatio = self.canvas.zoomScale / self.canvas.minimumZoomScale;
    self.layoutCenter = [self viewportCenter]; self.layoutCrop = self.activeCrop;
}
- (CGFloat)immersiveCanvasTopInset {
    UIWindow *window = self.view.window;
    CGFloat top = window ? MAX(0, window.safeAreaInsets.top - [self.view convertPoint:CGPointZero toView:window].y)
        : self.view.safeAreaInsets.top;
    return top + DesktopCanvasMargin;
}
- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    CGRect safe = UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets), content = CGRectNull, input = CGRectNull;
    self.canvasTop.constant = self.immersiveChrome ? 0 : CGRectGetMinY(safe) + DesktopCanvasMargin;
    CGFloat leading = self.immersiveChrome ? [self immersiveCanvasTopInset] : 0;
    if (self.canvas.contentInset.top != leading) {
        BOOL wasAdapting = self.adaptingViewport;
        self.adaptingViewport = YES;
        self.canvas.contentInset = UIEdgeInsetsMake(leading, 0, 0, 0);
        self.canvas.verticalScrollIndicatorInsets = self.canvas.contentInset;
        self.adaptingViewport = wasAdapting;
    }
    // Both Screen Sharing modes use the same login layout. Only the connected
    // desktop needs separate video and input regions.
    CGRect division = [self activeDivision];
    BOOL horizontal = CompanionVNCTabletopRegions(safe, division, &content, &input);
    BOOL book = !horizontal && CompanionVNCBookRegions(safe, division, &content, &input);
    BOOL divided = horizontal || book;
    BOOL tabletop = !self.inputOnly && divided;
    self.canvasLeading.constant = book && !self.inputOnly ? content.origin.x - safe.origin.x : 0;
    self.canvasTrailing.constant = book && !self.inputOnly ? CGRectGetMaxX(content) - CGRectGetMaxX(safe) : 0;
    self.toolbarLeading.constant = book ? input.origin.x - safe.origin.x + 6 : 6;
    self.toolbarTrailing.constant = book ? CGRectGetMaxX(input) - CGRectGetMaxX(safe) - 6 : -6;
    self.trackpadTipCenter.constant = book ? CGRectGetMidX(input) - CGRectGetMidX(safe) : 0;
    self.trackpadTipWidth.constant = book ? CGRectGetWidth(input) - CGRectGetWidth(safe) - 32 : -32;
    self.statusCenter.constant = book ? CGRectGetMidX(content) - CGRectGetMidX(self.view.bounds) : 0;
    CGRect loginRegion = self.connectionPanelHost ? self.loginPanelContent.view.bounds : safe;
    if (!self.connectionPanelHost) loginRegion.size.height = MAX(0, loginRegion.size.height - self.keyboardOverlap);
    BOOL lowerLogin = !self.connectionPanelHost && divided && (book || CGRectGetMaxY(loginRegion) - input.origin.y >= 240);
    if (divided && !self.connectionPanelHost) {
        loginRegion = lowerLogin ? CGRectIntersection(loginRegion, input) : CGRectIntersection(loginRegion, content);
    }
    self.loginLeading.constant = book && !self.connectionPanelHost ? loginRegion.origin.x - safe.origin.x : 0;
    self.loginTrailing.constant = book && !self.connectionPanelHost ? CGRectGetMaxX(loginRegion) - CGRectGetMaxX(safe) : 0;
    self.loginTop.constant = CGRectGetMinY(loginRegion);
    self.loginBottom.constant = CGRectGetMaxY(loginRegion);
    BOOL compact = !self.connectionPanelHost && (divided || loginRegion.size.height < 520) && !UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory);
    self.loginMaxWidth.constant = self.connectionPanelHost ? 520 : compact ? 720 : 440;
    if (!self.connectionPanelHost) self.login.spacing = compact ? 8 : 18;
    self.login.layoutMargins = self.connectionPanelHost ? UIEdgeInsetsMake(12,8,8,8) : compact ? UIEdgeInsetsMake(16,16,16,16) : UIEdgeInsetsMake(22,22,22,22);
    self.loginFields.spacing = compact ? 8 : 14;
    self.loginIntro.spacing = compact ? 8 : 16;
    self.loginIdentity.axis = UILayoutConstraintAxisHorizontal;
    self.loginIdentity.alignment = UIStackViewAlignmentCenter;
    self.loginIconHeight.constant = compact ? 40 : 52; self.loginIconWidth.constant = compact ? 40 : 52;
    self.loginSubtitle.hidden = NO;
    if (lowerLogin != self.foldedLogin) {
        self.foldedLogin = lowerLogin;
        if (lowerLogin) {
            [self.login removeArrangedSubview:self.loginIntro]; [self.loginIntro removeFromSuperview];
            self.loginIntro.translatesAutoresizingMaskIntoConstraints = YES; [self.view addSubview:self.loginIntro];
        } else {
            [self.loginIntro removeFromSuperview]; self.loginIntro.translatesAutoresizingMaskIntoConstraints = NO;
            [self.login insertArrangedSubview:self.loginIntro atIndex:0];
        }
    }
    if (lowerLogin) {
        CGFloat width = MIN(440, MAX(0, content.size.width - 40));
        CGSize fitting = [self.loginIntro systemLayoutSizeFittingSize:CGSizeMake(width, UILayoutFittingCompressedSize.height) withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
        self.loginIntro.frame = CGRectMake(CGRectGetMidX(content)-width/2, CGRectGetMidY(content)-fitting.height/2, width, fitting.height);
        self.loginIntro.hidden = self.login.hidden;
    } else self.loginIntro.hidden = NO;
    if (!self.login.hidden) {
        CGFloat cardWidth = MIN(self.loginMaxWidth.constant, MAX(0, loginRegion.size.width - 32));
        CGSize fitting = [self.login systemLayoutSizeFittingSize:CGSizeMake(cardWidth, UILayoutFittingCompressedSize.height) withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    self.loginContentTop.constant = self.connectionPanelHost ? 12 : MAX(12, loginRegion.size.height - fitting.height - 12);
        if (self.connectionPanelHost && !self.starting && !(self.session.running && !self.hasDesktopContent)) {
            CGSize footer = [self.loginActions systemLayoutSizeFittingSize:CGSizeMake(cardWidth, UILayoutFittingCompressedSize.height) withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
            [self.connectionPanelHost setContentHeight:ceil(fitting.height + footer.height + 16) owner:self.loginPanelOwner];
        }
    }
    self.tabletop = tabletop; self.tabletopInputRegion = tabletop ? input : CGRectNull;
    CGFloat keyboardCeiling = CGRectGetMaxY(safe) - self.keyboardOverlap;
    if (!self.fullscreen && !book) keyboardCeiling -= MAX(44, self.toolbar.bounds.size.height) + DesktopCanvasMargin + DesktopToolbarBottomMargin;
    self.tabletopCanvasBottom.constant = tabletop ? MAX(CGRectGetMinY(safe), MIN(CGRectGetMaxY(content) - DesktopCanvasMargin, keyboardCeiling)) : 0;
    self.canvasToolbarBottom.active = !tabletop && !self.fullscreen;
    self.canvasFullscreenBottom.active = !tabletop && self.fullscreen;
    self.tabletopCanvasBottom.active = tabletop;
}
- (CGRect)activeDivision { return CompanionVNCActiveDivision(self.view); }
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // Finish the shared bar before converting its movable main-row slot into
    // the sibling overlay. Hidden bars retain the normal fullscreen fallback.
    [self.remoteControls layoutRows];
    self.controls.buttonAnchorView = self.toolbar.hidden ? nil : self.remoteControls.menuAnchor;
    self.controls.usesCompactDockButton = !self.toolbar.hidden && self.remoteControls.compactDockVisible;
    [self.controls setNeedsLayout]; [self.controls layoutIfNeeded];
    if (!self.connectionPanelHost) [DirectConnectionBridge styleCard:self.login];
    self.tabletopPad.hidden = !self.tabletop || !self.login.hidden || self.recoveryPanel != nil;
    if (self.tabletop) {
        CGRect input = self.tabletopInputRegion;
        CGFloat bottom = self.fullscreen ? CGRectGetMaxY(input) - self.keyboardOverlap - 68 : CGRectGetMinY(self.toolbar.frame) - 12;
        self.tabletopPad.frame = CGRectMake(input.origin.x + 12, input.origin.y + 12, MAX(0, input.size.width - 24), MAX(0, bottom - input.origin.y - 12));
        self.tabletopPad.hidden = self.tabletopPad.hidden || self.tabletopPad.bounds.size.height < 44;
        self.tabletopLabel.frame = CGRectMake(20, 12, MAX(0, self.tabletopPad.bounds.size.width - 40), MAX(0, self.tabletopPad.bounds.size.height - 24));
    }
    [self updateTrackpadFeedback];
    [self layoutDesktopViewport];
    [self updateDesktopRotationShortcut];
}
- (void)layoutDesktopViewport {
    if (CGRectIsNull(self.activeCrop) || CGRectIsEmpty(self.activeCrop)) return;
    CGSize size = self.canvas.bounds.size;
    if (size.width <= 0 || size.height <= 0) return;
    BOOL resized = !CGSizeEqualToSize(size, self.previousCanvasSize)
        || !UIEdgeInsetsEqualToEdgeInsets(self.canvas.contentInset, self.previousCanvasInset);
    BOOL savedViewportValid = self.layoutZoomRatio > 0 && CGRectEqualToRect(self.layoutCrop, self.activeCrop);
    CGFloat ratio = savedViewportValid ? self.layoutZoomRatio : 1;
    CGPoint center = savedViewportValid ? self.layoutCenter : CGPointMake(.5, .5);
    BOOL wasAdapting = self.adaptingViewport;
    self.adaptingViewport = YES;
    CGSize visible = [self canvasViewportBounds].size;
    if (visible.width <= 0 || visible.height <= 0) { self.adaptingViewport = wasAdapting; return; }
    self.canvas.minimumZoomScale = MIN(visible.width / self.activeCrop.size.width, visible.height / self.activeCrop.size.height);
    if (resized) {
        self.previousCanvasSize = size; self.zoomGeneration++; self.smartZoomPending = NO;
        self.previousCanvasInset = self.canvas.contentInset;
        [self releasePointer];
        [self cancelTrackpadTouches];
        for (UIGestureRecognizer *gesture in [@[self.drag, self.hold, self.remoteScroll, self.remotePinch] arrayByAddingObjectsFromArray:self.tabletopGestures]) {
            BOOL enabled = gesture.enabled; gesture.enabled = NO; gesture.enabled = enabled;
        }
        [self.controls cancelSlideForLayoutChange];
    }
    BOOL restoringKeyboard = self.keyboardLayoutPending;
    if (restoringKeyboard) {
        self.keyboardLayoutPending = NO;
        ratio = self.keyboardLayoutRatio; center = self.keyboardLayoutCenter;
        [self applyViewportRatio:ratio center:center];
    } else if (resized) {
        if (self.smartZoomed) [self.canvas zoomToRect:self.smartWindow animated:NO];
        else [self applyViewportRatio:ratio center:center];
    }
    self.adaptingViewport = wasAdapting;
    if (!wasAdapting) {
        if ((resized || restoringKeyboard) && !self.smartZoomed) {
            // An intermediate keyboard/rotation size can make the intended
            // center unreachable. Keep that anchor rather than saving the
            // temporarily clamped offset as a new user pan.
            self.layoutZoomRatio = ratio; self.layoutCenter = center; self.layoutCrop = self.activeCrop;
        } else if (!savedViewportValid || self.smartZoomed) [self rememberLayoutViewport];
    }
    [self showDesktopVisibilityForViewportSize:visible];
    [self updateCursor];
}
- (void)prepareTabletopPad {
    self.tabletopPad = [UIView new]; self.tabletopPad.backgroundColor = UIColor.secondarySystemBackgroundColor;
    self.tabletopPad.layer.cornerRadius = 24; self.tabletopPad.hidden = YES;
    self.tabletopPad.accessibilityIdentifier = @"tabletop-trackpad";
    [self.view insertSubview:self.tabletopPad belowSubview:self.controls];
    self.tabletopLabel = [UILabel new]; self.tabletopLabel.numberOfLines = 0; self.tabletopLabel.textAlignment = NSTextAlignmentCenter;
    self.tabletopLabel.text = @"Trackpad\nTap to click · Hold to drag\nTwo fingers to scroll · Tap with two to right-click";
    self.tabletopLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody]; self.tabletopLabel.adjustsFontForContentSizeCategory = YES;
    self.tabletopLabel.textColor = UIColor.secondaryLabelColor; [self.tabletopPad addSubview:self.tabletopLabel];
    CompanionVNCTapGesture *tap = [[CompanionVNCTapGesture alloc] initWithTarget:self action:@selector(clickAt:)];
    tap.delegate = self;
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragAt:)]; pan.maximumNumberOfTouches = 1;
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(holdAt:)]; hold.minimumPressDuration = .35;
    [pan requireGestureRecognizerToFail:hold]; [pan requireGestureRecognizerToFail:tap];
    UIPanGestureRecognizer *scroll = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(scrollRemote:)];
    scroll.minimumNumberOfTouches = 2; scroll.maximumNumberOfTouches = 2;
    self.tabletopSecondaryTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(secondaryClickAt:)];
    self.tabletopSecondaryTap.numberOfTouchesRequired = 2;
    self.tabletopGestures = @[tap, pan, hold, scroll, self.tabletopSecondaryTap];
    for (UIGestureRecognizer *gesture in self.tabletopGestures) {
        gesture.delegate = self;
        [self.tabletopPad addGestureRecognizer:gesture];
    }
}
- (void)prepareTrackpadFeedback {
    self.trackpadFeedback = [[CompanionVNCTrackpadFeedback alloc] initWithSurface:self.canvas];
    self.trackpadFeedback.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view insertSubview:self.trackpadFeedback aboveSubview:self.cursorOverlay];
    [NSLayoutConstraint activateConstraints:@[
        [self.trackpadFeedback.leadingAnchor constraintEqualToAnchor:self.canvas.leadingAnchor],
        [self.trackpadFeedback.trailingAnchor constraintEqualToAnchor:self.canvas.trailingAnchor],
        [self.trackpadFeedback.topAnchor constraintEqualToAnchor:self.canvas.topAnchor],
        [self.trackpadFeedback.bottomAnchor constraintEqualToAnchor:self.canvas.bottomAnchor]]];
    self.tabletopFeedback = [[CompanionVNCTrackpadFeedback alloc] initWithSurface:self.tabletopPad];
    self.tabletopFeedback.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tabletopFeedback.frame = self.tabletopPad.bounds; [self.tabletopPad addSubview:self.tabletopFeedback];
    __weak CompanionVNCViewer *weak = self;
    for (CompanionVNCTrackpadFeedback *feedback in @[self.trackpadFeedback, self.tabletopFeedback]) {
        feedback.touchesAllowed = ^BOOL {
            CompanionVNCViewer *viewer = weak;
            return viewer && [viewer remotePointerInputAvailable]
                && viewer.login.hidden && !viewer.recoveryController && !viewer.presentedViewController;
        };
    }
    self.trackpadFeedback.touchActivityChanged = self.tabletopFeedback.touchActivityChanged = ^{
        CompanionVNCViewer *viewer = weak;
        if ([viewer remotePointerInputAvailable] && (viewer.trackpadFeedback.hasTouches || viewer.tabletopFeedback.hasTouches)
            && (viewer.trackpadMode || !viewer.tabletopPad.hidden) && !CGRectIsEmpty(viewer.activeCrop) && !CGRectIsNull(viewer.activeCrop)) {
            [viewer recordLocalPointer:[viewer trackpadPointer]];
        }
        [viewer updateCursor];
    };
    [self updateTrackpadFeedback];
}
- (void)setShowsTouchPoints:(BOOL)value { _showsTouchPoints = value; [self updateTrackpadFeedback]; if (self.isViewLoaded) [self updateCursor]; }
- (void)setTrackpadHapticsEnabled:(BOOL)value { _trackpadHapticsEnabled = value; [self updateTrackpadFeedback]; }
- (void)updateTrackpadFeedback {
    BOOL ready = self.foreground && !self.exited && !self.inputInactive && !self.restoreViewportPending && !self.checkingResume && self.session.connected
        && self.login.hidden && !self.recoveryController;
    self.trackpadFeedback.showsTouchPoints = self.showsTouchPoints;
    self.tabletopFeedback.showsTouchPoints = self.showsTouchPoints;
    self.trackpadFeedback.hapticsEnabled = self.trackpadHapticsEnabled;
    self.tabletopFeedback.hapticsEnabled = self.trackpadHapticsEnabled;
    // Pointer uses the same passive finger feedback at the touched location.
    // Video-free input remains a trackpad even if a direct caller changes mode.
    self.trackpadFeedback.active = ready && (self.trackpadMode || !self.inputOnly) && !self.canvas.hidden;
    self.tabletopFeedback.active = ready && !self.tabletopPad.hidden;
}
- (void)cancelTrackpadTouches { [self.trackpadFeedback cancelTouches]; [self.tabletopFeedback cancelTouches]; }
- (CompanionVNCTrackpadFeedback *)feedbackForGesture:(UIGestureRecognizer *)gesture {
    return gesture.view == self.tabletopPad ? self.tabletopFeedback : self.trackpadFeedback;
}
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
- (void)cancelGesturesForVideoLossInSession:(id<CompanionDesktopSession>)session {
    if (session != self.session) return;
    // The session's barrier already owns remote releases. Retire the
    // recognizers locally so a continuing touch cannot press again.
    self.pointerHeld = NO;
    [self retirePointerForControlSequence];
}
#endif
- (void)retirePointerForMenu {
    if (self.retiringPointerGestures) return;
    self.retiringPointerGestures = YES;
    [self releasePointer]; [self cancelTrackpadTouches];
    NSArray *gestures = self.drag ? [@[self.click, self.secondaryTap, self.drag, self.hold, self.remoteScroll, self.remotePinch]
        arrayByAddingObjectsFromArray:self.tabletopGestures ?: @[]] : @[];
    for (UIGestureRecognizer *gesture in gestures) {
        BOOL enabled = gesture.enabled; gesture.enabled = NO; gesture.enabled = enabled;
    }
    self.retiringPointerGestures = NO;
}
- (void)retirePointerForControlSequence {
    self.preservingAcceptedGestures = YES;
    [self retirePointerForMenu];
    self.preservingAcceptedGestures = NO;
}
- (void)presentViewController:(UIViewController *)controller animated:(BOOL)animated completion:(void (^)(void))completion {
    [self retirePointerForMenu]; [super presentViewController:controller animated:animated completion:completion];
}
- (BOOL)localMonitorLayoutAvailable {
    if (self.framebufferSize.height <= 0 || self.displayAspect <= 0) return NO;
    CGFloat aspect = self.framebufferSize.width / self.framebufferSize.height;
    return fabs(aspect - self.displayAspect) / self.displayAspect < .03;
}
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
// A protected mirror always carries just the main image. After switching to
// Standard, keep the aggregate stream so choosing another crop is immediate.
- (void)selectMirrorMonitor:(NSDictionary *)action {
    if (![self displayChangeAllowed] || !self.currentFrameReady || self.presentedViewController
        || ![action[@"monitorOwner"] isEqual:self.session.connectionIdentifier]) return;
    NSDictionary *target = action[@"monitorTarget"];
    BOOL main = [target[@"main"] boolValue], all = [target[@"all"] boolValue];
    BOOL video = self.protectedVideo != nil;
    NSArray *views = video ? self.session.desktopDisplayLayout[@"monitors"] : self.displayViews;
    NSDictionary *display = [CompanionVNCDisplayPicker displayForTarget:target inDisplays:views];
    if (views.count < 2 || (!all && !display) || (video && main)
        || (!video && (!self.displayHandoff.monitorTarget || ![self localMonitorLayoutAvailable]))) return;
    if (!video && [self.selectedDisplay[@"id"] unsignedIntValue] == [display[@"id"] unsignedIntValue]) return;
    if (!video && !main) {
        [self retirePointerForMenu];
        self.displayHandoff.monitorTarget = target;
        [self selectDisplay:display];
        [self.keyFeedback feedback:@"selection"];
        return;
    }
    if (!self.connectHandler || ![self.credentialState loginForResume]) return;
    [self retirePointerForMenu];
    BOOL files = self.filesTransferActiveHandler && self.filesTransferActiveHandler();
    NSString *message = main ? @"Mac Companion will reconnect and try High Performance. If unavailable, it will use Standard."
        : @"Mac Companion will reconnect using Standard to show this view.";
    if (files) message = [message stringByAppendingString:@" File transfers using this connection will stop."];
    UIAlertController *alert = [self displayConfirmation:CompanionVNCDisplayConfirmationSwitchMode preset:0
        title:[NSString stringWithFormat:@"Switch to %@?", action[@"title"]] message:message action:@"Switch & Reconnect"];
    self.displayConfirmation.monitorTarget = target;
    self.displayConfirmation.warnedFiles = files;
    [self presentViewController:alert animated:YES completion:nil];
}
#endif
- (void)selectMonitor:(NSDictionary *)action {
    // The menu is a snapshot. Never apply a stale stream choice as a local crop.
    if (self.inputOnly || self.restoreViewportPending || self.displayHandoff.active
        || [self.session.diagnosticCounters[@"layoutVirtual"] boolValue]) return;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (action[@"monitorTarget"]) { [self selectMirrorMonitor:action]; return; }
    if (self.protectedVideo || self.displayHandoff.monitorTarget) return;
#endif
    NSArray *displays = self.session.desktopDisplayLayout[@"views"];
    BOOL streaming = displays.count > 0;
    if (streaming != [action[@"streaming"] boolValue] || (!streaming && ![self localMonitorLayoutAvailable])) return;
    if (!streaming) {
        if (!self.currentFrameReady || self.inputInactive || self.checkingResume) return;
        displays = self.displayViews;
    }
    NSNumber *displayID = action[@"displayID"];
    NSDictionary *selected = nil;
    for (NSDictionary *d in displays) if ([d[@"id"] isEqual:displayID]) { selected = d; break; }
    if (displays.count < 2 || !displayID || (displayID.unsignedIntValue && !selected)) return;
    [self retirePointerForMenu];
    self.initialDisplayApplied = YES; self.restoredDisplayID = nil;
    BOOL changed = [self.selectedDisplay[@"id"] unsignedIntValue] != displayID.unsignedIntValue;
    if (streaming) {
        if (self.currentFrameReady && [self applyStreamDisplay:displayID]) {
            if (changed) [self.keyFeedback feedback:@"selection"];
        } else {
            self.displaySelectionRejections++;
            self.displaySelectionRejectMask = (!self.foreground || self.exited ? 1 : 0)
                | (self.inputInactive || self.inputOnly || self.textReview ? 2 : 0)
                | (self.restoreViewportPending || self.checkingResume ? 4 : 0)
                | (self.pendingDesktopSizePreset || self.pendingStreamDisplayID ? 8 : 0)
                | (self.session.localPointerInteractionActive ? 16 : 0)
                | (!self.session.desktopSizeAvailable ? 32 : 0);
            self.displayNoticeUntil = NSProcessInfo.processInfo.systemUptime + 4;
            self.status.text = @"Display could not be changed right now. Try again in a moment."; self.status.hidden = NO;
            [self updateStatusPresentation]; [self updateCursorDiagnostics];
        }
    } else {
        [self selectDisplay:selected];
        if (changed) [self.keyFeedback feedback:@"selection"];
        if (self.displaySelectionHandler) self.displaySelectionHandler(selected[@"id"]);
    }
}
- (void)chooseInputMode { [self showInputMenu]; }
- (void)setTrackpadModeEnabled:(BOOL)enabled {
    [self releasePointer]; [self cancelTrackpadTouches];
    // Cancel recognizers in progress before switching coordinate systems.
    for (UIGestureRecognizer *gesture in [@[self.drag, self.hold, self.remoteScroll, self.remotePinch] arrayByAddingObjectsFromArray:self.tabletopGestures]) {
        BOOL enabled = gesture.enabled; gesture.enabled = NO; gesture.enabled = enabled;
    }
    self.controls.trackpad = enabled;
    if (self.inputModeHandler) self.inputModeHandler(enabled);
    self.trackpadMode = enabled; self.scrollRemainder = 0;
    [self updateTrackpadFeedback];
    self.remoteScroll.enabled = enabled;
    self.canvas.panGestureRecognizer.minimumNumberOfTouches = enabled ? 3 : 2;
    [self.pan setTitle:enabled ? @"Trackpad ▾" : @"Pointer ▾" forState:UIControlStateNormal];
    [self updateCursor];
}
- (CGPoint)trackpadPointer {
    CGPoint p = self.cursorPositionKnown ? self.cursorPosition : CGPointMake(CGRectGetMidX(self.activeCrop), CGRectGetMidY(self.activeCrop));
    p.x = MAX(CGRectGetMinX(self.activeCrop), MIN(CGRectGetMaxX(self.activeCrop) - 1, p.x));
    p.y = MAX(CGRectGetMinY(self.activeCrop), MIN(CGRectGetMaxY(self.activeCrop) - 1, p.y));
    return p;
}
- (BOOL)pointerForGesture:(UIGestureRecognizer *)gesture point:(CGPoint *)p {
    if (![self remotePointerInputAvailable]) return NO;
    if (CGRectIsNull(self.activeCrop) || CGRectIsEmpty(self.activeCrop)) { self.session.localPointerInteractionActive = NO; return NO; }
    self.session.localPointerInteractionActive = gesture.state == UIGestureRecognizerStateBegan || gesture.state == UIGestureRecognizerStateChanged;
    if (!self.trackpadMode && gesture.view != self.tabletopPad) return CompanionVNCPointerPoint(self.activeCrop, [gesture locationInView:self.image], self.pointerHeld, p);
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.trackpadOrigin = [self trackpadPointer]; self.trackpadTranslation = CGPointZero;
        self.cursorFollowingSuspended = NO;
    }
    CGPoint delta = CGPointZero;
    if ([gesture isKindOfClass:UIPanGestureRecognizer.class]) delta = [(UIPanGestureRecognizer *)gesture translationInView:gesture.view ?: self.canvas];
    else if ([gesture isKindOfClass:UILongPressGestureRecognizer.class]) {
        // The overlay's origin stays fixed when auto-follow scrolls the canvas.
        CGPoint location = [gesture locationInView:gesture.view == self.tabletopPad ? self.tabletopPad : self.cursorOverlay];
        if (gesture.state == UIGestureRecognizerStateBegan) self.holdOrigin = location;
        delta = CGPointMake(location.x - self.holdOrigin.x, location.y - self.holdOrigin.y);
    }
    CGPoint step = CGPointMake(delta.x - self.trackpadTranslation.x, delta.y - self.trackpadTranslation.y);
    self.trackpadTranslation = delta;
    CGFloat velocity = 0;
    if ([gesture isKindOfClass:UIPanGestureRecognizer.class]) { CGPoint v = [(UIPanGestureRecognizer *)gesture velocityInView:gesture.view ?: self.canvas]; velocity = hypot(v.x, v.y); }
    CGFloat backing = [self.displayLayout[@"backingScale"] doubleValue];
    if (!isfinite(backing) || backing < 1 || backing > 4) backing = 2;
    CGFloat speed = isfinite(self.pointerSpeed) && self.pointerSpeed > 0 ? MAX(.5, MIN(3, self.pointerSpeed)) : 1.5;
    BOOL tuned = self.inputOnly && self.trackpadPrecisionAndReach && [gesture isKindOfClass:UIPanGestureRecognizer.class];
    CGFloat gain = backing * speed * CompanionVNCTrackpadResponse(velocity, tuned);
    CGPoint local = CGPointMake(self.trackpadOrigin.x - self.activeCrop.origin.x + step.x * gain,
                               self.trackpadOrigin.y - self.activeCrop.origin.y + step.y * gain);
    BOOL valid = CompanionVNCPointerPoint(self.activeCrop, local, true, p);
    if (valid) {
        // Precision & Reach must retain motion smaller than one remote pixel.
        // Keep the origin within the crop so reversing at an edge responds immediately.
        self.trackpadOrigin = tuned
            ? CGPointMake(self.activeCrop.origin.x + MAX(0, MIN(self.activeCrop.size.width - 1, local.x)),
                          self.activeCrop.origin.y + MAX(0, MIN(self.activeCrop.size.height - 1, local.y)))
            : *p;
    }
    return valid;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    // A fresh frame can arrive between touch-down and recognition. Local
    // scroll-view zoom has its own delegate and stays available.
    if (self.inlineReturnPending || self.inputInactive || !self.foreground) return NO;
    // The canvas and tabletop tap recognizers see the first touch even if it
    // becomes a drag or a pinch. Keep that touch in the original gesture.
    [self hideDesktopRotationShortcut];
    return YES;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldRequireFailureOfGestureRecognizer:(UIGestureRecognizer *)other {
    return gesture == self.secondaryTap && other == self.smartTap && !self.inputOnly;
}
- (void)clickAt:(UIGestureRecognizer *)gesture { [self clickAt:gesture mask:1]; }
- (void)secondaryClickAt:(UITapGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateRecognized || self.textReview || self.presentedViewController
        || self.recoveryController || !self.login.hidden) return;
    [self clickAt:gesture mask:4];
}
- (void)clickAt:(UIGestureRecognizer *)gesture mask:(NSInteger)mask {
    if (![self remotePointerInputAvailable]) return;
    CGPoint p;
    if (self.trackpadMode || gesture.view == self.tabletopPad) { if (CGRectIsNull(self.activeCrop) || CGRectIsEmpty(self.activeCrop)) return; p = [self trackpadPointer]; }
    else if (!CompanionVNCPointerPoint(self.activeCrop, [gesture locationInView:self.image], false, &p)) return;
    if ([self clickPointer:p mask:mask]) {
        CompanionVNCTrackpadFeedback *feedback = [self feedbackForGesture:gesture];
        [feedback clickAtPoint:[gesture locationInView:feedback]];
    }
}
- (BOOL)clickPointer:(CGPoint)p mask:(NSInteger)mask {
    if (!self.session.ordinaryControlInputAvailable) return NO;
    if (!self.foreground || self.exited || self.inputInactive || self.restoreViewportPending || self.checkingResume || ![self.session tryClickX:p.x y:p.y mask:mask]) {
        self.status.hidden = NO; self.status.text = @"Click not sent. Wait for your Mac to resume."; [self updateStatusPresentation]; return NO;
    }
    [self recordLocalPointer:p]; [self updateCursor]; [self pulseCursor];
    return YES;
}
- (void)dragAt:(UIPanGestureRecognizer *)gesture {
    if (![self remotePointerInputAvailable]) return;
    CGPoint p; if (![self pointerForGesture:gesture point:&p]) { [self releasePointer]; return; }
    if (gesture.state == UIGestureRecognizerStateBegan || gesture.state == UIGestureRecognizerStateChanged) [self followTrackpadPointer:p];
    [self sendPointer:p mask:0];
}
- (void)holdAt:(UILongPressGestureRecognizer *)gesture {
    if (![self remotePointerInputAvailable]) return;
    if (gesture.state != UIGestureRecognizerStateBegan && !self.pointerHeld) return;
    CGPoint p; if (![self pointerForGesture:gesture point:&p]) { [self releasePointer]; return; }
    BOOL held = gesture.state == UIGestureRecognizerStateBegan || gesture.state == UIGestureRecognizerStateChanged;
    if (held) [self followTrackpadPointer:p];
    self.lastPointer = p; self.pointerHeld = held; [self sendPointer:p mask:held ? 1 : 0];
    [[self feedbackForGesture:gesture] setDragging:held && self.foreground && !self.exited && !self.inputInactive && !self.restoreViewportPending && !self.checkingResume && self.session.connected];
}
- (void)pinchRemote:(UIPinchGestureRecognizer *)gesture {
    if (self.preservingAcceptedGestures || ![self remotePointerInputAvailable]) return;
    if (gesture.state == UIGestureRecognizerStateEnded) {
        if (self.magnificationActive) [self.session endMagnification];
        self.magnificationActive = NO; return;
    }
    if (gesture.state == UIGestureRecognizerStateCancelled || gesture.state == UIGestureRecognizerStateFailed
        || !self.inputOnly || !self.foreground || self.exited || self.inputInactive || self.restoreViewportPending || self.checkingResume || !self.session.connected) {
        [self.session cancelNativeGestures]; self.magnificationActive = NO; return;
    }
    if (gesture.state == UIGestureRecognizerStateBegan) {
        [self releasePointer];
        if (CGRectIsNull(self.activeCrop) || CGRectIsEmpty(self.activeCrop)) return;
        CGPoint anchor = [self trackpadPointer];
        self.magnificationActive = [self.session beginMagnificationX:anchor.x y:anchor.y];
        if (!self.magnificationActive && !self.session.nativeMagnificationSupported) {
            self.status.hidden = NO; self.status.text = @"Native pinch is unavailable for this connection."; [self updateStatusPresentation];
        }
    }
    // UIPinch scale is relative to its last reset. Use incremental magnification,
    // keeping the Mac cursor anchor fixed and rejecting invalid recognizer values.
    double scale = gesture.scale; gesture.scale = 1;
    if (!self.magnificationActive) return;
    if (!isfinite(scale) || scale <= 0 || fabs(scale - 1) > .5
        || (scale != 1 && ![self.session changeMagnification:scale - 1])) {
        [self.session cancelNativeGestures]; self.magnificationActive = NO;
    }
}
- (void)scrollRemote:(UIPanGestureRecognizer *)gesture {
    if (self.preservingAcceptedGestures || ![self remotePointerInputAvailable]) return;
    BOOL ended = gesture.state == UIGestureRecognizerStateEnded;
    if (gesture.state == UIGestureRecognizerStateCancelled || gesture.state == UIGestureRecognizerStateFailed
        || CGRectIsNull(self.activeCrop) || CGRectIsEmpty(self.activeCrop)
        || !self.foreground || self.exited || self.inputInactive || self.restoreViewportPending || self.checkingResume || !self.session.connected) {
        [self.session cancelNativeGestures]; self.scrollingActive = NO; self.scrollUsesNative = NO; self.scrollGestureActive = NO; self.scrollRemainder = 0; self.scrollFraction = CGPointZero; return;
    }
    if (gesture.state == UIGestureRecognizerStateBegan) {
        [self releasePointer]; self.scrollRemainder = 0; self.scrollFraction = CGPointZero; self.scrollGestureActive = YES;
        self.scrollUsesNative = self.session.nativeScrollingSupported;
        if (self.scrollUsesNative) {
            CGPoint anchor = [self trackpadPointer];
            self.scrollingActive = [self.session beginScrollX:anchor.x y:anchor.y];
        }
    }
    if (!self.scrollGestureActive) return;
    CGPoint delta = [gesture translationInView:gesture.view ?: self.canvas];
    [gesture setTranslation:CGPointZero inView:gesture.view ?: self.canvas];
    if (!isfinite(delta.x) || !isfinite(delta.y)) {
        [self.session cancelNativeGestures]; self.scrollingActive = NO; self.scrollGestureActive = NO; self.scrollRemainder = 0; self.scrollFraction = CGPointZero; return;
    }
    CGFloat speed = isfinite(self.scrollSpeed) ? MAX(.25, MIN(4, self.scrollSpeed)) : 1;
    if (self.scrollUsesNative) {
        // Mac point deltas, independent of local image zoom or Retina scale.
        // A single bounded packet carries the full two-axis update, not many ticks.
        double x = MAX(-2048, MIN(2048, delta.x * 3 * speed + self.scrollFraction.x));
        double y = MAX(-2048, MIN(2048, delta.y * 3 * speed + self.scrollFraction.y));
        double dx = round(x), dy = round(y);
        // CG point fields are whole points. Carry fractions to the next update
        // so slow movement is neither lost nor rounded up on every sample.
        self.scrollFraction = CGPointMake(x - dx, y - dy);
        if (self.scrollingActive && (dx != 0 || dy != 0) && ![self.session changeScrollX:dx y:dy]) {
            [self.session cancelNativeGestures]; self.scrollingActive = NO;
        }
        if (ended) { if (self.scrollingActive) [self.session endScroll]; self.scrollingActive = NO; self.scrollUsesNative = NO; self.scrollGestureActive = NO; }
        return;
    }
    // Unknown hosts keep standard RFB wheel input. Never guess an extension.
    self.scrollRemainder = MAX(-48, MIN(48, self.scrollRemainder + delta.y * speed));
    NSInteger steps = (NSInteger)(fabs(self.scrollRemainder) / 6);
    NSInteger mask = self.scrollRemainder > 0 ? 8 : 16;
    for (NSInteger i = 0; i < steps; i++) { CGPoint p = [self trackpadPointer]; [self sendPointer:p mask:mask]; [self sendPointer:p mask:0]; }
    self.scrollRemainder -= steps * 6 * (self.scrollRemainder > 0 ? 1 : -1);
    if (ended) { self.scrollRemainder = 0; self.scrollGestureActive = NO; }
}
- (void)sendPointer:(CGPoint)point mask:(NSInteger)mask {
    if (![self remotePointerInputAvailable]) return;
    [self recordLocalPointer:point]; [self updateCursor];
    [self.session pointerX:point.x y:point.y mask:mask];
}
- (void)followTrackpadPointer:(CGPoint)point {
    if (![self remotePointerInputAvailable] || self.inputOnly || !self.followCursorEnabled || (!self.trackpadMode && !self.tabletop) || self.cursorFollowingSuspended
        || !self.foreground || self.exited || self.inputInactive || self.restoreViewportPending || self.checkingResume || !self.login.hidden
        || self.presentedViewController || self.canvas.dragging || self.canvas.decelerating || self.canvas.zooming
        || self.canvas.zoomScale <= self.canvas.minimumZoomScale * 1.01) return;
    CGPoint local = CGPointZero;
    if (!self.hasRenderedDesktop || !CompanionVNCCursorLocalPoint(self.activeCrop, point, &local)) return;
    CGPoint anchor = [self.image convertPoint:local toView:self.canvas];
    CGRect visible = [self canvasViewportBounds];
    CGPoint offset = CompanionVNCFollowOffset(self.canvas.contentSize, visible, anchor);
    offset.x -= self.canvas.contentInset.left; offset.y -= self.canvas.contentInset.top;
    offset = [self clampedCanvasOffset:offset];
    if (CGPointEqualToPoint(offset, self.canvas.contentOffset)) return;
    self.smartZoomed = NO; self.smartZoomPending = NO; self.zoomGeneration++;
    // Gesture-paced offset updates avoid queued animations and idle timers.
    [self.canvas setContentOffset:offset animated:NO];
}
- (NSDictionary *)cursorDiagnosticFlags {
    return @{@"hostShapeAvailable": @(self.remoteCursorImage != nil), @"positionKnown": @(self.cursorPositionKnown),
        @"hostPositionKnown": @(self.hostCursorPositionKnown), @"localAimPinned": @(self.localAimPinned),
        @"singlePersistentCursor": @YES, @"localControlActive": @([self localPointerContactActive]),
        @"hostPositionsAdopted": @(self.hostPositionsAdopted), @"hostPositionsFiltered": @(self.hostPositionsFiltered),
        @"indicatorShown": @(!self.cursorIndicator.hidden && !self.cursorOverlay.hidden),
        @"usesFallback": @(!self.cursorIndicator.hidden && !self.cursorOverlay.hidden && self.remoteCursorImage == nil),
        @"foreground": @(self.foreground), @"inputInactive": @(self.inputInactive),
        @"checkingResume": @(self.checkingResume), @"restoringViewport": @(self.restoreViewportPending),
        @"controlMenuOpen": @(self.controls.menuOpen), @"modalPresented": @(self.presentedViewController != nil),
        @"pendingDisplayChange": @(self.pendingStreamDisplayID != nil || self.pendingDesktopSizePreset != 0),
        @"displaySelectionRejections": @(self.displaySelectionRejections), @"displaySelectionRejectMask": @(self.displaySelectionRejectMask)};
}
- (void)updateCursorDiagnostics {
    NSDictionary *flags = [self cursorDiagnosticFlags];
    if ([flags isEqual:self.diagnosticFlags]) return;
    self.diagnosticFlags = flags; [self scheduleCursorDiagnostics];
}
- (void)scheduleCursorDiagnostics {
    if (!self.diagnosticHandler || self.diagnosticScheduled) return;
    self.diagnosticScheduled = YES;
    NSUInteger generation = self.diagnosticGeneration;
    __weak CompanionVNCViewer *weak = self; __weak id<CompanionDesktopSession> owner = self.session;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        CompanionVNCViewer *strong = weak;
        if (!strong || strong.session != owner || strong.diagnosticGeneration != generation) return;
        strong.diagnosticScheduled = NO;
        [strong reportDiagnostics:strong.latestCounters];
    });
}
- (void)invalidateCursorPosition {
    self.hostCursorPositionKnown = NO; [self updateCursor];
}
- (void)clearCursor {
    self.cursorPositionKnown = NO; self.hostCursorPositionKnown = NO; self.localAimPinned = NO;
    [self.localPointerTargets removeAllObjects]; self.hostPositionsAdopted = 0; self.hostPositionsFiltered = 0; self.lastLocalPointerInputAt = 0;
    self.remoteCursorImage = nil; self.cursorHotspot = CGPointZero;
    [self updateCursor];
}
// Wire coordinates are integral. Retain only bounded, ephemeral replay targets;
// neither these coordinates nor their history enter diagnostics or persistence.
- (NSValue *)pointerTargetKey:(CGPoint)point {
    return [NSValue valueWithCGPoint:CGPointMake((NSInteger)point.x,(NSInteger)point.y)];
}
- (void)rememberPointerTarget:(CGPoint)point {
    if (!isfinite(point.x) || !isfinite(point.y)) return;
    if (!self.localPointerTargets) self.localPointerTargets = [NSMutableOrderedSet new];
    NSValue *key = [self pointerTargetKey:point];
    [self.localPointerTargets removeObject:key]; [self.localPointerTargets addObject:key];
    if (self.localPointerTargets.count > 512) [self.localPointerTargets removeObjectAtIndex:0];
}
- (void)recordLocalPointer:(CGPoint)point {
    self.lastLocalPointerInputAt = NSProcessInfo.processInfo.systemUptime;
    if (self.cursorPositionKnown) [self rememberPointerTarget:self.cursorPosition];
    [self rememberPointerTarget:point];
    self.cursorPosition = point; self.cursorPositionKnown = YES; self.localAimPinned = YES;
}
- (BOOL)localPointerContactActive {
    return self.trackpadFeedback.hasTouches || self.tabletopFeedback.hasTouches
        || self.session.localPointerInteractionActive || self.pointerHeld;
}
- (void)receivedCursor:(UIImage *)image hotspot:(CGPoint)hotspot position:(CGPoint)position known:(BOOL)known {
    self.remoteCursorImage = image; self.cursorHotspot = hotspot;
    if (known) {
        self.hostCursorPosition = position; self.hostCursorPositionKnown = YES;
        BOOL echo = self.cursorPositionKnown && ![[self pointerTargetKey:position] isEqual:[self pointerTargetKey:self.cursorPosition]]
            && [self.localPointerTargets containsObject:[self pointerTargetKey:position]];
        BOOL ready = self.foreground && !self.exited && !self.inputInactive && !self.checkingResume
            && !self.restoreViewportPending && self.login.hidden && !self.recoveryController
            && !self.presentedViewController && !self.textReview;
        BOOL settled = self.lastLocalPointerInputAt <= 0 || NSProcessInfo.processInfo.systemUptime - self.lastLocalPointerInputAt >= .2;
        BOOL inView = !(self.trackpadMode || self.tabletop) || CGRectContainsPoint(self.activeCrop,position);
        BOOL seed = !self.localAimPinned && (!self.login.hidden || !self.hasDesktopContent)
            && self.foreground && !self.exited && !self.inputInactive;
        if (![self localPointerContactActive] && (seed || (ready && settled && inView && !echo))) {
            // One source of truth: rendering and the next click change together.
            // This is an observation heuristic, never an input acknowledgement.
            self.cursorPosition = position; self.cursorPositionKnown = YES; self.hostPositionsAdopted++;
        } else self.hostPositionsFiltered++;
    }
    [self updateCursor]; [self scheduleCursorDiagnostics];
}
- (void)updateCursor {
    BOOL ready = self.foreground && !self.exited && !self.inputInactive && !self.checkingResume
        && !self.restoreViewportPending && !self.inputOnly && self.login.hidden && !self.recoveryController && self.hasRenderedDesktop;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    // Protected video includes the Mac's pointer. Keep the local target
    // for input and viewport following, but never put an arrow over it.
    if (self.protectedVideo) ready = NO;
#endif
    CGPoint local = CGPointZero;
    CGPoint position = self.cursorPosition;
    BOOL known = self.cursorPositionKnown;
    if (!ready || !known || !CompanionVNCCursorLocalPoint(self.activeCrop,position,&local)) {
        self.cursorIndicator.hidden = YES; [self.cursorIndicator.layer removeAllAnimations]; [self updateCursorDiagnostics]; return;
    }
    CGPoint anchor = [self.image convertPoint:local toView:self.cursorOverlay];
    UIImage *shape = self.remoteCursorImage;
    CGRect bounds = CompanionVNCCursorScreenRect(anchor, shape ? shape.size : CGSizeMake(20,28),
        shape ? self.cursorHotspot : CGPointMake(1,1), shape ? self.canvas.zoomScale : 1);
    self.cursorIndicator.hidden = CGRectIsNull(bounds) || !CGRectContainsPoint(self.cursorOverlay.bounds,anchor);
    if (self.cursorIndicator.hidden) { [self updateCursorDiagnostics]; return; }
    self.cursorIndicator.alpha = 1;
    self.cursorIndicator.frame = bounds; self.cursorImage.frame = self.cursorIndicator.bounds;
    self.cursorImage.image = shape; self.cursorImage.hidden = shape == nil; self.fallbackCursor.hidden = shape != nil;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    self.fallbackCursor.frame = self.cursorIndicator.bounds; [CATransaction commit];
    [self updateCursorDiagnostics];
}
- (void)pulseCursor {
    if (self.cursorIndicator.hidden || !self.showsTouchPoints || UIAccessibilityIsReduceMotionEnabled()) return;
    CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
    pulse.fromValue = @.5; pulse.toValue = @1; pulse.duration = .18;
    [self.cursorIndicator.layer addAnimation:pulse forKey:@"local-click"];
}
- (void)cancelTapRecognizer:(UIGestureRecognizer *)recognizer {
    BOOL enabled = recognizer.enabled; recognizer.enabled = NO; recognizer.enabled = enabled;
}
- (void)cancelPendingTaps {
    [self cancelTapRecognizer:self.secondaryTap]; [self cancelTapRecognizer:self.smartTap];
    [self cancelTapRecognizer:self.tabletopSecondaryTap];
}
- (void)releasePointer {
    self.session.localPointerInteractionActive = NO;
    [self cancelPendingTaps];
    [self.trackpadFeedback setDragging:NO]; [self.tabletopFeedback setDragging:NO];
    // Completed gestures can still have accepted deltas/End awaiting transport.
    // A new gesture must not discard that prefix after a shortcut was canceled.
    if (!self.preservingAcceptedGestures && (self.magnificationActive || self.scrollingActive || self.scrollGestureActive)) [self.session cancelNativeGestures];
    self.magnificationActive = NO;
    self.scrollingActive = NO; self.scrollUsesNative = NO; self.scrollGestureActive = NO; self.scrollRemainder = 0; self.scrollFraction = CGPointZero;
    if (self.pointerHeld) [self.session pointerX:self.lastPointer.x y:self.lastPointer.y mask:0];
    self.pointerHeld = NO;
}
- (void)smartZoom:(UITapGestureRecognizer *)gesture { [self smartZoomAt:[gesture locationInView:self.image]]; }
- (void)smartZoomAt:(CGPoint)point {
    if (self.smartZoomed || self.smartZoomPending || self.canvas.zoomScale > self.canvas.minimumZoomScale * 1.01) {
        [self fitDesktop]; [self showDesktopVisibilityBadge]; return;
    }
    CGPoint remote = CGPointZero;
    if (!CompanionVNCPointerPoint(self.activeCrop, point, false, &remote)) return;
    NSUInteger generation = ++self.zoomGeneration; CGSize pixels = self.framebufferSize;
    self.smartZoomPending = YES;
    __weak CompanionVNCViewer *weak = self;
    void (^reply)(CGRect) = ^(CGRect window) {
        CompanionVNCViewer *strong = weak;
        if (!strong || generation != strong.zoomGeneration || !CGSizeEqualToSize(pixels, strong.framebufferSize)) return;
        strong.smartZoomPending = NO;
        CGRect local = CompanionVNCWindowInCrop(strong.activeCrop, window);
        CGFloat windowZoom = CGRectIsNull(local) ? 0 : MIN(strong.canvas.bounds.size.width / local.size.width, strong.canvas.bounds.size.height / local.size.height);
        if (windowZoom <= strong.canvas.minimumZoomScale * 1.01) {
            local = CompanionVNCSmartZoomRect(strong.activeCrop.size, strong.canvas.bounds.size, point,
                strong.canvas.minimumZoomScale, strong.canvas.maximumZoomScale);
        }
        if (CGRectIsNull(local)) return;
        strong.smartZoomed = YES; strong.smartWindow = local;
        [strong.canvas zoomToRect:local animated:YES];
        [strong showDesktopVisibilityBadge];
    };
    if (self.windowBoundsHandler) self.windowBoundsHandler(remote, pixels, reply);
    else reply(CGRectNull);
}
- (void)updateKeyboardButton {
    [self updateTrackpadTip];
    if (self.remoteControls) { [self.remoteControls keyboardFocused:self.input.isFirstResponder]; return; }
    BOOL active = self.input.isFirstResponder;
    UIImage *symbol = [UIImage systemImageNamed:active ? @"keyboard.chevron.compact.down" : @"keyboard"];
    [self.keyboardButton setImage:symbol forState:UIControlStateNormal];
    self.keyboardButton.accessibilityLabel = active ? @"Hide Keyboard" : @"Show Keyboard";
    self.keyboardButton.accessibilityHint = active ? @"Dismiss the keyboard and restore the desktop view." : @"Open the keyboard to type on your Mac.";
}
- (void)keyboard { [self toggleKeyboardWithFeedback:YES]; }
- (void)toggleKeyboardWithFeedback:(BOOL)feedback {
    if (self.textReview || self.inlineReturnPending) return;
    BOOL before = self.input.isFirstResponder;
    if (before) [self.input resignFirstResponder]; else [self.input becomeFirstResponder];
    [self updateKeyboardButton];
    if (feedback && before != self.input.isFirstResponder) [self.keyFeedback feedback:@"selection"];
}
- (void)textViewDidBeginEditing:(UITextView *)textView { if (textView == self.input) [self updateKeyboardButton]; }
- (void)textViewDidEndEditing:(UITextView *)textView { if (textView == self.input) [self updateKeyboardButton]; }
- (void)keyboardFrame:(NSNotification *)notification {
    if (self.textReview) return;
    if (!self.view.window) return;
    // A fold/rotation may already have changed the canvas bounds when UIKit
    // delivers this notification. Flushing layout can clamp its live offset or
    // change the fit scale before zoom restoration finishes. Keep the last
    // stable semantic viewport, including genuine user zoom/pan, for this crop.
    CGRect savedCrop = self.layoutCrop;
    CGFloat savedRatio = self.layoutZoomRatio;
    CGPoint savedCenter = self.layoutCenter;
    [self.view layoutIfNeeded];
    CGRect keyboard = [self.view convertRect:[notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    CGRect intersection = CGRectIntersection(self.view.bounds, keyboard);
    BOOL docked = !CGRectIsNull(intersection) && !CGRectIsEmpty(intersection)
        && CGRectGetMaxY(keyboard) >= CGRectGetMaxY(self.view.bounds) - 1 && intersection.size.width >= self.view.bounds.size.width * .8;
    CGFloat overlap = docked ? MAX(0, intersection.size.height - self.view.safeAreaInsets.bottom) : 0;
    BOOL valid = self.login.hidden && !CGRectIsNull(self.activeCrop) && !CGRectIsEmpty(self.activeCrop) && self.canvas.minimumZoomScale > 0;
    if (valid && overlap != self.keyboardOverlap) {
        BOOL savedViewportValid = savedRatio > 0 && CGRectEqualToRect(savedCrop, self.activeCrop);
        CGFloat ratio = savedViewportValid ? savedRatio : self.canvas.zoomScale / self.canvas.minimumZoomScale;
        CGPoint center = savedViewportValid ? savedCenter : [self viewportCenter];
        if (overlap > 0 && self.keyboardOverlap == 0) {
            self.keyboardViewportSaved = YES; self.keyboardSavedCrop = self.activeCrop;
            self.keyboardSavedRatio = ratio; self.keyboardSavedCenter = center;
        } else if (overlap == 0 && self.keyboardViewportSaved) {
            if (CGRectEqualToRect(self.keyboardSavedCrop, self.activeCrop)) { ratio = self.keyboardSavedRatio; center = self.keyboardSavedCenter; }
            self.keyboardViewportSaved = NO;
        }
        self.keyboardLayoutPending = YES; self.keyboardLayoutRatio = ratio; self.keyboardLayoutCenter = center;
    }
    self.keyboardOverlap = overlap;
    self.canvasFullscreenBottom.constant = -overlap;
    self.toolbarBottom.constant = -DesktopToolbarBottomMargin - overlap;
    self.controls.bottomInset = DesktopToolbarBottomMargin + overlap; [self.controls setNeedsLayout];
    NSTimeInterval duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    UIViewAnimationOptions curve = (UIViewAnimationOptions)[notification.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue] << 16;
    [UIView animateWithDuration:duration delay:0 options:curve | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{ [self.view layoutIfNeeded]; } completion:nil];
    [self updateKeyboardButton];
}
- (void)textViewDidChange:(UITextView *)textView {
    if (textView.markedTextRange || !textView.text.length) return;
    [self.remoteControls typeText:textView.text]; textView.text = @""; [self refreshModifiers];
}
- (void)sendRemoteKey:(uint32_t)key {
    [self.remoteKeyboard pressKey:key]; [self refreshModifiers];
}
- (BOOL)sendCustomKey:(uint32_t)key {
    if (self.remoteControls) return [self.remoteControls sendKey:key];
    self.keyGroupAccepted = NO; self.admittingCustomKey = YES;
    [self.remoteKeyboard pressKey:key]; self.admittingCustomKey = NO; [self refreshModifiers];
    return self.keyGroupAccepted;
}
- (BOOL)sendRemoteModifier:(uint32_t)key {
    self.keyGroupAccepted = NO; self.admittingCustomKey = YES;
    [self.remoteKeyboard pressModifierAlone:key]; self.admittingCustomKey = NO; [self refreshModifiers];
    return self.keyGroupAccepted;
}
- (void)prepareKeyFeedback { if ([self sessionKeyInputAvailable]) [self.keyFeedback prepareKeyFeedback]; }
- (void)singleModifier:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan || ![self sessionKeyInputAvailable]) return;
    if ([self sendRemoteModifier:(uint32_t)gesture.view.tag]) [self.keyFeedback feedback:@"selection"];
}
- (void)remoteKey:(UIButton *)button {
    if (![self sessionKeyInputAvailable]) return;
    if ([self.modifiers containsObject:button]) {
        [self.remoteKeyboard toggleModifier:(uint32_t)button.tag];
        [self.keyFeedback feedback:@"selection"]; [self refreshModifiers];
    } else {
        if ([self sendCustomKey:(uint32_t)button.tag]) [self.keyFeedback feedback:@"key"];
    }
}
- (void)moreKeys:(UIButton *)button {
    if (![self sessionKeyInputAvailable]) return;
    [self presentMenu:@"Extra Keys" requiresKeyInput:YES sections:@[
        @{@"title": @"Editing", @"items": @[
            @{@"kind": @"key", @"title": @"Return", @"symbol": @"return", @"key": @0xff0d},
            @{@"kind": @"key", @"title": @"Backspace", @"symbol": @"delete.left", @"key": @0xff08},
            @{@"kind": @"key", @"title": @"Forward Delete", @"symbol": @"delete.right", @"key": @0xffff}]},
        @{@"title": @"Navigation", @"items": @[
            @{@"kind": @"key", @"title": @"Up", @"symbol": @"arrow.up", @"key": @0xff52},
            @{@"kind": @"key", @"title": @"Down", @"symbol": @"arrow.down", @"key": @0xff54},
            @{@"kind": @"key", @"title": @"Left", @"symbol": @"arrow.left", @"key": @0xff51},
            @{@"kind": @"key", @"title": @"Right", @"symbol": @"arrow.right", @"key": @0xff53},
            @{@"kind": @"key", @"title": @"Home", @"symbol": @"arrow.up.to.line", @"key": @0xff50},
            @{@"kind": @"key", @"title": @"End", @"symbol": @"arrow.down.to.line", @"key": @0xff57},
            @{@"kind": @"key", @"title": @"Page Up", @"symbol": @"chevron.up.2", @"key": @0xff55},
            @{@"kind": @"key", @"title": @"Page Down", @"symbol": @"chevron.down.2", @"key": @0xff56}]},
        @{@"title": @"Special Keys", @"items": @[
            @{@"kind": @"functionKeys", @"title": @"Function Keys", @"symbol": @"fn", @"submenu": @YES, @"push": @YES},
            @{@"kind": @"modifier", @"title": @"Send Shift Alone", @"symbol": @"shift", @"key": @0xffe1},
            @{@"kind": @"modifier", @"title": @"Send Control Alone", @"symbol": @"control", @"key": @0xffe3},
            @{@"kind": @"modifier", @"title": @"Send Option Alone", @"symbol": @"option", @"key": @0xffe9},
            @{@"kind": @"modifier", @"title": @"Send Command Alone", @"symbol": @"command", @"key": @0xffeb}]}]];
}
- (void)showFunctionKeys {
    if (![self sessionKeyInputAvailable]) return;
    NSMutableArray *items = [NSMutableArray new];
    for (NSUInteger i = 0; i < 12; i++) [items addObject:@{@"kind": @"key", @"title": [NSString stringWithFormat:@"F%lu", (unsigned long)i+1], @"key": @(0xffbe + i), @"symbol": @"keyboard"}];
    [self presentMenu:@"Function Keys" requiresKeyInput:YES sections:@[@{@"title": @"F1–F12", @"items": items}]];
}
- (void)setQuickActions:(NSArray<NSDictionary *> *)quickActions {
    _quickActions = [quickActions copy];
    self.controls.quickActions = quickActions ?: [DirectConnectionBridge defaultQuickActionsForInputOnly:self.inputOnly];
}
- (void)updateConnectionChrome {
    self.loginSubtitle.text = self.inputOnly ? @"Trackpad & Keyboard" : @"Screen Sharing";
    self.loginPurpose.hidden = self.inputOnly;
    self.loginSubtitle.accessibilityHint = self.inputOnly ? @"Control this Mac without video" : @"View and control this Mac";
    self.loginIcon.image = [UIImage systemImageNamed:self.inputOnly ? @"rectangle.and.hand.point.up.left" : @"desktopcomputer"];
    BOOL progress = self.starting || (self.session.running && !self.hasDesktopContent);
    BOOL loginVisible = !self.login.hidden;
    BOOL immersive = !loginVisible && !self.inputOnly;
    self.view.backgroundColor = loginVisible && self.connectionPanelHost ? UIColor.clearColor : immersive ? UIColor.blackColor : UIColor.systemBackgroundColor;
    self.overrideUserInterfaceStyle = immersive ? UIUserInterfaceStyleDark : UIUserInterfaceStyleUnspecified;
    if (self.immersiveChrome != immersive) {
        self.immersiveChrome = immersive;
        [self setContentScrollView:immersive ? self.canvas : nil forEdge:NSDirectionalRectEdgeTop];
        [self.view setNeedsLayout];
        [self setNeedsStatusBarAppearanceUpdate];
        if (self.chromeHandler) self.chromeHandler(immersive);
    }
    BOOL visibilityChanged = self.loginScroll.hidden == loginVisible;
    void (^showChrome)(void) = ^{
        self.loginScroll.hidden = !loginVisible;
        self.loginBackdrop.view.hidden = self.connectionPanelHost || !loginVisible;
        // A new Metal layer must participate in display before its first
        // presentation receipt. An opaque cover stays above it during setup.
        self.canvas.hidden = loginVisible && !self.videoSurface;
        self.cursorOverlay.hidden = loginVisible || self.inputOnly;
    };
    if (visibilityChanged && self.view.window && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView transitionWithView:self.view duration:.18 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction animations:showChrome completion:nil];
    } else { showChrome(); }
    if (self.connectionPanelHost) {
        if (loginVisible) {
            __weak typeof(self) weak = self;
            UIViewController *content = self.loginPanelContent;
            if (progress) {
                NSString *message = self.resumingDesktop ? [self connectionProgressMessage] :
                    (self.displayHandoff.fullRestart ? @"Switching display mode…" : @"Connecting…");
                self.loginProgressContent = [DirectConnectionBridge updateProgress:self.loginProgressContent name:self.macName ?: @"Mac" inputOnly:self.inputOnly desktopSize:self.displayHandoff.active ? self.displayHandoff.targetPreset : self.restoredDesktopSizePreset message:message progress:self.connectionProgress addresses:self.connectionAddresses ?: @[] sshPort:self.sshPort ?: 22 screenSharingPort:self.servicePort ?: 5900 cancel:^{ [weak showMacs]; } heightChanged:^(CGFloat height) {
                    if (weak.starting || (weak.session.running && !weak.hasDesktopContent)) {
                        weak.loginProgressHeight = height;
                        [weak.connectionPanelHost setContentHeight:height owner:weak.loginPanelOwner];
                    }
                }];
                content = self.loginProgressContent;
            }
            [self.connectionPanelHost showContent:content owner:self.loginPanelOwner cancel:^{ [weak showMacs]; }];
            [self.connectionPanelHost setDismissalLocked:progress owner:self.loginPanelOwner];
            if (progress) [self.connectionPanelHost setContentHeight:self.loginProgressHeight > 0 ? self.loginProgressHeight : 240 owner:self.loginPanelOwner];
        } else [self.connectionPanelHost hideOwner:self.loginPanelOwner];
    }
    [self updateTrackpadFeedback];
    BOOL verifyIdentity = self.recoveryStage == 112;
    BOOL displayFailure = self.recoveryStage >= 116 && self.recoveryStage <= 121;
    BOOL canRetryMode = self.displayHandoff.failedPreset != nil && [self.credentialState loginForResume] != nil;
    // Keep the editors mounted so they can reappear with the same state if login is needed.
    BOOL hideFields = progress || verifyIdentity || (displayFailure && canRetryMode);
    self.loginPurpose.hidden = hideFields || self.inputOnly || !self.loginNotice.hidden;
    self.loginFields.hidden = hideFields;
    self.loginFields.userInteractionEnabled = !hideFields;
    self.loginDetails.hidden = progress || !self.loginDetailsModel.snapshot;
    if (self.connectionPanelHost) self.login.spacing = self.loginDetails.hidden ? 18 : 12;
    self.connect.hidden = progress;
    self.loginClose.hidden = YES; self.loginCancel.hidden = NO;
    self.connect.enabled = !progress && (verifyIdentity || canRetryMode || (self.username.text.length > 0 && self.password.text.length > 0));
    self.connect.alpha = 1;
    self.connect.backgroundColor = self.connect.enabled ? UIColor.systemBlueColor : UIColor.tertiarySystemFillColor;
    [self.connect setTitleColor:self.connect.enabled ? UIColor.whiteColor : UIColor.secondaryLabelColor forState:UIControlStateNormal];
    [self.connect setTitleColor:UIColor.secondaryLabelColor forState:UIControlStateDisabled];
    NSString *connectTitle = @"Connect";
    if (verifyIdentity) connectTitle = @"How to Verify";
    else if (displayFailure) connectTitle = @"Try Again";
    else if (self.displayHandoff.failedPreset) connectTitle = @"Reconnect";
    else if (self.recoveryController) connectTitle = @"Try Again";
    [self.connect setTitle:connectTitle forState:UIControlStateNormal];
    self.progressRow.hidden = !progress && !self.progressLabel.text.length; self.spinner.hidden = !progress;
    [self updateAttemptAddressLabel];
    // Let validation feedback fill the card width and grow vertically. A
    // hidden spinner in a horizontal stack can retain a one-line label height.
    self.progressRow.axis = UILayoutConstraintAxisVertical;
    if (progress) [self.spinner startAnimating]; else [self.spinner stopAnimating];
    if (self.connectionPanelHost && loginVisible && !progress) [self updateLoginPanelHeight];
    self.controls.hidden = !self.loginScroll.hidden;
    self.toolbar.hidden = !self.loginScroll.hidden || self.fullscreen || self.recoveryPanel != nil;
    [self updateTrackpadTip];
    if (!self.loginScroll.hidden || (self.session.connected && !self.displayHandoff.active && !self.checkingResume && !self.restoreViewportPending && NSProcessInfo.processInfo.systemUptime >= self.displayNoticeUntil)) self.status.hidden = YES;
    [self updateStatusPresentation];
    [self.view setNeedsLayout];
}
- (void)setFullscreen:(BOOL)value {
    _fullscreen = value; if (self.isViewLoaded) [self applyPresentation];
    if (self.presentationHandler) self.presentationHandler(value);
}
- (void)setInputOnly:(BOOL)value {
    if (value) [self discardReturnBackdrop];
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (value && !_inputOnly && self.protectedVideo && !self.approvedVideoChange) {
        if (self.protectedVideo.videoChangeAvailable && !self.presentedViewController) {
            UIAlertController *alert = [self inputOnlyConfirmation];
            if (alert) [self presentViewController:alert animated:YES completion:nil];
        }
        return;
    }
#endif
    BOOL replacingDisplay = self.deferredDisplayFailure || self.displayHandoff.failedPreset != nil || self.displayHandoff.active || self.restoreViewportPending
        || self.pendingDesktopSizePreset || self.pendingStreamDisplayID || (!self.session.running && self.recoveryController);
    if (value && !_inputOnly && self.isViewLoaded && replacingDisplay) {
        if (self.filesTransferActiveHandler && self.filesTransferActiveHandler()) {
            if (!self.presentedViewController) {
                UIAlertController *alert = [self inputOnlyConfirmation];
                if (alert) [self presentViewController:alert animated:YES completion:nil];
            }
        } else [self restartInputOnlyConnection];
        return;
    }
    if (!value && (self.restoreViewportPending || (_inputOnly && (self.starting || self.checkingResume)))) return;
    if (self.session.established) {
        self.session.inputOnly = value;
        // Geometry can change between drawing the menu and selecting its action.
        // Reflect the native owner's admission rather than leaving UI and mode apart.
        if (self.session.inputOnly != value) {
            self.status.text = @"Screen Sharing is unavailable at this desktop size. Trackpad & Keyboard stays connected.";
            self.status.hidden = NO; [self updateStatusPresentation]; return;
        }
    }
    if (_inputOnly != value) { [self retireTextDraft]; self.textComposer = nil; }
    _inputOnly = value;
    if (self.quickActionsProvider) self.quickActions = self.quickActionsProvider(value);
    else if (self.remoteControls) [self.remoteControls reload];
    else if (!self.quickActions) self.controls.quickActions = [DirectConnectionBridge defaultQuickActionsForInputOnly:value];
    if (self.isViewLoaded) {
        [self releasePointer]; [self cancelTrackpadTouches]; [self resetModifiers];
        if (value) [self setTrackpadModeEnabled:YES];
        [self applyPresentation];
    }
}
- (void)restartInputOnlyConnection {
    if (!self.connectionForegroundAvailable || self.textReview) return;
    BOOL resumeLogin = [self.credentialState loginForResume] != nil;
    if (self.displayHandoff.active) self.restoredDesktopSizePreset = self.displayHandoff.previousPreset;
    [self cancelDisplayModeConfirmation];
    self.deferredDisplayFailure = nil;
    self.deferredDeviceResizePreset = 0;
    [self retireDisplayModeOwner];
    self.displayHandoff = [CompanionVNCDisplayHandoff new];
    self.pendingDesktopSizePreset = self.lateDesktopSizePreset = 0; self.pendingStreamDisplayID = nil;
    [self advanceRecoveryTo:CompanionVNCRecoveryPhaseIdle];
    self.restoreViewportPending = self.awaitingReplacementLayout = NO;
    self.statusGeneration++; self.pendingRestorationFrame = nil; self.resumeDisplayID = nil;
    [self discardInputOnlyPresentation];
    [self clearRecovery]; self.login.hidden = NO;
    self.inputOnly = YES;
    [self startResuming:resumeLogin];
}
- (void)discardInputOnlyPresentation {
    self.restoreViewportPending = self.awaitingReplacementLayout = NO;
    self.pendingRestorationFrame = nil; self.resumeDisplayID = nil;
    [self retireVideoSurface];
    self.lastFramebuffer = nil; self.image.image = nil; self.framebufferSize = CGSizeZero; self.activeCrop = CGRectNull;
    self.selectedDisplay = nil; self.displayViews = @[]; self.displayLayout = nil; self.displayAspect = 0;
}
- (void)updateInputOnlyGeometry {
    NSDictionary *stats = self.session.diagnosticCounters;
    NSInteger width = [stats[@"framebufferWidth"] integerValue], height = [stats[@"framebufferHeight"] integerValue];
    if (!self.inputOnly || !self.session.established || !CompanionVNCInputGeometryValid(width,height)) return;
    CGSize size = CGSizeMake(width,height);
    if (!CGSizeEqualToSize(self.framebufferSize,size) || CGRectIsNull(self.activeCrop) || CGRectIsEmpty(self.activeCrop)) {
        [self cancelTrackpadTouches]; [self releasePointer]; [self invalidateCursorPosition];
        self.framebufferSize = size; self.activeCrop = (CGRect){CGPointZero,size};
    }
}
- (void)applyPresentation {
    if (!self.canvasToolbarBottom) return;
    CGFloat ratio = self.canvas.minimumZoomScale > 0 ? self.canvas.zoomScale / self.canvas.minimumZoomScale : 1;
    CGPoint center = [self viewportCenter];
    self.canvasToolbarBottom.active = !self.tabletop && !self.fullscreen; self.canvasFullscreenBottom.active = !self.tabletop && self.fullscreen;
    self.image.hidden = self.inputOnly; self.cursorOverlay.hidden = self.inputOnly;
    self.canvas.pinchGestureRecognizer.enabled = !self.inputOnly;
    self.remotePinch.enabled = self.inputOnly; self.smartTap.enabled = !self.inputOnly;
    self.canvas.backgroundColor = self.inputOnly ? UIColor.systemBackgroundColor : UIColor.blackColor;
    self.controls.fullscreen = self.fullscreen; self.controls.inputOnly = self.inputOnly;
    self.keyboardLayoutPending = YES; self.keyboardLayoutRatio = ratio; self.keyboardLayoutCenter = center;
    [self updateConnectionChrome]; [self.view setNeedsLayout];
}
- (void)togglePassword {
    self.password.secureTextEntry = !self.password.secureTextEntry;
    [self.passwordVisibility setImage:[UIImage systemImageNamed:self.password.secureTextEntry ? @"eye" : @"eye.slash"] forState:UIControlStateNormal];
    self.passwordVisibility.accessibilityLabel = self.password.secureTextEntry ? @"Show Password" : @"Hide Password";
}
- (void)restoreSavedDisplay {
    if (self.initialDisplayApplied || !self.restoredDisplayID || !self.displayViews.count || self.framebufferSize.height <= 0 || self.displayAspect <= 0) return;
    CGFloat aspect = self.framebufferSize.width / self.framebufferSize.height;
    if (fabs(aspect - self.displayAspect) / self.displayAspect >= .03) return;
    self.initialDisplayApplied = YES;
    NSDictionary *selected = nil;
    for (NSDictionary *d in self.displayViews) if ([d[@"id"] isEqual:self.restoredDisplayID]) { selected = d; break; }
    if ([self.session.desktopDisplayLayout[@"views"] count] && self.restoredDesktopSizePreset == 0) {
        // Retry admission after the first usable frame, not before authentication.
        if (!self.session.desktopSizeAvailable) { self.initialDisplayApplied = NO; return; }
        if (selected && ![self applyStreamDisplay:selected[@"id"]]) { self.initialDisplayApplied = NO; return; }
    } else [self selectDisplay:selected];
    self.restoredDisplayID = nil;
}
- (void)performControlAction:(NSDictionary *)action {
    NSString *kind = action[@"kind"];
    BOOL feedback = ![action[@"interfaceFeedbackHandled"] boolValue];
    if (self.textReview) return;
    if ([kind isEqual:@"remoteSavedAction"]) { [self.remoteControls performMenuAction:action]; return; }
    if ([kind isEqual:@"moreKeys"]) { [self.remoteControls showKeypad]; return; }
    if ([kind isEqual:@"savedShortcuts"]) { [self.remoteControls showShortcuts]; return; }
    if ([kind isEqual:@"savedText"]) { [self.remoteControls showText]; return; }
    if ([kind isEqual:@"customize"]) { [self.remoteControls showSettings]; return; }
    if ([kind isEqual:@"copyText"]) { [self showCopyScreenText]; return; }
    if ([kind isEqual:@"viewMenu"]) { [self showViewMenu]; return; }
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if ([kind isEqual:@"automaticPiP"]) {
        if (self.protectedVideo && self.automaticPiPHandler && self.connectionForegroundAvailable
            && !self.inputOnly && !self.desktopPresentationBusy && self.currentFrameReady)
            self.automaticPiPHandler([action[@"toggle"] boolValue]);
        return;
    }
#endif
    if ([kind isEqual:@"mirrorDisplay"]) { [self confirmDisplayModePreset:0]; return; }
    if ([kind isEqual:@"virtualDisplay"]) {
        NSInteger preset = self.requestedVirtualDesktopSizePreset ?: (self.restoredDesktopSizePreset > 0
            ? self.restoredDesktopSizePreset : self.preferredVirtualDesktopSizePreset);
        [self confirmDisplayModePreset:CompanionVNCDesktopPresetValid((int)preset) ? preset : CompanionVNCDesktopBalanced]; return;
    }
    if ([kind isEqual:@"desktopSize"]) {
        // A menu can outlive the virtual layout that supplied its choices.
        if (!self.currentFrameReady || ![self.session.diagnosticCounters[@"layoutVirtual"] boolValue]) return;
        NSInteger preset = [action[@"preset"] integerValue];
        if ([self applyDesktopSizePreset:preset advertisedPixels:action[@"resizePixels"]]
            && self.pendingDesktopSizePreset && feedback) [self.keyFeedback feedback:@"selection"];
        return;
    }
    if ([kind isEqual:@"inputMenu"]) { [self showInputMenu]; return; }
    if ([kind isEqual:@"files"]) { if (self.filesHandler) self.filesHandler(); return; }
    if ([kind isEqual:@"composeText"]) { [self showTextComposer]; return; }
    if ([kind isEqual:@"appSettings"]) { if (self.appSettingsHandler) self.appSettingsHandler(); return; }
    if ([kind isEqual:@"exit"]) { [self showMacs]; return; }
    if ([kind isEqual:@"details"]) { [self showConnectionDetails]; return; }
    if ([kind isEqual:@"setPointer"] || [kind isEqual:@"setTrackpad"] || [kind isEqual:@"mode"]) {
        BOOL before = self.trackpadMode;
        if ([kind isEqual:@"setTrackpad"]) [self setTrackpadModeEnabled:YES];
        else if (!self.inputOnly) [self setTrackpadModeEnabled:[kind isEqual:@"mode"] ? !before : NO];
        if (feedback && before != self.trackpadMode) [self.keyFeedback feedback:@"selection"];
        return;
    }
    if ([kind isEqual:@"functionKeys"]) { [self showFunctionKeys]; return; }
    if ([kind isEqual:@"fullscreen"]) {
        self.fullscreen = !self.fullscreen;
        if (feedback) [self.keyFeedback feedback:@"selection"];
        return;
    }
    if ([kind isEqual:@"inputOnly"]) {
        BOOL before = self.inputOnly;
        if (self.connectionForegroundAvailable) self.inputOnly = !before;
        if (feedback && before != self.inputOnly) [self.keyFeedback feedback:@"selection"];
        return;
    }
    if ([kind isEqual:@"trackpadKeyboardBar"]) { [self.remoteControls toggleTrackpadKeyboardBar]; return; }
    if ([kind isEqual:@"keyboard"]) { [self toggleKeyboardWithFeedback:feedback]; return; }
    if ([kind isEqual:@"selectMonitor"]) { [self selectMonitor:action]; return; }
    if ([kind isEqual:@"input"]) { if (self.settingsHandler) self.settingsHandler(); return; }
    if ([kind isEqual:@"fit"]) { [self fitDesktop]; [self showDesktopVisibilityBadge]; return; }
    if ([kind isEqual:@"keys"]) { [self.remoteControls showKeypad]; return; }
    if ([kind isEqual:@"remoteControls"]) { [self.remoteControls showSettings]; return; }
    if ([kind isEqual:@"session"]) { [self showSessionMenu]; return; }
    if (![self sessionKeyInputAvailable]) {
        self.status.hidden = NO; self.status.text = @"Wait for the desktop to resume before sending input."; [self updateStatusPresentation]; return;
    }
    // Local admission is immediate; do not wait for a transport or Mac reply.
    BOOL menuFeedback = feedback && [action[@"menuFeedback"] boolValue];
    NSString *inputFeedback = menuFeedback ? @"key" : (feedback && [action[@"inputFeedback"] boolValue] ? @"commit" : nil);
    if ([@[@"key", @"escape", @"tab", @"returnKey"] containsObject:kind]) {
        uint32_t key = [kind isEqual:@"escape"] ? 0xff1b : [kind isEqual:@"tab"] ? 0xff09 : [kind isEqual:@"returnKey"] ? 0xff0d : [action[@"key"] unsignedIntValue];
        if ([self sendCustomKey:key] && inputFeedback) [self.keyFeedback feedback:inputFeedback];
        return;
    }
    if ([kind isEqual:@"modifier"]) {
        if ([self sendRemoteModifier:[action[@"key"] unsignedIntValue]] && inputFeedback) [self.keyFeedback feedback:menuFeedback ? @"selection" : inputFeedback];
        return;
    }
    if ([kind isEqual:@"rightClick"]) {
        CGPoint p = [self trackpadPointer];
        if ([self clickPointer:p mask:4] && inputFeedback) [self.keyFeedback feedback:inputFeedback];
    } else if ([kind isEqual:@"shortcut"] || [kind isEqual:@"text"]) {
        if (self.quickActionsProvider) {
            NSArray *current = self.quickActionsProvider(self.inputOnly);
            BOOL available = NO;
            for (NSDictionary *saved in current) if ([saved[@"id"] isEqual:action[@"id"]] && [saved[@"enabled"] boolValue]) { available = YES; break; }
            if (!available) return;
        }
        [self resetModifiers];
        NSMutableArray *events = [NSMutableArray new];
        CompanionVNCKeyboard *keyboard = [[CompanionVNCKeyboard alloc] initWithEvents:^(NSArray *group) { [events addObjectsFromArray:group]; }];
        if ([kind isEqual:@"shortcut"]) {
            for (NSNumber *modifier in action[@"modifiers"]) [keyboard toggleModifier:modifier.unsignedIntValue];
            [keyboard pressKey:[action[@"key"] unsignedIntValue]];
        } else [keyboard text:action[@"text"] ?: @""];
        if (!events.count) return;
        if (![self.session tryKeyEvents:events]) {
            self.status.hidden = NO; self.status.text = @"Input is busy. Try the action again."; [self updateStatusPresentation];
        } else if (inputFeedback) [self.keyFeedback feedback:inputFeedback];
        [self refreshModifiers];
    }
}
- (void)setKeyFeedback:(CompanionVNCInterfaceFeedback *)feedback {
    _keyFeedback = feedback; [self.remoteControls setInterfaceFeedback:feedback];
}
- (CompanionVNCInterfaceFeedback *)controlsFeedback { return self.keyFeedback; }
- (NSMutableArray<UIButton *> *)modifiers {
    return self.remoteControls ? self.remoteControls.modifierButtons.mutableCopy : _modifiers;
}
- (NSUInteger)controlsEpoch { return self.textGeneration; }
- (NSString *)controlsConnectionID { return self.session.connectionIdentifier ?: @""; }
- (BOOL)controlsInputAvailable { return [self sessionKeyInputAvailable]; }
- (BOOL)trackpadVolumeInputAvailable {
    return self.inputOnly && [self sessionKeyInputAvailable] && self.session.ordinaryControlInputAvailable;
}
- (void)retireTrackpadVolume {
    [self.remoteControls retireTrackpadVolume];
    if (self.retireTrackpadVolumeHandler) self.retireTrackpadVolumeHandler();
}
- (BOOL)sendControlEvents:(NSArray<NSDictionary *> *)events completion:(void (^)(BOOL))completion {
    if (![self sessionKeyInputAvailable]) return NO;
    return [self.session tryComposedTextEvents:events completion:completion];
}
- (NSString *)beginControlSequence {
    if (![self sessionKeyInputAvailable]) return nil;
    NSString *identifier = [self.session beginControlSequence];
    if (identifier) {
        [self retireTrackpadVolume];
        [self retirePointerForControlSequence];
    }
    return identifier;
}
- (BOOL)sendControlSequenceEvents:(NSArray<NSDictionary *> *)events identifier:(NSString *)identifier completion:(void (^)(BOOL))completion {
    return [self sessionKeyInputAvailable] && [self.session tryControlSequenceEvents:events identifier:identifier completion:completion];
}
- (void)endControlSequence:(NSString *)identifier {
    if ([self.session ownsControlSequence:identifier]) [self retirePointerForControlSequence];
    [self.session endControlSequence:identifier];
}
- (void)cancelControlSequence:(NSString *)identifier {
    if ([self.session ownsControlSequence:identifier]) [self retirePointerForControlSequence];
    [self.session cancelControlSequence:identifier];
}
- (void)sendOrdinaryControlEvents:(NSArray<NSDictionary *> *)events {
    if ([self sessionKeyInputAvailable]) [self.session keyEvents:events];
}
- (void)beginKeyboardCustomization {
    if (self.controlsCustomization) return;
    [self retireTrackpadVolume];
    [self retireSessionMenu]; [self.controls close];
    self.restoresControlsKeyboard = self.input.isFirstResponder;
    [self.view endEditing:YES]; [self releasePointer]; [self cancelTrackpadTouches];
    self.controlsCustomization = YES;
    [self.session suspendInputForInterruption]; [self resetModifiers];
    [self updateRemoteKeyAvailability];
}
- (void)endKeyboardCustomization {
    if (!self.controlsCustomization) return;
    self.controlsCustomization = NO;
    if (self.foreground && !self.inputInactive && !self.exited && !self.checkingResume && !self.restoreViewportPending && self.session.connected) {
        [self.session resumeInputAfterInterruption];
        if (self.restoresControlsKeyboard) [self.input becomeFirstResponder];
    }
    self.restoresControlsKeyboard = NO; [self updateRemoteKeyAvailability];
}
- (void)toggleControlsKeyboard { [self toggleKeyboardWithFeedback:YES]; }
- (void)prepareTrackpadTip {
    UILabel *hint = [UILabel new];
    hint.text = @"Slide to move. Tap to click. Hold to drag. Use two fingers to scroll or right-click.";
    hint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    hint.adjustsFontForContentSizeCategory = YES;
    hint.textColor = UIColor.secondaryLabelColor;
    hint.numberOfLines = 0;
    UIButton *gotIt = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *dismiss = [UIButtonConfiguration tintedButtonConfiguration];
    dismiss.title = @"Got It";
    gotIt.configuration = dismiss;
    [gotIt addTarget:self action:@selector(dismissTrackpadTip) forControlEvents:UIControlEventTouchUpInside];
    [gotIt.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    self.trackpadTip = [[UIStackView alloc] initWithArrangedSubviews:@[hint, gotIt]];
    self.trackpadTip.axis = UILayoutConstraintAxisVertical;
    self.trackpadTip.alignment = UIStackViewAlignmentCenter;
    self.trackpadTip.spacing = 8;
    self.trackpadTip.hidden = YES;
    self.trackpadTip.translatesAutoresizingMaskIntoConstraints = NO;
    self.trackpadTip.accessibilityIdentifier = @"trackpad-gesture-tip";
    [self.view insertSubview:self.trackpadTip belowSubview:self.controls];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    self.trackpadTipCenter = [self.trackpadTip.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor];
    self.trackpadTipWidth = [self.trackpadTip.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-32];
    [NSLayoutConstraint activateConstraints:@[
        [self.trackpadTip.topAnchor constraintEqualToAnchor:safe.topAnchor constant:16],
        self.trackpadTipCenter, self.trackpadTipWidth,
        [self.trackpadTip.widthAnchor constraintLessThanOrEqualToConstant:340]
    ]];
}
- (void)dismissTrackpadTip {
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"direct-trackpad-gesture-tip-seen"];
    [self updateTrackpadTip];
}
- (void)updateTrackpadTip {
    BOOL visible = self.loginScroll.hidden && !self.recoveryController && self.foreground && !self.inputInactive && !self.exited;
    self.trackpadTip.hidden = !visible || !self.inputOnly || !self.session.connected || self.input.isFirstResponder
        || [NSUserDefaults.standardUserDefaults boolForKey:@"direct-trackpad-gesture-tip-seen"];
}
- (BOOL)controlsSoftwareKeyboardVisible {
    UIWindow *window = self.view.window;
    if (!self.input.isFirstResponder || !window) return NO;
    CGFloat top = [self.view convertPoint:CGPointMake(0, CGRectGetMinY(self.view.keyboardLayoutGuide.layoutFrame)) toView:window].y;
    return top < CGRectGetMaxY(window.bounds) - window.safeAreaInsets.bottom - 100;
}
- (BOOL)controlsExecutionKeyboardCurrent {
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive || !self.foreground || self.exited
        || !self.view.window || self.presentedViewController || self.isBeingDismissed || self.isMovingFromParentViewController) return NO;
    NSMutableArray<UIView *> *pending = [NSMutableArray arrayWithObject:self.view];
    while (pending.count) {
        UIView *candidate = pending.lastObject; [pending removeLastObject];
        if (candidate.isFirstResponder && candidate != self.input) return NO;
        [pending addObjectsFromArray:candidate.subviews];
    }
    return YES;
}
- (BOOL)hideControlsExecutionKeyboard { BOOL hidden = [self.input resignFirstResponder]; [self updateKeyboardButton]; return hidden; }
- (void)restoreControlsExecutionKeyboard { [self.input becomeFirstResponder]; [self updateKeyboardButton]; }
- (void)showControlsSettings { [self.remoteControls showSettings]; }
- (BOOL)controlsCopyTextAvailable { return [self canCopyScreenText]; }
- (void)refreshControlsMenu {
    if (!self.quickActionsProvider && !self.quickActions && self.remoteControls) self.controls.quickActions = [self.remoteControls menuActions];
}
- (void)performSharedControlAction:(NSString *)kind {
    if (self.inputOnly && [@[@"fit", @"copyText", @"mode", @"setPointer", @"setTrackpad"] containsObject:kind]) return;
    if (![@[@"rightClick", @"fit", @"copyText", @"mode", @"setPointer", @"setTrackpad"] containsObject:kind]) return;
    [self performControlAction:@{@"kind": kind, @"inputFeedback": @YES}];
}
- (void)showControlsComposer {
    [self showTextComposer];
}
- (void)showControlsComposerWithText:(NSString *)text title:(NSString *)title available:(BOOL (^)(void))available {
    [self showTextComposerWithInitialText:text savedTitle:title available:available];
}
- (BOOL)sessionKeyInputAvailable {
    return !self.inlineReturnPending && self.foreground && !self.exited && !self.inputInactive && !self.restoreViewportPending
        && !self.checkingResume && !self.textReview && !self.controlsCustomization && self.session.connected
        && (![self.session conformsToProtocol:@protocol(CompanionDesktopVideoSession)] || self.currentFrameReady);
}
- (BOOL)remotePointerInputAvailable {
    // The session owns the reservation, including cancellation and lifecycle
    // retirement. Reject gestures before cursor, origin, feedback or viewport
    // mutation; keep accepted input and worker-owned releases independent.
    return !self.retiringPointerGestures && !self.controls.menuOpen && !self.presentedViewController
        && [self sessionKeyInputAvailable] && self.session.ordinaryControlInputAvailable;
}
- (void)updateRemoteKeyAvailability {
    [self updateTrackpadTip];
    [self.remoteControls refresh];
    BOOL ready = [self sessionKeyInputAvailable];
    for (UIButton *key in self.keyRow.arrangedSubviews) {
        if (key == self.keyboardButton) continue; // Local keyboard visibility stays usable.
        key.enabled = ready; key.alpha = ready ? 1 : .4;
    }
    if (!ready) {
        // Customization cleared modifiers on entry. A status refresh must not
        // retire that editor's owner or release its input suspension.
        if (!self.controlsCustomization) [self resetModifiers];
        for (UIViewController *menu in self.sessionMenu.viewControllers) {
            if ([menu isKindOfClass:CompanionVNCKeyMenu.class]) { [self retireSessionMenu]; break; }
        }
    }
}
- (void)retireSessionMenu {
    self.sessionMenuGeneration++;
    UINavigationController *menu = self.sessionMenu; self.sessionMenu = nil;
    if (!menu) return;
    menu.view.userInteractionEnabled = NO;
    for (UIViewController *controller in menu.viewControllers) {
        if ([controller isKindOfClass:CompanionVNCMenu.class]) ((CompanionVNCMenu *)controller).selectionHandler = nil;
    }
    // A presentation in progress is dismissed by its completion below.
    if (menu.presentingViewController && !menu.isBeingPresented) [menu dismissViewControllerAnimated:NO completion:nil];
}
- (void)presentMenu:(NSString *)title sections:(NSArray<NSDictionary *> *)sections {
    [self presentMenu:title requiresKeyInput:NO sections:sections];
}
- (void)presentMenu:(NSString *)title requiresKeyInput:(BOOL)requiresKeyInput sections:(NSArray<NSDictionary *> *)sections {
    UINavigationController *navigation = [self.presentedViewController isKindOfClass:UINavigationController.class] ? (id)self.presentedViewController : nil;
    BOOL push = [navigation.topViewController isKindOfClass:CompanionVNCMenu.class];
    if (self.presentedViewController && !push) return;
    if (!push) self.sessionMenuGeneration++;
    NSUInteger generation = self.sessionMenuGeneration;
    CompanionVNCMenu *picker = requiresKeyInput ? [CompanionVNCKeyMenu new] : [CompanionVNCMenu new]; picker.title = title; picker.sections = sections;
    __weak CompanionVNCMenu *weakPicker = picker;
    __weak CompanionVNCViewer *weak = self;
    __weak id<CompanionDesktopSession> owner = self.session;
    picker.selectionHandler = ^(NSDictionary *item) {
        CompanionVNCViewer *strong = weak;
        // Dismissal is asynchronous. A copied callback must not reach a retired
        // connection or become usable again after a pause and resume.
        if (!strong || !owner || strong.session != owner || strong.sessionMenuGeneration != generation
            || !strong.connectionForegroundAvailable || (requiresKeyInput && ![strong sessionKeyInputAvailable])) return;
        NSMutableDictionary *action = item.mutableCopy; action[@"menuFeedback"] = @YES;
        [strong performControlAction:action];
        if ([item[@"kind"] isEqual:@"automaticPiP"]) {
            weakPicker.sections = [strong displayMenuSections];
            [weakPicker.tableView reloadData];
        }
    };
    if (push) {
        self.sessionMenu = navigation;
        [navigation pushViewController:picker animated:YES]; return;
    }
    UINavigationController *menu = [CompanionVNCMenu navigationControllerForMenu:picker sourceView:self.views];
    self.sessionMenu = menu;
    __weak UINavigationController *weakMenu = menu;
    [self presentViewController:menu animated:YES completion:^{
        if (weak.sessionMenu != weakMenu || weak.sessionMenuGeneration != generation)
            [weakMenu dismissViewControllerAnimated:NO completion:nil];
    }];
}
- (BOOL)canCopyScreenText {
    return self.foreground && !self.exited && !self.inputInactive && !self.displayHandoff.active && !self.restoreViewportPending && !self.checkingResume && !self.inputOnly && !self.textReview
        && self.currentFrameReady && self.hasDesktopContent && !CGRectIsNull(self.activeCrop)
        && !CGRectIsEmpty(self.activeCrop) && self.activeCrop.size.width*self.activeCrop.size.height <= 32*1024*1024;
}
- (void)showCopyScreenText {
    if (![self canCopyScreenText] || self.presentedViewController) return;
    CGRect visible = [self.image convertRect:[self canvasViewportBounds] fromView:self.canvas];
    UIImage *snapshot = [self desktopSnapshot];
    if (!snapshot || ![self canCopyScreenText]) return;
    [self hideDesktopVisibilityBadge];
    CompanionVNCTextReview *review = [[CompanionVNCTextReview alloc] initWithImage:snapshot visibleRect:visible];
    self.textReviewCrop=self.activeCrop; self.textReviewFramebuffer=self.framebufferSize;
    self.textReviewZoom=self.canvas.minimumZoomScale > 0 ? self.canvas.zoomScale/self.canvas.minimumZoomScale : 1;
    self.textReviewCenter=[self viewportCenter];
    [self releasePointer]; [self resetModifiers]; [self cancelTrackpadTouches]; [self.view endEditing:YES]; [self.loginScroll endEditing:YES];
    self.zoomGeneration++; self.smartZoomPending=NO;
    self.textReview=review; NSUInteger token=++self.textReviewGeneration;
    id<CompanionDesktopSession> owner=self.session; __weak CompanionVNCViewer *weak=self;
    __weak CompanionVNCTextReview *weakReview=review;
    review.returnHandler=^{
        if (weak.session==owner && weak.textReview==weakReview && weak.textReviewGeneration==token) [weak invalidateTextReview:YES];
    };
    BOOL suspended=[owner suspendInputForReview:^{
        CompanionVNCViewer *strong=weak;
        if (!strong || strong.session!=owner || strong.textReview!=review || strong.textReviewGeneration!=token
            || !strong.foreground || strong.exited || !owner.established) return;
        if (strong.view.window) {
            if (strong.navigationController) [strong.navigationController pushViewController:review animated:!UIAccessibilityIsReduceMotionEnabled()];
            else [strong presentViewController:review animated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
        }
    }];
    if (!suspended) [self invalidateTextReview:NO];
}
- (void)invalidateTextReview:(BOOL)resume {
    CompanionVNCTextReview *review=self.textReview;
    self.textReviewGeneration++; self.textReview=nil;
    if (!review) return;
    [review invalidate];
    // Keyboard notifications from the local editor were deliberately isolated.
    // Retire any inset left by the remote keyboard before returning to desktop.
    self.keyboardOverlap=0; self.keyboardViewportSaved=NO; self.keyboardLayoutPending=NO;
    self.canvasFullscreenBottom.constant=0; self.toolbarBottom.constant=-DesktopToolbarBottomMargin;
    self.controls.bottomInset=4; [self.controls setNeedsLayout];
    [self.view setNeedsLayout]; [self.view layoutIfNeeded];
    UINavigationController *navigation = self.navigationController;
    if ([navigation.viewControllers containsObject:review]) [navigation popToViewController:self animated:NO];
    if (self.presentedViewController==review) [self dismissViewControllerAnimated:NO completion:nil];
    if (resume && self.foreground && !self.exited && self.session.running) {
        [self.session resumeInputAfterReview];
        self.textReviewViewportPending = !self.currentFrameReady;
        if (!self.textReviewViewportPending && CGSizeEqualToSize(self.framebufferSize,self.textReviewFramebuffer)
            && CGRectEqualToRect(self.activeCrop,self.textReviewCrop))
            [self applyViewportRatio:self.textReviewZoom center:self.textReviewCenter];
    }
    if (resume) [self revealDeferredTextReviewFailure];
}
- (BOOL)desktopSizeChoiceAvailable {
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (self.protectedVideo) return !self.closingVideo && self.protectedVideo.videoChangeAvailable;
#endif
    return self.session.desktopSizeAvailable;
}
- (BOOL)displayChangeAllowed {
    return !self.inlineReturnPending && self.foreground && !self.exited && !self.inputInactive && !self.inputOnly && !self.textReview
        && !self.deferredDisplayFailure && !self.displayHandoff.active && !self.restoreViewportPending
        && !self.checkingResume && !self.pendingDesktopSizePreset
        && !self.pendingStreamDisplayID && [self desktopSizeChoiceAvailable];
}
- (BOOL)applyStreamDisplay:(NSNumber *)identifier {
    if (![self displayChangeAllowed] || !identifier || identifier.longLongValue < 0 || identifier.unsignedLongLongValue > UINT32_MAX) return NO;
    [self releasePointer]; [self cancelTrackpadTouches]; [self resetModifiers];
    if (![self.session requestDesktopDisplayID:identifier.unsignedIntValue]) return NO;
    self.pendingStreamDisplayID = identifier;
    self.status.text = @"Switching Display…"; self.status.hidden = NO; [self updateStatusPresentation];
    [self updateDesktopSizeState]; // Already presented streams complete synchronously.
    return YES;
}
- (void)cancelDisplayModeConfirmation {
    CompanionVNCDisplayConfirmation *confirmation = self.displayConfirmation;
    UIAlertController *alert = confirmation.alert;
    self.displayConfirmation = nil;
    if (alert && self.presentedViewController == alert) [alert dismissViewControllerAnimated:NO completion:nil];
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (confirmation.confirmingPhysicalScreen && self.closingVideo == confirmation) {
        [self finishVideoChange:confirmation released:NO];
    }
#endif
}
- (UIAlertController *)displayConfirmation:(CompanionVNCDisplayConfirmationKind)kind preset:(NSInteger)preset
                                     title:(NSString *)title message:(NSString *)message action:(NSString *)action {
    [self cancelDisplayModeConfirmation];
    CompanionVNCDisplayConfirmation *confirmation = [CompanionVNCDisplayConfirmation new];
    confirmation.kind = kind;
    confirmation.targetPreset = preset;
    confirmation.owner = self.session;
    self.displayConfirmation = confirmation;
    UIAlertControllerStyle style = kind == CompanionVNCDisplayConfirmationResize ? UIAlertControllerStyleActionSheet : UIAlertControllerStyleAlert;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:style];
    confirmation.alert = alert;
    __weak CompanionVNCViewer *weak = self;
    // A landscape popover suppresses actions with the Cancel style.
    UIAlertActionStyle cancelStyle = kind == CompanionVNCDisplayConfirmationResize ? UIAlertActionStyleDefault : UIAlertActionStyleCancel;
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:cancelStyle handler:^(UIAlertAction *action) {
        if (weak.displayConfirmation == confirmation) [weak cancelDisplayModeConfirmation];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:action style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weak acceptDisplayModeConfirmation:confirmation];
    }]];
    return alert;
}
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
- (id<CompanionDesktopVideoRecovery>)protectedVideo {
    return [self.session conformsToProtocol:@protocol(CompanionDesktopVideoRecovery)] ? (id)self.session : nil;
}
- (UIAlertController *)videoSizeConfirmation:(NSInteger)preset pixels:(CGSize)pixels rotation:(BOOL)rotation {
    if (!self.protectedVideo || ![self displayChangeAllowed] || ![self.credentialState loginForResume]) return nil;
    BOOL files = self.filesTransferActiveHandler && self.filesTransferActiveHandler();
    NSString *name = [DirectDesktopSizeOption optionForPreset:preset].title ?: @"Virtual Display";
    BOOL live = self.protectedVideo.supportsLiveVirtualResize;
    NSString *message = [NSString stringWithFormat:live
        ? @"Use %@ (%ld × %ld px). Open windows may move. Mac Companion may reconnect if needed."
        : @"Reconnect to use %@ (%ld × %ld px). Open windows may move.",
        name, (long)pixels.width, (long)pixels.height];
    if (files) message = [message stringByAppendingString:live
        ? @" Reconnecting will stop file transfers using this connection."
        : @" File transfers using this connection will stop."];
    UIAlertController *alert = [self displayConfirmation:rotation ? CompanionVNCDisplayConfirmationResize
        : CompanionVNCDisplayConfirmationVideoSize preset:preset title:@"Change Desktop Size?"
        message:message action:live ? @"Switch Display" : @"Switch & Reconnect"];
    self.displayConfirmation.targetPixels = pixels;
    self.displayConfirmation.warnedFiles = files;
    if (rotation) {
        alert.popoverPresentationController.sourceView = self.view;
        alert.popoverPresentationController.sourceRect = self.desktopRotationButton.frame;
    }
    return alert;
}
- (BOOL)videoChangeIsCurrent:(CompanionVNCDisplayConfirmation *)change {
    if (change.owner != self.session || !self.protectedVideo || change.interrupted
        || !self.connectionForegroundAvailable || self.inputOnly || self.textReview
        || self.displayHandoff.active || self.restoreViewportPending || self.checkingResume
        || !self.connectHandler || ![self.credentialState loginForResume]) return NO;
    if (!change.warnedFiles && self.filesTransferActiveHandler && self.filesTransferActiveHandler()) return NO;
    if (change.kind == CompanionVNCDisplayConfirmationInputOnly) return YES;
    // A monitor handoff can stay in Mirror while changing engines.
    if (change.kind == CompanionVNCDisplayConfirmationSwitchMode && change.targetPreset == 0) return YES;
    NSInteger preset = change.targetPreset;
    CompanionVNCDesktopSize size;
    return [self resolveDesktopSizePreset:preset viewportPixels:change.confirmedViewport size:&size]
        && CGSizeEqualToSize(change.targetPixels, CGSizeMake(size.width * 2, size.height * 2));
}
- (void)clearResizePreview {
    [self.resizePreview removeFromSuperview];
    self.resizePreview = nil;
}
- (void)finishLiveResize:(CompanionVNCDisplayConfirmation *)change {
    if (self.closingVideo != change || self.session != change.owner) return;
    [self clearResizePreview];
    self.closingVideo = nil;
    self.starting = NO;
    self.status.hidden = YES;
    if (!change.interrupted && self.connectionForegroundAvailable && self.currentFrameReady
        && self.session.connected && [self.session.diagnosticCounters[@"layoutVirtual"] boolValue]
        && CGSizeEqualToSize(self.videoSurface.pixelSize, change.targetPixels)) {
        if (CompanionVNCDesktopUsesDeviceSize((int)change.targetPreset))
            [self captureDesktopViewportPixels:change.confirmedViewport forPreset:change.targetPreset];
        [self retainDesktopSizePreset:change.targetPreset];
    }
    [self updateStatusPresentation];
    [self updateConnectionChrome];
    [self updateDesktopRotationShortcut];
}
- (void)finishVideoChange:(CompanionVNCDisplayConfirmation *)change released:(BOOL)released {
    if (self.closingVideo != change || self.session != change.owner) return;
    self.closingVideo = nil;
    self.starting = NO;
    if (!released || ![self videoChangeIsCurrent:change]) {
        NSInteger stage = released ? 123 : self.protectedVideo.videoChangeFailureStage;
        if (self.session.stateHandler) self.session.stateHandler(@"Disconnected", @{@"failureStage":@(stage)});
        return;
    }
    self.approvedVideoChange = change;
    if (change.kind == CompanionVNCDisplayConfirmationInputOnly) [self restartInputOnlyConnection];
    else [self restartDisplayModePreset:change.targetPreset];
    self.approvedVideoChange = nil;
}
- (BOOL)beginVideoChange:(CompanionVNCDisplayConfirmation *)change {
    if (self.closingVideo || ![self displayChangeAllowed]) return NO;
    if (change.kind == CompanionVNCDisplayConfirmationResize
        && (self.desktopWorkspace.preset != change.targetPreset || ![self canOfferDesktopRotationToPreset:change.targetPreset])) return NO;
    BOOL virtualSize = (change.kind == CompanionVNCDisplayConfirmationVideoSize ||
                        change.kind == CompanionVNCDisplayConfirmationResize)
        && CompanionVNCDesktopPresetValid((int)change.targetPreset);
    // Validate against the live viewport now. After release starts a fold
    // can refit the viewer, but cannot change the accepted desktop size.
    BOOL desktop = virtualSize || change.kind == CompanionVNCDisplayConfirmationSwitchMode;
    if (desktop && CompanionVNCDesktopUsesDeviceSize((int)change.targetPreset))
        change.confirmedViewport = [self deviceDesktopViewportPixelsForPreset:change.targetPreset];
    if (![self videoChangeIsCurrent:change]) return NO;
    self.closingVideo = change;
    __weak CompanionVNCViewer *weak = self;
    BOOL live = virtualSize && self.protectedVideo.supportsLiveVirtualResize;
    BOOL accepted;
    if (live) {
        accepted = [self.protectedVideo resizeVirtualDisplayInViewer:self pixels:change.targetPixels
            landscape:change.targetPreset != CompanionVNCDesktopPortrait completion:^(BOOL presented) {
                CompanionVNCViewer *viewer = weak;
                if (!viewer || viewer.closingVideo != change || viewer.session != change.owner) return;
                if (presented) [viewer finishLiveResize:change];
                else {
                    [viewer clearResizePreview];
                    [viewer finishVideoChange:change released:YES];
                }
            }];
        if (accepted) {
            // A bounded still of the previously presented picture has no
            // frame receipt, input authority or persistence.
            UIImage *last = [self.videoSurface snapshotForCrop:self.activeCrop maximumDimension:1536];
            if (last) {
                self.resizePreview = [[UIImageView alloc] initWithImage:last];
                self.resizePreview.frame = self.image.bounds;
                self.resizePreview.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                self.resizePreview.contentMode = UIViewContentModeScaleAspectFit;
                self.resizePreview.backgroundColor = UIColor.blackColor;
                self.resizePreview.layer.zPosition = 1;
                [self.image addSubview:self.resizePreview];
            }
        }
    } else accepted = [self.protectedVideo retireForVideoChangeToDesktop:desktop completion:^(BOOL clean) {
        CompanionVNCViewer *viewer = weak;
        if (!viewer || viewer.closingVideo != change || viewer.session != change.owner) return;
        if (clean && change.kind == CompanionVNCDisplayConfirmationInputOnly
            && viewer.protectedVideo.requiresTrackpadConfirmation && [viewer videoChangeIsCurrent:change]) {
            // Trackpad never requests a layout or pixels. The user's observation
            // must follow release and is valid for this one pending switch only.
            if (viewer.presentedViewController || !viewer.view.window) {
                [viewer finishVideoChange:change released:NO];
                return;
            }
            UIAlertController *alert = [viewer displayConfirmation:change.kind preset:0
                title:@"Is your Mac’s screen back on?"
                message:@"Check the Mac before continuing. Trackpad & Keyboard won’t show the Mac’s screen here."
                action:@"Screen Is On"];
            viewer.closingVideo = viewer.displayConfirmation;
            viewer.closingVideo.confirmingPhysicalScreen = YES;
            viewer.closingVideo.warnedFiles = change.warnedFiles;
            [viewer presentViewController:alert animated:YES completion:nil];
            return;
        }
        [viewer finishVideoChange:change released:clean];
    }];
    if (!accepted) { self.closingVideo = nil; return NO; }
    self.starting = YES;
    [self hideDesktopRotationShortcut];
    [self releasePointer]; [self cancelTrackpadTouches]; [self resetModifiers];
    self.status.text = live ? @"Resizing Desktop…" : @"Switching display mode…";
    self.status.hidden = NO;
    [self updateStatusPresentation];
    return YES;
}
#endif
- (UIAlertController *)inputOnlyConfirmation {
    if (!self.connectionForegroundAvailable || self.inputOnly || self.textReview) return nil;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (self.protectedVideo) {
        if (![self displayChangeAllowed]) return nil;
        BOOL files = self.filesTransferActiveHandler && self.filesTransferActiveHandler();
        NSString *message = @"Your connection will restart without showing the desktop.";
        if (files) message = [message stringByAppendingString:@" File transfers using this connection will stop."];
        UIAlertController *alert = [self displayConfirmation:CompanionVNCDisplayConfirmationInputOnly preset:0
            title:@"Use Trackpad & Keyboard?" message:message action:@"Switch & Reconnect"];
        self.displayConfirmation.warnedFiles = files;
        return alert;
    }
#endif
    return [self displayConfirmation:CompanionVNCDisplayConfirmationInputOnly preset:0 title:@"Use Trackpad & Keyboard?"
                             message:@"File transfers using this connection will stop." action:@"Continue"];
}
- (UIAlertController *)displayModeConfirmationForPreset:(NSInteger)preset {
    if (preset < 0 || preset > CompanionVNCDesktopPortrait || ![self displayChangeAllowed]
        || ([self.session.diagnosticCounters[@"layoutVirtual"] boolValue] == (preset > 0))) return nil;
    BOOL filesActive = self.filesTransferActiveHandler && self.filesTransferActiveHandler();
    NSString *message = preset > 0 ? @"Your connection will restart. Your Mac’s screen may go dark."
        : @"Your connection will restart to show your Mac’s displays.";
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    CGSize targetPixels = CGSizeZero;
    if (self.protectedVideo && preset > 0) {
        CompanionVNCDesktopSize size;
        if (![self resolveDesktopSizePreset:preset viewportPixels:[self deviceDesktopViewportPixelsForPreset:preset] size:&size]) return nil;
        targetPixels = CGSizeMake(size.width * 2, size.height * 2);
        message = [message stringByAppendingFormat:@" Desktop size: %ld × %ld px.", (long)targetPixels.width, (long)targetPixels.height];
    }
#endif
    if (filesActive) message = [message stringByAppendingString:@" File transfers using this connection will stop."];
    UIAlertController *alert = [self displayConfirmation:CompanionVNCDisplayConfirmationSwitchMode preset:preset
                               title:preset > 0 ? @"Switch to Virtual Display?" : @"Switch to Mirror Mac Screen?"
                             message:message action:@"Switch & Reconnect"];
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    self.displayConfirmation.warnedFiles = filesActive;
    self.displayConfirmation.targetPixels = targetPixels;
#endif
    return alert;
}
- (void)confirmDisplayModePreset:(NSInteger)preset {
    if (self.presentedViewController) return;
    UIAlertController *alert = [self displayModeConfirmationForPreset:preset];
    if (alert) [self presentViewController:alert animated:YES completion:nil];
}
- (BOOL)acceptDisplayModeConfirmation:(CompanionVNCDisplayConfirmation *)confirmation {
    if (!confirmation || self.displayConfirmation != confirmation) return NO;
    self.displayConfirmation = nil;
    if (!confirmation.owner || confirmation.owner != self.session) return NO;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (confirmation.confirmingPhysicalScreen) {
        BOOL valid = self.closingVideo == confirmation && [self.protectedVideo consumeTrackpadRelease];
        [self finishVideoChange:confirmation released:valid];
        return valid;
    }
    if (confirmation.monitorTarget) {
        BOOL video = self.protectedVideo != nil;
        NSArray *views = video ? self.session.desktopDisplayLayout[@"monitors"] : self.displayViews;
        if (views.count < 2 || !self.currentFrameReady || [self.session.diagnosticCounters[@"layoutVirtual"] boolValue]
            || (!confirmation.warnedFiles && self.filesTransferActiveHandler && self.filesTransferActiveHandler())
            || (![confirmation.monitorTarget[@"all"] boolValue]
                && ![CompanionVNCDisplayPicker displayForTarget:confirmation.monitorTarget inDisplays:views])) return NO;
        if (!video) return [self restartDisplayModePreset:0 monitor:confirmation.monitorTarget];
    }
    if (self.protectedVideo) return [self beginVideoChange:confirmation];
#endif
    if (confirmation.kind == CompanionVNCDisplayConfirmationInputOnly) {
        if (!self.connectionForegroundAvailable || self.inputOnly || self.textReview) return NO;
        [self restartInputOnlyConnection]; [self.keyFeedback feedback:@"selection"]; return YES;
    }
    NSInteger target = confirmation.targetPreset;
    if (confirmation.kind == CompanionVNCDisplayConfirmationResize) {
        if (self.desktopWorkspace.preset != target || ![self canOfferDesktopRotationToPreset:target]) return NO;
        CompanionVNCDesktopSize size;
        if (![self resolveDesktopSizePreset:target viewportPixels:[self deviceDesktopViewportPixelsForPreset:target] size:&size]
            || !CGSizeEqualToSize(confirmation.targetPixels, CGSizeMake(size.width * 2, size.height * 2))) return NO;
        [self hideDesktopRotationShortcut];
        BOOL accepted = [self applyDesktopSizePreset:target];
        if (accepted && self.pendingDesktopSizePreset) [self.keyFeedback feedback:@"selection"];
        return accepted;
    }
    if (![self displayChangeAllowed]) return NO;
    BOOL changed = [self.session.diagnosticCounters[@"layoutVirtual"] boolValue] != (target > 0);
    BOOL accepted = [self restartDisplayModePreset:target];
    if (accepted && changed) [self.keyFeedback feedback:@"selection"];
    return accepted;
}
- (void)retireDisplayModeStream {
    [self detachVideoOwner];
    [self retireSessionMenu];
    [self releasePointer]; [self cancelTrackpadTouches]; [self resetModifiers];
    // Intentional retirement cannot publish a generic failure over mode recovery.
    self.session.stateHandler = nil; self.session.frameHandler = nil; self.session.cursorHandler = nil; self.session.displayLayoutHandler = nil;
    [self.session stop];
}
- (void)retireDisplayModeOwner {
    [self retireDisplayModeStream];
    if (self.disconnectHandler) self.disconnectHandler();
}
- (NSInteger)desktopSizeFallbackForPreset:(NSInteger)preset pixels:(CGSize *)pixels {
    NSInteger previous = self.verifiedVirtualDesktopSizePreset;
    CompanionVNCDesktopSize request = {0}, working = {0};
    [self resolveDesktopSizePreset:preset size:&request];
    CGSize verified = self.verifiedVirtualDesktopPixels;
    BOOL exact = (previous != CompanionVNCDesktopPortrait || UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone)
        && CompanionVNCDesktopSizeForVerifiedPixels((int)previous, verified.width, verified.height, &working);
    if (!exact) CompanionVNCDesktopSizeForPreset((int)previous, &working);
    NSInteger fallback = CompanionVNCDesktopFallback((int)preset, (int)previous, request, working);
    *pixels = exact && fallback == previous && (working.width != request.width || working.height != request.height)
        ? verified : CGSizeZero;
    return fallback;
}
- (BOOL)retryWithWorkingSizeAfterPreset:(NSInteger)preset {
    if (self.displayHandoff.automaticReturn) return NO;
    if ((self.displayHandoff.active && self.displayHandoff.fallbackFromPreset) || !self.connectionForegroundAvailable
        || ![self.credentialState loginForResume] || self.inputOnly || self.textReview
        || (self.filesTransferActiveHandler && self.filesTransferActiveHandler())) return NO;
    CGSize pixels;
    NSInteger fallback = [self desktopSizeFallbackForPreset:preset pixels:&pixels];
    if (!fallback) return NO;
    [self discardRequestedDesktopSize:preset];
    CompanionVNCDisplayHandoff *handoff = self.displayHandoff;
    if (!handoff.active) {
        handoff = [CompanionVNCDisplayHandoff new];
        handoff.previousPreset = self.restoredDesktopSizePreset;
        self.displayHandoff = handoff;
    }
    handoff.fallbackFromPreset = preset;
    handoff.fallbackPixels = pixels;
    handoff.targetPreset = fallback;
    handoff.recoveryAttempts = 0;
    [handoff retireVerification];
    handoff.phase = CompanionVNCDisplayHandoffPhaseConnecting;
    handoff.fullRestart = YES;
    [self retireDisplayModeOwner];
    [self advanceRecoveryTo:CompanionVNCRecoveryPhaseReplacing];
    [self startResuming:YES];
    return YES;
}
- (BOOL)deferDisplayFailureForFiles:(NSInteger)stage {
    NSInteger preset = self.pendingDesktopSizePreset;
    if (self.displayHandoff.active && !self.displayHandoff.fallbackFromPreset && (stage == 117 || stage == 120)) {
        NSDictionary *stats = self.session.diagnosticCounters;
        BOOL attempted = [stats[@"probeRequestWritten"] boolValue] || (stage == 120 && self.session.waitingForReplacementVirtualImage);
        if (attempted && ![stats[@"probeInterrupted"] boolValue]) preset = self.displayHandoff.targetPreset;
    }
    return [self deferDisplayFailureForFiles:stage workingSizePreset:preset];
}
- (BOOL)deferDisplayFailureForFiles:(NSInteger)stage workingSizePreset:(NSInteger)preset {
    if (!self.filesTransferActiveHandler || !self.filesTransferActiveHandler()) return NO;
    self.deferredDisplayFailure = @(stage);
    self.deferredDeviceResizePreset = CompanionVNCDesktopUsesDeviceSize((int)preset) ? preset : 0;
    [self.displayHandoff retireVerification];
    [self discardPendingDisplayPreferences];
    [self retireDisplayModeStream];
    if (self.retireDesktopStreamHandler) self.retireDesktopStreamHandler();
    self.status.text = stage == 142 ? @"Desktop disconnected. Waiting for Files…" : @"Display switch stopped. Waiting for Files…";
    self.status.hidden = NO;
    [self updateStatusPresentation];
    [self reportDiagnostics:self.latestCounters];
    return YES;
}
- (void)finishDeferredDisplayFailureAfterFiles {
    if (!self.deferredDisplayFailure || !self.connectionForegroundAvailable
        || (self.filesTransferActiveHandler && self.filesTransferActiveHandler())) return;
    NSInteger stage = self.deferredDisplayFailure.integerValue;
    self.deferredDisplayFailure = nil;
    NSInteger preset = self.deferredDeviceResizePreset;
    self.deferredDeviceResizePreset = 0;
    if (preset) {
        CGSize pixels;
        NSInteger fallback = [self desktopSizeFallbackForPreset:preset pixels:&pixels];
        if (fallback) {
            [self discardRequestedDesktopSize:preset];
            if (!self.displayHandoff.active) {
                self.displayHandoff = [CompanionVNCDisplayHandoff new];
                self.displayHandoff.previousPreset = self.restoredDesktopSizePreset;
            }
            // Give the recovery card a working target without starting a new
            // connection while the user is looking at Files results.
            self.displayHandoff.targetPreset = fallback;
            self.displayHandoff.fallbackFromPreset = preset;
            self.displayHandoff.fallbackPixels = pixels;
            self.displayHandoff.fullRestart = YES;
            self.displayHandoff.phase = CompanionVNCDisplayHandoffPhaseVerifying;
        }
    }
    if (self.disconnectHandler) self.disconnectHandler();
    [self showConnectionFailureStage:stage];
    [self reportDiagnostics:self.latestCounters];
}
- (void)finishDisplayModeAttemptWithFailure:(NSInteger)stage {
    CompanionVNCDisplayHandoff *handoff = self.displayHandoff;
    if ((stage == 117 || stage == 120 || stage == 121) && [self deferDisplayFailureForFiles:stage]) return;
    if (stage == 117 || stage == 120) {
        NSDictionary *stats = self.session.diagnosticCounters;
        BOOL attempted = [stats[@"probeRequestWritten"] boolValue] || (stage == 120 && self.session.waitingForReplacementVirtualImage);
        if (attempted && ![stats[@"probeInterrupted"] boolValue]
            && [self retryWithWorkingSizeAfterPreset:handoff.targetPreset]) return;
    }
    BOOL retryImage = stage == 120 && handoff.recoveryAttempts == 0 && !handoff.fallbackFromPreset;
    BOOL replace = !handoff.automaticReturn && handoff.resizeRequested && handoff.targetPreset > 0 && (stage == 121 || retryImage)
        && self.connectionForegroundAvailable && [self.credentialState loginForResume] != nil;
    [self retireDisplayModeOwner];
    if (!replace) {
        [self showConnectionFailureStage:stage];
        [self reportDiagnostics:self.latestCounters];
        return;
    }
    if (retryImage) handoff.recoveryAttempts++;
    [handoff retireVerification];
    handoff.phase = CompanionVNCDisplayHandoffPhaseConnecting;
    handoff.fullRestart = YES;
    [self advanceRecoveryTo:CompanionVNCRecoveryPhaseReplacing];
    [self startResuming:YES];
}
- (BOOL)restartDisplayModePreset:(NSInteger)preset {
    NSDictionary *monitor = self.displayHandoff.failedPreset ? self.displayHandoff.monitorTarget : nil;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (self.approvedVideoChange) monitor = self.approvedVideoChange.monitorTarget;
#endif
    return [self restartDisplayModePreset:preset monitor:preset == 0 ? monitor : nil];
}
- (BOOL)restartDisplayModePreset:(NSInteger)preset monitor:(NSDictionary *)monitor {
    if (preset < 0 || preset > CompanionVNCDesktopPortrait || !self.connectionForegroundAvailable
        || self.inputOnly || self.textReview || self.deferredDisplayFailure) return NO;
    BOOL approvedVideo = NO, retryingStoppedVideo = NO;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (self.protectedVideo) {
        approvedVideo = self.approvedVideoChange.owner == self.session && self.approvedVideoChange.targetPreset == preset;
        // The failed owner stays attached for diagnostics. An explicit retry of
        // that target needs a new connection, not a live switch or a wake.
        retryingStoppedVideo = self.displayHandoff.failedPreset != nil && self.displayHandoff.targetPreset == preset
            && !self.starting && !self.session.running && !self.closingVideo;
        if (!approvedVideo && !retryingStoppedVideo) return NO;
    }
#endif
    if (!approvedVideo && !self.displayHandoff.failedPreset && ![self displayChangeAllowed]) return NO;
    if (!monitor && !approvedVideo && !self.displayHandoff.failedPreset && [self.session.diagnosticCounters[@"layoutVirtual"] boolValue] == (preset > 0)) return YES;
    BOOL wasVirtual = approvedVideo || [self.session.diagnosticCounters[@"layoutVirtual"] boolValue]
        || (preset == 0 && self.displayHandoff.failedPreset != nil);
    if (![self.credentialState loginForResume]) {
        [self.credentialState editWithUsername:self.username.text ?: @"" password:self.password.text ?: @"" remember:self.remember.on];
        if (!self.credentialState.username.length || !self.credentialState.password.length) { [self showInvalidLogin]; return NO; }
        [self.credentialState beginLogin];
    }
    NSInteger fallbackFrom = self.displayHandoff.failedPreset ? self.displayHandoff.fallbackFromPreset : 0;
    CGSize fallbackPixels = fallbackFrom ? self.displayHandoff.fallbackPixels : CGSizeZero;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    // Forwarding or the reference query can fail while the Standard
    // placeholder is installed. An explicit retry still owns this change.
    BOOL retryingProtectedSwitch = self.displayHandoff.protectedSwitch &&
        self.displayHandoff.failedPreset != nil && self.displayHandoff.targetPreset == preset;
#endif
    self.displayHandoff = [CompanionVNCDisplayHandoff new];
    self.displayHandoff.monitorTarget = monitor;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    self.displayHandoff.protectedSwitch = approvedVideo || retryingStoppedVideo || retryingProtectedSwitch;
#endif
    self.displayHandoff.fallbackFromPreset = fallbackFrom;
    self.displayHandoff.fallbackPixels = fallbackPixels;
    self.displayHandoff.previousPreset = self.restoredDesktopSizePreset;
    self.displayHandoff.targetPreset = preset;
    self.displayHandoff.fullRestart = YES;
    self.displayHandoff.phase = preset == 0 && wasVirtual
        ? CompanionVNCDisplayHandoffPhaseWaitingForCleanup : CompanionVNCDisplayHandoffPhaseConnecting;
    self.restoredDesktopSizePreset = preset; // Draft; persistence waits for verified pixels.
    self.desktopSizeRestored = YES; self.pendingDesktopSizePreset = 0; self.pendingStreamDisplayID = nil;
    self.session.displayHandoffInputBlocked = YES;
    [self retireDisplayModeOwner];
    self.selectedDisplay = nil; self.displayViews = @[]; self.displayLayout = nil; self.displayAspect = 0;
    self.resumeDisplayID = nil; self.resumeCropSize = CGSizeZero; self.awaitingReplacementLayout = NO;
    self.pendingRestorationFrame = nil; self.initialDisplayApplied = YES;
    if (retryingStoppedVideo) [self startResuming:YES retryingStoppedVideo:YES];
    else [self startResuming:YES];
    return self.starting;
}
- (BOOL)applyMirrorDisplay { return [self restartDisplayModePreset:0]; }
- (void)showDesktopSizeFallbackNotice {
    NSDictionary *stats = self.session.diagnosticCounters;
    NSInteger width = [stats[@"framebufferWidth"] integerValue], height = [stats[@"framebufferHeight"] integerValue];
    if (width <= 0 || height <= 0) return;
    NSString *notice = [NSString stringWithFormat:@"Requested size unavailable. Showing %ld × %ld px.", (long)width, (long)height];
    self.displayNoticeUntil = NSProcessInfo.processInfo.systemUptime + 5;
    self.status.text = notice;
    self.status.hidden = NO;
    [self updateStatusPresentation];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, notice);
    __weak CompanionVNCViewer *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        CompanionVNCViewer *strong = weak;
        if (strong && [strong.status.text isEqualToString:notice]) [strong updateConnectionChrome];
    });
}
- (void)completeDisplayModeVerified:(BOOL)verified {
    if (!self.displayHandoff.active) return;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (![self validateVideoStartup]) return;
#endif
    NSInteger target = self.displayHandoff.targetPreset;
    [self.displayHandoff finishWithOutcome:verified ? 2 : 1];
    self.desktopSizeRestored = YES;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (target == 0 && self.displayHandoff.monitorTarget && !self.displayHandoff.resumingStandard) {
        if (self.protectedVideo) self.displayHandoff.monitorTarget = nil;
        else [self applyMonitorTarget];
    }
#endif
    self.session.displayHandoffInputBlocked = NO; self.statusGeneration++;
    if (self.displayHandoff.resumingStandard) {
        if (target == 0) [self restoreSavedDisplay];
        return;
    }
    if (verified && !self.displayHandoff.fallbackFromPreset) [self retainDesktopSizePreset:target];
    else if (CompanionVNCDesktopUsesDeviceSize((int)target) || self.displayHandoff.fallbackFromPreset) {
        [self discardRequestedDesktopSize:target];
        self.restoredDesktopSizePreset = self.displayHandoff.previousPreset;
        if (verified) [self recordVerifiedDesktopSize:target];
        [self showDesktopSizeFallbackNotice];
    }
    if (target == 0) [self restoreSavedDisplay];
}
- (void)expireDisplayModeVerification:(id<CompanionDesktopSession>)owner generation:(NSUInteger)generation {
    CompanionVNCDisplayHandoff *handoff = self.displayHandoff;
    if (self.session != owner || ![handoff.verificationDeadline isEqual:@(generation)]
        || !handoff.active || !self.connectionForegroundAvailable) return;
    if (handoff.targetPreset > 0 && !handoff.resizeRequested && owner.replacementVirtualDisplayPreset == 0) {
        // The first image may already be presented while its readiness callback is queued.
        [self updateDisplayModeRestoration];
        if (self.session != owner || ![handoff.verificationDeadline isEqual:@(generation)]) return;
        if (owner.waitingForVirtualStartupImage || handoff.resizeRequested) {
            // The session bounds the image wait. Keep a guard for any subsequent unwritten request.
            [handoff retireVerification];
            [self armDisplayModeVerification];
            return;
        }
    }
    if (owner.waitingForReplacementVirtualImage
        || (handoff.resizeRequested && [owner.diagnosticCounters[@"probeRequestWritten"] boolValue])) return;
    NSInteger failure = self.displayHandoff.targetPreset > 0 ? 117 : 118;
    if (CompanionVNCDesktopUsesDeviceSize((int)handoff.targetPreset)) failure = 119;
    [self finishDisplayModeAttemptWithFailure:failure];
}
- (void)scheduleVirtualDisplayHandoffDeadline:(id<CompanionDesktopSession>)owner generation:(NSUInteger)generation {
    __weak CompanionVNCViewer *weak = self; __weak id<CompanionDesktopSession> weakOwner = owner;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [weak checkVirtualDisplayHandoffDeadline:weakOwner generation:generation];
    });
}
- (void)checkVirtualDisplayHandoffDeadline:(id<CompanionDesktopSession>)owner generation:(NSUInteger)generation {
    CompanionVNCDisplayHandoff *handoff = self.displayHandoff;
    if (!owner || self.session != owner || ![handoff.verificationDeadline isEqual:@(generation)]
        || (!handoff.resizeRequested && owner.replacementVirtualDisplayPreset == 0) || !self.connectionForegroundAvailable) return;
    NSInteger stage = [owner expiredVirtualDisplayHandoffStageAtTime:NSProcessInfo.processInfo.systemUptime];
    if (!stage) {
        [self scheduleVirtualDisplayHandoffDeadline:owner generation:generation];
        return;
    }
    // A frame may already be presented while its state callback is queued.
    [self updateDisplayModeRestoration];
    if (![handoff.verificationDeadline isEqual:@(generation)] || self.session != owner || self.displayHandoff != handoff) return;
    [self finishDisplayModeAttemptWithFailure:stage];
}
- (void)armDisplayModeVerification {
    CompanionVNCDisplayHandoff *handoff = self.displayHandoff;
    if (handoff.verificationTimed || !self.session.established || !self.connectionForegroundAvailable) return;
    if (handoff.phase == CompanionVNCDisplayHandoffPhaseConnecting) handoff.phase = CompanionVNCDisplayHandoffPhaseVerifying;
    NSUInteger generation = ++handoff.verificationGeneration;
    handoff.verificationDeadline = @(generation);
    __weak CompanionVNCViewer *weak = self; __weak id<CompanionDesktopSession> owner = self.session;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 40 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (weak.displayHandoff == handoff) [weak expireDisplayModeVerification:owner generation:generation];
    });
    if (handoff.resizeRequested || owner.replacementVirtualDisplayPreset > 0) {
        [self scheduleVirtualDisplayHandoffDeadline:owner generation:generation];
    }
}
- (void)updateDisplayModeRestoration {
    CompanionVNCDisplayHandoff *handoff = self.displayHandoff;
    if (self.deferredDisplayFailure || !handoff.active || handoff.requiresCleanup || handoff.retryScheduled
        || !self.connectionForegroundAvailable) return;
    NSDictionary *stats = self.session.diagnosticCounters;
    if (handoff.resizeRequested && [stats[@"probeInterrupted"] boolValue]) {
        [self finishDisplayModeAttemptWithFailure:121]; return;
    }
    [self armDisplayModeVerification];
    if (self.displayHandoff.targetPreset > 0 && self.displayHandoff.resizeRequested
        && ([stats[@"probeOutcome"] integerValue] == 3 || [stats[@"probeOutcome"] integerValue] == 4)) {
        NSInteger stage = [stats[@"failureStage"] integerValue];
        if (!CompanionVNCDesktopUsesDeviceSize((int)handoff.targetPreset) || stage == 117 || stage == 120
            || [stats[@"probeVerificationFailed"] boolValue]) {
            NSInteger failure = stage == 120 ? 120 : 117;
            if (!self.session.running && [stats[@"probeRequestWritten"] isEqual:@NO]) failure = 119;
            [self finishDisplayModeAttemptWithFailure:failure]; return;
        }
    }
    if (!stats[@"layoutVirtual"]) return;
    BOOL virtual = [stats[@"layoutVirtual"] boolValue];
    BOOL hasLayout = [stats[@"layoutCount"] unsignedIntegerValue] > 0;
    BOOL freshFrame = self.currentFrameReady && !self.restoreViewportPending;
    if (!freshFrame && !(handoff.targetPreset > 0 && hasLayout && !virtual && self.session.established)) return;
    if (!hasLayout) {
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
        if (handoff.requiresVerifiedVirtualLayout) return;
#endif
        // Initial legacy connections keep their ordinary behavior. A mode change
        // on a previously validated Apple host must wait for its new metadata.
        if (!self.displayHandoff.fullRestart && ![stats[@"appleDisplayProtocol"] boolValue]) [self completeDisplayModeVerified:NO];
        return;
    }
    if (self.displayHandoff.targetPreset > 0) {
        if ([self desktopSizeMatchesPreset:self.displayHandoff.targetPreset]) {
            if (freshFrame) [self completeDisplayModeVerified:YES];
            return;
        }
        if (!handoff.resizeRequested && [self.session requestDesktopSizePresetForHandoff:handoff.targetPreset]) {
            handoff.phase = CompanionVNCDisplayHandoffPhaseWaitingForResize;
            if (self.session.replacementVirtualDisplayPreset == 0) {
                [self scheduleVirtualDisplayHandoffDeadline:self.session generation:handoff.verificationGeneration];
            }
        }
        return;
    }
    if (!virtual) {
        NSInteger width = [stats[@"layoutWidth"] integerValue], height = [stats[@"layoutHeight"] integerValue];
        if (width <= 0 || height <= 0 || width != [stats[@"framebufferWidth"] integerValue]
            || height != [stats[@"framebufferHeight"] integerValue]) return;
    }
    [self.displayHandoff.observedLayouts addObject:@(virtual)];
    if (!virtual) { [self completeDisplayModeVerified:YES]; return; }
    [self advanceRecoveryTo:CompanionVNCRecoveryPhaseReplacing];
    handoff.phase = CompanionVNCDisplayHandoffPhaseRetryScheduled; self.starting = YES;
    id<CompanionDesktopSession> owner = self.session; __weak CompanionVNCViewer *weak = self;
    BOOL exhausted = handoff.automaticReturn || handoff.resumingStandard || handoff.recoveryAttempts >= 1;
    dispatch_async(dispatch_get_main_queue(), ^{
        CompanionVNCViewer *strong = weak;
        if (!strong || strong.session != owner || strong.exited || strong.displayHandoff != handoff || !handoff.retryScheduled) return;
        handoff.phase = CompanionVNCDisplayHandoffPhaseVerifying;
        if (!strong.connectionForegroundAvailable) return;
        [strong retireDisplayModeOwner];
        if (exhausted) { [strong showConnectionFailureStage:116]; [strong reportDiagnostics:strong.latestCounters]; return; }
        handoff.recoveryAttempts++;
        handoff.fullRestart = YES;
        handoff.phase = CompanionVNCDisplayHandoffPhaseWaitingForCleanup;
        [strong startResuming:YES];
    });
}
- (CGSize)capturedDesktopViewportPixelsForPreset:(NSInteger)preset {
    return preset == CompanionVNCDesktopPortrait ? self.session.devicePortraitViewportPixels : self.session.deviceLandscapeViewportPixels;
}
- (void)captureDesktopViewportPixels:(CGSize)pixels forPreset:(NSInteger)preset {
    if (preset == CompanionVNCDesktopPortrait) self.session.devicePortraitViewportPixels = pixels;
    else self.session.deviceLandscapeViewportPixels = pixels;
}
- (CGSize)deviceDesktopViewportPixelsForPreset:(NSInteger)preset {
    UIScreen *screen = self.view.window.windowScene.screen;
    if (!screen) return [self capturedDesktopViewportPixelsForPreset:preset];
    CGRect bounds = self.view.bounds;
    CGRect safe = UIEdgeInsetsInsetRect(bounds, self.view.safeAreaInsets);
    BOOL portrait = preset == CompanionVNCDesktopPortrait;
    BOOL project = portrait != (bounds.size.height >= bounds.size.width);
    CGFloat toolbarSpace = self.fullscreen ? 0
        : MAX(self.toolbar.bounds.size.height, self.toolbar.intrinsicContentSize.height) + DesktopCanvasMargin + DesktopToolbarBottomMargin;
    CGSize usable;
    CGRect content, input;
    CGRect division = [self activeDivision];
    BOOL book = CompanionVNCBookRegions(safe, division, &content, &input);
    BOOL divided = book || CompanionVNCTabletopRegions(safe, division, &content, &input);
    if (project && !divided) {
        // Rotate the current safe area. The shortcut rows stay below the desktop.
        usable = CGSizeMake(safe.size.height, safe.size.width - DesktopCanvasMargin - toolbarSpace);
    } else {
        CGFloat bottom = CGRectGetMaxY(safe) - (book ? 0 : toolbarSpace);
        if (divided) bottom = MIN(bottom, CGRectGetMaxY(content) - DesktopCanvasMargin);
        usable = CGSizeMake(divided ? content.size.width : safe.size.width, bottom - [self immersiveCanvasTopInset]);
    }
    return CGSizeMake(MAX(0, usable.width) * screen.nativeScale, MAX(0, usable.height) * screen.nativeScale);
}
- (BOOL)resolveDesktopSizePreset:(NSInteger)preset viewportPixels:(CGSize)pixels size:(CompanionVNCDesktopSize *)size {
    if (preset < CompanionVNCDesktopLargerText || preset > CompanionVNCDesktopPortrait
        || (preset == CompanionVNCDesktopPortrait && UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone)) return NO;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (self.protectedVideo) return CompanionVNCDesktopSizeForVideoViewport((int)preset, pixels.width, pixels.height, size);
#endif
    return CompanionVNCDesktopSizeForDeviceViewport((int)preset, pixels.width, pixels.height, size);
}
- (BOOL)resolveDesktopSizePreset:(NSInteger)preset size:(CompanionVNCDesktopSize *)size {
    return [self resolveDesktopSizePreset:preset viewportPixels:[self capturedDesktopViewportPixelsForPreset:preset] size:size];
}
- (BOOL)desktopSizeMatchesPreset:(NSInteger)preset {
    CompanionVNCDesktopSize size;
    CompanionVNCDisplayHandoff *handoff = self.displayHandoff;
    if (handoff.active && handoff.targetPreset == preset && !CGSizeEqualToSize(handoff.fallbackPixels, CGSizeZero)) {
        CGSize pixels = handoff.fallbackPixels;
        return CompanionVNCDesktopSizeForVerifiedPixels((int)preset, pixels.width, pixels.height, &size)
            && [self desktopSizeMatchesSize:size requiresOrientation:YES];
    }
    return [self resolveDesktopSizePreset:preset size:&size] && [self desktopSizeMatchesPreset:preset size:size];
}
- (BOOL)desktopSizeMatchesPreset:(NSInteger)preset size:(CompanionVNCDesktopSize)size {
    return [self desktopSizeMatchesSize:size requiresOrientation:CompanionVNCDesktopUsesDeviceSize((int)preset)];
}
- (BOOL)desktopSizeMatchesSize:(CompanionVNCDesktopSize)size requiresOrientation:(BOOL)requiresOrientation {
    NSDictionary *stats = self.session.diagnosticCounters;
    int layoutWidth = [stats[@"layoutWidth"] intValue], layoutHeight = [stats[@"layoutHeight"] intValue];
    return [stats[@"layoutVirtual"] boolValue] && [stats[@"layoutCount"] integerValue] == 1
        && CompanionVNCDesktopSizeMatches(layoutWidth, layoutHeight, size.width * 2, size.height * 2,
                                          requiresOrientation)
        && [stats[@"framebufferWidth"] intValue] == layoutWidth && [stats[@"framebufferHeight"] intValue] == layoutHeight
        && self.currentFrameReady;
}
- (void)recordVerifiedDesktopSize:(NSInteger)preset {
    if (preset <= 0) return;
    NSDictionary *stats = self.session.diagnosticCounters;
    CGSize pixels = CGSizeMake([stats[@"framebufferWidth"] intValue], [stats[@"framebufferHeight"] intValue]);
    self.verifiedVirtualDesktopSizePreset = preset;
    self.verifiedVirtualDesktopPixels = pixels;
    if (self.desktopSizeVerifiedHandler) self.desktopSizeVerifiedHandler(preset, pixels);
}
- (void)discardRequestedDesktopSize:(NSInteger)preset {
    if (preset != self.requestedVirtualDesktopSizePreset || preset <= 0) return;
    self.requestedVirtualDesktopSizePreset = 0;
    if (self.desktopSizeRejectedHandler) self.desktopSizeRejectedHandler(preset);
}
- (void)retainDesktopSizePreset:(NSInteger)preset {
    self.desktopSizeRestored = YES;
    self.displayHandoff.fallbackFromPreset = 0;
    self.restoredDesktopSizePreset = preset;
    if (preset > 0) {
        self.preferredVirtualDesktopSizePreset = preset;
        if (self.requestedVirtualDesktopSizePreset == preset) self.requestedVirtualDesktopSizePreset = 0;
        [self recordVerifiedDesktopSize:preset];
    }
    if (self.desktopSizeSelectionHandler) self.desktopSizeSelectionHandler(preset);
}
- (BOOL)applyDesktopSizePreset:(NSInteger)preset {
    return [self applyDesktopSizePreset:preset advertisedPixels:nil];
}
- (BOOL)applyDesktopSizePreset:(NSInteger)preset advertisedPixels:(NSValue *)advertised {
    if (![self displayChangeAllowed]) return NO;
    BOOL deviceSize = CompanionVNCDesktopUsesDeviceSize((int)preset);
    if (deviceSize) [self.view layoutIfNeeded];
    CGSize pixels = deviceSize ? [self deviceDesktopViewportPixelsForPreset:preset] : CGSizeZero;
    CompanionVNCDesktopSize size;
    if (![self resolveDesktopSizePreset:preset viewportPixels:pixels size:&size]) {
        if (advertised) [self showViewMenu];
        return NO;
    }
    if (advertised && !CGSizeEqualToSize(advertised.CGSizeValue, CGSizeMake(size.width * 2, size.height * 2))) {
        [self showViewMenu];
        return NO;
    }
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    if (self.protectedVideo) {
        CGSize target = CGSizeMake(size.width * 2, size.height * 2);
        if ([self.session.diagnosticCounters[@"layoutVirtual"] boolValue] && CGSizeEqualToSize(self.protectedVideo.videoSurface.pixelSize, target)) {
            if (deviceSize) [self captureDesktopViewportPixels:pixels forPreset:preset];
            [self retainDesktopSizePreset:preset];
            return YES;
        }
        if (self.presentedViewController) return NO;
        UIAlertController *alert = [self videoSizeConfirmation:preset pixels:target rotation:NO];
        if (alert) [self presentViewController:alert animated:YES completion:nil];
        return NO;
    }
#endif
    if ([self desktopSizeMatchesPreset:preset size:size]) { [self retainDesktopSizePreset:preset]; return YES; }
    [self releasePointer]; [self cancelTrackpadTouches]; [self resetModifiers];
    CGSize previousPixels = [self capturedDesktopViewportPixelsForPreset:preset];
    if (deviceSize) [self captureDesktopViewportPixels:pixels forPreset:preset];
    if (![self.session requestDesktopSizePreset:preset]) {
        if (deviceSize) [self captureDesktopViewportPixels:previousPixels forPreset:preset];
        return NO;
    }
    self.desktopSizeRestored = YES; self.pendingDesktopSizePreset = preset; self.lateDesktopSizePreset = 0;
    self.status.text = @"Resizing Desktop…"; self.status.hidden = NO;
    [self updateStatusPresentation]; return YES;
}
- (void)updateDesktopSizeState {
    if (self.pendingStreamDisplayID) {
        NSInteger result = [self.session.diagnosticCounters[@"probeOutcome"] integerValue];
        if ((result == 2 && self.currentFrameReady) || result == 3 || result == 4 || !self.session.running) {
            NSNumber *identifier = self.pendingStreamDisplayID; self.pendingStreamDisplayID = nil;
            if (result == 2 && self.currentFrameReady) {
                NSDictionary *selected = nil;
                for (NSDictionary *d in self.displayViews) if ([d[@"id"] isEqual:identifier]) selected = d;
                [self selectDisplay:identifier.unsignedIntValue ? selected : nil];
                if (self.restoringStreamViewport && CGSizeEqualToSize(self.activeCrop.size, self.resumeCropSize))
                    [self applyViewportRatio:self.resumeZoomRatio center:self.resumeCenter];
                if (self.displaySelectionHandler) self.displaySelectionHandler(identifier.unsignedIntValue ? identifier : nil);
                self.status.hidden = YES;
            } else if (self.session.connected) {
                self.displayNoticeUntil = NSProcessInfo.processInfo.systemUptime + 4;
                self.status.text = @"The Mac couldn’t stream that display. Showing the current desktop."; self.status.hidden = NO;
            }
            self.restoringStreamViewport = NO;
            [self updateStatusPresentation];
        }
    }
    if (self.displayHandoff.active && self.foreground && !self.inputInactive) [self updateDisplayModeRestoration];
    if (self.pendingDesktopSizePreset) {
        NSDictionary *stats = self.session.diagnosticCounters;
        NSInteger result = [stats[@"probeOutcome"] integerValue];
        if (result == 2 && self.currentFrameReady) {
            if ([self desktopSizeMatchesPreset:self.pendingDesktopSizePreset]) {
                [self retainDesktopSizePreset:self.pendingDesktopSizePreset];
                self.status.hidden = YES;
            } else {
                self.displayNoticeUntil = NSProcessInfo.processInfo.systemUptime + 4;
                self.status.text = @"The Mac selected a different desktop size."; self.status.hidden = NO;
            }
            self.pendingDesktopSizePreset = 0;
        } else if (result == 3 || result == 4 || !self.session.running) {
            self.lateDesktopSizePreset = (result == 3 || result == 4) && self.session.running ? self.pendingDesktopSizePreset : 0;
            self.pendingDesktopSizePreset = 0;
            if (self.session.connected) {
                self.displayNoticeUntil = NSProcessInfo.processInfo.systemUptime + 4;
                self.status.text = result == 4 ? @"The Mac selected a different desktop size." : @"Desktop size could not be changed.";
                self.status.hidden = NO;
            }
        }
        [self updateStatusPresentation];
    }
    if (self.lateDesktopSizePreset && !self.displayHandoff.active && self.connectionForegroundAvailable
        && [self.session.diagnosticCounters[@"probeOutcome"] integerValue] == 2 && [self desktopSizeMatchesPreset:self.lateDesktopSizePreset]) {
        [self retainDesktopSizePreset:self.lateDesktopSizePreset]; self.lateDesktopSizePreset = 0;
        self.displayNoticeUntil = 0; self.status.hidden = YES; [self updateStatusPresentation];
    }
    if (!self.desktopSizeRestored && self.foreground && !self.inputInactive && !self.inputOnly
        && !self.restoreViewportPending && !self.checkingResume && self.currentFrameReady) {
        if (self.restoredDesktopSizePreset == 0) { self.desktopSizeRestored = YES; [self restoreSavedDisplay]; }
        else if (self.session.desktopSizeAvailable) {
            self.desktopSizeRestored = YES;
            [self applyDesktopSizePreset:self.restoredDesktopSizePreset];
        }
    }
}
- (NSArray<NSDictionary *> *)desktopSizeChoices {
    NSMutableArray *items = [NSMutableArray new];
    [self.view layoutIfNeeded];
    NSInteger verifiedPreset = self.verifiedVirtualDesktopSizePreset;
    CompanionVNCDesktopSize verifiedSize;
    BOOL verifiedDeviceIsActive = CompanionVNCDesktopUsesDeviceSize((int)verifiedPreset)
        && [self resolveDesktopSizePreset:verifiedPreset viewportPixels:self.verifiedVirtualDesktopPixels size:&verifiedSize]
        && [self desktopSizeMatchesPreset:verifiedPreset size:verifiedSize];
    for (DirectDesktopSizeOption *option in DirectDesktopSizeOption.options) {
        NSInteger preset = option.preset;
        CompanionVNCDesktopSize size;
        BOOL deviceSize = CompanionVNCDesktopUsesDeviceSize((int)preset);
        CGSize pixels = deviceSize ? [self deviceDesktopViewportPixelsForPreset:preset] : CGSizeZero;
        if (![self resolveDesktopSizePreset:preset viewportPixels:pixels size:&size]) continue;
        BOOL selected = verifiedDeviceIsActive ? preset == verifiedPreset
            : !deviceSize && [self desktopSizeMatchesPreset:preset size:size];
        NSString *detail = preset == CompanionVNCDesktopBalanced ? @" · Recommended" : @"";
        NSString *subtitle = [NSString stringWithFormat:@"%u × %u px%@", size.width * 2u, size.height * 2u, detail];
        if (selected && verifiedDeviceIsActive && (verifiedSize.width != size.width || verifiedSize.height != size.height))
            subtitle = [@"Resize to " stringByAppendingString:subtitle];
        NSMutableDictionary *row = [@{@"kind": @"desktopSize", @"preset": @(preset), @"title": option.title,
            @"subtitle": subtitle, @"symbol": option.symbol, @"selected": @(selected)} mutableCopy];
        if (deviceSize) row[@"resizePixels"] = [NSValue valueWithCGSize:CGSizeMake(size.width * 2, size.height * 2)];
        [items addObject:row];
    }
    return items;
}
// Build one immutable menu snapshot when it opens. Live frames and readiness
// changes must not replace a row while the user is reaching for it.
- (NSArray<NSDictionary *> *)displayMenuSections {
    NSMutableArray *sections = [NSMutableArray new];
    if (!self.inputOnly) {
        BOOL virtualDisplay = [self.session.diagnosticCounters[@"layoutVirtual"] boolValue];
        NSDictionary *catalogue = self.session.desktopDisplayLayout;
        BOOL sizingSupported = [catalogue[@"views"] count] > 0;
        // The active stream can contain one monitor while the retained host
        // catalogue still offers multiple monitors and All Displays.
        NSArray *availableDisplays = sizingSupported ? catalogue[@"views"] : self.displayViews;
        BOOL monitorHandoff = NO;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
        if (self.protectedVideo) {
            availableDisplays = catalogue[@"monitors"];
            monitorHandoff = YES;
        } else if (self.displayHandoff.monitorTarget) {
            availableDisplays = self.displayViews;
            monitorHandoff = YES;
        }
#endif
        BOOL busy = !self.foreground || self.inputInactive || self.displayHandoff.active || self.restoreViewportPending || self.checkingResume
            || self.pendingDesktopSizePreset || self.pendingStreamDisplayID || !self.currentFrameReady;
        BOOL unavailable = busy || ![self displayChangeAllowed];
        NSMutableArray *modeItems = [NSMutableArray new];
        if (sizingSupported) {
            [modeItems addObject:@{@"kind": @"virtualDisplay", @"title": @"Virtual Display", @"subtitle": @"Remote desktop · Mac screen may go dark", @"symbol": @"display", @"selected": @(virtualDisplay), @"disabled": @(unavailable)}];
            if (virtualDisplay) {
                [modeItems addObject:@{@"kind": @"desktopSizeMenu", @"title": @"Desktop Size",
                    @"choices": [self desktopSizeChoices], @"disabled": @(unavailable)}];
            }
            [modeItems addObject:@{@"kind": @"mirrorDisplay", @"title": @"Mirror Mac Screen", @"subtitle": @"Original resolution · Mac screen stays visible", @"symbol": @"display.2", @"selected": @(!virtualDisplay && self.currentFrameReady), @"disabled": @(unavailable)}];
        }
        if (!virtualDisplay && availableDisplays.count > 1) {
            CGFloat aspect = sizingSupported ? [catalogue[@"aspectRatio"] doubleValue] : self.displayAspect;
            BOOL primaryVideo = monitorHandoff && catalogue[@"monitors"] != nil;
            if (primaryVideo) aspect = [catalogue[@"monitorAspect"] doubleValue];
            NSArray *choices = [CompanionVNCDisplayPicker choicesForDisplays:availableDisplays layoutAspect:aspect
                selectedID:self.selectedDisplay[@"id"] streaming:sizingSupported
                monitorOwner:monitorHandoff ? self.session.connectionIdentifier : nil primaryVideo:primaryVideo];
            [modeItems addObject:@{@"kind": @"displays", @"title": @"Monitor", @"choices": choices,
                @"disabled": @(sizingSupported ? unavailable : busy || ![self localMonitorLayoutAvailable])}];
        }
        if (modeItems.count) [sections addObject:@{@"title": @"Screen Sharing", @"items": modeItems}];
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
        if (self.protectedVideo && self.pictureInPictureMenuItem) {
            NSMutableDictionary *item = self.pictureInPictureMenuItem().mutableCopy;
            if (busy) item[@"disabled"] = @YES;
            [sections addObject:@{@"title": @"When Leaving the App", @"items": @[item]}];
        }
#endif
        CGPoint fittedOffset = CGPointMake(-self.canvas.contentInset.left, -self.canvas.contentInset.top);
        BOOL fitted = fabs(self.canvas.zoomScale - self.canvas.minimumZoomScale) < .001
            && fabs(self.canvas.contentOffset.x - fittedOffset.x) < 1 && fabs(self.canvas.contentOffset.y - fittedOffset.y) < 1;
        [sections addObject:@{@"title": @"View", @"items": @[
            @{@"kind": @"fit", @"title": @"Fit to Window", @"symbol": @"arrow.down.right.and.arrow.up.left", @"disabled": @(busy || !self.hasDesktopContent || fitted)},
            @{@"kind": @"copyText", @"title": @"Copy Text from Screen", @"symbol": @"text.viewfinder", @"disabled": @(![self canCopyScreenText])}]}];
    }
    NSMutableArray *presentation = [@[
        @{@"kind": @"inputOnly", @"title": self.inputOnly ? @"Show Mac Screen" : @"Trackpad & Keyboard Only", @"symbol": self.inputOnly ? @"desktopcomputer" : @"rectangle.and.hand.point.up.left", @"disabled": @(!self.connectionForegroundAvailable || (self.inputOnly && (self.starting || self.restoreViewportPending || self.checkingResume)))},
        @{@"kind": @"fullscreen", @"title": self.fullscreen ? @"Show Keyboard Bar" : @"Hide Keyboard Bar", @"symbol": self.fullscreen ? @"keyboard" : @"keyboard.chevron.compact.down"}] mutableCopy];
    if (self.inputOnly && !self.fullscreen) {
        [presentation addObject:@{@"kind": @"trackpadKeyboardBar",
            @"title": self.remoteControls.trackpadShowsKeyboardBar ? @"Use Compact Dock" : @"Show Full Keyboard Bar",
            @"symbol": @"rectangle.grid.1x2"}];
    }
    [sections addObject:@{@"title": @"Presentation", @"items": presentation}];
    return sections;
}
- (void)showViewMenu { [self presentMenu:@"Display" sections:[self displayMenuSections]]; }
- (NSArray<NSDictionary *> *)inputMenuSections {
    NSMutableArray *sections = [NSMutableArray new];
    if (!self.inputOnly) [sections addObject:@{@"title": @"Pointer Mode", @"items": @[
        @{@"kind": @"setPointer", @"title": @"Pointer", @"symbol": @"cursorarrow", @"selected": @(!self.trackpadMode)},
        @{@"kind": @"setTrackpad", @"title": @"Trackpad", @"symbol": @"cursorarrow.motionlines", @"selected": @(self.trackpadMode)}]}];
    [sections addObject:@{@"title": @"Keyboard", @"items": @[
        @{@"kind": @"composeText", @"title": @"Compose Text", @"symbol": @"square.and.pencil", @"disabled": @(![self composedTextAvailable])},
        @{@"kind": @"keyboard", @"title": self.input.isFirstResponder ? @"Hide Keyboard" : (self.inputOnly ? @"Type on Mac" : @"Show Keyboard"), @"symbol": self.input.isFirstResponder ? @"keyboard.chevron.compact.down" : @"keyboard"},
        @{@"kind": @"keys", @"title": @"Keypad", @"symbol": @"rectangle.grid.3x2", @"submenu": @YES, @"disabled": @(![self sessionKeyInputAvailable])}]}];
    return sections;
}
- (void)showInputMenu { [self presentMenu:@"Input" sections:[self inputMenuSections]]; }
- (void)retireTextDraft {
    [self retireTrackpadVolume];
    if (self.textComposer.sending) self.textSendInterrupted = YES;
    self.textGeneration++; [self.textComposer invalidate];
}
- (void)showTextSendWarning {
    if (self.recoveryController) return;
    // A connected trackpad has no framebuffer. Using the login panel here
    // would hide its controls behind connection progress.
    BOOL overlay = self.hasDesktopContent || (self.inputOnly && self.session.connected);
    __weak CompanionVNCViewer *weak = self;
    [self showRecoveryController:[DirectRecoveryBridgeV1 interruptedTextWithDone:^{
        [weak acknowledgeTextSendWarning];
    }] overFrame:overlay];
}
- (void)acknowledgeTextSendWarning {
    self.textSendInterrupted = NO;
    [self clearRecovery]; self.image.alpha = 1; [self updateConnectionChrome];
}
- (BOOL)composedTextAvailable {
    return self.foreground && !self.exited && !self.inputInactive && !self.checkingResume
        && !self.restoreViewportPending && !self.textReview && self.session.composedTextReady;
}
- (void)showTextComposer {
    [self showTextComposerWithInitialText:nil savedTitle:nil available:^{ return YES; }];
}
- (void)showTextComposerWithInitialText:(NSString *)initialText savedTitle:(NSString *)savedTitle available:(BOOL (^)(void))available {
    if (![self composedTextAvailable] || !available()) return;
    if (!self.textComposer) self.textComposer = [[DirectTextComposer alloc] initWithMacName:self.macName ?: @"Mac" mode:self.inputOnly ? @"trackpad" : @"desktop"];
    self.textComposer.shortcutBar = self.toolbar;
    [self.view endEditing:YES]; [self.loginScroll endEditing:YES]; [self clearControlModifiers]; [self releasePointer];
    [self cancelTrackpadTouches]; [self.controls close];
    __weak CompanionVNCViewer *weak = self;
    __weak id<CompanionDesktopSession> owner = self.session;
    NSUInteger generation = self.textGeneration;
    self.textComposer.interruptionHandler = ^{ weak.textSendInterrupted = YES; };
    void (^present)(void) = ^{
        CompanionVNCViewer *strong = weak;
        if (!strong || strong.textReview || strong.session != owner || strong.textGeneration != generation
            || ![strong composedTextAvailable] || !available()) return;
        [strong.textComposer presentFrom:strong initialText:initialText savedTitle:savedTitle available:^BOOL {
            CompanionVNCViewer *current = weak;
            return current && owner && current.session == owner && current.textGeneration == generation
                && [current composedTextAvailable] && available();
        } send:^(NSString *text, void (^complete)(DirectTextDeliveryStatus, NSString *)) {
            CompanionVNCViewer *current = weak;
            if (!current || !owner || current.session != owner || current.textGeneration != generation
                || ![current composedTextAvailable] || !available()) {
                complete(DirectTextDeliveryStatusRejected, @"The session changed. Nothing was sent."); return;
            }
            [current clearControlModifiers];
            BOOL started = [DirectTextComposer sendDesktopText:text session:owner current:^BOOL {
                CompanionVNCViewer *active = weak;
                return active && owner && active.session == owner && active.textGeneration == generation
                    && [active composedTextAvailable];
            } completion:^(BOOL written) {
                CompanionVNCViewer *active = weak;
                if (active && active.session == owner && active.textGeneration == generation) {
                    if (!written) active.textSendInterrupted = YES;
                    [active.remoteControls refresh];
                }
                complete(written ? DirectTextDeliveryStatusWritten : DirectTextDeliveryStatusUncertain,
                         written ? nil : @"Text may have been partially sent. Check your Mac before sending it again.");
            }];
            if (started) [current.remoteControls refresh];
            else complete(DirectTextDeliveryStatusRejected, @"Input is busy. Nothing was queued. Try Send Text again.");
        }];
    };
    if (self.presentedViewController) [self dismissViewControllerAnimated:YES completion:present];
    else present();
}
- (DesktopConnectionSnapshot *)connectionSnapshot {
    return [self connectionSnapshotForStage:self.loginIssueDetails.length ? @(self.recoveryStage) : nil];
}
- (DesktopConnectionSnapshot *)connectionSnapshotForStage:(NSNumber *)stage {
    BOOL ready = self.session.connected && self.connectionForegroundAvailable && !self.displayHandoff.active
        && !self.checkingResume && !self.restoreViewportPending && (self.inputOnly || self.currentFrameReady);
    BOOL video = NO;
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    video = self.protectedVideo != nil;
#endif
    return [[DesktopConnectionSnapshot alloc] initWithReady:ready video:video inputOnly:self.inputOnly
        virtualDisplay:ready && [self.session.diagnosticCounters[@"layoutVirtual"] boolValue]
        size:self.framebufferSize displayCount:self.displayViews.count addresses:self.connectionAddresses ?: @[]
        activeAddress:self.activeConnectionAddress sshPort:self.sshPort ?: 22 screenPort:self.servicePort ?: 5900
        stage:stage
        macName:self.macName username:self.attemptUsername peerIP:self.connectionPeerIP hadFrame:self.hasDesktopContent
        progress:self.connectionProgress startupWait:[self startupWaitForStage:stage.integerValue]
        displayFailure:stage.integerValue == 149 && [self.latestCounters[@"failureStage"] integerValue] == 149
            ? [self.latestCounters[@"displayFailure"] integerValue] : 0];
}
- (BOOL)copyFailureSummary {
    if (!self.connectionForegroundAvailable || !self.loginIssueDetails.length || !self.recoveryController) return NO;
    [self.connectionSnapshot copySummary];
    return YES;
}
- (void)closeConnectionSheet {
    UIViewController *sheet = self.connectionSheet;
    self.connectionSheet = nil;
    if (sheet.presentingViewController && !sheet.isBeingPresented) [sheet dismissViewControllerAnimated:NO completion:nil];
}
- (void)showConnectionDetails {
    if (!self.connectionForegroundAvailable || self.presentedViewController) return;
    DesktopConnectionSnapshot *snapshot = self.connectionSnapshot;
    __weak typeof(self) weak = self;
    __weak id<CompanionDesktopSession> owner = self.session;
    UIViewController *details = [snapshot controllerWithCopy:^BOOL{
        if (!weak.connectionForegroundAvailable || !weak.connectionSheet || weak.session != owner
            || ![weak.connectionSnapshot.summary isEqualToString:snapshot.summary]) return NO;
        [snapshot copySummary];
        return YES;
    }];
    self.connectionSheet = details;
    [self presentViewController:details animated:YES completion:^{
        if (weak.connectionSheet != details) [details dismissViewControllerAnimated:NO completion:nil];
    }];
}
- (void)showSessionMenu {
    NSMutableDictionary *details = [@{@"kind": @"details", @"title": @"Connection Details", @"symbol": @"info.circle"} mutableCopy];
    NSString *address = [self activeConnectionAddress];
    if (address.length) details[@"subtitle"] = [NSString stringWithFormat:@"In use · %@", address];
    [self presentMenu:self.macName ?: @"Session" sections:@[
        @{@"title": @"Session", @"items": @[
            details,
            @{@"kind": @"files", @"title": self.filesStatus.length ? [@"Files · " stringByAppendingString:self.filesStatus] : @"Files", @"symbol": @"folder", @"submenu": @YES},
            @{@"kind": @"appSettings", @"title": @"App Settings", @"symbol": @"gearshape", @"submenu": @YES}]},
        @{@"title": @"", @"items": @[@{@"kind": @"exit", @"title": @"Disconnect", @"symbol": @"xmark.circle", @"destructive": @YES}]}]];
}

@end
