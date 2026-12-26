#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
#import "DesktopVideoSurface.h"
#import "Mac_Companion-Swift.h"
#import "../VNC/CompanionVNCFramebufferBounds.h"
#import <CoreImage/CoreImage.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>

@interface DesktopVideoBand ()
@property(nonatomic) CIImage *image;
@property(nonatomic) CGRect rect;
@property(nonatomic) NSUUID *generation;
@property(nonatomic) uint64_t update;
@end

@implementation DesktopVideoBand
- (instancetype)initWithBuffer:(CVPixelBufferRef)buffer origin:(CGPoint)origin
                    generation:(NSUUID *)generation update:(uint64_t)update {
    if ((self = [super init])) {
        _generation = generation;
        _update = update;
        _rect = (CGRect){origin, {CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer)}};
        if ([DesktopVideoPixelFormat acceptsBuffer:buffer]) {
            _image = [CIImage imageWithCVPixelBuffer:buffer];
            if (!CGRectEqualToRect(_image.extent, (CGRect){CGPointZero, _rect.size})) _image = nil;
        }
    }
    return self;
}
@end

static BOOL ValidPixels(CGSize size) {
    size_t bytes;
    return size.width > 0 && size.height > 0 && size.width <= 16384 && size.height <= 16384
        && floor(size.width) == size.width && floor(size.height) == size.height
        && CompanionVNCFramebufferByteCount((int)size.width, (int)size.height, &bytes);
}

static BOOL ValidCrop(CGRect rect, CGSize size) {
    return ValidPixels(rect.size) && isfinite(rect.origin.x) && isfinite(rect.origin.y)
        && rect.origin.x == floor(rect.origin.x) && rect.origin.y == floor(rect.origin.y)
        && CGRectContainsRect((CGRect){CGPointZero, size}, rect);
}

@implementation DesktopVideoSurface {
    CAMetalLayer *_display;
    CIContext *_context;
    id<MTLCommandQueue> _commands;
    dispatch_queue_t _render;
    dispatch_group_t _work;
    NSUUID *_generation;
    NSMutableDictionary<NSNumber *, CIImage *> *_pending;
    CIImage *_coveredImage;
    CIImage *_skippedLiveImage;
    // At most two GPU submissions plus the newest unsent live update.
    CIImage *_deferredImage;
    uint64_t _deferredUpdate;
    uint64_t _drawEpoch;
    NSUInteger _coveredRedraws;
    BOOL _renderingSuspended;
    CIImage *_shown;
    uint64_t _lastSubmitted, _lastPresented;
    BOOL _submitted;
    CFTimeInterval _lastTime;
}
@synthesize pixelSize = _pixelSize, retired = _retired;

- (CAMetalLayer *)newVideoLayer {
    CAMetalLayer *layer = [CAMetalLayer layer];
    layer.device = _commands.device;
    layer.framebufferOnly = NO;
    layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    layer.opaque = YES;
    CGColorSpaceRef color = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    layer.colorspace = color;
    CGColorSpaceRelease(color);
    layer.drawableSize = _pixelSize;
    return layer;
}

- (instancetype)initWithPixelSize:(CGSize)size generation:(NSUUID *)generation {
    if (!ValidPixels(size) || !generation) return nil;
    if ((self = [super init])) {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        _commands = [device newCommandQueueWithMaxCommandBufferCount:2];
        if (!_commands) return nil;
        _pixelSize = size;
        _generation = generation;
        _pending = [NSMutableDictionary new];
        _render = dispatch_queue_create("MacCompanion.desktop.render", DISPATCH_QUEUE_SERIAL);
        _work = dispatch_group_create();
        _context = [CIContext contextWithMTLCommandQueue:_commands options:@{kCIContextCacheIntermediates: @NO}];
        if (!_context) return nil;
        _display = [self newVideoLayer];
    }
    return self;
}

