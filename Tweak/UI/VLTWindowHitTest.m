#import <UIKit/UIKit.h>

/*
 * VLTWindow is declared and created in VLTOverlayController.m. This category
 * adds pass-through hit-testing at the window level.
 *
 * A pass-through root view alone is not enough: when the root view declines
 * a touch, UIView's hit-test falls back to the window itself. UIKit then
 * delivers the touch to the overlay window, which does nothing with it, and
 * Roblox never sees it. Every Roblox button below the overlay stops working.
 * Returning nil for the window lets UIKit continue hit-testing the windows
 * below, while touches on the floating button, HUD and panel still resolve
 * to those views.
 */

@interface VLTWindow : UIWindow
@end

@implementation VLTWindow (VLTPassThrough)

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
	UIView *hit = [super hitTest:point withEvent:event];
	if (hit == self || hit == self.rootViewController.view) return nil;
	return hit;
}

@end
