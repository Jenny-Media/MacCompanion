#import <Metal/Metal.h>
#import <AVFoundation/AVFoundation.h>
#import "DesktopVideoSurface.h"

/// Holds only synthetic test buffers. Simulates AVKit readiness and KVO failure.
@interface HostedPiPRenderer : AVSampleBufferVideoRenderer
@property BOOL busy;
@property(nonatomic, readonly) NSUInteger submissions;
@property(nonatomic, readonly) BOOL waiting;
- (BOOL)received:(CVPixelBufferRef _Nonnull)buffer;
- (void)becomeReady;
- (void)failPlayback;
@end

@interface HostedVideoViewer : CompanionVNCViewer
@property(nonatomic) CGSize testLandscapeViewport;
@property(nonatomic) CGSize testPortraitViewport;
@property(nonatomic) NSInteger testOrientationPreset;
@property(nonatomic, copy) void (^onAppearance)(void);
@property(nonatomic) BOOL captureMenus;
@property(nonatomic, copy, nullable) NSArray<NSDictionary *> *menuSections;
@property(nonatomic, strong, nullable) UIAlertController *capturedAlert;
@end

// The synthetic pan from NativeGestureTests also drives the protected viewer.
@interface SyntheticScroll : UIPanGestureRecognizer
@property UIGestureRecognizerState syntheticState;
@property CGPoint delta;
@end

@interface CompanionVNCViewer (ProtectedGestureTesting)
- (void)scrollRemote:(UIPanGestureRecognizer * _Nonnull)gesture NS_SWIFT_NAME(testScroll(_:));
- (NSArray<NSDictionary *> * _Nonnull)displayMenuSections NS_SWIFT_NAME(testDisplaySections());
- (void)performControlAction:(NSDictionary * _Nonnull)action NS_SWIFT_NAME(testControlAction(_:));
- (void)updateDesktopRotationShortcut NS_SWIFT_NAME(testRefreshRotation());
- (BOOL)applyDesktopSizePreset:(NSInteger)preset advertisedPixels:(NSValue * _Nullable)pixels NS_SWIFT_NAME(testSize(_:pixels:));
- (UIAlertController * _Nullable)displayModeConfirmationForPreset:(NSInteger)preset NS_SWIFT_NAME(testMirror(_:));
- (void)cancelDisplayModeConfirmation NS_SWIFT_NAME(testCancel());
- (BOOL)acceptDisplayModeConfirmation:(id _Nonnull)change NS_SWIFT_NAME(testAccept(_:));
- (UIAlertController * _Nullable)videoSizeConfirmation:(NSInteger)preset pixels:(CGSize)pixels rotation:(BOOL)rotation NS_SWIFT_NAME(testSizeConfirmation(_:pixels:rotation:));
@end

// Only linked into the hosted test bundle. No Metal presentation receipt
// exists in the Simulator SDK, so exercise the device callback explicitly.
@interface DesktopVideoSurface (SyntheticPresentation)
- (CIImage *)compose:(NSArray<DesktopVideoBand *> *)bands;
- (BOOL)encodeImage:(CIImage *)image texture:(id<MTLTexture>)texture commandBuffer:(id<MTLCommandBuffer>)buffer;
- (BOOL)enqueue:(NSArray<DesktopVideoBand *> *)bands;
- (void)presented:(uint64_t)update time:(CFTimeInterval)time;
@end

@interface SurfaceSession : CompanionVNCSession <CompanionDesktopVideoSession>
@property(nonatomic) DesktopVideoSurface *surface;
@property(nonatomic) BOOL ready;
@property(nonatomic, copy) DesktopVideoSurface *(^getSurface)(void);
@property(nonatomic, copy) BOOL (^getReady)(void);
@end
