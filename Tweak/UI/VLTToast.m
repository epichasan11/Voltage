#import "VLTToast.h"
#import "VLTTheme.h"

static const NSInteger kToastTag = 0x564C54; // "VLT"

@implementation VLTToast

+ (void)showMessage:(NSString *)message style:(VLTToastStyle)style inView:(UIView *)view {
	[self showMessage:message style:style inView:view duration:2.8];
}

+ (void)showMessage:(NSString *)message style:(VLTToastStyle)style inView:(UIView *)view duration:(NSTimeInterval)duration {
	if (![NSThread isMainThread]) {
		NSString *text = [message copy];
		UIView *target = view;
		dispatch_async(dispatch_get_main_queue(), ^{
			[self showMessage:text style:style inView:target duration:duration];
		});
		return;
	}
	if (!view) return;
	NSString *text = message.length > 0 ? message : @" ";
	UIView *existing = [view viewWithTag:kToastTag];
	if (existing) [existing removeFromSuperview];

	UIColor *tint = VLTTheme.accentColor;
	NSString *symbol = @"info.circle.fill";
	switch (style) {
		case VLTToastStyleSuccess:
			tint = VLTTheme.successColor;
			symbol = @"checkmark.circle.fill";
			break;
		case VLTToastStyleWarning:
			tint = VLTTheme.warningColor;
			symbol = @"exclamationmark.triangle.fill";
			break;
		case VLTToastStyleError:
			tint = VLTTheme.errorColor;
			symbol = @"xmark.octagon.fill";
			break;
		case VLTToastStyleInfo:
		default:
			break;
	}

	UIView *toast = [[UIView alloc] init];
	toast.tag = kToastTag;
	toast.translatesAutoresizingMaskIntoConstraints = NO;
	toast.userInteractionEnabled = NO;
	toast.backgroundColor = [UIColor colorWithWhite:0.07 alpha:0.94];
	toast.layer.cornerRadius = 18.0;
	toast.layer.cornerCurve = kCACornerCurveContinuous;
	toast.layer.borderWidth = 1.0;
	toast.layer.borderColor = [tint colorWithAlphaComponent:0.45].CGColor;
	toast.layer.shadowColor = [UIColor blackColor].CGColor;
	toast.layer.shadowOpacity = 0.35;
	toast.layer.shadowRadius = 14.0;
	toast.layer.shadowOffset = CGSizeMake(0, 6);
	toast.alpha = 0.0;
	toast.transform = CGAffineTransformMakeTranslation(0, 14);

	UIImageView *iconView = [[UIImageView alloc] init];
	iconView.translatesAutoresizingMaskIntoConstraints = NO;
	UIImageSymbolConfiguration *symbolConfig = [UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold];
	iconView.image = [UIImage systemImageNamed:symbol withConfiguration:symbolConfig];
	iconView.tintColor = tint;
	iconView.contentMode = UIViewContentModeScaleAspectFit;
	[iconView setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	[iconView setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

	UILabel *label = [[UILabel alloc] init];
	label.translatesAutoresizingMaskIntoConstraints = NO;
	label.text = text;
	label.textColor = [UIColor colorWithWhite:0.96 alpha:1.0];
	label.font = [VLTTheme roundedFontOfSize:13.5 weight:UIFontWeightSemibold];
	label.numberOfLines = 4;
	label.lineBreakMode = NSLineBreakByTruncatingTail;

	[toast addSubview:iconView];
	[toast addSubview:label];
	[view addSubview:toast];

	[NSLayoutConstraint activateConstraints:@[
		[toast.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
		[toast.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20.0],
		[toast.trailingAnchor constraintLessThanOrEqualToAnchor:view.trailingAnchor constant:-20.0],
		[toast.bottomAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.bottomAnchor constant:-92.0],
		[iconView.leadingAnchor constraintEqualToAnchor:toast.leadingAnchor constant:13.0],
		[iconView.centerYAnchor constraintEqualToAnchor:toast.centerYAnchor],
		[iconView.widthAnchor constraintEqualToConstant:20.0],
		[iconView.heightAnchor constraintEqualToConstant:20.0],
		[label.leadingAnchor constraintEqualToAnchor:iconView.trailingAnchor constant:8.0],
		[label.trailingAnchor constraintEqualToAnchor:toast.trailingAnchor constant:-14.0],
		[label.topAnchor constraintEqualToAnchor:toast.topAnchor constant:10.0],
		[label.bottomAnchor constraintEqualToAnchor:toast.bottomAnchor constant:-10.0],
	]];

	[UIView animateWithDuration:0.28 delay:0 options:(UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut) animations:^{
		toast.alpha = 1.0;
		toast.transform = CGAffineTransformIdentity;
	} completion:nil];

	__weak UIView *weakToast = toast;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(0.8, duration) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		UIView *strongToast = weakToast;
		if (!strongToast || !strongToast.superview) return;
		[UIView animateWithDuration:0.24 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
			strongToast.alpha = 0.0;
			strongToast.transform = CGAffineTransformMakeTranslation(0, 10);
		} completion:^(__unused BOOL finished) {
			[strongToast removeFromSuperview];
		}];
	});
}

@end
