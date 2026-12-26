#import <XCTest/XCTest.h>
#import <Metal/Metal.h>
#import <CoreImage/CoreImage.h>
#import <QuartzCore/CAMetalLayer.h>
#import "VideoPresentationQA.h"
#import "CompanionVNCDesktopSize.h"

@implementation HostedPiPRenderer {
    dispatch_block_t _ready;
    id _last;
    BOOL _failed;
}
- (BOOL)isReadyForMoreMediaData { return !self.busy; }
- (void)requestMediaDataWhenReadyOnQueue:(dispatch_queue_t)queue usingBlock:(dispatch_block_t)block {
    NSAssert(queue == dispatch_get_main_queue() && !_ready, @"Expected a single main queue request");
    _ready = [block copy];
}
- (void)stopRequestingMediaData { _ready = nil; }
- (BOOL)waiting { return _ready != nil; }
- (void)becomeReady {
    self.busy = NO;
    dispatch_block_t ready = _ready;
    if (ready) ready();
}
- (void)enqueueSampleBuffer:(CMSampleBufferRef)sample {
    _last = (__bridge id)CMSampleBufferGetImageBuffer(sample);
    _submissions++;
}
- (BOOL)received:(CVPixelBufferRef)buffer { return _last == (__bridge id)buffer; }
- (AVQueuedSampleBufferRenderingStatus)status {
    return _failed ? AVQueuedSampleBufferRenderingStatusFailed : AVQueuedSampleBufferRenderingStatusRendering;
}
- (void)failPlayback {
    [self willChangeValueForKey:@"status"];
    _failed = YES;
    [self didChangeValueForKey:@"status"];
}
@end

@interface CompanionVNCViewer (ProtectedMenuTesting)
- (CGRect)activeDivision;
- (NSInteger)devicePresetForSceneOrientation;
- (CGSize)deviceDesktopViewportPixelsForPreset:(NSInteger)preset;
- (void)presentMenu:(NSString *)title sections:(NSArray<NSDictionary *> *)sections;
@end

@implementation HostedVideoViewer
- (CGRect)activeDivision {
    // An explicit orientation models a single screen. A real Duo hinge
    // would keep its content pane in portrait across this simulated turn.
    return self.testOrientationPreset ? CGRectNull : [super activeDivision];
}
- (NSInteger)devicePresetForSceneOrientation {
    return self.testOrientationPreset ?: [super devicePresetForSceneOrientation];
}
- (CGSize)deviceDesktopViewportPixelsForPreset:(NSInteger)preset {
    if (preset == CompanionVNCDesktopMatchDevice && self.testLandscapeViewport.width > 0)
        return self.testLandscapeViewport;
    if (preset == CompanionVNCDesktopPortrait && self.testPortraitViewport.width > 0)
        return self.testPortraitViewport;
    return [super deviceDesktopViewportPixelsForPreset:preset];
}
- (void)presentMenu:(NSString *)title sections:(NSArray<NSDictionary *> *)sections {
    if (self.captureMenus) { self.menuSections = sections; return; }
    [super presentMenu:title sections:sections];
}
- (void)presentViewController:(UIViewController *)controller animated:(BOOL)animated completion:(void (^)(void))completion {
    if (self.captureMenus && [controller isKindOfClass:UIAlertController.class]) {
        self.capturedAlert = (UIAlertController *)controller;
        if (completion) completion();
        return;
    }
    [super presentViewController:controller animated:animated completion:completion];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.onAppearance) self.onAppearance();
    self.onAppearance = nil;
}
@end
@interface CompanionVNCViewer (VideoPresentationQA)
- (void)detachVideoOwner;
- (BOOL)canShowDesktopVisibility;
- (void)showDesktopVisibilityBadge;
- (void)hideDesktopVisibilityBadge;
- (UIImage *)desktopSnapshot;
- (void)selectDisplay:(NSDictionary *)display;
- (void)applyViewportRatio:(CGFloat)ratio center:(CGPoint)center;
- (void)background;
- (void)foregrounded;
@end

@implementation SurfaceSession
@synthesize videoSurfaceHandler = _videoSurfaceHandler;
- (id<CompanionDesktopVideoSurface>)videoSurface { return self.getSurface ? self.getSurface() : self.surface; }
- (BOOL)running { return YES; }
- (BOOL)connected { return YES; }
- (BOOL)established { return YES; }
- (BOOL)desktopFrameReady { return self.getReady ? self.getReady() : self.ready; }
- (void)pauseWithCompletion:(void (^)(void))done { if (done) done(); }
- (void)resume {}
@end

@interface InputTrackingSession : SurfaceSession
@property BOOL inputSuspended;
@end
@implementation InputTrackingSession
- (void)suspendInputForInterruption { [super suspendInputForInterruption]; self.inputSuspended = YES; }
- (void)resumeInputAfterInterruption { [super resumeInputAfterInterruption]; self.inputSuspended = NO; }
@end

@interface CountingSurface : DesktopVideoSurface
@property NSUInteger fullImages, previews;
@property(nonatomic, copy) void (^onBackdrop)(void);
@end
@implementation CountingSurface
- (UIImage *)returnBackdropForCrop:(CGRect)crop {
    if (self.onBackdrop) self.onBackdrop();
    return [super returnBackdropForCrop:crop];
}
- (UIImage *)snapshotForCrop:(CGRect)crop maximumDimension:(NSUInteger)limit {
    if (limit) self.previews++; else self.fullImages++;
    return [super snapshotForCrop:crop maximumDimension:limit];
}
@end

