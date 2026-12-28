#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * Owns the dedicated overlay window that sits above Roblox. The window's root
 * view is fully pass-through except for the floating button, HUD and panel.
 */
@interface VLTOverlayController : NSObject

@property (class, nonatomic, readonly) VLTOverlayController *shared;
@property (nonatomic, assign, readonly, getter=isAttached) BOOL attached;

- (BOOL)attachToWindowScene:(UIWindowScene *)scene;
- (BOOL)attachWithFallbackScreen;

@end

NS_ASSUME_NONNULL_END
