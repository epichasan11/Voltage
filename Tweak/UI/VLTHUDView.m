#import "VLTHUDView.h"
#import "VLTTheme.h"
#import "VLTComponents.h"
#import "VLTPerformanceEngine.h"

@interface VLTMetricsContentView ()
@property (nonatomic, strong) UILabel *fpsValueLabel;
@property (nonatomic, strong) UILabel *fpsCaptionLabel;
@property (nonatomic, strong) UILabel *frameLabel;
@property (nonatomic, strong) UILabel *ramLabel;
@property (nonatomic, strong) UILabel *pingLabel;
@property (nonatomic, strong) UILabel *cpuLabel;
@end

@implementation VLTMetricsContentView

- (instancetype)initWithFrame:(CGRect)frame {
	self = [super initWithFrame:frame];
	if (self) {
		self.translatesAutoresizingMaskIntoConstraints = NO;
		self.backgroundColor = [UIColor clearColor];

		_fpsValueLabel = VLTMakingLabel(@"--", [VLTTheme monoFontOfSize:18.0 weight:UIFontWeightBold], VLTTheme.accentColor);
		_fpsValueLabel.numberOfLines = 1;
		_fpsValueLabel.accessibilityIdentifier = @"hud.fps";
		_fpsCaptionLabel = VLTMakingLabel(@"FPS", [VLTTheme roundedFontOfSize:9.5 weight:UIFontWeightBold], VLTTheme.secondaryTextColor);
		_fpsCaptionLabel.numberOfLines = 1;
		_frameLabel = VLTMakingLabel(@"-- ms", [VLTTheme monoFontOfSize:11.0 weight:UIFontWeightMedium], VLTTheme.secondaryTextColor);
		_frameLabel.numberOfLines = 1;
		_frameLabel.textAlignment = NSTextAlignmentRight;

		UIStackView *topRow = VLTMakingHorizontalStack(4.0);
		topRow.alignment = UIStackViewAlignmentLastBaseline;
		[topRow addArrangedSubview:_fpsValueLabel];
		[topRow addArrangedSubview:_fpsCaptionLabel];
		UIView *topSpacer = [[UIView alloc] init];
		topSpacer.translatesAutoresizingMaskIntoConstraints = NO;
		[topSpacer setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
		[topRow addArrangedSubview:topSpacer];
		[topRow addArrangedSubview:_frameLabel];

		_ramLabel = VLTMakingLabel(@"RAM -- MB", [VLTTheme monoFontOfSize:10.0 weight:UIFontWeightMedium], VLTTheme.secondaryTextColor);
		_ramLabel.numberOfLines = 1;
		_pingLabel = VLTMakingLabel(@"Ping -- ms", [VLTTheme monoFontOfSize:10.0 weight:UIFontWeightMedium], VLTTheme.secondaryTextColor);
		_pingLabel.numberOfLines = 1;
		_pingLabel.textAlignment = NSTextAlignmentCenter;
		_cpuLabel = VLTMakingLabel(@"CPU -- %", [VLTTheme monoFontOfSize:10.0 weight:UIFontWeightMedium], VLTTheme.secondaryTextColor);
		_cpuLabel.numberOfLines = 1;
		_cpuLabel.textAlignment = NSTextAlignmentRight;

		UIStackView *bottomRow = VLTMakingHorizontalStack(6.0);
		[bottomRow addArrangedSubview:_ramLabel];
		UIView *spacerOne = [[UIView alloc] init];
		spacerOne.translatesAutoresizingMaskIntoConstraints = NO;
		[spacerOne setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
		[bottomRow addArrangedSubview:spacerOne];
		[bottomRow addArrangedSubview:_pingLabel];
		UIView *spacerTwo = [[UIView alloc] init];
		spacerTwo.translatesAutoresizingMaskIntoConstraints = NO;
		[spacerTwo setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
		[bottomRow addArrangedSubview:spacerTwo];
		[bottomRow addArrangedSubview:_cpuLabel];
		[spacerOne.widthAnchor constraintEqualToAnchor:spacerTwo.widthAnchor].active = YES;

		UIStackView *stack = VLTMakingVerticalStack(3.0);
		[stack addArrangedSubview:topRow];
		[stack addArrangedSubview:bottomRow];
		[self addSubview:stack];
		[NSLayoutConstraint activateConstraints:@[
			[stack.topAnchor constraintEqualToAnchor:self.topAnchor],
			[stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
			[stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
			[stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
			[self.widthAnchor constraintGreaterThanOrEqualToConstant:182.0],
		]];
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applyTheme) name:VLTThemeDidChangeNotification object:nil];
		[self refresh];
	}
	return self;
}

- (void)dealloc {
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)applyTheme {
	self.fpsValueLabel.textColor = VLTTheme.accentColor;
}

- (void)refresh {
	VLTMetrics *metrics = [[VLTPerformanceEngine shared] metricsSnapshot];
	BOOL hasFPS = metrics.fps >= 0.5;
	self.fpsValueLabel.text = hasFPS ? [NSString stringWithFormat:@"%.0f", metrics.fps] : @"--";
	self.frameLabel.text = (hasFPS && metrics.frameTimeMs > 0.05)
		? [NSString stringWithFormat:@"%.1f ms", metrics.frameTimeMs]
		: @"-- ms";
	self.ramLabel.text = [NSString stringWithFormat:@"RAM %.0f MB", metrics.ramMB];
	self.pingLabel.text = metrics.pingMs >= 0.0 ? [NSString stringWithFormat:@"Ping %.0f ms", metrics.pingMs] : @"Ping -- ms";
	self.cpuLabel.text = [NSString stringWithFormat:@"CPU %.0f %%", metrics.cpuPercent];
}

@end

@implementation VLTHUDView

- (instancetype)initWithFrame:(CGRect)frame {
	self = [super initWithFrame:frame];
	if (self) {
		self.translatesAutoresizingMaskIntoConstraints = NO;
		self.backgroundColor = [UIColor clearColor];
		self.layer.cornerRadius = 16.0;
		self.layer.cornerCurve = kCACornerCurveContinuous;
		self.layer.borderWidth = 1.0;
		self.layer.borderColor = [VLTTheme.accentColor colorWithAlphaComponent:0.38].CGColor;
		self.layer.shadowColor = [UIColor blackColor].CGColor;
		self.layer.shadowOpacity = 0.28;
		self.layer.shadowRadius = 10.0;
		self.layer.shadowOffset = CGSizeMake(0, 4);
		self.clipsToBounds = NO;

		UIVisualEffectView *blur = [VLTTheme hudBlurView];
		blur.translatesAutoresizingMaskIntoConstraints = NO;
		blur.layer.cornerRadius = 16.0;
		blur.layer.cornerCurve = kCACornerCurveContinuous;
		blur.clipsToBounds = YES;
		[self addSubview:blur];

		_contentView = [[VLTMetricsContentView alloc] initWithFrame:CGRectZero];
		[self addSubview:_contentView];

		[NSLayoutConstraint activateConstraints:@[
			[blur.topAnchor constraintEqualToAnchor:self.topAnchor],
			[blur.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
			[blur.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
			[blur.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
			[_contentView.topAnchor constraintEqualToAnchor:self.topAnchor constant:9.0],
			[_contentView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:11.0],
			[_contentView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-11.0],
			[_contentView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-9.0],
		]];
	}
	return self;
}

- (void)applyTheme {
	self.layer.borderColor = [VLTTheme.accentColor colorWithAlphaComponent:0.38].CGColor;
	[self.contentView applyTheme];
}

- (void)refresh {
	[self.contentView refresh];
}

@end
