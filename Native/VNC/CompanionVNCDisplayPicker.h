#import <UIKit/UIKit.h>

/// A snapshot of monitor choices for the native Display menu. Previews use
/// only the layout geometry. A nil selection means All Displays.
@interface CompanionVNCDisplayPicker : NSObject
/// A monitor intent survives a reconnect, a server display ID does not.
+ (NSDictionary *)targetForDisplay:(NSDictionary *)display;
+ (NSDictionary *)displayForTarget:(NSDictionary *)target inDisplays:(NSArray<NSDictionary *> *)displays;
+ (NSArray<NSDictionary *> *)choicesForDisplays:(NSArray<NSDictionary *> *)displays
                                  layoutAspect:(CGFloat)aspect selectedID:(NSNumber *)selectedID
                                     streaming:(BOOL)streaming
                                  monitorOwner:(NSString *)owner primaryVideo:(BOOL)video;
@end
