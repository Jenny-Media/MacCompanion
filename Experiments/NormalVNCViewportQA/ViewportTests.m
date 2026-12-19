#import <XCTest/XCTest.h>
#import "CompanionVNCViewer.h"
#import "PresentedDesktop.h"
#import <rfb/rfbclient.h>

@interface CompanionVNCViewer (ViewportTests)
- (void)frame:(UIImage *)frame;
- (void)selectDisplay:(NSDictionary *)display;
- (void)smartZoomAt:(CGPoint)point;
- (void)clickAt:(UITapGestureRecognizer *)gesture;
- (void)receivedCursor:(UIImage *)image hotspot:(CGPoint)hotspot position:(CGPoint)position known:(BOOL)known;
- (void)fitDesktop;
- (void)desktopZoomGestureChanged:(UIPinchGestureRecognizer *)gesture;
- (void)hideDesktopVisibilityBadge;
- (void)updateConnectionChrome;
- (void)prepareConnection;
- (void)rememberViewport;
- (void)restoreViewport;
- (CGPoint)viewportCenter;
- (void)applyViewportRatio:(CGFloat)ratio center:(CGPoint)center;
- (void)setTrackpadModeEnabled:(BOOL)enabled;
- (NSArray *)displayMenuSections;
- (void)performControlAction:(NSDictionary *)action;
- (void)dragAt:(UIPanGestureRecognizer *)gesture;
- (void)holdAt:(UILongPressGestureRecognizer *)gesture;
- (void)scrollRemote:(UIPanGestureRecognizer *)gesture;
@end
@interface CompanionVNCSession (CursorTests)
- (void)cursorShape:(rfbClient *)client x:(int)x y:(int)y width:(int)width height:(int)height bytesPerPixel:(int)bytes;
- (rfbBool)cursorPosition:(rfbClient *)client x:(int)x y:(int)y;
- (void)publishCursor;
@end
@interface ViewportSession : CompanionVNCSession
@property NSMutableArray *sent;
@property NSNumber *virtualLayout;
@property BOOL waitingForFrame;
@property NSUInteger sizeRequests;
@end
@implementation ViewportSession
- (BOOL)running { return YES; }
- (BOOL)connected { return YES; }
- (BOOL)desktopFrameReady { return self.virtualLayout ? !self.waitingForFrame : [super desktopFrameReady]; }
- (NSDictionary *)diagnosticCounters { return self.virtualLayout ? @{@"layoutVirtual": self.virtualLayout} : [super diagnosticCounters]; }
- (BOOL)requestDesktopSizePreset:(NSInteger)preset { self.sizeRequests++; return NO; }
- (BOOL)tryClickX:(NSInteger)x y:(NSInteger)y mask:(NSInteger)mask { [self pointerX:x y:y mask:mask]; [self pointerX:x y:y mask:0]; return YES; }
- (void)pointerX:(NSInteger)x y:(NSInteger)y mask:(NSInteger)mask {
    [self.sent addObject:@[@(x), @(y), @(mask)]];
}
@end
@interface ViewportTap : UITapGestureRecognizer
@property CGPoint sample;
@end
@implementation ViewportTap
- (CGPoint)locationInView:(UIView *)view { return self.sample; }
@end
@interface ViewportPinch : UIPinchGestureRecognizer
@property UIGestureRecognizerState sampleState;
@end
@implementation ViewportPinch
- (UIGestureRecognizerState)state { return self.sampleState; }
@end

@interface ViewportPan : UIPanGestureRecognizer
@property CGPoint sample, delta;
@property UIGestureRecognizerState sampleState;
@end
@implementation ViewportPan
- (CGPoint)locationInView:(UIView *)view { return self.sample; }
- (CGPoint)translationInView:(UIView *)view { return self.delta; }
- (void)setTranslation:(CGPoint)p inView:(UIView *)view { self.delta = p; }
- (UIGestureRecognizerState)state { return self.sampleState; }
@end
@interface ViewportHold : UILongPressGestureRecognizer
@property CGPoint sample;
@property UIGestureRecognizerState sampleState;
@end
@implementation ViewportHold
- (CGPoint)locationInView:(UIView *)view { return self.sample; }
- (UIGestureRecognizerState)state { return self.sampleState; }
@end

