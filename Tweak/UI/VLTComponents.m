#import "VLTComponents.h"
#import "VLTTheme.h"

UILabel *VLTMakingLabel(NSString *text, UIFont *font, UIColor *color) {
	UILabel *label = [[UILabel alloc] init];
	label.translatesAutoresizingMaskIntoConstraints = NO;
	label.text = text;
	label.font = font;
	label.textColor = color;
	label.numberOfLines = 0;
	return label;
}

UIButton *VLTMakingIconButton(NSString *symbolName, CGFloat pointSize, UIColor *tint) {
	UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
	button.translatesAutoresizingMaskIntoConstraints = NO;
	UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:pointSize weight:UIImageSymbolWeightSemibold];
	[button setImage:[UIImage systemImageNamed:symbolName withConfiguration:configuration] forState:UIControlStateNormal];
	button.tintColor = tint;
	button.accessibilityLabel = symbolName;
	return button;
}

UITextField *VLTMakingTextField(NSString *placeholder) {
	UITextField *field = [[UITextField alloc] init];
	field.translatesAutoresizingMaskIntoConstraints = NO;
	field.placeholder = placeholder;
	field.font = [VLTTheme roundedFontOfSize:14.0 weight:UIFontWeightMedium];
	field.textColor = VLTTheme.primaryTextColor;
	field.tintColor = VLTTheme.accentColor;
	field.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.075];
	field.layer.cornerRadius = 10.0;
	field.layer.cornerCurve = kCACornerCurveContinuous;
	field.layer.borderWidth = 1.0;
	field.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.09].CGColor;
	field.autocorrectionType = UITextAutocorrectionTypeNo;
	field.autocapitalizationType = UITextAutocapitalizationTypeNone;
	field.spellCheckingType = UITextSpellCheckingTypeNo;
	field.clearButtonMode = UITextFieldViewModeWhileEditing;
	field.returnKeyType = UIReturnKeyDone;
	field.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 11, 1)];
	field.leftViewMode = UITextFieldViewModeAlways;
	field.rightView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 8, 1)];
	field.rightViewMode = UITextFieldViewModeUnlessEditing;
	NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
	style.alignment = NSTextAlignmentNatural;
	field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:placeholder attributes:@{
		NSForegroundColorAttributeName: [UIColor colorWithWhite:0.55 alpha:1.0],
		NSFontAttributeName: [VLTTheme roundedFontOfSize:14.0 weight:UIFontWeightMedium],
	}];
	return field;
}

UISwitch *VLTMakingSwitch(void) {
	UISwitch *toggle = [[UISwitch alloc] init];
	toggle.translatesAutoresizingMaskIntoConstraints = NO;
	toggle.onTintColor = VLTTheme.accentColor;
	return toggle;
}

UISlider *VLTMakingSlider(void) {
	UISlider *slider = [[UISlider alloc] init];
	slider.translatesAutoresizingMaskIntoConstraints = NO;
	slider.minimumTrackTintColor = VLTTheme.accentColor;
	slider.maximumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.18];
	return slider;
}

UIStackView *VLTMakingVerticalStack(CGFloat spacing) {
	UIStackView *stack = [[UIStackView alloc] init];
	stack.translatesAutoresizingMaskIntoConstraints = NO;
	stack.axis = UILayoutConstraintAxisVertical;
	stack.alignment = UIStackViewAlignmentFill;
	stack.spacing = spacing;
	return stack;
}

UIStackView *VLTMakingHorizontalStack(CGFloat spacing) {
	UIStackView *stack = [[UIStackView alloc] init];
	stack.translatesAutoresizingMaskIntoConstraints = NO;
	stack.axis = UILayoutConstraintAxisHorizontal;
	stack.alignment = UIStackViewAlignmentCenter;
	stack.spacing = spacing;
	return stack;
}

UIView *VLTMakingHairline(void) {
	UIView *view = [[UIView alloc] init];
	view.translatesAutoresizingMaskIntoConstraints = NO;
	view.backgroundColor = VLTTheme.separatorColor;
	[view.heightAnchor constraintEqualToConstant:1.0 / UIScreen.mainScreen.scale].active = YES;
	return view;
}

#pragma mark - VLTPillButton

@interface VLTPillButton ()
@property (nonatomic, assign, readwrite) VLTPillStyle pillStyle;
@property (nonatomic, copy, readwrite) NSString *titleText;
@property (nonatomic, copy, readwrite, nullable) NSString *symbolName;
@end

@implementation VLTPillButton

- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol style:(VLTPillStyle)style {
	self = [super initWithFrame:CGRectZero];
	if (self) {
		_titleText = [title copy] ?: @"";
		_symbolName = [symbol copy];
		_pillStyle = style;
		self.translatesAutoresizingMaskIntoConstraints = NO;
		self.accessibilityLabel = _titleText;
		[self refreshAppearance];
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshAppearance) name:VLTThemeDidChangeNotification object:nil];
	}
	return self;
}

- (void)dealloc {
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)setTitleText:(NSString *)title {
	_titleText = [title copy] ?: @"";
	self.accessibilityLabel = _titleText;
	[self refreshAppearance];
}

- (void)setSymbolName:(NSString *)symbol {
	_symbolName = [symbol copy];
	[self refreshAppearance];
}

- (void)setHighlighted:(BOOL)highlighted {
	[super setHighlighted:highlighted];
	self.alpha = highlighted ? 0.75 : (self.enabled ? 1.0 : 0.42);
}

- (void)setEnabled:(BOOL)enabled {
	[super setEnabled:enabled];
	self.alpha = enabled ? 1.0 : 0.42;
}

- (void)refreshAppearance {
	UIButtonConfiguration *configuration = [UIButtonConfiguration plainButtonConfiguration];
	configuration.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
	UIColor *accent = VLTTheme.accentColor;
	UIColor *background = accent;
	UIColor *foreground = VLTTheme.accentTextColor;
	UIColor *stroke = nil;
	CGFloat fontSize = 13.5;
	UIFontWeight weight = UIFontWeightSemibold;
	CGFloat vertical = 9.0;
	CGFloat horizontal = 14.0;

	switch (self.pillStyle) {
		case VLTPillStyleSecondary:
			background = [UIColor colorWithWhite:1.0 alpha:0.10];
			foreground = [UIColor colorWithWhite:0.94 alpha:1.0];
			stroke = [UIColor colorWithWhite:1.0 alpha:0.14];
			break;
		case VLTPillStyleDestructive:
			background = [VLTTheme.errorColor colorWithAlphaComponent:0.18];
			foreground = [VLTTheme.errorColor colorWithAlphaComponent:1.0];
			stroke = [VLTTheme.errorColor colorWithAlphaComponent:0.35];
			break;
		case VLTPillStyleGhost:
			background = [UIColor clearColor];
			foreground = [UIColor colorWithWhite:0.85 alpha:1.0];
			break;
		case VLTPillStyleFilled:
		default:
			break;
	}
	configuration.baseBackgroundColor = background;
	configuration.baseForegroundColor = foreground;
	if (stroke) {
		configuration.background.strokeColor = stroke;
		configuration.background.strokeWidth = 1.0;
	}
	configuration.contentInsets = NSDirectionalEdgeInsetsMake(vertical, horizontal, vertical, horizontal);
	configuration.title = self.titleText;
	configuration.image = self.symbolName ? [UIImage systemImageNamed:self.symbolName
		withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:fontSize - 1.0 weight:UIImageSymbolWeightSemibold]] : nil;
	configuration.imagePadding = 6.0;
	configuration.imagePlacement = NSDirectionalRectEdgeLeading;
	configuration.titleLineBreakMode = NSLineBreakByTruncatingTail;
	UIFont *font = [VLTTheme roundedFontOfSize:fontSize weight:weight];
	configuration.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *incoming) {
		NSMutableDictionary<NSAttributedStringKey, id> *out = [incoming mutableCopy];
		out[NSFontAttributeName] = font;
		return out;
	};
	self.configuration = configuration;
	self.alpha = self.enabled ? (self.highlighted ? 0.75 : 1.0) : 0.42;
}

@end

#pragma mark - VLTAccentSegmentedControl

@implementation VLTAccentSegmentedControl

- (instancetype)initWithItems:(NSArray<NSString *> *)items {
	self = [super initWithItems:items];
	if (self) {
		self.translatesAutoresizingMaskIntoConstraints = NO;
		self.selectedSegmentIndex = 0;
		[self refreshAppearance];
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshAppearance) name:VLTThemeDidChangeNotification object:nil];
	}
	return self;
}

