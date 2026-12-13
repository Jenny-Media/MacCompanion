#import <UIKit/UIKit.h>

/// A snapshot of monitor choices for the native Display menu. Previews use
/// only the layout geometry. A nil selection means All Displays.
@interface CompanionVNCDisplayPicker : NSObject
+ (NSArray<NSDictionary *> *)choicesForDisplays:(NSArray<NSDictionary *> *)displays
                                  layoutAspect:(CGFloat)aspect selectedID:(NSNumber *)selectedID
                                     streaming:(BOOL)streaming;
@end