- (CALayer *)layer { return _display; }
- (BOOL)isPresented { return !_retired && _shown != nil; }
- (NSUInteger)pendingCount { return _pending.count; }
- (uint64_t)lastPresentedUpdate { return _lastPresented; }
- (BOOL)hasUnpresentedUpdate {
    return _pending.count > 0 || _deferredImage != nil || _skippedLiveImage != nil;
}
- (CVPixelBufferRef)presentedPixelBuffer {
    return self.presented && _display.superlayer ? _shown.pixelBuffer : NULL;
}

- (BOOL)isRenderingSuspended { return _renderingSuspended; }

- (void)suspendCoveredRendering {
    NSAssert(NSThread.isMainThread, @"Suspend on the main thread");
    if (_retired || _renderingSuspended) return;
    // The first Mirror receipt may still be waiting for its reveal timer.
    // Never pair an older picture with the sequence of a discarded draw.
    if (_deferredImage) {
        _coveredImage = _deferredImage;
        _lastSubmitted = _deferredUpdate;
    } else {
        _coveredImage = _pending[@(_lastSubmitted)] ?: _skippedLiveImage ?: _coveredImage;
        if (!_coveredImage && _lastPresented == _lastSubmitted) _coveredImage = _shown;
    }
    _shown = nil;
    self.renderingSuspended = YES;
}

- (void)retainCoveredUpdate:(NSArray<DesktopVideoBand *> *)bands {
    NSAssert(NSThread.isMainThread, @"Retain on the main thread");
    uint64_t update = bands.firstObject.update;
    if (_retired || !_renderingSuspended || _shown || (_submitted && update <= _lastSubmitted)) return;
    CIImage *image = [self compose:bands];
    if (!image) return;
    _submitted = YES;
    _lastSubmitted = update;
    _coveredImage = image;
}

- (void)setRenderingSuspended:(BOOL)suspended {
    NSAssert(NSThread.isMainThread, @"Change rendering on the main thread");
    if (_renderingSuspended == suspended || _retired) return;
    // Coordinate only with the final commit. Never wait here for a drawable,
    // a GPU completion or a presentation callback.
    @synchronized (self) {
        _renderingSuspended = suspended;
        if (suspended) _drawEpoch++;
    }
    if (suspended) {
        [_pending removeAllObjects];
        _deferredImage = nil;
        _skippedLiveImage = nil;
    }
}
- (NSNumber *)backloggedAfter {
    return !_retired && _shown && _pending.count == 2 && _deferredImage
        ? @(_lastPresented) : nil;
}

// Require an exact, non-overlapping tiling of this generation. Core Image
// has a bottom-left origin. Decoder offsets start at the top of the Mac.
- (CIImage *)compose:(NSArray<DesktopVideoBand *> *)bands {
    if (!bands.count || bands.count > 32) return nil;
    NSUInteger covered = 0;
    CIImage *result = nil;
    for (NSUInteger i = 0; i < bands.count; i++) {
        DesktopVideoBand *band = bands[i];
        CGRect rect = band.rect;
        if (!band.image || !ValidCrop(rect, _pixelSize) || ![band.generation isEqual:_generation]
            || band.update != bands.firstObject.update
            || !CGRectEqualToRect(band.image.extent, (CGRect){CGPointZero, rect.size})) return nil;
        for (NSUInteger j = 0; j < i; j++) if (CGRectIntersectsRect(rect, bands[j].rect)) return nil;
        covered += (NSUInteger)(rect.size.width * rect.size.height);
        // Preserve the original pixel buffer for PiP. Validation above and
        // exact coverage guarantee that a single band covers the entire frame.
        if (bands.count == 1) return CGSizeEqualToSize(rect.size, _pixelSize) ? band.image : nil;
        CGAffineTransform move = CGAffineTransformMakeTranslation(rect.origin.x, _pixelSize.height - CGRectGetMaxY(rect));
        CIImage *part = [band.image imageByApplyingTransform:move];
        result = result ? [part imageByCompositingOverImage:result] : part;
    }
    return covered == (NSUInteger)(_pixelSize.width * _pixelSize.height) ? result : nil;
}