- (void)dealloc {
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)refreshAppearance {
	UIColor *accent = VLTTheme.accentColor;
	self.selectedSegmentTintColor = accent;
	self.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.075];
	UIFont *normalFont = [VLTTheme roundedFontOfSize:12.5 weight:UIFontWeightMedium];
	UIFont *selectedFont = [VLTTheme roundedFontOfSize:12.5 weight:UIFontWeightSemibold];
	[self setTitleTextAttributes:@{
		NSForegroundColorAttributeName: [UIColor colorWithWhite:0.78 alpha:1.0],
		NSFontAttributeName: normalFont,
	} forState:UIControlStateNormal];
	[self setTitleTextAttributes:@{
		NSForegroundColorAttributeName: VLTTheme.accentTextColor,
		NSFontAttributeName: selectedFont,
	} forState:UIControlStateSelected];
	[self setTitleTextAttributes:@{
		NSForegroundColorAttributeName: VLTTheme.accentTextColor,
		NSFontAttributeName: selectedFont,
	} forState:UIControlStateHighlighted];
}

@end

#pragma mark - VLTCardView

@implementation VLTCardView

- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbolName {
	self = [super initWithFrame:CGRectZero];
	if (self) {
		self.translatesAutoresizingMaskIntoConstraints = NO;
		self.backgroundColor = VLTTheme.cardBackgroundColor;
		self.layer.cornerRadius = 18.0;
		self.layer.cornerCurve = kCACornerCurveContinuous;
		self.layer.borderWidth = 1.0;
		self.layer.borderColor = VLTTheme.cardBorderColor.CGColor;
		_stack = [[UIStackView alloc] init];
		_stack.translatesAutoresizingMaskIntoConstraints = NO;
		_stack.axis = UILayoutConstraintAxisVertical;
		_stack.alignment = UIStackViewAlignmentFill;
		_stack.spacing = 10.0;
		[self addSubview:_stack];
		[NSLayoutConstraint activateConstraints:@[
			[_stack.topAnchor constraintEqualToAnchor:self.topAnchor constant:14.0],
			[_stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14.0],
			[_stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14.0],
			[_stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-14.0],
		]];
		if (title.length > 0) {
			UIStackView *header = VLTMakingHorizontalStack(8.0);
			if (symbolName.length > 0) {
				UIImageView *icon = [[UIImageView alloc] init];
				icon.translatesAutoresizingMaskIntoConstraints = NO;
				icon.image = [UIImage systemImageNamed:symbolName withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:14.0 weight:UIImageSymbolWeightSemibold]];
				icon.tintColor = VLTTheme.accentColor;
				icon.contentMode = UIViewContentModeScaleAspectFit;
				[icon.widthAnchor constraintEqualToConstant:18.0].active = YES;
				[icon.heightAnchor constraintEqualToConstant:18.0].active = YES;
				[header addArrangedSubview:icon];
			}
			UILabel *titleLabel = VLTMakingLabel(title, [VLTTheme roundedFontOfSize:15.5 weight:UIFontWeightSemibold], VLTTheme.primaryTextColor);
			[titleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
			[header addArrangedSubview:titleLabel];
			[_stack addArrangedSubview:header];
		}
	}
	return self;
}

@end

#pragma mark - VLTSelectionRingButton

@interface VLTSelectionRingButton ()
@property (nonatomic, strong) UIView *innerCircle;
@end

@implementation VLTSelectionRingButton

- (instancetype)initWithColor:(UIColor *)color {
	self = [super initWithFrame:CGRectZero];
	if (self) {
		_swatchColor = color;
		self.translatesAutoresizingMaskIntoConstraints = NO;
		self.backgroundColor = [UIColor clearColor];
		self.layer.cornerRadius = 18.0;
		self.layer.borderWidth = 2.0;
		self.layer.borderColor = [UIColor clearColor].CGColor;
		_innerCircle = [[UIView alloc] init];
		_innerCircle.translatesAutoresizingMaskIntoConstraints = NO;
		_innerCircle.backgroundColor = color;
		_innerCircle.layer.cornerRadius = 13.0;
		_innerCircle.userInteractionEnabled = NO;
		[self addSubview:_innerCircle];
		[NSLayoutConstraint activateConstraints:@[
			[self.widthAnchor constraintEqualToConstant:36.0],
			[self.heightAnchor constraintEqualToConstant:36.0],
			[_innerCircle.widthAnchor constraintEqualToConstant:26.0],
			[_innerCircle.heightAnchor constraintEqualToConstant:26.0],
			[_innerCircle.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
			[_innerCircle.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
		]];
		self.accessibilityLabel = @"Akzentfarbe";
	}
	return self;
}

- (void)setSelectedRing:(BOOL)selected {
	self.layer.borderColor = selected ? [UIColor colorWithWhite:0.96 alpha:1.0].CGColor : [UIColor clearColor].CGColor;
	self.transform = selected ? CGAffineTransformMakeScale(1.06, 1.06) : CGAffineTransformIdentity;
}

@end