@interface DesktopVideoSurface (DrawableTesting)
- (void)missingDrawable:(uint64_t)update epoch:(uint64_t)epoch liveRetry:(BOOL)retry;
- (BOOL)commitBuffer:(id<MTLCommandBuffer>)buffer drawable:(id<CAMetalDrawable>)drawable
               update:(uint64_t)update epoch:(uint64_t)epoch;
@end

@interface DiscardedVideoBuffer : NSObject
@property NSUInteger registrations;
@end
@implementation DiscardedVideoBuffer
- (void)addCompletedHandler:(MTLCommandBufferHandler)handler { self.registrations++; }
@end

@interface DesktopVideoSurfaceTests : XCTestCase
@property NSUUID *generation;
@end
@implementation DesktopVideoSurfaceTests
- (void)setUp {
    [super setUp];
    self.generation = NSUUID.UUID;
}
- (DesktopVideoBand *)band:(CGRect)rect red:(BOOL)red update:(uint64_t)update {
    CVPixelBufferRef pixel = NULL;
    CVReturn status = CVPixelBufferCreate(NULL, rect.size.width, rect.size.height, kCVPixelFormatType_32BGRA,
        (__bridge CFDictionaryRef)@{(NSString *)kCVPixelBufferIOSurfacePropertiesKey:@{}}, &pixel);
    XCTAssertEqual(status, kCVReturnSuccess);
    if (!pixel) return nil;
    CVPixelBufferLockBaseAddress(pixel, 0);
    uint8_t *bytes = CVPixelBufferGetBaseAddress(pixel);
    for (NSUInteger y = 0; y < rect.size.height; y++) {
        uint32_t *row = (uint32_t *)(bytes + y * CVPixelBufferGetBytesPerRow(pixel));
        for (NSUInteger x = 0; x < rect.size.width; x++) row[x] = red ? 0xffff0000 : 0xff0000ff;
    }
    CVPixelBufferUnlockBaseAddress(pixel, 0);
    DesktopVideoBand *band = [[DesktopVideoBand alloc] initWithBuffer:pixel origin:rect.origin
        generation:self.generation update:update];
    CVPixelBufferRelease(pixel);
    return band;
}
- (void)assertImage:(UIImage *)image red:(BOOL)red {
    XCTAssertNotNil(image);
    if (!image.CGImage) return;
    uint8_t rgba[4] = {0};
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(rgba, 1, 1, 8, 4, rgb,
        kCGBitmapByteOrder32Big | (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(context, CGRectMake(0, 0, 1, 1), image.CGImage);
    CGContextRelease(context);
    CGColorSpaceRelease(rgb);
    XCTAssertGreaterThan(rgba[red ? 0 : 2], 245);
    XCTAssertLessThan(rgba[red ? 2 : 0], 10);
    XCTAssertEqual(rgba[3], 255);
}
- (void)testReturnRejectsNewRemoteGesturesAtTouchDownUntilFreshFrame {
    HostedVideoViewer *viewer = [HostedVideoViewer new];
    viewer.preventsAutomaticConnection = YES;
    [viewer loadViewIfNeeded];
    [viewer setValue:@YES forKey:@"foreground"];
    id session = viewer.session;
    XCTAssertNotNil(session);
    NSMutableArray *gestures = [NSMutableArray new];
    for (NSString *key in @[@"click", @"secondaryTap", @"drag", @"hold", @"remoteScroll", @"remotePinch"]) {
        [gestures addObject:[viewer valueForKey:key]];
    }
    NSArray *tabletop = [viewer valueForKey:@"tabletopGestures"];
    [gestures addObjectsFromArray:tabletop];
    for (NSNumber *blocked in @[@NO, @YES, @NO]) {
        [viewer setInlineReturnPending:blocked.boolValue forSession:session];
        for (UIGestureRecognizer *gesture in gestures) {
            XCTAssertEqual(gesture.delegate, viewer);
            XCTAssertEqual([gesture.delegate gestureRecognizer:gesture shouldReceiveTouch:(id)[NSObject new]], !blocked.boolValue);
        }
    }
    [viewer stopViewer];
}
- (void)testExactFrameCoverageAndOwnerIsolation {
    NSBundle *bundle = [NSBundle bundleForClass:self.class];
    NSDictionary *index = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:
        [bundle URLForResource:@"manifest" withExtension:@"json"]] options:0 error:NULL];
    NSString *name = nil;
    for (NSDictionary *entry in index[@"fixtures"]) {
        if ([entry[@"kind"] isEqual:@"directScreenSharing.iosHighPerformance.v1"]) name = entry[@"path"];
    }
    XCTAssertNotNil(name);
    NSDictionary *fixture = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:
        [bundle URLForResource:name withExtension:nil]] options:0 error:NULL];
    NSArray *cases = fixture[@"surfaceCoverage"];
    XCTAssertEqual(cases.count, 9u);
    CGSize size = CGSizeMake(64, 48);
    DesktopVideoSurface *surface = [[DesktopVideoSurface alloc] initWithPixelSize:size generation:self.generation];
    XCTAssertNotNil(surface);
    uint64_t update = 0;
    for (NSDictionary *row in cases) {
        NSMutableArray *bands = [NSMutableArray new];
        for (NSArray<NSNumber *> *r in row[@"bands"]) {
            CGRect rect = CGRectMake(r[0].doubleValue, r[1].doubleValue, r[2].doubleValue, r[3].doubleValue);
            [bands addObject:[self band:rect red:YES update:update]];
        }
        XCTAssertEqual([surface enqueue:bands], [row[@"complete"] boolValue]);
        [surface presented:update time:0];
        XCTAssertFalse(surface.presented);
        update++;
    }
    DesktopVideoBand *top = [self band:CGRectMake(0, 0, 64, 24) red:YES update:22];
    DesktopVideoBand *other = [self band:CGRectMake(0, 24, 64, 24) red:NO update:23];
    XCTAssertFalse(([surface enqueue:@[top, other]]));
    self.generation = NSUUID.UUID;
    other = [self band:CGRectMake(0, 24, 64, 24) red:NO update:22];
    XCTAssertFalse(([surface enqueue:@[top, other]]));
    XCTAssertEqual(surface.pendingCount, 0u);
    XCTAssertNil([[DesktopVideoSurface alloc] initWithPixelSize:CGSizeMake(16000, 16000) generation:self.generation]);
    XCTAssertNil([[DesktopVideoSurface alloc] initWithPixelSize:CGSizeMake(NAN, 48) generation:self.generation]);
    [surface retire];
}
- (void)testMetalTextureRowsMatchMacAndSnapshotCoordinates {
    DesktopVideoSurface *surface = [[DesktopVideoSurface alloc] initWithPixelSize:CGSizeMake(64, 48) generation:self.generation];
    NSArray *bands = @[[self band:CGRectMake(0, 24, 64, 24) red:NO update:1],
                       [self band:CGRectMake(0, 0, 64, 24) red:YES update:1]];
    id<MTLCommandQueue> queue = [surface valueForKey:@"commands"];
    id<MTLCommandBuffer> buffer = [queue commandBuffer];
    MTLTextureDescriptor *spec = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
        width:64 height:48 mipmapped:NO];
    spec.storageMode = MTLStorageModeShared;
    spec.usage = MTLTextureUsageShaderWrite | MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
    id<MTLTexture> texture = [queue.device newTextureWithDescriptor:spec];
    XCTAssertNotNil(texture);
    XCTAssertTrue([surface encodeImage:[surface compose:bands] texture:texture commandBuffer:buffer]);
    [buffer commit];
    [buffer waitUntilCompleted];
    XCTAssertEqual(buffer.status, MTLCommandBufferStatusCompleted);
    for (NSUInteger y = 0; y < 48; y++) {
        uint8_t bgra[4] = {0};
        [texture getBytes:bgra bytesPerRow:4 fromRegion:MTLRegionMake2D(13, y, 1, 1) mipmapLevel:0];
        BOOL red = y < 24;
        XCTAssertGreaterThan(bgra[red ? 2 : 0], 245, @"row %lu", (unsigned long)y);
        XCTAssertLessThan(bgra[red ? 0 : 2], 10);
        XCTAssertEqual(bgra[3], 255);
    }
    XCTAssertFalse(surface.presented);
    XCTAssertEqual(surface.presentedCount, 0u);
    [surface retire];
}
- (void)testInterruptedDrawCannotRegisterASecondGroupLeaveBeforeCommit {
    DesktopVideoSurface *surface = [[DesktopVideoSurface alloc] initWithPixelSize:CGSizeMake(64, 48) generation:self.generation];
    DiscardedVideoBuffer *discard = [DiscardedVideoBuffer new];
    // Simulate suspension between encoding and the renderer's final check.
    surface.renderingSuspended = YES;
    XCTAssertFalse([surface commitBuffer:(id)discard drawable:(id)discard update:1 epoch:1]);
    surface.renderingSuspended = NO;
    XCTAssertFalse([surface commitBuffer:(id)discard drawable:(id)discard update:1 epoch:0]);
    XCTAssertEqual(discard.registrations, 0u);
    [surface retire];
}
- (void)testSuspendingInlineVideoDropsQueuedAndDeferredDrawsButKeepsThePresentedImage {
    CGRect full = CGRectMake(0, 0, 64, 48);
    DesktopVideoSurface *surface = [[DesktopVideoSurface alloc] initWithPixelSize:full.size generation:self.generation];
    CALayer *host = [CALayer layer];
    [host addSublayer:surface.layer];
    XCTAssertTrue([surface enqueue:@[[self band:full red:YES update:1]]]);
    [surface presented:1 time:1];
    for (int i = 2; i <= 4; i++) XCTAssertTrue([surface enqueue:@[[self band:full red:NO update:i]]]);
    XCTAssertNotNil(surface.backloggedAfter);
    surface.renderingSuspended = YES;
    XCTAssertNil(surface.backloggedAfter);
    XCTAssertEqual(surface.pendingCount, 0u);
    XCTAssertFalse([surface retryLiveUpdateAfter:1]);
    XCTAssertFalse([surface enqueue:@[[self band:full red:NO update:5]]]);
    [surface presented:2 time:2];
    surface.renderingSuspended = NO;
    [surface presented:3 time:3];
    XCTAssertEqual(surface.presentedCount, 1u);
    [self assertImage:[surface snapshotForCrop:full maximumDimension:0] red:YES];
    XCTAssertTrue([surface enqueue:@[[self band:full red:NO update:6]]]);
    [surface presented:6 time:6];
    XCTAssertEqual(surface.presentedCount, 2u);
    [self assertImage:[surface snapshotForCrop:full maximumDimension:0] red:NO];
    [surface retire];
}
- (void)testPiPSourceIsLastPresentedWholeBufferEvenAfterRejectedThirdUpdate {
    CGRect full = CGRectMake(0, 0, 64, 48);
    DesktopVideoSurface *surface = [[DesktopVideoSurface alloc] initWithPixelSize:full.size generation:self.generation];
    CALayer *host = [CALayer layer];
    [host addSublayer:surface.layer];
    DesktopVideoBand *first = [self band:full red:YES update:1];
    DesktopVideoBand *next = [self band:full red:NO update:2];
    XCTAssertTrue([surface enqueue:@[first]]);
    XCTAssertTrue([surface enqueue:@[next]]);
    XCTAssertFalse([surface enqueue:@[[self band:full red:YES update:3]]]);
    XCTAssertEqual(surface.presentedPixelBuffer, NULL);
    [surface presented:1 time:1];
    XCTAssertNotEqual(surface.presentedPixelBuffer, NULL);
    XCTAssertEqual(surface.presentedPixelBuffer, ((CIImage *)[first valueForKey:@"image"]).pixelBuffer);
    [surface presented:2 time:2];
    XCTAssertEqual(surface.presentedPixelBuffer, ((CIImage *)[next valueForKey:@"image"]).pixelBuffer);
    [surface.layer removeFromSuperlayer];
    XCTAssertEqual(surface.presentedPixelBuffer, NULL);
    [host addSublayer:surface.layer];
    [surface retire];
    XCTAssertEqual(surface.presentedPixelBuffer, NULL);
}
- (void)testLiveBackpressureDeliversLatestUpdateWithoutMoreInput {
    CGRect full = CGRectMake(0, 0, 64, 48);
    DesktopVideoSurface *surface = [[DesktopVideoSurface alloc] initWithPixelSize:full.size generation:self.generation];
    CALayer *parent = [CALayer layer];
    [parent addSublayer:surface.layer];
    XCTAssertTrue([surface enqueue:@[[self band:full red:NO update:1]]]);
    [surface presented:1 time:1];
    for (uint64_t n = 2; n <= 5; ++n)
        XCTAssertTrue([surface enqueue:@[[self band:full red:n == 5 update:n]]]);
    XCTAssertFalse([surface enqueue:@[[self band:full red:NO update:4]]]);
    XCTAssertEqual(surface.pendingCount, 2u);
    [surface presented:2 time:2];
    XCTAssertEqual(surface.pendingCount, 2u);
    [surface presented:3 time:3];
    [surface presented:4 time:4];
    XCTAssertEqual(surface.presentedCount, 3u);
    [surface presented:5 time:5];
    XCTAssertEqual(surface.presentedCount, 4u);
    XCTAssertEqual(surface.pendingCount, 0u);
    [self assertImage:[surface snapshotForCrop:full maximumDimension:0] red:YES];
    [surface retire];
}
- (void)testBoundedPresentationCropOrientationAndImmutableReview {
    CGSize size = CGSizeMake(64, 48);
    CGRect full = (CGRect){CGPointZero, size}, top = CGRectMake(0, 0, 64, 24), bottom = CGRectMake(0, 24, 64, 24);
    DesktopVideoSurface *surface = [[DesktopVideoSurface alloc] initWithPixelSize:size generation:self.generation];
    CALayer *parent = [CALayer layer];
    [parent addSublayer:surface.layer];
    NSArray *first = @[[self band:bottom red:NO update:1], [self band:top red:YES update:1]];
    NSArray *second = @[[self band:full red:NO update:2]];
    NSArray *third = @[[self band:full red:YES update:3]];
    XCTAssertFalse([surface submitCompleteUpdate:first]);
    XCTAssertTrue([surface enqueue:first]);
    XCTAssertFalse([surface enqueue:first]);
    XCTAssertTrue([surface enqueue:second]);
    XCTAssertFalse([surface enqueue:third]);
    XCTAssertNil([surface snapshotForCrop:full maximumDimension:0]);
    [surface presented:1 time:1];
    XCTAssertEqual(surface.presentedPixelBuffer, NULL, @"A tile cannot stand in for the full desktop");
    UIImage *frozen = [surface snapshotForCrop:top maximumDimension:0];
    [self assertImage:frozen red:YES];
    [self assertImage:[surface snapshotForCrop:bottom maximumDimension:0] red:NO];
    XCTAssertNil([surface snapshotForCrop:CGRectOffset(top, 1, 0) maximumDimension:0]);
    UIImage *small = [surface snapshotForCrop:full maximumDimension:16];
    XCTAssertTrue(CGSizeEqualToSize(small.size, CGSizeMake(16, 12)));
    [surface presented:2 time:2];
    [self assertImage:[surface snapshotForCrop:top maximumDimension:0] red:NO];
    [self assertImage:frozen red:YES];
    XCTAssertTrue([surface enqueue:third]);
    XCTAssertTrue([surface enqueue:@[[self band:full red:NO update:4]]]);
    [surface presented:4 time:4];
    XCTAssertEqual(surface.pendingCount, 0u);
    [surface presented:3 time:5];
    XCTAssertEqual(surface.presentedCount, 3u);
    [self assertImage:[surface snapshotForCrop:full maximumDimension:0] red:NO];
    [surface retire];
    XCTAssertNil(surface.layer.superlayer);
    XCTAssertFalse(surface.presented);
    XCTAssertNil([surface snapshotForCrop:full maximumDimension:0]);
    [self assertImage:frozen red:YES];
}
- (void)testSkippedDrawableCountsAsUnpresentedWithNoPendingWork {
    CGRect full = CGRectMake(0, 0, 64, 48);
    DesktopVideoSurface *surface = [[DesktopVideoSurface alloc] initWithPixelSize:full.size generation:self.generation];
    CALayer *host = [CALayer layer];
    [host addSublayer:surface.layer];
    XCTAssertTrue([surface enqueue:@[[self band:full red:YES update:1]]]);
    [surface presented:1 time:1];
    XCTAssertFalse(surface.hasUnpresentedUpdate);
    XCTAssertTrue([surface enqueue:@[[self band:full red:NO update:2]]]);
    [surface presented:2 time:0];
    XCTAssertEqual(surface.pendingCount, 0u);
    XCTAssertTrue(surface.hasUnpresentedUpdate);
    surface.renderingSuspended = YES;
    surface.renderingSuspended = NO;
    XCTAssertEqual(surface.lastPresentedUpdate, 1u);
    [surface retire];
}
- (void)testMirrorSuspensionRequiresNewestCoveredPictureAndANewReceipt {
    CGRect full = CGRectMake(0, 0, 64, 48);
    for (int newest = 2; newest <= 5; newest++) {
        DesktopVideoSurface *surface = [[DesktopVideoSurface alloc] initWithPixelSize:full.size generation:self.generation];
        CALayer *host = [CALayer layer];
        [host addSublayer:surface.layer];
        XCTAssertTrue([surface enqueue:@[[self band:full red:YES update:1]]]);
        [surface presented:1 time:1];
        for (int n = 2; n <= MIN(newest, 4); n++) {
            XCTAssertTrue([surface enqueue:@[[self band:full red:n != newest update:n]]]);
        }
        [surface suspendCoveredRendering];
        if (newest == 5) [surface retainCoveredUpdate:@[[self band:full red:NO update:5]]];
        XCTAssertFalse(surface.presented);
        XCTAssertFalse([surface retryCoveredUpdate]);
        surface.renderingSuspended = NO;
        XCTAssertTrue([surface retryCoveredUpdate]);
        [surface presented:1 time:2];
        XCTAssertFalse(surface.presented);
        [surface presented:newest time:3];
        XCTAssertEqual(surface.lastPresentedUpdate, (uint64_t)newest);
        [self assertImage:[surface snapshotForCrop:full maximumDimension:0] red:NO];
        [surface retire];
    }
}
- (void)testLiveLossRequiresNewerCompleteImageAndFreshReceipt {
    CGRect full = CGRectMake(0, 0, 64, 48);
    DesktopVideoSurface *surface = [[DesktopVideoSurface alloc] initWithPixelSize:full.size generation:self.generation];
    CALayer *host = [CALayer layer];
    [host addSublayer:surface.layer];
    XCTAssertTrue([surface enqueue:@[[self band:full red:YES update:1]]]);
    [surface presented:1 time:1];
    XCTAssertFalse([surface retryLiveUpdateAfter:1]);
    XCTAssertTrue([surface enqueue:@[[self band:full red:NO update:2]]]);
    [surface presented:2 time:0];
    XCTAssertTrue([surface retryLiveUpdateAfter:1]);
    XCTAssertEqual(surface.presentedCount, 1u);
    [surface presented:2 time:2]; // Visible to Metal while the viewer is inactive.
    XCTAssertTrue([surface retryLiveUpdateAfter:1]);
    [surface presented:2 time:2];
    XCTAssertEqual(surface.presentedCount, 2u);
    XCTAssertTrue([surface retryLiveUpdateAfter:1]);
    [surface presented:2 time:3];
    XCTAssertEqual(surface.presentedCount, 3u);
    [self assertImage:[surface snapshotForCrop:full maximumDimension:0] red:NO];
    XCTAssertFalse([surface retryLiveUpdateAfter:2]);
    [surface retire];
    XCTAssertFalse([surface retryLiveUpdateAfter:1]);
}
- (void)testMissingLiveRetryDrawablePreservesImageUntilFreshReceipt {
    CGRect full = CGRectMake(0, 0, 64, 48);
    DesktopVideoSurface *surface = [[DesktopVideoSurface alloc] initWithPixelSize:full.size generation:self.generation];
    CALayer *host = [CALayer layer];
    [host addSublayer:surface.layer];
    XCTAssertTrue([surface enqueue:@[[self band:full red:YES update:1]]]);
    [surface presented:1 time:1];
    XCTAssertTrue([surface enqueue:@[[self band:full red:NO update:2]]]);
    for (uint64_t epoch = 1; epoch <= 2; epoch++) {
        XCTAssertTrue([surface retryLiveUpdateAfter:1]);
        [surface missingDrawable:2 epoch:epoch - 1 liveRetry:YES];
        XCTAssertEqual(surface.pendingCount, 1u);
        [surface missingDrawable:2 epoch:epoch liveRetry:YES];
        XCTAssertEqual(surface.pendingCount, 0u);
        XCTAssertEqual(surface.presentedCount, 1u);
        XCTAssertFalse(surface.isRetired);
    }
    XCTAssertTrue([surface retryLiveUpdateAfter:1]);
    [surface presented:2 time:2];
    XCTAssertEqual(surface.presentedCount, 2u);
    [self assertImage:[surface snapshotForCrop:full maximumDimension:0] red:NO];
    XCTAssertTrue([surface enqueue:@[[self band:full red:YES update:3]]]);
    XCTestExpectation *failure = [self expectationWithDescription:@"An ordinary drawable failure remains terminal"];
    surface.didFail = ^(DesktopVideoSurface *failed) { XCTAssertTrue(failed.isRetired); [failure fulfill]; };
    [surface missingDrawable:3 epoch:3 liveRetry:NO];
    [self waitForExpectations:@[failure] timeout:1];
}