- (BOOL)submitCompleteUpdate:(NSArray<DesktopVideoBand *> *)bands {
    NSAssert(NSThread.isMainThread, @"Submit on the main thread");
    // Simulator Metal has no drawable presentation receipt. Never turn a
    // render completion into permission to send input.
#if TARGET_OS_SIMULATOR
    return NO;
#else
    if (!_display.superlayer || ![self enqueue:bands]) return NO;
    if (!_deferredImage) [self scheduleLatestForLiveRetry:NO];
    return YES;
#endif
}

- (void)scheduleLatestForLiveRetry:(BOOL)retry {
#if !TARGET_OS_SIMULATOR
    if (_retired || _renderingSuspended) return;
    uint64_t update = _lastSubmitted, epoch = _drawEpoch;
    CIImage *image = _pending[@(update)];
    dispatch_group_enter(_work);
    dispatch_async(_render, ^{
        @autoreleasepool {
            [self render:image update:update epoch:epoch liveRetry:retry];
        }
    });
#endif
}

- (BOOL)enqueue:(NSArray<DesktopVideoBand *> *)bands {
    uint64_t update = bands.firstObject.update;
    if (_retired || _renderingSuspended || (_submitted && update <= _lastSubmitted)
        || (_deferredImage && update <= _deferredUpdate)) return NO;
    if (_pending.count >= 2 && !_shown) return NO;
    CIImage *image = [self compose:bands];
    if (!image) return NO;
    _skippedLiveImage = nil;
    if (_pending.count >= 2) {
        _deferredImage = image;
        _deferredUpdate = update;
        return YES;
    }
    // A receipt can free a slot while the layer is detached. A new
    // complete update supersedes any still-unscheduled image in that case.
    _deferredImage = nil;
    _submitted = YES;
    _lastSubmitted = update;
    _pending[@(update)] = image;
    if (!_shown) _coveredImage = image;
    return YES;
}

- (void)withholdFirstPresentation {
    NSAssert(NSThread.isMainThread, @"Defer on the main thread");
    if (_coveredImage) _shown = nil;
}

- (BOOL)retryCoveredUpdate {
    NSAssert(NSThread.isMainThread, @"Retry on the main thread");
    if (_retired || _renderingSuspended || _shown || !_coveredImage || !_display.superlayer
        || dispatch_group_wait(_work, DISPATCH_TIME_NOW) != 0) return NO;
    // Work is drained, but a skipped drawable can leave a slot waiting
    // indefinitely. Ignore receipts from before this redraw, including
    // ones for the same decoder update. Never queue a third picture.
    _drawEpoch++;
    // A stuck drawable pool can skip every submission, even after the GPU
    // has drained. Preserve the cover's position and the surface binding.
    // Suspension invalidates callbacks too, but does not consume a redraw.
    _coveredRedraws++;
    if (_coveredRedraws == 3 && !_presentedCount) {
        CAMetalLayer *replacement = [self newVideoLayer];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        replacement.frame = _display.frame;
        replacement.drawableSize = _pixelSize;
        [_display.superlayer replaceSublayer:_display with:replacement];
        _display = replacement;
        [CATransaction commit];
    }
    [_pending removeAllObjects];
    _pending[@(_lastSubmitted)] = _coveredImage;
    [self scheduleLatestForLiveRetry:NO];
    return YES;
}

