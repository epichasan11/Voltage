#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/** Read-only metrics readout. Used by the floating HUD and by the HUD preview card. */
@interface VLTMetricsContentView : UIView
- (void)refresh;
- (void)applyTheme;
@end

/** Floating HUD widget: blur background, rounded corners, accent border. */
@interface VLTHUDView : UIView
@property (nonatomic, strong, readonly) VLTMetricsContentView *contentView;
- (void)refresh;
- (void)applyTheme;
@end

NS_ASSUME_NONNULL_END
