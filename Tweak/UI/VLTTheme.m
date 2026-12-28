#import "VLTTheme.h"
#import "VLTConfig.h"

NSString *const VLTThemeDidChangeNotification = @"com.voltage.theme.didChange";

UIColor *VLTColorFromHex(NSString *hex, UIColor *fallback) {
	return VLTColorFromHexAlpha(hex, 1.0, fallback);
}

UIColor *VLTColorFromHexAlpha(NSString *hex, CGFloat alpha, UIColor *fallback) {
	if (![hex isKindOfClass:NSString.class] || hex.length != 7 || ![hex hasPrefix:@"#"]) return fallback;
	unsigned int value = 0;
	NSScanner *scanner = [NSScanner scannerWithString:[hex substringFromIndex:1]];
	if (![scanner scanHexInt:&value] || !scanner.isAtEnd) return fallback;
	CGFloat red = (CGFloat)((value >> 16) & 0xFF) / 255.0;
	CGFloat green = (CGFloat)((value >> 8) & 0xFF) / 255.0;
	CGFloat blue = (CGFloat)(value & 0xFF) / 255.0;
	return [UIColor colorWithRed:red green:green blue:blue alpha:alpha];
}

@implementation VLTTheme

+ (UIColor *)accentColor {
	return VLTColorFromHex(VLTConfig.sharedConfig.accentHex,
						   [UIColor colorWithRed:0.843 green:1.0 blue:0.247 alpha:1.0]);
}

+ (UIColor *)accentTextColor {
	UIColor *accent = self.accentColor;
	CGFloat red = 0, green = 0, blue = 0, alpha = 0;
	if ([accent getRed:&red green:&green blue:&blue alpha:&alpha]) {
		CGFloat luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue;
		return luminance > 0.55 ? [UIColor colorWithWhite:0.05 alpha:1.0] : [UIColor whiteColor];
	}
	return [UIColor blackColor];
}

+ (void)notifyThemeChanged {
	[[NSNotificationCenter defaultCenter] postNotificationName:VLTThemeDidChangeNotification object:nil];
}

+ (UIColor *)panelTintColor {
	return [UIColor colorWithWhite:0.045 alpha:0.78];
}

+ (UIColor *)cardBackgroundColor {
	return [UIColor colorWithWhite:1.0 alpha:0.065];
}

+ (UIColor *)cardBorderColor {
	return [UIColor colorWithWhite:1.0 alpha:0.09];
}

+ (UIColor *)primaryTextColor {
	return [UIColor colorWithWhite:0.96 alpha:1.0];
}

+ (UIColor *)secondaryTextColor {
	return [UIColor colorWithWhite:0.72 alpha:1.0];
}

+ (UIColor *)tertiaryTextColor {
	return [UIColor colorWithWhite:0.52 alpha:1.0];
}

+ (UIColor *)separatorColor {
	return [UIColor colorWithWhite:1.0 alpha:0.10];
}

+ (UIColor *)successColor {
	return [UIColor colorWithRed:0.36 green:0.90 blue:0.52 alpha:1.0];
}

+ (UIColor *)warningColor {
	return [UIColor colorWithRed:1.0 green:0.72 blue:0.25 alpha:1.0];
}

+ (UIColor *)errorColor {
	return [UIColor colorWithRed:1.0 green:0.37 blue:0.38 alpha:1.0];
}

+ (UIFont *)roundedFontOfSize:(CGFloat)size weight:(UIFontWeight)weight {
	UIFont *base = [UIFont systemFontOfSize:size weight:weight];
	UIFontDescriptor *descriptor = [base.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
	if (descriptor) {
		UIFont *rounded = [UIFont fontWithDescriptor:descriptor size:size];
		if (rounded) return rounded;
	}
	return base;
}

+ (UIFont *)monoFontOfSize:(CGFloat)size weight:(UIFontWeight)weight {
	return [UIFont monospacedSystemFontOfSize:size weight:weight];
}

+ (UIVisualEffectView *)panelBlurView {
	UIBlurEffect *effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark];
	UIVisualEffectView *view = [[UIVisualEffectView alloc] initWithEffect:effect];
	view.userInteractionEnabled = NO;
	return view;
}

+ (UIVisualEffectView *)hudBlurView {
	UIBlurEffect *effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
	UIVisualEffectView *view = [[UIVisualEffectView alloc] initWithEffect:effect];
	view.userInteractionEnabled = NO;
	return view;
}

@end