- (BOOL)retryLiveUpdateAfter:(uint64_t)threshold {
    NSAssert(NSThread.isMainThread, @"Retry on the main thread");
    if (_retired || _renderingSuspended || !_shown || !_display.superlayer || dispatch_group_wait(_work, DISPATCH_TIME_NOW) != 0) return NO;
    uint64_t update = _deferredImage ? _deferredUpdate : _lastSubmitted;
    if (update <= threshold) return NO;
    // A drawable can be skipped, still waiting for a receipt, or have
    // presented while inactive. All three require a new drawable receipt.
    CIImage *image = _deferredImage ?: _pending[@(update)] ?: _skippedLiveImage;
    if (!image && update == _lastPresented) image = _shown;
    if (!image) return NO;
    _drawEpoch++;
    [_pending removeAllObjects];
    _deferredImage = nil;
    _skippedLiveImage = nil;
    _lastSubmitted = update;
    _pending[@(update)] = image;
    [self scheduleLatestForLiveRetry:YES];
    return YES;
}

- (BOOL)encodeImage:(CIImage *)image texture:(id<MTLTexture>)texture commandBuffer:(id<MTLCommandBuffer>)buffer {
    if (!image || !buffer || texture.width != _pixelSize.width || texture.height != _pixelSize.height
        || texture.pixelFormat != _display.pixelFormat) return NO;
    CIRenderDestination *destination = [[CIRenderDestination alloc] initWithMTLTexture:texture commandBuffer:buffer];
    destination.flipped = YES;
    destination.colorSpace = _display.colorspace;
    return [_context startTaskToRender:image fromRect:image.extent toDestination:destination atPoint:CGPointZero error:NULL] != nil;
}

#if !TARGET_OS_SIMULATOR
- (void)render:(CIImage *)image update:(uint64_t)update epoch:(uint64_t)epoch liveRetry:(BOOL)retry {
    @synchronized (self) {
        if (_renderingSuspended || epoch != _drawEpoch) {
            dispatch_group_leave(_work);
            return;
        }
    }
    id<CAMetalDrawable> drawable = [_display nextDrawable];
    if (!drawable) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self missingDrawable:update epoch:epoch liveRetry:retry];
        });
        dispatch_group_leave(_work);
        return;
    }
    id<MTLCommandBuffer> buffer = [_commands commandBuffer];
    if (![self encodeImage:image texture:drawable.texture commandBuffer:buffer]) {
        [self failed:update epoch:epoch];
        dispatch_group_leave(_work);
        return;
    }
    __weak DesktopVideoSurface *weak = self;
    [drawable addPresentedHandler:^(id<MTLDrawable> target) {
        CFTimeInterval time = target.presentedTime;
        dispatch_async(dispatch_get_main_queue(), ^{
            DesktopVideoSurface *surface = weak;
            if (surface && epoch == surface->_drawEpoch) [surface presented:update time:time];
        });
    }];
    if (![self commitBuffer:buffer drawable:drawable update:update epoch:epoch]) dispatch_group_leave(_work);
}
#endif

- (BOOL)commitBuffer:(id<MTLCommandBuffer>)buffer drawable:(id<CAMetalDrawable>)drawable
               update:(uint64_t)update epoch:(uint64_t)epoch {
    @synchronized (self) {
        if (_renderingSuspended || epoch != _drawEpoch) return NO;
        // Metal can run completion handlers when discarding an uncommitted
        // buffer. Transfer ownership of the group leave only at commit.
        [buffer addCompletedHandler:^(id<MTLCommandBuffer> result) {
            if (result.status != MTLCommandBufferStatusCompleted) [self failed:update epoch:epoch];
            dispatch_group_leave(self->_work);
        }];
        [buffer presentDrawable:drawable];
        [buffer commit];
        return YES;
    }
}

- (void)missingDrawable:(uint64_t)update epoch:(uint64_t)epoch liveRetry:(BOOL)retry {
    if (_retired || epoch != _drawEpoch || !_pending[@(update)]) return;
    // Return the slot and retain a skipped image for the next bounded retry.
    // Neither a missing drawable nor a GPU completion is a presentation.
    if (_coveredImage || retry) [self presented:update time:0];
    else [self failed:update epoch:epoch];
}

- (void)failed:(uint64_t)update epoch:(uint64_t)epoch {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_retired || epoch != self->_drawEpoch || !self->_pending[@(update)]) return;
        void (^failure)(DesktopVideoSurface *) = self.didFail;
        [self retire];
        if (failure) failure(self);
    });
}

