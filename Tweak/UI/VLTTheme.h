#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const VLTThemeDidChangeNotification;

FOUNDATION_EXPORT UIColor *VLTColorFromHex(NSString *_Nullable hex, UIColor *fallback);
FOUNDATION_EXPORT UIColor *VLTColorFromHexAlpha(NSString *_Nullable hex, CGFloat alpha, UIColor *fallback);

@interface VLTTheme : NSObject

@property (class, nonatomic, readonly) UIColor *accentColor;
@property (class, nonatomic, readonly) UIColor *accentTextColor; // readable text on accent backgrounds

+ (void)notifyThemeChanged;

+ (UIColor *)panelTintColor;
+ (UIColor *)cardBackgroundColor;
+ (UIColor *)cardBorderColor;
+ (UIColor *)primaryTextColor;
+ (UIColor *)secondaryTextColor;
+ (UIColor *)tertiaryTextColor;
+ (UIColor *)separatorColor;
+ (UIColor *)successColor;
+ (UIColor *)warningColor;
+ (UIColor *)errorColor;

+ (UIFont *)roundedFontOfSize:(CGFloat)size weight:(UIFontWeight)weight;
+ (UIFont *)monoFontOfSize:(CGFloat)size weight:(UIFontWeight)weight;

+ (UIVisualEffectView *)panelBlurView;
+ (UIVisualEffectView *)hudBlurView;

@end

NS_ASSUME_NONNULL_END
