#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
#import "../VNC/CompanionVNCViewer.h"
#import <CoreVideo/CoreVideo.h>

NS_ASSUME_NONNULL_BEGIN

/// Retains an immutable decoder buffer for one complete source update.
@interface DesktopVideoBand : NSObject
- (instancetype)initWithBuffer:(CVPixelBufferRef)buffer origin:(CGPoint)origin
                    generation:(NSUUID *)generation update:(uint64_t)update
    NS_SWIFT_NAME(init(buffer:origin:generation:update:));
- (instancetype)init NS_UNAVAILABLE;
@end

/// One surface per layout generation. Attach before submitting a frame.
/// A covered surface may replace its layer before its first presentation.
/// All calls and notifications are main-thread only. Rendering is serialized
/// off the main thread. No readback takes place during ordinary presentation.
@interface DesktopVideoSurface : NSObject <CompanionDesktopVideoSurface>
- (nullable instancetype)initWithPixelSize:(CGSize)size generation:(NSUUID *)generation;
- (instancetype)init NS_UNAVAILABLE;
@property(nonatomic, copy, nullable) void (^didPresent)(DesktopVideoSurface *surface, uint64_t update, CFTimeInterval time);
@property(nonatomic, copy, nullable) void (^didFail)(DesktopVideoSurface *surface);
@property(nonatomic, readonly) NSUInteger pendingCount;
@property(nonatomic, readonly) NSUInteger presentedCount;
/// Decoder sequence of the last real drawable, independent of redraw count.
@property(nonatomic, readonly) uint64_t lastPresentedUpdate;
@property(nonatomic, readonly) BOOL hasUnpresentedUpdate;
/// Last real receipt when two outstanding draws are blocking a newer frame.
@property(nonatomic, readonly, nullable) NSNumber *backloggedAfter;
- (BOOL)submitCompleteUpdate:(NSArray<DesktopVideoBand *> *)bands;
/// Single-buffer image backed by the last real presentation. Never a pending tile.
@property(nonatomic, readonly, nullable) CVPixelBufferRef presentedPixelBuffer;
/// Invalidate queued work while preserving the visible image for the return.
@property(nonatomic, getter=isRenderingSuspended) BOOL renderingSuspended;
/// During startup only, keep the newest image under cover for a new receipt.
- (void)suspendCoveredRendering;
- (void)retainCoveredUpdate:(NSArray<DesktopVideoBand *> *)bands;
/// Only during the synchronous first-frame callback, while still covered.
- (void)withholdFirstPresentation;
/// Resubmit the newest complete picture without inventing a decoder update.
- (BOOL)retryCoveredUpdate;
/// Redraw only a complete picture strictly newer than the loss fence.
- (BOOL)retryLiveUpdateAfter:(uint64_t)update NS_SWIFT_NAME(retryLiveUpdate(after:));
/// Completes after outstanding GPU work has drained. Safe to join repeatedly.
- (void)retireWithCompletion:(void (^)(void))completion NS_SWIFT_NAME(retire(completion:));
@end
NS_ASSUME_NONNULL_END
#endif