- (void)presented:(uint64_t)update time:(CFTimeInterval)time {
    CIImage *image = _pending[@(update)];
    [_pending removeObjectForKey:@(update)];
    if (image && _deferredImage && !_retired && _display.superlayer) {
        _lastSubmitted = _deferredUpdate;
        _pending[@(_lastSubmitted)] = _deferredImage;
        _deferredImage = nil;
        [self scheduleLatestForLiveRetry:NO];
    }
    if (_retired || !image || (_shown && update < _lastPresented)) return;
    if (!_display.superlayer || !isfinite(time) || time <= _lastTime) {
        if (_shown && !_deferredImage && update == _lastSubmitted) _skippedLiveImage = image;
        return;
    }
    // A skipped drawable can report late. It must not occupy a slot after
    // the next complete update has already reached the display.
    for (NSNumber *key in _pending.allKeys) {
        if (key.unsignedLongLongValue < update) [_pending removeObjectForKey:key];
    }
    _lastPresented = update;
    _lastTime = time;
    _shown = image;
    _presentedCount++;
    if (self.didPresent) self.didPresent(self, update, time);
    if (_shown) _coveredImage = nil;
}

- (UIImage *)snapshotForCrop:(CGRect)crop maximumDimension:(NSUInteger)limit {
    return [self snapshotForCrop:crop maximumDimension:limit blurred:NO];
}

- (UIImage *)returnBackdropForCrop:(CGRect)crop {
    // The preview shares the renderer's bounded Metal queue. Never queue
    // synchronous image creation behind a pending draw during interruption.
    if (dispatch_group_wait(_work, DISPATCH_TIME_NOW) != 0) return nil;
    return [self snapshotForCrop:crop maximumDimension:64 blurred:YES];
}

- (UIImage *)snapshotForCrop:(CGRect)crop maximumDimension:(NSUInteger)limit blurred:(BOOL)blurred {
    NSAssert(NSThread.isMainThread, @"Snapshot on the main thread");
    if (!self.presented || !_display.superlayer || !ValidCrop(crop, _pixelSize)) return nil;
    CGFloat width = crop.size.width, height = crop.size.height;
    crop.origin.y = _pixelSize.height - CGRectGetMaxY(crop);
    CIImage *region = [[_shown imageByCroppingToRect:crop]
        imageByApplyingTransform:CGAffineTransformMakeTranslation(-crop.origin.x, -crop.origin.y)];
    if (limit && MAX(width, height) > limit) {
        CGFloat scale = (CGFloat)limit / MAX(width, height);
        region = [region imageByApplyingTransform:CGAffineTransformMakeScale(scale, scale)];
        width = MAX(1, round(width * scale));
        height = MAX(1, round(height * scale));
    }
    if (blurred) {
        region = [[region imageByClampingToExtent] imageByApplyingGaussianBlurWithSigma:1.6];
    }
    CGImageRef copied = [_context createCGImage:region fromRect:CGRectMake(0, 0, width, height)
        format:kCIFormatRGBA8 colorSpace:_display.colorspace deferred:NO];
    if (!copied) return nil;
    UIImage *snapshot = [UIImage imageWithCGImage:copied];
    CGImageRelease(copied);
    return snapshot;
}

- (void)retire {
    NSAssert(NSThread.isMainThread, @"Retire on the main thread");
    if (_retired) return;
    self.renderingSuspended = YES;
    _retired = YES;
    self.didPresent = nil;
    self.didFail = nil;
    _coveredImage = nil;
    _skippedLiveImage = nil;
    _deferredImage = nil;
    _shown = nil;
    [_pending removeAllObjects];
    [_display removeFromSuperlayer];
}

- (void)retireWithCompletion:(void (^)(void))completion {
    [self retire];
    dispatch_group_notify(_work, dispatch_get_main_queue(), completion);
}
@end
#endif
