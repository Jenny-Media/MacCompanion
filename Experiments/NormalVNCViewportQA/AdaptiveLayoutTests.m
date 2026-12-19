#import <XCTest/XCTest.h>
#import "CompanionVNCAdaptiveLayout.h"
#import "CompanionVNCViewer.h"
#import "CompanionVNCControls.h"
#import <rfb/rfbclient.h>
#import <sys/socket.h>
#import <unistd.h>
#import <zlib.h>
#import <objc/runtime.h>

@interface CompanionVNCSession (AdaptiveFrameTesting)
- (void)configureClient:(rfbClient *)client;
- (rfbBool)allocate:(rfbClient *)client;
- (void)publishFrame:(rfbClient *)client;
@end

@interface CompanionVNCControls (AdaptiveTesting)
- (void)open;
@end
@interface AdaptiveControls : CompanionVNCControls
@end
@implementation AdaptiveControls
- (CGRect)activeDivision { return CGRectMake(0,465,669,20); }
@end

@interface BookAdaptiveControls : CompanionVNCControls
@end
@implementation BookAdaptiveControls
- (CGRect)activeDivision { return CGRectMake(465,0,20,669); }
@end

@interface CompanionVNCViewer (AdaptiveTesting)
- (void)frame:(UIImage *)frame;
- (void)fitDesktop;
- (void)releasePointer;
- (void)keyboardFrame:(NSNotification *)notification;
- (void)scrollViewDidScroll:(UIScrollView *)scrollView;
- (void)scrollViewDidZoom:(UIScrollView *)scrollView;
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView;
- (void)applyViewportRatio:(CGFloat)ratio center:(CGPoint)center;
- (CGPoint)viewportCenter;
- (void)holdAt:(UILongPressGestureRecognizer *)gesture;
- (void)dragAt:(UIPanGestureRecognizer *)gesture;
- (void)clickAt:(UIGestureRecognizer *)gesture;
- (void)receivedCursor:(UIImage *)image hotspot:(CGPoint)hotspot position:(CGPoint)position known:(BOOL)known;
- (void)updateTrackpadTip;
- (void)updateConnectionChrome;
@end
@interface AdaptiveViewer : CompanionVNCViewer
@property CGRect division;
@property (copy) void (^viewportLayoutCallback)(void);
@end
@implementation AdaptiveViewer
- (CGRect)activeDivision { return self.division; }
- (void)releasePointer {
    [super releasePointer];
    void (^callback)(void) = self.viewportLayoutCallback;
    self.viewportLayoutCallback = nil;
    if (callback) callback();
}
@end
@interface AdaptiveSession : CompanionVNCSession
@property NSUInteger stops;
@property NSMutableArray *events;
@end
@implementation AdaptiveSession
- (BOOL)connected { return YES; }
- (BOOL)running { return YES; }
// This local event sink models a ready ordinary-control session. Production
// admission still requires the transport's full readiness and ownership gate.
- (BOOL)ordinaryControlInputAvailable { return self.connected && self.running; }
- (void)stop { self.stops++; }
- (void)pointerX:(NSInteger)x y:(NSInteger)y mask:(NSInteger)mask { [self.events addObject:@[@(x), @(y), @(mask)]]; }
- (BOOL)tryClickX:(NSInteger)x y:(NSInteger)y mask:(NSInteger)mask { [self pointerX:x y:y mask:mask]; [self pointerX:x y:y mask:0]; return YES; }
@end
@interface AdaptivePan : UIPanGestureRecognizer
@end
@implementation AdaptivePan
- (UIGestureRecognizerState)state { return UIGestureRecognizerStateBegan; }
- (CGPoint)translationInView:(UIView *)view { return CGPointMake(10,5); }
- (CGPoint)velocityInView:(UIView *)view { return CGPointZero; }
@end
@interface AdaptiveHold : UILongPressGestureRecognizer
@end
@implementation AdaptiveHold
- (UIGestureRecognizerState)state { return UIGestureRecognizerStateBegan; }
- (CGPoint)locationInView:(UIView *)view { return CGPointMake(100,100); }
@end
// UIKit delivers keyboard and layout callbacks synchronously on the main
// thread. Exercise notification delivery at the scale-limit mutation boundary,
// before the viewer finishes restoring its semantic viewport.
typedef NS_ENUM(NSUInteger, KeyboardLayoutBoundary) {
    KeyboardLayoutBoundaryNone,
    KeyboardLayoutBoundaryMinimumScale,
    KeyboardLayoutBoundaryGeometryCommitted,
};
static char keyboardDuringScaleUpdateKey;
@interface KeyboardInterleavingCanvas : UIScrollView
@end
@implementation KeyboardInterleavingCanvas
- (void)setMinimumZoomScale:(CGFloat)scale {
    void (^notification)(void) = objc_getAssociatedObject(self, &keyboardDuringScaleUpdateKey);
    objc_setAssociatedObject(self, &keyboardDuringScaleUpdateKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [super setMinimumZoomScale:scale];
    if (notification) notification();
}
@end
@interface AdaptiveLayoutTests : XCTestCase
@end
@implementation AdaptiveLayoutTests
- (void)testDecodedFourKDesktopRendersThroughTheActualSessionAndViewer {
    CompanionVNCViewer *viewer = [CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    UIWindowScene *scene = (id)UIApplication.sharedApplication.connectedScenes.anyObject;
    UIWindow *previous = nil; for (UIWindow *w in scene.windows) if (w.isKeyWindow) previous = w;
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene]; window.rootViewController = viewer;
    [window makeKeyAndVisible]; [window layoutIfNeeded];
    CompanionVNCSession *session = viewer.session;
    int pair[2]; XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    rfbClient *client = rfbGetClient(8,3,4); client->sock = pair[0]; client->width = 3840; client->height = 2160;
    [session configureClient:client]; XCTAssertTrue([session allocate:client]);
    [session setValue:@YES forKey:@"running"]; [session setValue:@YES forKey:@"inputReady"];
    client->supportedMessages.client2server[0] |= 1 << rfbFramebufferUpdateRequest; rfbClientSetUpdateRect(client, NULL);
    NSMutableData *raw = [NSMutableData dataWithLength:3840 * 2160 * 4];
    uint8_t *bytes = raw.mutableBytes; for (NSUInteger i=0;i<raw.length;i+=4) bytes[i+2] = 255;
    NSMutableData *compressed = [NSMutableData dataWithLength:compressBound(raw.length)]; z_stream stream = {0};
    XCTAssertEqual(deflateInit(&stream, Z_DEFAULT_COMPRESSION), Z_OK);
    stream.next_in = raw.mutableBytes; stream.avail_in = (uInt)raw.length;
    stream.next_out = compressed.mutableBytes; stream.avail_out = (uInt)compressed.length;
    XCTAssertEqual(deflate(&stream, Z_SYNC_FLUSH), Z_OK); NSUInteger length = compressed.length - stream.avail_out;
    deflateEnd(&stream); compressed.length = length;
    uint8_t header[] = {0,0,0,1,0,0,0,0,15,0,8,112,0,0,0,6};
    uint8_t size[] = {(uint8_t)(length>>24),(uint8_t)(length>>16),(uint8_t)(length>>8),(uint8_t)length};
    NSData *headerData=[NSData dataWithBytes:header length:sizeof(header)], *sizeData=[NSData dataWithBytes:size length:sizeof(size)];
    int writer=pair[1];
    XCTestExpectation *sent = [self expectationWithDescription:@"Synthetic 4K update sent"];
    // A compressed 4K update can exceed the socket buffer. Feed it concurrently
    // with the real decoder instead of blocking the test's main thread.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        XCTAssertEqual(write(writer,headerData.bytes,headerData.length),headerData.length); XCTAssertEqual(write(writer,sizeData.bytes,sizeData.length),sizeData.length);
        NSUInteger offset=0; while(offset<length) { ssize_t n=write(writer,(const uint8_t *)compressed.bytes+offset,length-offset); if(n<=0) break; offset+=(NSUInteger)n; }
        XCTAssertEqual(offset,length); [sent fulfill];
    });
    XCTAssertTrue(HandleRFBServerMessage(client)); [self waitForExpectations:@[sent] timeout:2];
    XCTAssertEqual(memcmp(client->frameBuffer,raw.bytes,raw.length),0);
    XCTestExpectation *connected = [self expectationWithDescription:@"Decoded desktop reaches the normal viewer"];
    void (^handler)(NSString *,NSDictionary *) = session.stateHandler;
    session.stateHandler = ^(NSString *state,NSDictionary *stats) {
        handler(state,stats); if ([state isEqualToString:@"Connected"]) [connected fulfill];
    };
    [session publishFrame:client]; [self waitForExpectations:@[connected] timeout:2];
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.3]]; [window layoutIfNeeded];
    UIScrollView *canvas = [viewer valueForKey:@"canvas"]; UIImageView *image = [viewer valueForKey:@"image"];
    XCTAssertFalse(canvas.hidden); XCTAssertFalse(image.hidden); XCTAssertEqual(image.alpha,1);
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat]; format.scale=1; format.preferredRange=UIGraphicsImageRendererFormatRangeStandard;
    UIImage *snapshot = [[[UIGraphicsImageRenderer alloc] initWithSize:canvas.bounds.size format:format] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [canvas drawViewHierarchyInRect:(CGRect){CGPointZero,canvas.bounds.size} afterScreenUpdates:YES];
    }];
    size_t width=CGImageGetWidth(snapshot.CGImage),height=CGImageGetHeight(snapshot.CGImage);
    NSMutableData *rendered=[NSMutableData dataWithLength:width*height*4]; CGColorSpaceRef colors=CGColorSpaceCreateDeviceRGB();
    CGContextRef bitmap=CGBitmapContextCreate(rendered.mutableBytes,width,height,8,width*4,colors,kCGBitmapByteOrder32Big|kCGImageAlphaPremultipliedLast);
    XCTAssertNotEqual(bitmap,NULL); CGContextDrawImage(bitmap,CGRectMake(0,0,width,height),snapshot.CGImage); CGContextRelease(bitmap); CGColorSpaceRelease(colors);
    const uint8_t *rgb=rendered.bytes; NSUInteger red=0;
    for (NSUInteger i=0;i+3<rendered.length;i+=4) if(rgb[i]>150 && rgb[i+1]<50 && rgb[i+2]<50) red++;
    XCTAssertGreaterThan(red,5000,@"Actual BGRX network pixels must survive CGImage creation, cropping, zoom and login dismissal");
    session.frameHandler=nil; session.stateHandler=nil; [session setValue:@NO forKey:@"running"];
    client->frameBuffer=NULL; rfbClientCleanup(client); close(pair[1]); [viewer stopViewer];
    window.hidden=YES; window.rootViewController=nil; [previous makeKeyAndVisible];
}
- (void)testFirstNetworkFrameRemainsVisibleWhenLoginDismissesBeforeOrAfterInitialLayout {
    for (NSNumber *layoutFirst in @[@NO, @YES]) {
        CompanionVNCViewer *viewer = [CompanionVNCViewer new];
        [viewer loadViewIfNeeded];
        UIWindowScene *scene = (id)UIApplication.sharedApplication.connectedScenes.anyObject;
        UIWindow *previous = nil; for (UIWindow *w in scene.windows) if (w.isKeyWindow) previous = w;
        UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene]; window.rootViewController = viewer;
        if (layoutFirst.boolValue) { [window makeKeyAndVisible]; [window layoutIfNeeded]; }
        CompanionVNCSession *session = viewer.session;
        __block NSDictionary *diagnostics;
        viewer.diagnosticHandler = ^(NSDictionary *value) { diagnostics = value; };
        [session setValue:@YES forKey:@"running"]; [session setValue:@YES forKey:@"inputReady"];
        [session setValue:@YES forKey:@"baselinePresented"];
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat]; format.scale = 1; format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
        UIImage *frame = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(4000,1200) format:format] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [UIColor.redColor setFill]; UIRectFill(CGRectMake(0,0,4000,1200));
        }];
        session.frameHandler(frame); session.stateHandler(@"Connected", @{});
        [window makeKeyAndVisible]; [window layoutIfNeeded];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.3]];
        [window layoutIfNeeded];
        UIScrollView *canvas = [viewer valueForKey:@"canvas"]; UIImageView *image = [viewer valueForKey:@"image"];
        CGRect visibleImage = [image convertRect:image.bounds toView:canvas];
        XCTAssertFalse(canvas.hidden); XCTAssertFalse(image.hidden); XCTAssertNotNil(image.image);
        XCTAssertEqualObjects(diagnostics[@"viewer"][@"canvasHidden"],@NO);
        XCTAssertEqualObjects(diagnostics[@"viewer"][@"hasImage"],@YES);
        XCTAssertGreaterThan(CGRectIntersection(canvas.bounds,visibleImage).size.width,100);
        XCTAssertGreaterThan(CGRectIntersection(canvas.bounds,visibleImage).size.height,50);
        XCTAssertEqualWithAccuracy(canvas.zoomScale,canvas.minimumZoomScale,.001);
        UIImage *snapshot = [[[UIGraphicsImageRenderer alloc] initWithSize:canvas.bounds.size format:format] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [canvas drawViewHierarchyInRect:(CGRect){CGPointZero,canvas.bounds.size} afterScreenUpdates:YES];
        }];
        size_t width=CGImageGetWidth(snapshot.CGImage), height=CGImageGetHeight(snapshot.CGImage);
        NSMutableData *pixels=[NSMutableData dataWithLength:width*height*4];CGColorSpaceRef colors=CGColorSpaceCreateDeviceRGB();
        CGContextRef bitmap=CGBitmapContextCreate(pixels.mutableBytes,width,height,8,width*4,colors,kCGBitmapByteOrder32Big|kCGImageAlphaPremultipliedLast);
        XCTAssertNotEqual(bitmap,NULL);CGContextDrawImage(bitmap,CGRectMake(0,0,width,height),snapshot.CGImage);CGContextRelease(bitmap);CGColorSpaceRelease(colors);
        const uint8_t *bytes = pixels.bytes; NSUInteger colored = 0;
        for (NSUInteger i=0;i+3<pixels.length;i+=4) if (bytes[i] > 150 && bytes[i+1] < 50 && bytes[i+2] < 50) colored++;
        XCTAssertGreaterThan(colored,5000, @"The connected desktop must actually render pixels, including when a frame arrives before layout");
        session.frameHandler = nil; session.stateHandler = nil; [session setValue:@NO forKey:@"running"];
        [viewer stopViewer]; window.hidden = YES; window.rootViewController = nil; [previous makeKeyAndVisible];
    }
}
- (UIImage *)frame {
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(1600,1000)] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [UIColor.blueColor setFill]; UIRectFill(CGRectMake(0,0,1600,1000));
    }];
}
- (void)testFoldNeedsTwoUsableRegionsAndDoesNotInventTabletopForVerticalOrEdgeDivision {
    CGRect safe = CGRectMake(0,82,669,835), content, input;
    XCTAssertTrue(CompanionVNCTabletopRegions(safe,CGRectMake(0,465,669,20),&content,&input));
    XCTAssertEqual(CGRectGetMaxY(content),465); XCTAssertEqual(input.origin.y,485);
    XCTAssertFalse(CGRectIntersectsRect(content,input));
    XCTAssertFalse(CompanionVNCTabletopRegions(safe,CGRectNull,&content,&input));
    XCTAssertFalse(CompanionVNCTabletopRegions(safe,CGRectMake(320,82,20,835),&content,&input));
    XCTAssertFalse(CompanionVNCTabletopRegions(safe,CGRectMake(0,100,669,20),&content,&input));
}
- (void)testDivisionObservationUsesNewUIKitWhenAvailableAndIsSafeOnOlderSystems {
    UIView *view = [UIView new];
    CompanionVNCObserveDivision(view);
    XCTAssertTrue(CGRectIsNull(CompanionVNCActiveDivision(view)), @"An unattached view has no active division");
    Class hinge = NSClassFromString(@"UIHingeInteraction");
    NSUInteger expected = 0;
    if (@available(iOS 27.1, *)) {
        if (hinge) expected = 1;
    }
    // UIKit may also install its own interaction when reserved regions are
    // queried. Count our observer without constraining those system details.
    NSUInteger observed = 0;
    for (id interaction in view.interactions) if (hinge && [interaction isKindOfClass:hinge]) observed++;
    XCTAssertEqual(observed, expected);
    // The ordinary viewer must share the same observer and remain launchable
    // when the app is built with a newer SDK than the running OS.
    CompanionVNCViewer *viewer = [CompanionVNCViewer new];
    [viewer loadViewIfNeeded];
    observed = 0;
    for (id interaction in viewer.view.interactions) if (hinge && [interaction isKindOfClass:hinge]) observed++;
    XCTAssertEqual(observed, expected);
    [viewer stopViewer];
}
- (void)testRepeatedResizePreservesSessionDisplayZoomAndFocusAndReleasesInterruptedDrag {
    AdaptiveViewer *viewer = [AdaptiveViewer new]; viewer.division = CGRectNull; [viewer loadViewIfNeeded];
    viewer.view.frame = CGRectMake(0,0,440,956); [viewer.view layoutIfNeeded];
    AdaptiveSession *session = [AdaptiveSession new]; session.events = [NSMutableArray new]; viewer.session = session;
    [viewer frame:[self frame]]; [[viewer valueForKey:@"login"] setHidden:YES]; [viewer.view layoutIfNeeded];
    [viewer applyViewportRatio:3 center:CGPointMake(.55,.5)];
    UIScrollView *canvas = [viewer valueForKey:@"canvas"];
    CGPoint focus = [viewer viewportCenter];
    AdaptiveHold *hold = [AdaptiveHold new]; [viewer holdAt:hold];
    XCTAssertEqualObjects(session.events.lastObject[2],@1);
    for (NSValue *value in @[[NSValue valueWithCGSize:CGSizeMake(951,669)], [NSValue valueWithCGSize:CGSizeMake(669,951)], [NSValue valueWithCGSize:CGSizeMake(440,956)]]) {
        viewer.view.frame = (CGRect){CGPointZero,value.CGSizeValue}; [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
        XCTAssertEqual(viewer.session,session); XCTAssertEqual(session.stops,0);
        XCTAssertEqualWithAccuracy(canvas.zoomScale / canvas.minimumZoomScale,3,.01);
        CGPoint center = [viewer viewportCenter]; XCTAssertEqualWithAccuracy(center.x,focus.x,.01); XCTAssertEqualWithAccuracy(center.y,focus.y,.01);
    }
    XCTAssertEqualObjects(session.events.lastObject[2],@0);
    [viewer stopViewer];
}
- (void)testTabletopKeepsDesktopAboveDivisionAndInputBelowAndReturnsWithoutReplacingSession {
    AdaptiveViewer *viewer = [AdaptiveViewer new]; viewer.division = CGRectNull; [viewer loadViewIfNeeded];
    viewer.view.frame = CGRectMake(0,0,669,951); [viewer.view layoutIfNeeded]; [viewer frame:[self frame]];
    [[viewer valueForKey:@"login"] setHidden:YES]; CompanionVNCSession *owner = viewer.session;
    viewer.division = CGRectMake(0,465,669,20); [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
    UIView *pad = [viewer valueForKey:@"tabletopPad"]; UIScrollView *canvas = [viewer valueForKey:@"canvas"];
    XCTAssertFalse(pad.hidden); XCTAssertLessThanOrEqual(CGRectGetMaxY(canvas.frame),465);
    XCTAssertGreaterThanOrEqual(pad.frame.origin.y,485); XCTAssertEqual(viewer.session,owner);
    viewer.division = CGRectNull; [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
    XCTAssertTrue(pad.hidden); XCTAssertGreaterThan(CGRectGetMaxY(canvas.frame),800); XCTAssertEqual(viewer.session,owner);
    [viewer stopViewer];
}
- (void)testNarrowModifierRowScrollsInsteadOfShrinkingKeysBelowTouchTarget {
    CompanionVNCViewer *viewer = [CompanionVNCViewer new]; [viewer loadViewIfNeeded];
    for (NSNumber *inputOnly in @[@NO, @YES]) {
        viewer.inputOnly = inputOnly.boolValue;
        viewer.view.frame = CGRectMake(0, 0, inputOnly.boolValue ? 240 : 320, 680);
        UIView *toolbar = [viewer valueForKey:@"toolbar"];
        [viewer.view layoutIfNeeded]; [toolbar layoutIfNeeded];
        NSMutableArray<UIView *> *pending = toolbar.subviews.mutableCopy;
        NSMutableArray<UIButton *> *keys = [NSMutableArray new]; UIScrollView *scroll = nil;
        NSString *rowID = inputOnly.boolValue ? @"trackpad-navigation-keys" : @"terminal-modifier-keys";
        UIView *row = nil;
        for (NSUInteger index = 0; index < pending.count; index++) {
            UIView *view = pending[index];
            if (view.hidden) continue;
            [pending addObjectsFromArray:view.subviews];
            // Trackpad identifies the slot containing the visible scroll view.
            // The desktop modifier row identifies its scroll view directly.
            if ([view.accessibilityIdentifier isEqual:rowID]) row = view;
            if (row && [view isKindOfClass:UIScrollView.class] && [view isDescendantOfView:row]) scroll = (id)view;
            if ([view isKindOfClass:UIButton.class]) [keys addObject:(id)view];
        }
        XCTAssertNotNil(scroll); XCTAssertGreaterThan(scroll.contentSize.width,scroll.bounds.size.width);
        XCTAssertGreaterThan(keys.count,6);
        for (UIButton *key in keys) { XCTAssertGreaterThanOrEqual(key.bounds.size.width,44); XCTAssertGreaterThanOrEqual(key.bounds.size.height,44); }
    }
    [viewer stopViewer];
}
- (void)testLowerTrackpadUsesRelativeMotionAndBalancedClickWhileDesktopRemainsInPointerMode {
    AdaptiveViewer *viewer = [AdaptiveViewer new]; viewer.division = CGRectMake(0,465,669,20); viewer.pointerSpeed = 1;
    [viewer loadViewIfNeeded]; viewer.view.frame = CGRectMake(0,0,669,951); [viewer.view layoutIfNeeded];
    AdaptiveSession *session = [AdaptiveSession new]; session.events = [NSMutableArray new]; viewer.session = session;
    [viewer frame:[self frame]];[(UIView *)[viewer valueForKey:@"login"] setHidden:YES];[viewer updateConnectionChrome];
    [viewer receivedCursor:nil hotspot:CGPointZero position:CGPointMake(800,500) known:YES];
    UIView *pad = [viewer valueForKey:@"tabletopPad"]; AdaptivePan *pan = [AdaptivePan new]; [pad addGestureRecognizer:pan];
    [viewer dragAt:pan]; XCTAssertEqualObjects(session.events.lastObject,(@[@820,@510,@0]));
    UITapGestureRecognizer *tap = [UITapGestureRecognizer new]; [pad addGestureRecognizer:tap]; [viewer clickAt:tap];
    XCTAssertEqualObjects(session.events[session.events.count - 2],(@[@820,@510,@1]));
    XCTAssertEqualObjects(session.events.lastObject,(@[@820,@510,@0]));
    XCTAssertFalse([[viewer valueForKey:@"trackpadMode"] boolValue]);
    [viewer stopViewer];
}
- (void)testTallKeyboardNeverCoversTabletopDesktopOrLeavesANegativeTrackpadFrame {
    AdaptiveViewer *viewer = [AdaptiveViewer new]; viewer.division = CGRectMake(0,465,669,20);
    [viewer loadViewIfNeeded]; viewer.view.frame = CGRectMake(0,0,669,951); [viewer.view layoutIfNeeded]; [viewer frame:[self frame]];
    [[viewer valueForKey:@"login"] setHidden:YES];
    [viewer setValue:@600 forKey:@"keyboardOverlap"];
    ((NSLayoutConstraint *)[viewer valueForKey:@"toolbarBottom"]).constant = -604;
    [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
    UIScrollView *canvas = [viewer valueForKey:@"canvas"]; UIView *toolbar = [viewer valueForKey:@"toolbar"], *pad = [viewer valueForKey:@"tabletopPad"];
    XCTAssertLessThanOrEqual(CGRectGetMaxY(canvas.frame),CGRectGetMinY(toolbar.frame)-8);
    XCTAssertTrue(pad.hidden); XCTAssertGreaterThanOrEqual(pad.bounds.size.height,0);
    [viewer setValue:@0 forKey:@"keyboardOverlap"]; ((NSLayoutConstraint *)[viewer valueForKey:@"toolbarBottom"]).constant = -4;
    [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded]; XCTAssertFalse(pad.hidden);
    [viewer stopViewer];
}
- (void)testTabletopMenuStaysBelowFoldAndMovesAboveKeyboardWhenLowerPaneIsCovered {
    AdaptiveControls *controls = [[AdaptiveControls alloc] initWithFrame:CGRectMake(0,0,669,951)]; controls.bottomInset = 4;
    [controls open]; [controls layoutIfNeeded]; UIView *panel = [controls valueForKey:@"panel"];
    XCTAssertGreaterThanOrEqual(panel.frame.origin.y,485); XCTAssertGreaterThanOrEqual(controls.button.frame.origin.y,485);
    controls.bottomInset = 604; [controls setNeedsLayout]; [controls layoutIfNeeded];
    XCTAssertLessThanOrEqual(CGRectGetMaxY(controls.button.frame),351);
    XCTAssertLessThanOrEqual(CGRectGetMaxY(panel.frame),351); XCTAssertGreaterThan(panel.frame.size.height,0);
    [controls close];
}
- (void)testCompactLoginKeepsPrimaryActionVisibleAndCancellingAvailableDuringProgress {
    AdaptiveViewer *viewer = [AdaptiveViewer new]; viewer.division = CGRectNull; [viewer loadViewIfNeeded];
    viewer.view.frame = CGRectMake(0,0,678,432); [viewer.view layoutIfNeeded];
    UIScrollView *login = [viewer valueForKey:@"loginScroll"]; UIButton *connect = [viewer valueForKey:@"connect"];
    CGRect action = [connect convertRect:connect.bounds toView:login];
    XCTAssertTrue(CGRectContainsRect(login.bounds,action));
    XCTAssertTrue(((UIView *)[viewer valueForKey:@"progressRow"]).hidden);
    [viewer setValue:@YES forKey:@"starting"]; [viewer performSelector:@selector(updateConnectionChrome)]; [viewer.view layoutIfNeeded];
    XCTAssertFalse(((UIView *)[viewer valueForKey:@"progressRow"]).hidden);
    XCTAssertFalse(((UIView *)[viewer valueForKey:@"loginFields"]).userInteractionEnabled);
    XCTAssertTrue(((UIView *)[viewer valueForKey:@"loginFields"]).hidden);
    XCTAssertTrue(connect.hidden);
    XCTAssertTrue(((UIView *)[viewer valueForKey:@"loginDetails"]).hidden);
    UIButton *cancel = [viewer valueForKey:@"loginCancel"];
    XCTAssertFalse(cancel.hidden); XCTAssertTrue(cancel.userInteractionEnabled);
    XCTAssertTrue(((UIView *)[viewer valueForKey:@"loginClose"]).hidden);
    [viewer showInvalidLogin]; [viewer.view layoutIfNeeded];
    XCTAssertTrue(((UIView *)[viewer valueForKey:@"progressRow"]).hidden);
    XCTAssertNotNil([viewer valueForKey:@"recoveryController"]);
    XCTAssertFalse(connect.hidden); XCTAssertFalse(cancel.hidden);
    XCTAssertTrue(((UIView *)[viewer valueForKey:@"loginClose"]).hidden);
    [viewer stopViewer];
}
- (void)testPortraitLoginAndCompactProgressStayAtTheBottomWithoutReplacingDraftOrSession {
    for (NSNumber *inputOnly in @[@NO, @YES]) {
        AdaptiveViewer *viewer = [AdaptiveViewer new]; viewer.division = CGRectNull; [viewer loadViewIfNeeded];
        viewer.inputOnly = inputOnly.boolValue;
        viewer.view.frame = CGRectMake(0,0,440,956); [viewer.view layoutIfNeeded];
        UIView *card = [viewer valueForKey:@"login"]; UIScrollView *scroll = [viewer valueForKey:@"loginScroll"];
        UITextField *password = [viewer valueForKey:@"password"]; password.text = @"synthetic-draft-only";
        CompanionVNCSession *owner = viewer.session;
        XCTAssertNotNil(card);
        XCTAssertTrue(((UIView *)[viewer valueForKey:@"loginDetails"]).hidden);
        XCTAssertFalse(((UIView *)[viewer valueForKey:@"loginCancel"]).hidden);
        XCTAssertEqualObjects(((UILabel *)[viewer valueForKey:@"loginSubtitle"]).text, inputOnly.boolValue ? @"Trackpad & Keyboard" : @"Screen Sharing");
        XCTAssertTrue(((UIView *)[viewer valueForKey:@"trackpadTip"]).hidden);
        XCTAssertEqualWithAccuracy(CGRectGetMaxY(card.frame), CGRectGetMaxY(scroll.bounds) - 12, 2);
        CGFloat signInHeight = card.bounds.size.height;
        [viewer setValue:@YES forKey:@"starting"]; [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];
        XCTAssertLessThan(card.bounds.size.height, signInHeight);
        XCTAssertTrue(((UIView *)[viewer valueForKey:@"loginPurpose"]).hidden);
        XCTAssertEqualWithAccuracy(CGRectGetMaxY(card.frame), CGRectGetMaxY(scroll.bounds) - 12, 2);
        XCTAssertTrue(((UIView *)[viewer valueForKey:@"loginFields"]).hidden);
        XCTAssertFalse(((UIView *)[viewer valueForKey:@"loginCancel"]).hidden);
        [viewer showInvalidLogin]; [viewer.view layoutIfNeeded];
        XCTAssertFalse(((UIView *)[viewer valueForKey:@"loginFields"]).hidden);
        XCTAssertEqual([viewer valueForKey:@"password"], password);
        XCTAssertEqualObjects(password.text, @"synthetic-draft-only");
        XCTAssertEqual(viewer.session, owner);
        [viewer stopViewer];
    }
}
- (void)testFoldedLoginUsesOneRegionAndMovesAboveATallKeyboard {
    for (NSNumber *inputOnly in @[@NO, @YES]) {
        AdaptiveViewer *viewer = [AdaptiveViewer new]; viewer.division = CGRectMake(0,465,669,20);
        viewer.inputOnly = inputOnly.boolValue;
        [viewer loadViewIfNeeded]; viewer.view.frame = CGRectMake(0,0,669,951); [viewer.view layoutIfNeeded];
        UIScrollView *login = [viewer valueForKey:@"loginScroll"]; UIView *intro = [viewer valueForKey:@"loginIntro"];
        XCTAssertGreaterThanOrEqual(login.frame.origin.y,485); XCTAssertLessThanOrEqual(CGRectGetMaxY(intro.frame),465);
        CompanionVNCSession *owner = viewer.session;
        [viewer setValue:@600 forKey:@"keyboardOverlap"]; [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
        XCTAssertLessThanOrEqual(CGRectGetMaxY(login.frame),351); XCTAssertGreaterThan(login.frame.size.height,0);
        XCTAssertEqual(viewer.session,owner); XCTAssertEqual(intro.superview,[viewer valueForKey:@"login"]);
        XCTAssertEqual([[viewer valueForKey:@"tabletop"] boolValue], !inputOnly.boolValue, @"Only the connected desktop uses split video/input regions");
        [viewer stopViewer];
    }
}
- (void)testMenuHeaderAndCategoriesRemainVisibleWhenQuickActionsScroll {
    CompanionVNCControls *controls = [[CompanionVNCControls alloc] initWithFrame:CGRectMake(0,0,678,432)];
    NSMutableArray *actions = [NSMutableArray new]; for (NSUInteger i=0;i<15;i++) [actions addObject:@{@"kind":@"text",@"title":@"Saved Text",@"enabled":@YES}];
    controls.quickActions = actions; [controls open];
    UIView *panel = [controls valueForKey:@"panel"], *name = [controls valueForKey:@"nameLabel"]; UIScrollView *scroll = [controls valueForKey:@"scroll"];
    XCTAssertTrue(CGRectContainsRect(panel.bounds,name.frame)); XCTAssertNotEqual(name.superview,scroll);
    NSArray<UIButton *> *choices = [controls valueForKey:@"choices"];
    for (NSUInteger i=15;i<18;i++) { XCTAssertTrue(CGRectContainsRect(panel.bounds,choices[i].frame)); XCTAssertNotEqual(choices[i].superview,scroll); }
    scroll.contentOffset = CGPointZero; XCTAssertTrue(CGRectContainsRect(panel.bounds,name.frame));
    [controls close];
}
- (void)testShortKeyboardMenuScrollsWholeActionsBelowItsHeader {
    CompanionVNCControls *controls = [[CompanionVNCControls alloc] initWithFrame:CGRectMake(0,0,678,466)];
    controls.bottomInset = 240; controls.quickActions = @[@{@"kind":@"fit",@"title":@"Fit Display",@"enabled":@YES}];
    [controls open];
    UIView *panel = [controls valueForKey:@"panel"], *name = [controls valueForKey:@"nameLabel"];
    UIScrollView *scroll = [controls valueForKey:@"scroll"];
    XCTAssertTrue(CGRectContainsRect(panel.bounds,name.frame)); XCTAssertGreaterThanOrEqual(scroll.bounds.size.height,64);
    for (UIButton *choice in [controls valueForKey:@"choices"]) {
        XCTAssertEqual(choice.superview,scroll); XCTAssertGreaterThanOrEqual(choice.bounds.size.height,44);
    }
    XCTAssertGreaterThan(scroll.contentSize.height,scroll.bounds.size.height);
    [controls close];
}
- (void)testTapMenuSurvivesCanvasAndFoldLayoutChanges {
    AdaptiveViewer *viewer = [AdaptiveViewer new]; viewer.division = CGRectNull; [viewer loadViewIfNeeded];
    viewer.view.frame = CGRectMake(0,0,669,951); [viewer.view layoutIfNeeded]; [viewer frame:[self frame]];
    CompanionVNCControls *controls = [viewer valueForKey:@"controls"]; [controls open];
    UIView *panel = [controls valueForKey:@"panel"];
    viewer.division = CGRectMake(0,465,669,20); [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
    XCTAssertEqual([controls valueForKey:@"panel"],panel);
    viewer.view.frame = CGRectMake(0,0,951,669); [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
    XCTAssertEqual([controls valueForKey:@"panel"],panel);
    __block NSUInteger actions = 0; controls.actionHandler = ^(NSDictionary *action) { actions++; };
    [controls setValue:[AdaptiveHold new] forKey:@"slide"];
    [controls cancelSlideForLayoutChange];
    XCTAssertNil([controls valueForKey:@"panel"]); XCTAssertEqual(actions,0);
    [viewer stopViewer];
}
- (void)testTrackpadTipStaysInBookInputPaneAndRecentersAfterUnfolding {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *key = @"direct-trackpad-gesture-tip-seen";
    id previous = [defaults objectForKey:key]; [defaults removeObjectForKey:key];
    @try {
        AdaptiveViewer *viewer = [AdaptiveViewer new]; viewer.preventsAutomaticConnection = YES;
        viewer.division = CGRectMake(465,0,20,669); viewer.inputOnly = YES;
        [viewer loadViewIfNeeded]; viewer.view.frame = CGRectMake(0,0,951,669);
        AdaptiveSession *session = [AdaptiveSession new]; viewer.session = session;
        ((UIView *)[viewer valueForKey:@"loginScroll"]).hidden = YES;
        [viewer setValue:@YES forKey:@"foreground"]; [viewer updateTrackpadTip];
        [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
        UIStackView *tip = [viewer valueForKey:@"trackpadTip"];
        UIView *dismiss = tip.arrangedSubviews.lastObject;
        CGRect button = [dismiss convertRect:dismiss.bounds toView:viewer.view];
        CGRect toolbar = ((UIView *)[viewer valueForKey:@"toolbar"]).frame;
        XCTAssertFalse(tip.hidden); XCTAssertGreaterThan(button.size.height, 43);
        XCTAssertGreaterThanOrEqual(CGRectGetMinX(toolbar), 485);
        XCTAssertGreaterThanOrEqual(CGRectGetMinX(tip.frame), CGRectGetMaxX(viewer.division));
        XCTAssertFalse(CGRectIntersectsRect(button, viewer.division));
        viewer.division = CGRectNull;
        [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
        XCTAssertEqualWithAccuracy(CGRectGetMidX(tip.frame), CGRectGetMidX(viewer.view.bounds), 1);
        [viewer stopViewer];
    } @finally {
        if (previous) [defaults setObject:previous forKey:key]; else [defaults removeObjectForKey:key];
    }
}

- (void)testBookRegionsUseReservedFrameOnceAndRequireUsablePages {
    CGRect safe = CGRectMake(20,40,911,600), content = CGRectNull, input = CGRectNull;
    XCTAssertTrue(CompanionVNCBookRegions(safe,CGRectMake(465,0,20,669),&content,&input));
    XCTAssertTrue(CGRectEqualToRect(content,CGRectMake(20,40,445,600)));
    XCTAssertTrue(CGRectEqualToRect(input,CGRectMake(485,40,446,600)));
    XCTAssertFalse(CompanionVNCBookRegions(safe,CGRectNull,&content,&input));
    XCTAssertFalse(CompanionVNCBookRegions(safe,CGRectMake(0,320,951,20),&content,&input));
    XCTAssertFalse(CompanionVNCBookRegions(safe,CGRectMake(200,0,20,669),&content,&input));
    XCTAssertFalse(CompanionVNCBookRegions(safe,CGRectMake(465,0,20,100),&content,&input));
}
- (void)testBookKeepsVideoAndInputOnTheirPagesAndRestoresZoomWithoutReplacingSession {
    AdaptiveViewer *viewer = [AdaptiveViewer new]; viewer.division = CGRectNull; viewer.preventsAutomaticConnection = YES;
    [viewer loadViewIfNeeded]; viewer.view.frame = CGRectMake(0,0,951,669); [viewer.view layoutIfNeeded];
    AdaptiveSession *session = [AdaptiveSession new]; session.events = [NSMutableArray new]; viewer.session = session;
    [viewer frame:[self frame]]; [[viewer valueForKey:@"login"] setHidden:YES]; [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];
    [viewer applyViewportRatio:3 center:CGPointMake(.55,.5)]; CGPoint focus = [viewer viewportCenter];
    UIScrollView *canvas = [viewer valueForKey:@"canvas"]; UIView *toolbar = [viewer valueForKey:@"toolbar"], *pad = [viewer valueForKey:@"tabletopPad"];
    XCTAssertTrue(session.ordinaryControlInputAvailable);
    NSUInteger beforeHold = session.events.count;
    AdaptiveHold *hold = [AdaptiveHold new]; [viewer holdAt:hold];
    XCTAssertEqual(session.events.count,beforeHold+1); XCTAssertEqualObjects(session.events.lastObject[2],@1);
    for (NSValue *division in @[[NSValue valueWithCGRect:CGRectMake(465,0,20,669)], [NSValue valueWithCGRect:CGRectNull], [NSValue valueWithCGRect:CGRectMake(465,0,20,669)]]) {
        viewer.division = division.CGRectValue; [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
        XCTAssertEqual(viewer.session,session); XCTAssertEqual(session.stops,0); XCTAssertEqualObjects(session.events.lastObject[2],@0);
        XCTAssertEqualWithAccuracy(canvas.zoomScale/canvas.minimumZoomScale,3,.01);
        CGPoint center = [viewer viewportCenter]; XCTAssertEqualWithAccuracy(center.x,focus.x,.01); XCTAssertEqualWithAccuracy(center.y,focus.y,.01);
        if (!CGRectIsNull(viewer.division)) {
            XCTAssertLessThanOrEqual(CGRectGetMaxX(canvas.frame),465);
            XCTAssertGreaterThanOrEqual(CGRectGetMinX(toolbar.frame),485); XCTAssertGreaterThanOrEqual(CGRectGetMinX(pad.frame),485);
            XCTAssertFalse(pad.hidden); XCTAssertGreaterThanOrEqual(pad.bounds.size.height,44);
        } else { XCTAssertTrue(pad.hidden); XCTAssertGreaterThan(canvas.frame.size.width,900); }
    }
    [viewer receivedCursor:nil hotspot:CGPointZero position:CGPointMake(800,500) known:YES];
    NSUInteger beforeClick = session.events.count;
    UITapGestureRecognizer *tap = [UITapGestureRecognizer new]; [pad addGestureRecognizer:tap]; [viewer clickAt:tap];
    XCTAssertEqual(session.events.count,beforeClick+2, @"A click must admit a balanced down/up pair");
    if (session.events.count >= beforeClick+2) {
        XCTAssertEqualObjects(session.events[beforeClick][2],@1); XCTAssertEqualObjects(session.events[beforeClick+1][2],@0);
    }
    XCTAssertEqualObjects(session.events.lastObject[2],@0);
    [viewer setValue:@280 forKey:@"keyboardOverlap"]; ((NSLayoutConstraint *)[viewer valueForKey:@"toolbarBottom"]).constant = -284;
    [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
    XCTAssertLessThanOrEqual(CGRectGetMaxY(canvas.frame),389); XCTAssertLessThanOrEqual(CGRectGetMaxY(pad.frame),389);
    XCTAssertEqual(viewer.session,session); XCTAssertEqual(session.stops,0); [viewer stopViewer];
}
- (void)testBookLoginKeepsSameDraftFieldsOnInputPage {
    AdaptiveViewer *viewer = [AdaptiveViewer new]; viewer.division = CGRectNull; viewer.preventsAutomaticConnection = YES;
    [viewer loadViewIfNeeded]; viewer.view.frame = CGRectMake(0,0,951,669); [viewer.view layoutIfNeeded];
    UITextField *account = [viewer valueForKey:@"username"], *password = [viewer valueForKey:@"password"];
    NSString *oldAccount = account.text, *oldPassword = password.text; CompanionVNCSession *owner = viewer.session;
    viewer.division = CGRectMake(465,0,20,669); [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
    UIScrollView *login = [viewer valueForKey:@"loginScroll"];
    XCTAssertGreaterThanOrEqual(login.frame.origin.x,485); XCTAssertLessThanOrEqual(CGRectGetMaxX(login.frame),951);
    XCTAssertEqual([viewer valueForKey:@"username"],account); XCTAssertEqual([viewer valueForKey:@"password"],password);
    XCTAssertEqualObjects(account.text,oldAccount); XCTAssertEqualObjects(password.text,oldPassword); XCTAssertEqual(viewer.session,owner);
    [viewer setValue:@460 forKey:@"keyboardOverlap"]; [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
    XCTAssertGreaterThanOrEqual(login.frame.origin.x,485, @"A tall keyboard must not move the Book form onto the content page");
    XCTAssertEqual([viewer valueForKey:@"username"],account); XCTAssertEqual(viewer.session,owner);
    [viewer stopViewer];
}
- (void)testBookMenuStaysOnInputPageWithKeyboardAndLargeText {
    BookAdaptiveControls *controls = [[BookAdaptiveControls alloc] initWithFrame:CGRectMake(0,0,951,669)];
    controls.quickActions = @[@{@"kind":@"fit",@"title":@"Fit Display",@"enabled":@YES}];
    controls.traitOverrides.preferredContentSizeCategory = UIContentSizeCategoryAccessibilityExtraLarge;
    [controls open];
    for (NSNumber *bottom in @[@0,@280,@0]) {
        controls.bottomInset = bottom.doubleValue; [controls setNeedsLayout]; [controls layoutIfNeeded];
        UIView *panel = [controls valueForKey:@"panel"];
        XCTAssertGreaterThanOrEqual(controls.button.frame.origin.x,485); XCTAssertGreaterThanOrEqual(panel.frame.origin.x,485);
        XCTAssertLessThanOrEqual(CGRectGetMaxX(panel.frame),951); XCTAssertLessThanOrEqual(CGRectGetMaxY(panel.frame),669-bottom.doubleValue);
        XCTAssertGreaterThan(panel.bounds.size.height,0);
    }
    [controls close];
}

- (void)verifyKeyboardFoldSequenceWithUserZoom:(CGFloat)userZoom interleavesKeyboard:(KeyboardLayoutBoundary)keyboardBoundary {
    UIWindowScene *scene = (id)UIApplication.sharedApplication.connectedScenes.anyObject;
    UIWindow *previous = nil;
    for (UIWindow *candidate in scene.windows) if (candidate.isKeyWindow) previous = candidate;
    UIViewController *host = [UIViewController new];
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
    window.rootViewController = host;
    AdaptiveViewer *viewer = [AdaptiveViewer new];
    viewer.preventsAutomaticConnection = YES;
    viewer.division = CGRectNull;
    [host addChildViewController:viewer];
    [host.view addSubview:viewer.view];
    viewer.view.frame = CGRectMake(0, 0, 678, 466);
    [viewer didMoveToParentViewController:host];
    [window makeKeyAndVisible];
    [window layoutIfNeeded];
    AdaptiveSession *session = [AdaptiveSession new];
    session.events = [NSMutableArray new];
    viewer.session = session;
    [viewer frame:[self frame]];
    [(UIView *)[viewer valueForKey:@"login"] setHidden:YES];
    [viewer updateConnectionChrome];
    [viewer.view layoutIfNeeded];
    [viewer fitDesktop];
    [viewer applyViewportRatio:userZoom center:CGPointMake(.55, .5)];
    CGPoint userCenter = [viewer viewportCenter];
    UIScrollView *canvas = [viewer valueForKey:@"canvas"];
    UIImageView *image = [viewer valueForKey:@"image"];
    Class originalCanvasClass = object_getClass(canvas);
    if (keyboardBoundary == KeyboardLayoutBoundaryMinimumScale) object_setClass(canvas, KeyboardInterleavingCanvas.class);

    void (^keyboard)(CGFloat, NSTimeInterval) = ^(CGFloat height, NSTimeInterval duration) {
        CGRect local = CGRectMake(0, viewer.view.bounds.size.height - height,
                                  viewer.view.bounds.size.width, height);
        CGRect screen = [viewer.view convertRect:local toView:nil];
        [viewer keyboardFrame:[NSNotification notificationWithName:UIKeyboardWillChangeFrameNotification object:nil userInfo:@{
            UIKeyboardFrameEndUserInfoKey:[NSValue valueWithCGRect:screen],
            UIKeyboardAnimationDurationUserInfoKey:@(duration),
            UIKeyboardAnimationCurveUserInfoKey:@(UIViewAnimationCurveEaseInOut)}]];
    };
    void (^check)(NSString *) = ^(NSString *phase) {
        [viewer.view layoutIfNeeded];
        CGFloat ratio = canvas.zoomScale / canvas.minimumZoomScale;
        NSLog(@"DuoViewport %@ requested=%.4f zoom=%.6f min=%.6f ratio=%.4f saved=%@ pending=%@ canvas=%@ image=%@", phase, userZoom,
              canvas.zoomScale, canvas.minimumZoomScale, ratio,
              [viewer valueForKey:@"layoutZoomRatio"], [viewer valueForKey:@"keyboardLayoutRatio"],
              NSStringFromCGRect(canvas.bounds), NSStringFromCGRect(image.frame));
        XCTAssertEqualWithAccuracy(ratio, userZoom, .01, @"%@ preserves deliberate relative zoom", phase);
        XCTAssertEqual(viewer.session, session);
        XCTAssertEqual(session.stops, 0);
        if (userZoom <= 1.01) {
            CGRect visible = UIEdgeInsetsInsetRect(canvas.bounds, canvas.contentInset);
            CGRect displayed = [image convertRect:image.bounds toView:canvas];
            XCTAssertTrue(CGRectContainsRect(CGRectInset(visible, -1, -1), displayed),
                          @"%@ keeps the entire fitted desktop visible: %@ in %@", phase,
                          NSStringFromCGRect(displayed), NSStringFromCGRect(visible));
        } else {
            CGPoint center = [viewer viewportCenter];
            XCTAssertEqualWithAccuracy(center.x, userCenter.x, .01, @"%@ retains horizontal pan", phase);
            XCTAssertEqualWithAccuracy(center.y, userCenter.y, .01, @"%@ retains vertical focus", phase);
        }
    };

    @try {
        check(@"closed initial");
        keyboard(214, .2);
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.25]];
        check(@"closed keyboard");
        for (NSUInteger cycle = 0; cycle < 2; cycle++) {
            NSArray<NSDictionary *> *steps = @[
                @{@"name":@"open portrait", @"size":[NSValue valueWithCGSize:CGSizeMake(669,951)], @"division":[NSValue valueWithCGRect:CGRectNull], @"keyboard":@350},
                @{@"name":@"open landscape", @"size":[NSValue valueWithCGSize:CGSizeMake(951,669)], @"division":[NSValue valueWithCGRect:CGRectNull], @"keyboard":@267},
                @{@"name":@"book", @"size":[NSValue valueWithCGSize:CGSizeMake(951,669)], @"division":[NSValue valueWithCGRect:CGRectMake(465,0,20,669)], @"keyboard":@267},
                @{@"name":@"tabletop", @"size":[NSValue valueWithCGSize:CGSizeMake(669,951)], @"division":[NSValue valueWithCGRect:CGRectMake(0,465,669,20)], @"keyboard":@350},
                @{@"name":@"closed", @"size":[NSValue valueWithCGSize:CGSizeMake(678,466)], @"division":[NSValue valueWithCGRect:CGRectNull], @"keyboard":@214}
            ];
            for (NSDictionary *step in steps) {
                // Exercise both notification orders with animation in flight,
                // rather than only synchronous final-size assignments.
                if (cycle == 0) keyboard([step[@"keyboard"] doubleValue], .2);
                if (keyboardBoundary) {
                    void (^notification)(void) = ^{
                        NSLog(@"DuoViewport interleaved keyboard: zoom=%.6f min=%.6f stable=%@", canvas.zoomScale,
                              canvas.minimumZoomScale, [viewer valueForKey:@"layoutZoomRatio"]);
                        keyboard([step[@"keyboard"] doubleValue] + 20, .2);
                    };
                    if (keyboardBoundary == KeyboardLayoutBoundaryMinimumScale) objc_setAssociatedObject(canvas, &keyboardDuringScaleUpdateKey, notification, OBJC_ASSOCIATION_COPY_NONATOMIC);
                    // releasePointer is the first callback after the viewer
                    // commits the new canvas geometry but before restoring zoom.
                    // Inject a one-shot keyboard notification at that boundary.
                    else viewer.viewportLayoutCallback = notification;
                }
                [UIView animateWithDuration:.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
                    viewer.division = [step[@"division"] CGRectValue];
                    viewer.view.frame = (CGRect){CGPointZero, [step[@"size"] CGSizeValue]};
                    [viewer.view setNeedsLayout];
                    [viewer.view layoutIfNeeded];
                } completion:nil];
                keyboard([step[@"keyboard"] doubleValue], .2);
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.25]];
                check([NSString stringWithFormat:@"cycle%lu %@", (unsigned long)cycle, step[@"name"]]);
            }
        }
        keyboard(0, .2);
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.25]];
        check(@"closed keyboard dismissed");
    } @finally {
        objc_setAssociatedObject(canvas, &keyboardDuringScaleUpdateKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        object_setClass(canvas, originalCanvasClass);
        viewer.viewportLayoutCallback = nil;
        [viewer stopViewer];
        window.hidden = YES;
        window.rootViewController = nil;
        [previous makeKeyAndVisible];
    }
}
- (void)verifyKeyboardFoldSequenceWithUserZoom:(CGFloat)userZoom {
    [self verifyKeyboardFoldSequenceWithUserZoom:userZoom interleavesKeyboard:KeyboardLayoutBoundaryNone];
}
// Native first-responder restoration can scroll the hidden UITextView while
// UIKit has temporarily reset the separate canvas transform during unfolding.
// Its delegate callback must not record that canvas state as a user viewport.
- (void)verifyTextInputRestorationKeepsViewportWithUserZoom:(CGFloat)userZoom {
    AdaptiveViewer *viewer = [AdaptiveViewer new];
    viewer.preventsAutomaticConnection = YES; viewer.division = CGRectNull;
    [viewer loadViewIfNeeded]; viewer.view.frame = CGRectMake(0,0,678,466);
    [viewer.view layoutIfNeeded];
    AdaptiveSession *session = [AdaptiveSession new]; session.events = [NSMutableArray new]; viewer.session = session;
    [viewer frame:[self frame]]; [[viewer valueForKey:@"login"] setHidden:YES];
    [viewer updateConnectionChrome]; [viewer.view layoutIfNeeded];
    [viewer fitDesktop]; [viewer applyViewportRatio:userZoom center:CGPointMake(.55,.5)];
    UIScrollView *canvas = [viewer valueForKey:@"canvas"];
    UITextView *input = [viewer valueForKey:@"input"];
    UIImageView *image = [viewer valueForKey:@"image"];
    CGPoint intended = [viewer viewportCenter];
    XCTAssertEqual((id)input.delegate, viewer); XCTAssertNotEqual((id)input, canvas);
    XCTAssertEqual([viewer viewForZoomingInScrollView:canvas],image);
    XCTAssertNil([viewer viewForZoomingInScrollView:input], @"Text restoration cannot use the desktop as its zoom target");
    XCTAssertFalse(canvas.tracking || canvas.dragging || canvas.decelerating || canvas.zooming);
    // Isolate the observed native ordering: no canvas gesture/callback has yet
    // occurred; only the restored text input notifies its shared delegate.
    // The native trace shows identity image transform with the canvas content
    // size still at its fitted dimensions. UITextView restoration obtained the
    // wrong zoom view before sending its own scroll callback.
    CGSize retainedContent = canvas.contentSize;
    image.transform = CGAffineTransformIdentity;
    XCTAssertEqualWithAccuracy(canvas.zoomScale,1,.0001, @"Reproduce the native transient scale before testing restoration");
    XCTAssertTrue(CGSizeEqualToSize(canvas.contentSize,retainedContent));
    CGRect transientImage = image.frame;
    [viewer scrollViewDidScroll:input];
    [viewer scrollViewDidZoom:input];
    XCTAssertEqualWithAccuracy([[viewer valueForKey:@"layoutZoomRatio"] doubleValue],userZoom,.01,
                              @"Text-input scrolling cannot overwrite desktop intent");
    XCTAssertTrue(CGRectEqualToRect(image.frame,transientImage), @"A foreign zoom callback cannot reposition the desktop");
    // The following layout pass must use the existing intent, not the
    // temporarily unscaled image, for both Fit and deliberate zoom/pan.
    viewer.view.frame = CGRectMake(0,0,669,951);
    [viewer.view setNeedsLayout]; [viewer.view layoutIfNeeded];
    XCTAssertEqualWithAccuracy(canvas.zoomScale/canvas.minimumZoomScale,userZoom,.01);
    if (userZoom <= 1.01) {
        CGRect visible = UIEdgeInsetsInsetRect(canvas.bounds,canvas.contentInset);
        XCTAssertTrue(CGRectContainsRect(CGRectInset(visible,-1,-1),[image convertRect:image.bounds toView:canvas]));
    } else {
        CGPoint restored = [viewer viewportCenter];
        XCTAssertEqualWithAccuracy(restored.x,intended.x,.01); XCTAssertEqualWithAccuracy(restored.y,intended.y,.01);
    }
    XCTAssertEqual(viewer.session,session); XCTAssertEqual(session.stops,0);
    [viewer stopViewer];
}
- (void)testTextInputRestorationCannotTurnFitIntoZoom {
    [self verifyTextInputRestorationKeepsViewportWithUserZoom:1];
}
- (void)testTextInputRestorationCannotOverwriteDeliberateCanvasZoomAndPan {
    [self verifyTextInputRestorationKeepsViewportWithUserZoom:4];
}

- (void)testKeyboardNotificationDuringScaleUpdateDoesNotTurnFitIntoZoom {
    [self verifyKeyboardFoldSequenceWithUserZoom:1 interleavesKeyboard:KeyboardLayoutBoundaryMinimumScale];
}
- (void)testKeyboardNotificationAfterGeometryUpdateDoesNotTurnFitIntoZoom {
    [self verifyKeyboardFoldSequenceWithUserZoom:1 interleavesKeyboard:KeyboardLayoutBoundaryGeometryCommitted];
}
- (void)testFittedDesktopStaysFitAcrossKeyboardAndFoldResizeSequence {
    [self verifyKeyboardFoldSequenceWithUserZoom:1];
}
- (void)testUserZoomAndPanStayStableAcrossKeyboardAndFoldResizeSequence {
    [self verifyKeyboardFoldSequenceWithUserZoom:4];
}

@end