- (void)testCoveredRedrawRecoversFullQueueWithoutReplayingOldPictures {
    CGRect full = CGRectMake(0, 0, 64, 48);
    DesktopVideoSurface *surface = [[DesktopVideoSurface alloc] initWithPixelSize:full.size generation:self.generation];
    CALayer *host = [CALayer layer];
    [host addSublayer:surface.layer];
    XCTAssertFalse([surface retryCoveredUpdate]);
    XCTAssertTrue([surface enqueue:@[[self band:full red:YES update:1]]]);
    XCTAssertTrue([surface enqueue:@[[self band:full red:NO update:2]]]);
    XCTAssertEqual(surface.pendingCount, 2u);
    XCTAssertTrue([surface retryCoveredUpdate]);
    XCTAssertEqual(surface.pendingCount, 1u);
    [surface presented:1 time:1];
    XCTAssertFalse(surface.presented);
    XCTAssertNil([surface snapshotForCrop:full maximumDimension:0]);
    [surface presented:2 time:2];
    [self assertImage:[surface snapshotForCrop:full maximumDimension:0] red:NO];
    XCTAssertFalse([surface retryCoveredUpdate]);
    [surface retire];
    XCTAssertFalse([surface retryCoveredUpdate]);
    XCTAssertEqual(surface.pendingCount, 0u);
}
- (void)testSuspensionsDoNotConsumeStartupRedraws {
    CGRect full = CGRectMake(0, 0, 64, 48);
    for (int interruptAfter = 0; interruptAfter <= 3; interruptAfter++) {
        DesktopVideoSurface *surface = [[DesktopVideoSurface alloc] initWithPixelSize:full.size generation:self.generation];
        CALayer *host = [CALayer layer], *original = surface.layer, *replacement = nil;
        [host addSublayer:original];
        XCTAssertTrue([surface enqueue:@[[self band:full red:YES update:1]]]);
        for (int index = 0; index < 6; index++) {
            [surface presented:1 time:0];
            if (index == interruptAfter) {
                [surface suspendCoveredRendering];
                XCTAssertFalse([surface retryCoveredUpdate]);
                surface.renderingSuspended = NO;
            }
            XCTAssertTrue([surface retryCoveredUpdate]);
            if (index == 2) {
                replacement = surface.layer;
                XCTAssertNotEqual(replacement, original);
            }
            XCTAssertEqual(surface.layer, index < 2 ? original : replacement);
            XCTAssertFalse(surface.presented);
        }
        [surface presented:1 time:1];
        XCTAssertTrue(surface.presented);
        [surface retire];
    }
}
- (void)testMissingFirstPresentationReplacesOnlyTheCoveredLayerOnce {
    CGRect full = CGRectMake(0, 0, 64, 48);
    DesktopVideoSurface *surface = [[DesktopVideoSurface alloc] initWithPixelSize:full.size generation:self.generation];
    CALayer *host = [CALayer layer], *cover = [CALayer layer], *original = surface.layer;
    original.frame = CGRectOffset(full, -8, -12);
    [host addSublayer:original];
    [host addSublayer:cover];
    XCTAssertTrue([surface enqueue:@[[self band:full red:YES update:1]]]);
    for (int i = 0; i < 3; i++) {
        [surface presented:1 time:0];
        XCTAssertEqual(surface.layer, original);
        XCTAssertTrue([surface retryCoveredUpdate]);
        XCTAssertFalse(surface.presented);
    }
    CALayer *replacement = surface.layer;
    XCTAssertNotEqual(replacement, original);
    XCTAssertNil(original.superlayer);
    XCTAssertEqualObjects(host.sublayers, (@[replacement, cover]));
    XCTAssertTrue(CGRectEqualToRect(original.frame, replacement.frame));
    XCTAssertTrue(CGSizeEqualToSize(((CAMetalLayer *)replacement).drawableSize, full.size));
    XCTAssertTrue([surface retryCoveredUpdate]);
    XCTAssertEqual(surface.layer, replacement);
    XCTAssertFalse(surface.presented);
    [surface presented:1 time:2];
    XCTAssertTrue(surface.presented);
    [self assertImage:[surface snapshotForCrop:full maximumDimension:0] red:YES];
    XCTAssertFalse([surface retryCoveredUpdate]);
    [surface retire];
    XCTAssertEqualObjects(host.sublayers, (@[cover]));
}
- (void)testVideoUsesSharedCanvasWithoutPerFrameSnapshots {
    UIWindowScene *scene = (UIWindowScene *)UIApplication.sharedApplication.connectedScenes.anyObject;
    XCTAssertNotNil(scene);
    UIWindow *previous = scene.keyWindow;
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
    HostedVideoViewer *viewer = [HostedVideoViewer new];
    XCTestExpectation *appeared = [self expectationWithDescription:@"Foreground desktop viewer"];
    viewer.onAppearance = ^{ [appeared fulfill]; };
    window.rootViewController = viewer;
    [window makeKeyAndVisible];
    [self waitForExpectations:@[appeared] timeout:3];
    [viewer.view layoutIfNeeded];
    InputTrackingSession *session = [InputTrackingSession new];
    [viewer prepareConnectionWithSession:session];
    XCTAssertNil(session.frameHandler);
    XCTAssertNotNil(session.videoSurfaceHandler);
    __block NSUInteger connected = 0;
    viewer.connectedHandler = ^{ connected++; };
    void (^deliver)(id<CompanionDesktopVideoSurface>) = session.videoSurfaceHandler;
    CGRect full = CGRectMake(0, 0, 960, 640);
    CountingSurface *surface = [[CountingSurface alloc] initWithPixelSize:full.size generation:self.generation];
    session.surface = surface;
    deliver(surface);
    UIImageView *image = [viewer valueForKey:@"image"];
    UIScrollView *canvas = [viewer valueForKey:@"canvas"];
    XCTAssertEqual(surface.layer.superlayer, image.layer);
    XCTAssertNotNil([viewer valueForKey:@"videoCover"]);
    XCTAssertNil(image.image);
    session.stateHandler(@"Connected", @{});
    XCTAssertEqual(connected, 0u);
    XCTAssertFalse(viewer.controlsInputAvailable);
    XCTAssertFalse(viewer.controlsCopyTextAvailable);
    XCTAssertFalse(viewer.canShowDesktopVisibility);
    XCTAssertTrue([surface enqueue:@[[self band:full red:YES update:1]]]);
    session.ready = YES;
    deliver(surface);
    XCTAssertFalse(viewer.controlsInputAvailable);
    [surface presented:1 time:2];
    deliver(surface);
    session.stateHandler(@"Connected", @{});
    XCTAssertEqual(connected, 1u);
    XCTAssertNil([viewer valueForKey:@"videoCover"]);
    XCTAssertNil(image.image);
    XCTAssertNil([viewer valueForKey:@"lastFramebuffer"]);
    XCTAssertTrue(CGSizeEqualToSize(image.bounds.size, full.size));
    XCTAssertTrue(CGRectEqualToRect(surface.layer.frame, full));
    XCTAssertTrue(viewer.controlsInputAvailable);
    XCTAssertTrue(viewer.controlsCopyTextAvailable);
    XCTAssertTrue(viewer.canShowDesktopVisibility);
    [viewer.view layoutIfNeeded];
    [viewer showDesktopVisibilityBadge];
    XCTAssertEqual(surface.previews, 1u);
    UIImage *preview = [viewer valueForKeyPath:@"desktopOverview.preview"];
    XCTAssertNotNil(preview);
    XCTAssertLessThanOrEqual(MAX(preview.size.width, preview.size.height), 80);
    [viewer applyViewportRatio:2 center:CGPointMake(0.5, 0.5)];
    CGFloat zoom = canvas.zoomScale;
    for (NSUInteger i = 2; i < 7; i++) {
        XCTAssertTrue([surface enqueue:@[[self band:full red:NO update:i]]]);
        [surface presented:i time:i + 1];
        deliver(surface);
    }
    XCTAssertEqual(surface.fullImages, 0u);
    XCTAssertEqualWithAccuracy(canvas.zoomScale, zoom, .001);
    XCTAssertNil(image.image);
    __block BOOL allowed = NO;
    viewer.returnBackdropAllowed = ^BOOL { return allowed; };
    [viewer becameInactive];
    XCTAssertNil([viewer valueForKey:@"returnBackdrop"]);
    XCTAssertNil([viewer valueForKeyPath:@"desktopOverview.preview"]);
    XCTAssertFalse(viewer.controlsInputAvailable);
    XCTAssertNil([viewer desktopSnapshot]);
    [viewer foregrounded];
    XCTAssertTrue(viewer.controlsInputAvailable);
    NSDictionary *left = @{@"id": @1, @"title": @"Left", @"x": @0, @"y": @0, @"width": @0.5, @"height": @1};
    NSDictionary *right = @{@"id": @2, @"title": @"Right", @"x": @0.5, @"y": @0, @"width": @0.5, @"height": @1};
    viewer.displayLayout = @{@"aspectRatio": @1.5, @"views": @[left, right]};
    [viewer selectDisplay:right];
    XCTAssertTrue(CGRectEqualToRect(surface.layer.frame, CGRectMake(-480, 0, 960, 640)));
    UIImage *copy = [viewer desktopSnapshot];
    XCTAssertEqual(surface.fullImages, 1u);
    XCTAssertTrue(CGSizeEqualToSize(copy.size, CGSizeMake(480, 640)));
    [self assertImage:copy red:NO];
    allowed = YES;
    __weak InputTrackingSession *owner = session;
    surface.onBackdrop = ^{ XCTAssertTrue(owner.inputSuspended); };
    // The simulator doesn't submit Metal draws. Hold the same group that a
    // device render enters until its command buffer completes.
    dispatch_group_t work = [surface valueForKey:@"work"];
    XCTAssertNotNil(work);
    dispatch_group_enter(work);
    [viewer becameInactive];
    dispatch_group_leave(work);
    XCTAssertTrue(session.inputSuspended);
    XCTAssertNil([viewer valueForKey:@"returnBackdrop"]);
    [viewer foregrounded];
    XCTAssertFalse(session.inputSuspended);
    XCTAssertTrue(viewer.controlsInputAvailable);
    [viewer becameInactive];
    UIImageView *backdrop = [viewer valueForKey:@"returnBackdrop"];
    XCTAssertNotNil(backdrop);
    XCTAssertNil(backdrop.superview);
    XCTAssertLessThanOrEqual(MAX(backdrop.image.size.width, backdrop.image.size.height), 64);
    if (backdrop.image) [self assertImage:backdrop.image red:NO];
    [viewer didReceiveMemoryWarning];
    XCTAssertNil([viewer valueForKey:@"returnBackdrop"]);
    [viewer foregrounded];
    [viewer becameInactive];
    XCTAssertNotNil([viewer valueForKey:@"returnBackdrop"]);
    [viewer background];
    allowed = NO;
    XCTAssertNil(surface.layer.superlayer);
    XCTAssertTrue(surface.retired);
    XCTAssertNil([viewer desktopSnapshot]);
    XCTAssertFalse(viewer.controlsInputAvailable);
    deliver(surface);
    XCTAssertNil(surface.layer.superlayer);
    [viewer foregrounded];
    XCTAssertNil([viewer valueForKey:@"returnBackdrop"]);
    deliver(surface);
    XCTAssertFalse(viewer.controlsInputAvailable);
    [viewer prepareConnection];
    XCTAssertTrue([viewer.session isKindOfClass:CompanionVNCSession.class]);
    XCTAssertNotNil(viewer.session.frameHandler);
    XCTAssertNil(session.videoSurfaceHandler);
    deliver(surface);
    XCTAssertNil([viewer valueForKey:@"videoSurface"]);
    XCTAssertNil(surface.layer.superlayer);
    [viewer stopViewer];
    window.hidden = YES;
    window.rootViewController = nil;
    [previous makeKeyAndVisible];
}