@interface ViewportTests : XCTestCase
@end
@implementation ViewportTests
- (void)assertDesktopVisibilityDuringZoomWithVirtualLayout:(BOOL)virtualLayout {
    CompanionVNCViewer *viewer = [CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    ViewportSession *session = [ViewportSession new]; session.virtualLayout = @(virtualLayout);
    viewer.session = session;
    viewer.view.frame = CGRectMake(0, 0, 440, 956);
    [(UIView *)[viewer valueForKey:@"login"] setHidden:YES];
    [viewer frame:[self syntheticFrame:CGSizeMake(960, 440)]];
    [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];
    UIView *badge = [viewer valueForKey:@"desktopVisibilityBadge"];
    UILabel *label = [viewer valueForKey:@"desktopVisibilityLabel"];
    [viewer hideDesktopVisibilityBadge];

    ViewportPinch *pinch = [ViewportPinch new];
    pinch.sampleState = UIGestureRecognizerStateBegan;
    [viewer desktopZoomGestureChanged:pinch];
    CGRect fullFrame = badge.frame;
    XCTAssertEqualObjects(label.text, @"Full desktop visible");
    XCTAssertFalse(CGRectIsEmpty(fullFrame));
    [viewer applyViewportRatio:2 center:CGPointMake(.65, .5)];
    XCTAssertFalse(badge.hidden);
    XCTAssertEqualObjects(label.text, @"Cropped view");
    UIButton *fit = [badge valueForKey:@"fit"];
    XCTAssertTrue(CGRectEqualToRect(fullFrame, badge.frame));
    XCTAssertFalse(fit.hidden);
    XCTAssertFalse(fit.enabled);
    XCTAssertFalse(badge.userInteractionEnabled);
    CGRect fitFrame = fit.frame;
    [fit sendActionsForControlEvents:UIControlEventTouchUpInside];
    XCTAssertEqualObjects(label.text, @"Cropped view");
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2.25]];
    XCTAssertFalse(badge.hidden);
    pinch.sampleState = UIGestureRecognizerStateEnded;
    [viewer desktopZoomGestureChanged:pinch];
    [viewer.view layoutIfNeeded];
    XCTAssertFalse(fit.hidden);
    XCTAssertTrue(fit.enabled);
    XCTAssertTrue(CGRectEqualToRect(fullFrame, badge.frame));
    XCTAssertTrue(CGRectEqualToRect(fitFrame, fit.frame));
    XCTAssertGreaterThanOrEqual(fit.bounds.size.width, 44);
    XCTAssertGreaterThanOrEqual(fit.bounds.size.height, 44);
    CGPoint center = [fit convertPoint:CGPointMake(CGRectGetMidX(fit.bounds), CGRectGetMidY(fit.bounds)) toView:viewer.view];
    XCTAssertEqual([viewer.view hitTest:center withEvent:nil], fit);
    CGPoint text = [label convertPoint:CGPointMake(CGRectGetMidX(label.bounds), CGRectGetMidY(label.bounds)) toView:viewer.view];
    UIScrollView *canvas = [viewer valueForKey:@"canvas"];
    XCTAssertTrue([[viewer.view hitTest:text withEvent:nil] isDescendantOfView:canvas]);
    pinch.sampleState = UIGestureRecognizerStateBegan;
    [viewer desktopZoomGestureChanged:pinch];
    XCTAssertFalse(fit.hidden);
    XCTAssertTrue([[viewer.view hitTest:center withEvent:nil] isDescendantOfView:canvas]);
    [viewer applyViewportRatio:1 center:CGPointMake(.5, .5)];
    XCTAssertTrue(fit.hidden);
    XCTAssertTrue(CGRectEqualToRect(fullFrame, badge.frame));
    [viewer applyViewportRatio:2 center:CGPointMake(.5, .5)];
    pinch.sampleState = UIGestureRecognizerStateCancelled;
    [viewer desktopZoomGestureChanged:pinch];
    XCTAssertTrue(CGRectEqualToRect(fullFrame, badge.frame));
    XCTAssertTrue(CGRectEqualToRect(fitFrame, fit.frame));
    XCTAssertEqual([viewer.view hitTest:center withEvent:nil], fit);
    [fit sendActionsForControlEvents:UIControlEventTouchUpInside];
    XCTAssertTrue(fit.hidden);
    XCTAssertTrue(CGRectEqualToRect(fullFrame, badge.frame));
    XCTAssertFalse(badge.userInteractionEnabled);
    XCTAssertEqualObjects(label.text, @"Full desktop visible");
    XCTAssertEqualWithAccuracy(canvas.zoomScale, canvas.minimumZoomScale, .001);
    XCTAssertEqual(session.sent.count, 0);
    XCTAssertEqual(viewer.session, session);
    NSPredicate *hidden = [NSPredicate predicateWithFormat:@"hidden == YES"];
    XCTestExpectation *dismissed = [self expectationForPredicate:hidden evaluatedWithObject:badge handler:nil];
    [self waitForExpectations:@[dismissed] timeout:4];

    pinch.sampleState = UIGestureRecognizerStateBegan;
    [viewer desktopZoomGestureChanged:pinch];
    [viewer fitDesktop];
    XCTAssertFalse(badge.hidden);
    XCTAssertEqualObjects(label.text, @"Full desktop visible");
    XCTAssertEqual(session.sizeRequests, 0);
    [viewer stopViewer];
}
- (void)testVirtualDesktopVisibilityReturnsForUserZoomAndHidesAfterTheGesture {
    [self assertDesktopVisibilityDuringZoomWithVirtualLayout:YES];
}
- (void)testMirrorVisibilityReturnsForUserZoomAndHidesAfterTheGesture {
    [self assertDesktopVisibilityDuringZoomWithVirtualLayout:NO];
}
- (void)testVirtualDesktopIndicatorOverlaysTheCanvasAfterVerifiedGeometryChanges {
    CompanionVNCViewer *viewer = [CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    ViewportSession *session = [ViewportSession new]; session.virtualLayout = @YES; session.waitingForFrame = YES;
    viewer.session = session;
    viewer.view.frame = CGRectMake(0, 0, 440, 956);
    [(UIView *)[viewer valueForKey:@"login"] setHidden:YES];
    [viewer frame:[self syntheticFrame:CGSizeMake(960, 440)]];
    [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];
    UIScrollView *canvas = [viewer valueForKey:@"canvas"];
    UIView *badge = [viewer valueForKey:@"desktopVisibilityBadge"];
    UILabel *label = [viewer valueForKey:@"desktopVisibilityLabel"];
    UIView *overview = [viewer valueForKey:@"desktopOverview"];
    CGRect canvasFrame = canvas.frame;
    UIEdgeInsets canvasInsets = canvas.contentInset;
    XCTAssertTrue(badge.hidden);
    session.waitingForFrame = NO;
    [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];
    XCTAssertFalse(badge.hidden);
    XCTAssertEqualObjects(label.text, @"Full desktop visible");
    XCTAssertFalse(badge.userInteractionEnabled);
    XCTAssertFalse(CGRectIsEmpty(overview.frame));
    XCTAssertTrue(CGRectEqualToRect([[overview valueForKey:@"visiblePortion"] CGRectValue], CGRectMake(0, 0, 1, 1)));
    XCTAssertTrue(CGRectContainsRect(canvas.frame, badge.frame));
    XCTAssertEqualWithAccuracy(CGRectGetMaxX(badge.frame), CGRectGetMaxX(canvas.frame) - 8, .5);
    XCTAssertEqualWithAccuracy(CGRectGetMinY(badge.frame), CGRectGetMinY(canvas.frame) + canvas.contentInset.top + 8, .5);
    XCTAssertTrue(CGRectEqualToRect(canvas.frame, canvasFrame));
    XCTAssertTrue(UIEdgeInsetsEqualToEdgeInsets(canvas.contentInset, canvasInsets));
    NSNumber *generation = [viewer valueForKey:@"desktopVisibilityGeneration"];
    [viewer frame:[self syntheticFrame:CGSizeMake(960, 440)]];
    [viewer applyViewportRatio:2 center:CGPointMake(.65, .5)];
    XCTAssertEqualObjects(label.text, @"Cropped view");
    CGRect visible = [[overview valueForKey:@"visiblePortion"] CGRectValue];
    XCTAssertFalse(CGRectIsEmpty(visible));
    XCTAssertLessThan(visible.size.width, 1);
    [viewer fitDesktop];
    [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];
    XCTAssertEqualObjects(label.text, @"Full desktop visible");
    XCTAssertEqualObjects([viewer valueForKey:@"desktopVisibilityGeneration"], generation);

    NSPredicate *hidden = [NSPredicate predicateWithFormat:@"hidden == YES"];
    XCTestExpectation *dismissed = [self expectationForPredicate:hidden evaluatedWithObject:badge handler:nil];
    [self waitForExpectations:@[dismissed] timeout:4];
    XCTAssertTrue(CGRectEqualToRect(canvas.frame, canvasFrame));
    XCTAssertTrue(UIEdgeInsetsEqualToEdgeInsets(canvas.contentInset, canvasInsets));
    [viewer frame:[self syntheticFrame:CGSizeMake(960, 440)]];
    [viewer applyViewportRatio:2 center:CGPointMake(.65, .5)];
    [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];
    XCTAssertTrue(badge.hidden);
    viewer.view.frame = CGRectMake(0, 0, 956, 440);
    [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
    XCTAssertFalse(badge.hidden);
    XCTAssertEqualObjects(label.text, @"Cropped view");
    [viewer fitDesktop];
    XCTAssertEqualObjects(label.text, @"Full desktop visible");
    [viewer frame:[self syntheticFrame:CGSizeMake(440, 960)]];
    [viewer.view layoutIfNeeded];
    XCTAssertEqualObjects([overview valueForKey:@"desktopSize"], [NSValue valueWithCGSize:CGSizeMake(440, 960)]);
    XCTAssertEqualObjects(label.text, @"Full desktop visible");
    XCTAssertEqual(viewer.session, session);
    XCTAssertEqual(session.sizeRequests, 0);
    [viewer stopViewer];
    XCTAssertTrue(badge.hidden);
}

- (void)testMirrorVisibilityUsesTheSelectedDisplayAndReappearsWhenTheViewChanges {
    CompanionVNCViewer *viewer = [CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    ViewportSession *session = [ViewportSession new]; session.virtualLayout = @NO; session.waitingForFrame = YES;
    viewer.session = session;
    viewer.view.frame = CGRectMake(0, 0, 440, 956);
    [(UIView *)[viewer valueForKey:@"login"] setHidden:YES];
    NSDictionary *left = @{@"id": @1, @"title": @"Display 1", @"x": @0, @"y": @0, @"width": @.5, @"height": @1};
    NSDictionary *right = @{@"id": @2, @"title": @"Display 2", @"x": @.5, @"y": @0, @"width": @.5, @"height": @1};
    viewer.displayLayout = @{@"aspectRatio": @(800.0 / 600), @"views": @[left, right]};
    UIImage *frame = [self syntheticFrame:CGSizeMake(800, 600)];
    [viewer frame:frame];
    [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];
    UIView *badge = [viewer valueForKey:@"desktopVisibilityBadge"];
    UILabel *label = [viewer valueForKey:@"desktopVisibilityLabel"];
    UIView *overview = [viewer valueForKey:@"desktopOverview"];
    XCTAssertTrue(badge.hidden);

    session.waitingForFrame = NO;
    [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];
    XCTAssertFalse(badge.hidden);
    XCTAssertEqualObjects(label.text, @"Full desktop visible");
    XCTAssertEqualObjects([overview valueForKey:@"desktopSize"], [NSValue valueWithCGSize:CGSizeMake(800, 600)]);
    [viewer hideDesktopVisibilityBadge];

    [viewer selectDisplay:right];
    [viewer.view layoutIfNeeded];
    XCTAssertFalse(badge.hidden);
    XCTAssertEqualObjects(label.text, @"Full desktop visible");
    XCTAssertEqualObjects([overview valueForKey:@"desktopSize"], [NSValue valueWithCGSize:CGSizeMake(400, 600)]);
    XCTAssertEqualObjects([overview valueForKey:@"visiblePortion"], [NSValue valueWithCGRect:CGRectMake(0, 0, 1, 1)]);
    XCTAssertFalse(CGRectIsEmpty(overview.frame));

    [viewer hideDesktopVisibilityBadge];
    [viewer frame:frame]; [viewer.view layoutIfNeeded];
    XCTAssertTrue(badge.hidden);
    viewer.view.frame = CGRectMake(0, 0, 956, 440);
    [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
    XCTAssertFalse(badge.hidden);
    XCTAssertEqualObjects(label.text, @"Full desktop visible");
    XCTAssertEqual(session.sizeRequests, 0);
    [viewer stopViewer];
}

- (void)assertAllDisplaysVisibilityReappearsFromViews:(NSArray<NSDictionary *> *)initialViews
                                              toViews:(NSArray<NSDictionary *> *)updatedViews {
    CompanionVNCViewer *viewer = [CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    ViewportSession *session = [ViewportSession new]; session.virtualLayout = @NO;
    viewer.session = session;
    viewer.view.frame = CGRectMake(0, 0, 440, 956);
    [(UIView *)[viewer valueForKey:@"login"] setHidden:YES];
    UIImage *frame = [self syntheticFrame:CGSizeMake(800, 600)];
    viewer.displayLayout = @{@"aspectRatio": @(800.0 / 600), @"views": initialViews};
    [viewer frame:frame]; [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];
    UIView *badge = [viewer valueForKey:@"desktopVisibilityBadge"];
    UILabel *label = [viewer valueForKey:@"desktopVisibilityLabel"];
    XCTAssertFalse(badge.hidden);
    XCTAssertNil([viewer valueForKey:@"selectedDisplay"]);
    NSValue *crop = [viewer valueForKey:@"activeCrop"];
    [viewer hideDesktopVisibilityBadge];

    session.waitingForFrame = YES;
    viewer.displayLayout = @{@"aspectRatio": @(800.0 / 600), @"views": updatedViews};
    [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];
    XCTAssertTrue(badge.hidden);
    [viewer frame:frame];
    session.waitingForFrame = NO;
    [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];
    XCTAssertEqualObjects([viewer valueForKey:@"activeCrop"], crop);
    XCTAssertFalse(badge.hidden);
    XCTAssertEqualObjects(label.text, @"Full desktop visible");

    [viewer hideDesktopVisibilityBadge];
    NSMutableDictionary *renamed = [updatedViews.lastObject mutableCopy]; renamed[@"title"] = @"Other Display";
    viewer.displayLayout = @{@"aspectRatio": @(800.0 / 600), @"views": @[renamed, updatedViews.firstObject]};
    [viewer frame:frame]; [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];
    XCTAssertTrue(badge.hidden);
    [viewer stopViewer];
}

- (void)testAllDisplaysVisibilityReappearsAfterSameSizeMonitorRearrangement {
    NSDictionary *left = @{@"id": @1, @"title": @"Display 1", @"x": @0, @"y": @0, @"width": @.6, @"height": @1};
    NSDictionary *right = @{@"id": @2, @"title": @"Display 2", @"x": @.6, @"y": @0, @"width": @.4, @"height": @.6};
    NSMutableDictionary *moved = [right mutableCopy]; moved[@"y"] = @.4;
    [self assertAllDisplaysVisibilityReappearsFromViews:@[left, right] toViews:@[left, moved]];
}

- (void)testAllDisplaysVisibilityReappearsAfterSwappingEqualSizeMonitors {
    NSDictionary *left = @{@"id": @1, @"title": @"Display 1", @"x": @0, @"y": @0, @"width": @.5, @"height": @1};
    NSDictionary *right = @{@"id": @2, @"title": @"Display 2", @"x": @.5, @"y": @0, @"width": @.5, @"height": @1};
    NSMutableDictionary *movedLeft = [left mutableCopy]; movedLeft[@"x"] = @.5;
    NSMutableDictionary *movedRight = [right mutableCopy]; movedRight[@"x"] = @0;
    [self assertAllDisplaysVisibilityReappearsFromViews:@[left, right] toViews:@[movedLeft, movedRight]];
}

- (void)testSameSizeReplacementShowsTheBadgeForItsFirstVerifiedFrame {
    CompanionVNCViewer *viewer = [CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    ViewportSession *first = [ViewportSession new]; first.virtualLayout = @YES;
    viewer.session = first;
    viewer.view.frame = CGRectMake(0, 0, 440, 956);
    [(UIView *)[viewer valueForKey:@"login"] setHidden:YES];
    UIImage *image = [self syntheticFrame:CGSizeMake(960, 440)];
    [viewer frame:image];
    [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];
    UIView *badge = [viewer valueForKey:@"desktopVisibilityBadge"];
    XCTAssertFalse(badge.hidden);
    [viewer hideDesktopVisibilityBadge];

    [viewer prepareConnection];
    ViewportSession *replacement = [ViewportSession new]; replacement.virtualLayout = @YES;
    viewer.session = replacement;
    [viewer frame:image];
    [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];
    XCTAssertFalse(badge.hidden);
    [viewer stopViewer];
}

- (void)testDisplayPickerShowsArrangementDimensionsSelectionAndResolvesUpdatedIDs {
    CompanionVNCViewer *viewer = [CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    viewer.view.frame = CGRectMake(0, 0, 440, 956); [viewer.view layoutIfNeeded];
    ViewportSession *session = [ViewportSession new]; session.virtualLayout = @NO; viewer.session = session;
    [viewer setValue:@YES forKey:@"foreground"];
    [viewer frame:[self syntheticFrame:CGSizeMake(800, 600)]];
    NSDictionary *left = @{@"id": @1, @"title": @"Display 1", @"pixelWidth": @400, @"pixelHeight": @600,
        @"x": @0, @"y": @0, @"width": @.5, @"height": @1};
    NSMutableDictionary *right = [left mutableCopy]; right[@"id"] = @2; right[@"title"] = @"Display 2"; right[@"x"] = @.5;
    viewer.displayLayout = @{@"aspectRatio": @(800.0 / 600), @"views": @[left, right]};
    UIWindowScene *scene = (id)UIApplication.sharedApplication.connectedScenes.anyObject;
    UIWindow *previous = nil; for (UIWindow *w in scene.windows) if (w.isKeyWindow) previous = w;
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene]; window.rootViewController = viewer; [window makeKeyAndVisible];
    NSArray *choices = [viewer displayMenuSections][0][@"items"][0][@"choices"];
    XCTAssertEqual(choices.count, 3);
    XCTAssertEqualObjects(choices[0][@"title"], @"Display 1");
    XCTAssertEqualObjects(choices[0][@"subtitle"], @"400 × 600 px");
    UIImage *preview = choices[0][@"image"];
    XCTAssertEqual(preview.size.width, 32); XCTAssertEqual(preview.size.height, 22);
    XCTAssertNotEqualObjects(UIImagePNGRepresentation(preview), UIImagePNGRepresentation(choices[1][@"image"]));
    XCTAssertEqualObjects(choices[2][@"selected"], @YES);
    // The menu stays frozen, but crops are resolved against current geometry.
    right[@"width"] = @.25;
    viewer.displayLayout = @{@"aspectRatio": @(800.0 / 600), @"views": @[left, right]};
    [viewer performControlAction:choices[1]];
    XCTAssertEqual(CGImageGetWidth(((UIImageView *)[viewer valueForKey:@"image"]).image.CGImage), 200);
    NSArray *updated = [viewer displayMenuSections][0][@"items"][0][@"choices"];
    XCTAssertEqualObjects(updated[1][@"selected"], @YES);
    XCTAssertEqualObjects(choices[2][@"selected"], @YES);
    viewer.displayLayout = @{@"aspectRatio": @(800.0 / 600), @"views": @[left]};
    [viewer performControlAction:choices[1]]; XCTAssertNil([viewer valueForKey:@"selectedDisplay"]);
    XCTAssertEqual(CGImageGetWidth(((UIImageView *)[viewer valueForKey:@"image"]).image.CGImage), 800);
    XCTAttachment *attachment = [XCTAttachment attachmentWithImage:preview];
    attachment.name = @"Synthetic display picker"; attachment.lifetime = XCTAttachmentLifetimeKeepAlways;
    [self addAttachment:attachment]; [viewer stopViewer];
    window.hidden = YES; window.rootViewController = nil; [previous makeKeyAndVisible];
}
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
- (void)testLossCancelsHoldAndRequiresFreshTouch {
    CompanionVNCViewer *viewer = [CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    viewer.view.frame = CGRectMake(0, 0, 440, 956); [viewer.view layoutIfNeeded];
    ViewportSession *session = [ViewportSession new]; session.sent = [NSMutableArray new]; viewer.session = session;
    PreparePresentedDesktop(session);
    [viewer frame:[self syntheticFrame:CGSizeMake(800, 600)]];
    [(UIView *)[viewer valueForKey:@"login"] setHidden:YES]; [viewer updateConnectionChrome];
    [viewer setTrackpadModeEnabled:YES];
    ViewportHold *hold = [ViewportHold new]; hold.sample = CGPointMake(20, 20);
    hold.sampleState = UIGestureRecognizerStateBegan; [viewer holdAt:hold];
    XCTAssertEqualObjects(session.sent.lastObject, (@[@400, @300, @1]));
    [viewer cancelGesturesForVideoLossInSession:[ViewportSession new]];
    XCTAssertEqualObjects([viewer valueForKey:@"pointerHeld"], @YES);
    NSUInteger count = session.sent.count;
    [viewer cancelGesturesForVideoLossInSession:session];
    XCTAssertEqualObjects([viewer valueForKey:@"pointerHeld"], @NO);
    hold.sampleState = UIGestureRecognizerStateChanged; [viewer holdAt:hold];
    hold.sampleState = UIGestureRecognizerStateEnded; [viewer holdAt:hold];
    XCTAssertEqual(session.sent.count, count);
    hold.sampleState = UIGestureRecognizerStateBegan; [viewer holdAt:hold];
    XCTAssertEqual(session.sent.count, count + 1);
    [viewer stopViewer];
}
#endif
- (void)testTrackpadUsesRelativeMotionAndReleasesDragOnModeAndDisplayChanges {
    CompanionVNCViewer *viewer = [CompanionVNCViewer new]; viewer.pointerSpeed = 1; [viewer loadViewIfNeeded];
    viewer.view.frame = CGRectMake(0, 0, 440, 956); [viewer.view layoutIfNeeded];
    ViewportSession *session = [ViewportSession new]; session.sent = [NSMutableArray new]; viewer.session = session;
    PreparePresentedDesktop(session);
    XCTAssertTrue(session.ordinaryControlInputAvailable);
    [viewer frame:[self syntheticFrame:CGSizeMake(800, 600)]];
    [(UIView *)[viewer valueForKey:@"login"] setHidden:YES];[viewer updateConnectionChrome];
    [viewer receivedCursor:nil hotspot:CGPointZero position:CGPointMake(200, 100) known:YES];
    [viewer setTrackpadModeEnabled:YES];
    ViewportPan *pan = [ViewportPan new]; pan.sampleState = UIGestureRecognizerStateBegan;
    pan.sample = CGPointMake(700, 500); pan.delta = CGPointMake(10, 5); [viewer dragAt:pan];
    XCTAssertEqualObjects(session.sent.lastObject, (@[@220, @110, @0])); // finger location does not jump cursor
    ViewportTap *tap = [ViewportTap new]; tap.sample = CGPointMake(700, 500); [viewer clickAt:tap];
    XCTAssertEqualObjects(session.sent.lastObject, (@[@220, @110, @0]));
    ViewportHold *hold = [ViewportHold new]; hold.sampleState = UIGestureRecognizerStateBegan; hold.sample = CGPointMake(20, 20);
    [viewer holdAt:hold]; XCTAssertEqualObjects(session.sent.lastObject, (@[@220, @110, @1]));
    hold.sampleState = UIGestureRecognizerStateChanged; hold.sample = CGPointMake(900, 900); [viewer holdAt:hold];
    XCTAssertEqualObjects(session.sent.lastObject, (@[@799, @599, @1]));
    [viewer setTrackpadModeEnabled:NO]; XCTAssertEqualObjects(session.sent.lastObject, (@[@799, @599, @0]));
    tap.sample = CGPointMake(50, 60); [viewer clickAt:tap];
    XCTAssertEqualObjects(session.sent.lastObject, (@[@50, @60, @0]));
    hold.sampleState = UIGestureRecognizerStateBegan; hold.sample = CGPointMake(50, 60); [viewer holdAt:hold];
    [viewer selectDisplay:nil]; XCTAssertEqualObjects(session.sent.lastObject, (@[@50, @60, @0]));
    [viewer setTrackpadModeEnabled:YES]; pan.sampleState = UIGestureRecognizerStateBegan; pan.delta = CGPointMake(0, 36);
    [viewer scrollRemote:pan];
    XCTAssertEqualObjects(session.sent[session.sent.count - 2], (@[@50, @60, @8]));
    XCTAssertEqualObjects(session.sent.lastObject, (@[@50, @60, @0]));
    [viewer stopViewer];
}
- (void)testUpdatedDisplayIDsKeepSelectionAndMissingOrIncompatibleBoundsReturnToDesktop {
    CompanionVNCViewer *viewer = [CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    [viewer frame:[self syntheticFrame:CGSizeMake(800, 600)]];
    NSDictionary *left = @{@"id": @1, @"title": @"Display 1", @"x": @0, @"y": @0, @"width": @.5, @"height": @1};
    viewer.displayLayout = @{@"aspectRatio": @(800.0 / 600), @"views": @[left]}; [viewer selectDisplay:left];
    UIImageView *image = [viewer valueForKey:@"image"];
    XCTAssertEqual(CGImageGetWidth(image.image.CGImage), 400);
    NSMutableDictionary *changed = [left mutableCopy]; changed[@"width"] = @.75;
    viewer.displayLayout = @{@"aspectRatio": @(800.0 / 600), @"views": @[changed]};
    XCTAssertEqual(CGImageGetWidth(image.image.CGImage), 600);
    [viewer frame:[self syntheticFrame:CGSizeMake(800, 800)]];
    XCTAssertNotNil(image.image); XCTAssertNil([viewer valueForKey:@"selectedDisplay"]);
    XCTAssertEqual(CGImageGetHeight(image.image.CGImage), 800);
    viewer.displayLayout = @{@"aspectRatio": @1, @"views": @[]};
    [viewer stopViewer];
}
- (void)assertRestoredCropCase:(NSUInteger)index {
    NSURL *url = [[NSBundle bundleForClass:self.class] URLForResource:@"direct-screen-sharing-v1" withExtension:@"json"];
    NSDictionary *fixture = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:url] options:0 error:NULL];
    NSDictionary *vector = fixture[@"viewportRestorationCases"][index];
    NSArray *fb = vector[@"framebuffer"], *before = vector[@"oldCrop"], *after = vector[@"newCrop"];
    CGSize size = CGSizeMake([fb[0] doubleValue], [fb[1] doubleValue]);
    CompanionVNCViewer *viewer = [CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    viewer.view.frame = CGRectMake(0, 0, 440, 956); [viewer.view layoutIfNeeded];
    NSMutableDictionary *(^display)(NSArray *) = ^(NSArray *crop) {
        return [@{@"id": @2, @"title": @"Selected", @"x": @([crop[0] doubleValue]/size.width),
                  @"y": @([crop[1] doubleValue]/size.height), @"width": @([crop[2] doubleValue]/size.width),
                  @"height": @([crop[3] doubleValue]/size.height)} mutableCopy];
    };
    NSDictionary *old = display(before), *replacement = display(after);
    viewer.displayLayout = @{@"aspectRatio": @(size.width/size.height), @"views": @[old]};
    [viewer frame:[self syntheticFrame:size]]; [viewer selectDisplay:old];
    UIScrollView *canvas = [viewer valueForKey:@"canvas"];
    [viewer applyViewportRatio:[vector[@"relativeZoom"] doubleValue] center:CGPointMake(.5, .5)];
    [viewer.view layoutIfNeeded];
    CGPoint center = [viewer viewportCenter]; [viewer rememberViewport];
    [viewer setValue:@YES forKey:@"restoreViewportPending"];
    viewer.displayLayout = @{@"aspectRatio": @(size.width/size.height), @"views": @[replacement]};
    [viewer frame:[self syntheticFrame:size]];
    XCTAssertEqualObjects([viewer valueForKey:@"selectedDisplay"][@"id"], @2);
    XCTAssertEqualWithAccuracy(canvas.zoomScale/canvas.minimumZoomScale, [vector[@"restoredRelativeZoom"] doubleValue], .001);
    if (index == 1) {
        CGPoint restored = [viewer viewportCenter];
        XCTAssertEqualWithAccuracy(restored.x, center.x, .01); XCTAssertEqualWithAccuracy(restored.y, center.y, .01);
    }
    [viewer stopViewer];
}
- (void)testReplacementUsesSelectedCropDimensionsWhenFramebufferSizeIsUnchanged { [self assertRestoredCropCase:0]; }
- (void)testReplacementPreservesRelativeViewportWhenSameSizedCropMoves { [self assertRestoredCropCase:1]; }
- (NSDictionary *)profile {
    NSURL *url = [[NSBundle bundleForClass:self.class] URLForResource:@"vnc-desktop-tunnel-v0.1" withExtension:@"json"];
    return [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:url] options:0 error:NULL];
}
- (UIImage *)syntheticFrame:(CGSize)size {
    CGColorSpaceRef colors = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, size.width, size.height, 8, size.width * 4, colors, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGImageRef image = CGBitmapContextCreateImage(context);
    UIImage *frame = [UIImage imageWithCGImage:image];
    CGImageRelease(image); CGContextRelease(context); CGColorSpaceRelease(colors); return frame;
}
- (void)testActualCanvasCropsMapsInputFitsWindowsAndIgnoresRetiredLookup {
    NSDictionary *profile = [self profile];
    NSDictionary *main = profile[@"viewportCases"][1];
    NSArray *f = main[@"framebuffer"], *n = main[@"normalized"], *r = main[@"rect"];
    CompanionVNCViewer *viewer = [CompanionVNCViewer new];
    [viewer loadViewIfNeeded]; viewer.view.frame = CGRectMake(0, 0, 440, 956);
    [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
    ViewportSession *session = [ViewportSession new]; session.sent = [NSMutableArray new]; viewer.session = session;
    PreparePresentedDesktop(session);
    XCTAssertTrue(session.ordinaryControlInputAvailable);
    viewer.displayLayout = @{@"aspectRatio": main[@"aspect"], @"views": @[]};
    UIImage *frame = [self syntheticFrame:CGSizeMake([f[0] doubleValue], [f[1] doubleValue])];
    [viewer frame:frame];
    NSDictionary *display = @{@"title": @"Synthetic Display", @"x": n[0], @"y": n[1], @"width": n[2], @"height": n[3]};
    [viewer selectDisplay:display];
    UIImageView *image = [viewer valueForKey:@"image"]; UIScrollView *canvas = [viewer valueForKey:@"canvas"];
    XCTAssertEqual(CGImageGetWidth(image.image.CGImage), [r[2] unsignedIntegerValue]);
    XCTAssertEqual(CGImageGetHeight(image.image.CGImage), [r[3] unsignedIntegerValue]);
    CGFloat minimum = MIN(canvas.bounds.size.width / [r[2] doubleValue], canvas.bounds.size.height / [r[3] doubleValue]);
    XCTAssertEqualWithAccuracy(canvas.minimumZoomScale, minimum, .00001);
    [canvas setZoomScale:.001 animated:NO]; XCTAssertGreaterThanOrEqual(canvas.zoomScale, minimum);
    NSDictionary *pointer = profile[@"viewportPointerCases"][1]; NSArray *p = pointer[@"point"], *mapped = pointer[@"mapped"];
    ViewportTap *tap = [ViewportTap new]; tap.sample = CGPointMake([p[0] doubleValue], [p[1] doubleValue]);
    [viewer clickAt:tap]; XCTAssertEqualObjects(session.sent, (@[@[mapped[0], mapped[1], @1], @[mapped[0], mapped[1], @0]]));
    NSDictionary *fit = profile[@"windowFitCases"][0]; NSArray *w = fit[@"window"], *local = fit[@"local"];
    __block void (^reply)(CGRect);
    viewer.windowBoundsHandler = ^(CGPoint point, CGSize size, void (^completion)(CGRect)) { reply = [completion copy]; };
    [viewer smartZoomAt:tap.sample]; XCTAssertNotNil(reply);
    reply(CGRectMake([w[0] doubleValue], [w[1] doubleValue], [w[2] doubleValue], [w[3] doubleValue]));
    XCTAssertTrue([[viewer valueForKey:@"smartZoomed"] boolValue]);
    CGRect target = [[viewer valueForKey:@"smartWindow"] CGRectValue];
    XCTAssertTrue(CGRectEqualToRect(target, CGRectMake([local[0] doubleValue], [local[1] doubleValue], [local[2] doubleValue], [local[3] doubleValue])));
    [viewer smartZoomAt:tap.sample]; XCTAssertFalse([[viewer valueForKey:@"smartZoomed"] boolValue]);
    [viewer smartZoomAt:tap.sample]; void (^stale)(CGRect) = reply;
    [viewer selectDisplay:nil]; stale(CGRectMake([w[0] doubleValue], [w[1] doubleValue], [w[2] doubleValue], [w[3] doubleValue]));
    XCTAssertFalse([[viewer valueForKey:@"smartZoomed"] boolValue]);
    XCTAssertEqual(CGImageGetWidth(image.image.CGImage), [f[0] unsignedIntegerValue]);
    // Repeated crop changes reuse one framebuffer, and updates preserve zoom.
    for (NSUInteger i = 0; i < 30; i++) {
        @autoreleasepool { [viewer selectDisplay:display]; [viewer selectDisplay:nil]; }
    }
    [viewer selectDisplay:display]; [canvas setZoomScale:minimum * 2 animated:NO]; CGFloat zoom = canvas.zoomScale;
    [viewer frame:frame]; XCTAssertEqualWithAccuracy(canvas.zoomScale, zoom, .00001);
    XCTAssertEqual(CGImageGetWidth(image.image.CGImage), [r[2] unsignedIntegerValue]);
    // Manual pinch must toggle back to fit; no-window lookup still zooms in.
    [viewer smartZoomAt:tap.sample]; XCTAssertEqualWithAccuracy(canvas.zoomScale, minimum, .00001);
    [viewer smartZoomAt:tap.sample]; reply(CGRectNull);
    XCTAssertTrue([[viewer valueForKey:@"smartZoomed"] boolValue]);
    target = [[viewer valueForKey:@"smartWindow"] CGRectValue];
    XCTAssertEqualWithAccuracy(target.size.width, [r[2] doubleValue] / 2, .00001);
    [viewer smartZoomAt:tap.sample];
    [viewer smartZoomAt:tap.sample]; stale = reply;
    [viewer smartZoomAt:tap.sample]; stale(CGRectNull);
    XCTAssertFalse([[viewer valueForKey:@"smartZoomed"] boolValue]);
    [viewer stopViewer];
}
- (void)testCursorTracksCropHotspotZoomPanAndLocalInput {
    NSDictionary *profile = [self profile], *main = profile[@"viewportCases"][3];
    NSArray *f = main[@"framebuffer"], *n = main[@"normalized"];
    CompanionVNCViewer *viewer = [CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    viewer.view.frame = CGRectMake(0, 0, 440, 956); [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
    ViewportSession *session = [ViewportSession new]; session.sent = [NSMutableArray new]; viewer.session = session;
    PreparePresentedDesktop(session);
    XCTAssertTrue(session.ordinaryControlInputAvailable);
    viewer.displayLayout = @{@"aspectRatio": main[@"aspect"], @"views": @[]};
    [viewer frame:[self syntheticFrame:CGSizeMake([f[0] doubleValue], [f[1] doubleValue])]];
    [viewer selectDisplay:@{@"title": @"Synthetic Display", @"x": n[0], @"y": n[1], @"width": n[2], @"height": n[3]}];
    // A connected visible desktop, with login completed by the synthetic owner.
    [(UIView *)[viewer valueForKey:@"login"] setHidden:YES]; [viewer updateConnectionChrome];
    UIImageView *image = [viewer valueForKey:@"image"]; UIView *overlay = [viewer valueForKey:@"cursorOverlay"], *cursor = [viewer valueForKey:@"cursorIndicator"];
    UIScrollView *canvas = [viewer valueForKey:@"canvas"];
    CGPoint point = CGPointMake(1280, 533); CGPoint framebuffer = CGPointMake(2792, 533);
    UIImage *shape = [self syntheticFrame:CGSizeMake(16, 24)];
    [viewer receivedCursor:shape hotspot:CGPointMake(1, 2) position:framebuffer known:YES];
    XCTAssertFalse(cursor.hidden); XCTAssertFalse(overlay.userInteractionEnabled);
    CGPoint anchor = [image convertPoint:point toView:overlay];
    XCTAssertEqualWithAccuracy(CGRectGetMinX(cursor.frame), anchor.x - 1, .001);
    XCTAssertEqualWithAccuracy(CGRectGetMinY(cursor.frame), anchor.y - 2, .001);
    XCTAssertEqualWithAccuracy(cursor.frame.size.height, 24, .001);
    [canvas setZoomScale:canvas.minimumZoomScale * 2 animated:NO];
    [canvas setContentOffset:CGPointMake(60, 0) animated:NO];
    anchor = [image convertPoint:point toView:overlay];
    XCTAssertEqualWithAccuracy(CGRectGetMinX(cursor.frame), anchor.x - 1, .001);
    XCTAssertEqualWithAccuracy(CGRectGetMinY(cursor.frame), anchor.y - 2, .001);
    [viewer receivedCursor:shape hotspot:CGPointMake(1, 2) position:CGPointMake(100, 100) known:YES];
    XCTAssertTrue(cursor.hidden); // Position lies on the other display.
    [viewer fitDesktop];
    ViewportTap *tap = [ViewportTap new]; tap.sample = point; [viewer clickAt:tap];
    XCTAssertEqualObjects(session.sent.lastObject, (@[@2792, @533, @0]));
    // A local click immediately moves the one visible pointer to its target,
    // even if the last Mac observation was on another display.
    XCTAssertFalse(cursor.hidden);
    XCTAssertTrue(CGPointEqualToPoint([[viewer valueForKey:@"cursorPosition"] CGPointValue],framebuffer));
    XCTAssertTrue(CGPointEqualToPoint([[viewer valueForKey:@"hostCursorPosition"] CGPointValue],CGPointMake(100,100)));
    [viewer receivedCursor:shape hotspot:CGPointMake(1,2) position:framebuffer known:YES];
    XCTAssertFalse(cursor.hidden);
    anchor = [image convertPoint:point toView:overlay];
    XCTAssertEqualWithAccuracy(CGRectGetMinX(cursor.frame),anchor.x-1,.001);
    XCTAssertEqualWithAccuracy(CGRectGetMinY(cursor.frame),anchor.y-2,.001);
    [viewer stopViewer]; XCTAssertTrue(cursor.hidden);
}
- (void)testNativeCursorReceiverProducesRGBAAndDropsPresentationAfterStop {
    NSDictionary *c = [self profile][@"cursorPixelCases"][0];
    NSMutableData *source = [NSMutableData new], *mask = [NSMutableData new], *expected = [NSMutableData new];
    for (NSNumber *value in c[@"source"]) { uint8_t b = value.unsignedCharValue; [source appendBytes:&b length:1]; }
    for (NSNumber *value in c[@"mask"]) { uint8_t b = value.unsignedCharValue; [mask appendBytes:&b length:1]; }
    for (NSNumber *value in c[@"rgba"]) { uint8_t b = value.unsignedCharValue; [expected appendBytes:&b length:1]; }
    rfbClient client = {0}; client.width = 8144; client.height = 2134;
    client.rcSource = source.mutableBytes; client.rcMask = mask.mutableBytes;
    CompanionVNCSession *session = [CompanionVNCSession new]; [session setValue:@YES forKey:@"running"];
    XCTestExpectation *presented = [self expectationWithDescription:@"Native cursor received"];
    session.cursorHandler = ^(UIImage *shape, CGPoint hotspot, CGPoint position, BOOL known) {
        XCTAssertNotNil(shape); XCTAssertTrue(known);
        XCTAssertTrue(CGPointEqualToPoint(hotspot, CGPointMake(1, 0)));
        XCTAssertTrue(CGPointEqualToPoint(position, CGPointMake(5584, 1067)));
        NSData *rgba = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(shape.CGImage)));
        XCTAssertEqualObjects(rgba, expected); [presented fulfill];
    };
    [session cursorShape:&client x:1 y:0 width:2 height:1 bytesPerPixel:4];
    [session cursorPosition:&client x:5584 y:1067]; [session publishCursor];
    [self waitForExpectations:@[presented] timeout:1];
    XCTestExpectation *retired = [self expectationWithDescription:@"Retired cursor is not presented"]; retired.inverted = YES;
    session.cursorHandler = ^(UIImage *shape, CGPoint hotspot, CGPoint position, BOOL known) { [retired fulfill]; };
    [session cursorPosition:&client x:100 y:100]; [session publishCursor]; [session stop];
    [self waitForExpectations:@[retired] timeout:.1];
    [session setValue:@NO forKey:@"running"];
}
@end
