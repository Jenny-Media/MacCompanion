#import "CompanionVNCDisplayPicker.h"

@implementation CompanionVNCDisplayPicker
+ (NSDictionary *)targetForDisplay:(NSDictionary *)display {
    if (!display) return @{@"all": @YES};
    if (!display[@"pointX"] || !display[@"pointY"]) return nil;
    if (![display[@"pointX"] integerValue] && ![display[@"pointY"] integerValue]) return @{@"main": @YES};
    return [display dictionaryWithValuesForKeys:@[@"pointX", @"pointY", @"pixelWidth", @"pixelHeight"]];
}
+ (NSDictionary *)displayForTarget:(NSDictionary *)target inDisplays:(NSArray<NSDictionary *> *)displays {
    NSDictionary *match = nil;
    for (NSDictionary *display in displays) {
        if (![[self targetForDisplay:display] isEqual:target]) continue;
        if (match) return nil;
        match = display;
    }
    return match;
}
+ (UIImage *)arrangementForID:(NSNumber *)selectedID displays:(NSArray<NSDictionary *> *)displays layoutAspect:(CGFloat)aspect {
    if (aspect <= 0 || ![displays.firstObject[@"width"] doubleValue]) return [UIImage systemImageNamed:@"display.2"];
    CGSize size = CGSizeMake(32, 22);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGRect unionRect = CGRectNull;
        for (NSDictionary *d in displays) {
            CGRect r = CGRectMake([d[@"x"] doubleValue] * aspect, [d[@"y"] doubleValue], [d[@"width"] doubleValue] * aspect, [d[@"height"] doubleValue]);
            unionRect = CGRectUnion(unionRect, r);
        }
        if (CGRectIsEmpty(unionRect) || CGRectIsNull(unionRect)) return;
        CGFloat scale = MIN((size.width - 2) / unionRect.size.width, (size.height - 2) / unionRect.size.height);
        CGPoint origin = CGPointMake((size.width - unionRect.size.width * scale) / 2, (size.height - unionRect.size.height * scale) / 2);
        for (NSDictionary *d in displays) {
            CGRect r = CGRectMake(origin.x + ([d[@"x"] doubleValue] * aspect - unionRect.origin.x) * scale,
                origin.y + ([d[@"y"] doubleValue] - unionRect.origin.y) * scale,
                [d[@"width"] doubleValue] * aspect * scale, [d[@"height"] doubleValue] * scale);
            BOOL highlighted = !selectedID || [d[@"id"] isEqual:selectedID];
            [(highlighted ? UIColor.systemBlueColor : UIColor.systemGray3Color) setFill];
            [(highlighted ? UIColor.systemBlueColor : UIColor.systemGrayColor) setStroke];
            UIBezierPath *screen = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(r, .5, .5) cornerRadius:1];
            screen.lineWidth = 1; [screen fill]; [screen stroke];
        }
    }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}
+ (NSArray<NSDictionary *> *)choicesForDisplays:(NSArray<NSDictionary *> *)displays
                                  layoutAspect:(CGFloat)aspect selectedID:(NSNumber *)selectedID
                                     streaming:(BOOL)streaming
                                  monitorOwner:(NSString *)owner primaryVideo:(BOOL)video {
    NSMutableArray *choices = [NSMutableArray new];
    NSDictionary *main = [self displayForTarget:@{@"main": @YES} inDisplays:displays];
    if (video) selectedID = main[@"id"];
    if (main) {
        NSMutableArray *ordered = [displays mutableCopy];
        [ordered removeObjectIdenticalTo:main];
        [ordered insertObject:main atIndex:0];
        displays = ordered;
    }
    for (NSUInteger index = 0; index <= displays.count; index++) {
        NSDictionary *display = index < displays.count ? displays[index] : nil;
        NSNumber *identifier = display[@"id"];
        NSString *title = display ? display[@"title"] ?: [NSString stringWithFormat:@"Display %lu", (unsigned long)index + 1] : @"All Displays";
        if (main && display) {
            title = display == main ? @"Main Display" : displays.count == 2 ? @"Secondary Display"
                : [NSString stringWithFormat:@"Display %lu", (unsigned long)index + 1];
        }
        NSMutableDictionary *choice = [@{
            @"kind": @"selectMonitor", @"title": title, @"displayID": identifier ?: @0, @"streaming": @(streaming),
            @"image": [self arrangementForID:identifier displays:displays layoutAspect:aspect],
            @"selected": @(display ? [identifier isEqual:selectedID] : !selectedID)
        } mutableCopy];
        if ([display[@"pixelWidth"] integerValue] > 0 && [display[@"pixelHeight"] integerValue] > 0)
            choice[@"subtitle"] = [NSString stringWithFormat:@"%@ × %@ px", display[@"pixelWidth"], display[@"pixelHeight"]];
        if (owner) {
            NSDictionary *target = [self targetForDisplay:display];
            if (!target || (display && ![self displayForTarget:target inDisplays:displays])) continue;
            choice[@"monitorTarget"] = target;
            choice[@"monitorOwner"] = owner;
            NSString *engine = @"Standard";
            if (main && display == main) {
                if (video) engine = @"High Performance";
                else if (![choice[@"selected"] boolValue]) engine = @"Try High Performance";
            }
            choice[@"subtitle"] = choice[@"subtitle"] ? [NSString stringWithFormat:@"%@ · %@", engine, choice[@"subtitle"]] : engine;
        }
        [choices addObject:choice];
    }
    return choices;
}
@end