- (void)testRetiredCallbackCannotAttachAnotherSurfaceEvenOnReusedOwner {
    CompanionVNCViewer *viewer = [CompanionVNCViewer new];
    [viewer loadViewIfNeeded];
    SurfaceSession *session = [SurfaceSession new];
    [viewer prepareConnectionWithSession:session];
    void (^late)(id<CompanionDesktopVideoSurface>) = session.videoSurfaceHandler;
    [viewer detachVideoOwner];
    DesktopVideoSurface *surface = [[DesktopVideoSurface alloc] initWithPixelSize:CGSizeMake(64, 48) generation:self.generation];
    session.surface = surface;
    late(surface);
    XCTAssertNil(surface.layer.superlayer);
    [viewer prepareConnectionWithSession:session];
    late(surface);
    XCTAssertNil(surface.layer.superlayer);
    session.videoSurfaceHandler(surface);
    XCTAssertNotNil(surface.layer.superlayer);
    [viewer stopViewer];
    XCTAssertTrue(surface.retired);
}
- (void)testReplacementRevokesOldPresentationAndPendingReceipts {
    CompanionVNCViewer *viewer = [CompanionVNCViewer new];
    [viewer loadViewIfNeeded];
    SurfaceSession *session = [SurfaceSession new];
    [viewer prepareConnectionWithSession:session];
    CGRect full = CGRectMake(0, 0, 64, 48);
    DesktopVideoSurface *first = [[DesktopVideoSurface alloc] initWithPixelSize:full.size generation:self.generation];
    DesktopVideoSurface *replacement = [[DesktopVideoSurface alloc] initWithPixelSize:full.size generation:NSUUID.UUID];
    session.surface = first;
    session.videoSurfaceHandler(first);
    XCTAssertTrue([first enqueue:@[[self band:full red:YES update:1]]]);
    session.surface = replacement;
    session.videoSurfaceHandler(replacement);
    XCTAssertTrue(first.retired);
    XCTAssertEqual(first.pendingCount, 0u);
    [first presented:1 time:1];
    session.videoSurfaceHandler(first);
    session.videoSurfaceHandler(nil);
    XCTAssertEqual([viewer valueForKey:@"videoSurface"], replacement);
    XCTAssertFalse(viewer.controlsInputAvailable);
    XCTAssertFalse(first.presented);
    XCTestExpectation *retired = [self expectationWithDescription:@"joined twice"];
    retired.expectedFulfillmentCount = 2;
    [first retireWithCompletion:^{ [retired fulfill]; }];
    [first retireWithCompletion:^{ [retired fulfill]; }];
    [self waitForExpectations:@[retired] timeout:2];
    [viewer stopViewer];
    XCTAssertTrue(replacement.retired);
    XCTAssertNil(replacement.layer.superlayer);
    XCTAssertNil(session.videoSurfaceHandler);
}
@end
