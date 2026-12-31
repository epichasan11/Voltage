#import "VLTPanelViewController.h"
#import "VLTPerformanceViewController.h"
#import "VLTScriptsViewController.h"
#import "VLTBrowserViewController.h"
#import "VLTSettingsViewController.h"
#import "VLTTheme.h"
#import "VLTComponents.h"
#import "VLTHaptics.h"
#import "Tweak.h"

@interface VLTPanelViewController ()
@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) UIView *tintOverlay;
@property (nonatomic, strong) UIView *headerView;
@property (nonatomic, strong) UIView *grabberView;
@property (nonatomic, strong) UIImageView *logoView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *versionLabel;
@property (nonatomic, strong) UIButton *closeButton;

@property (nonatomic, strong) UIView *contentContainer;
@property (nonatomic, strong) UIView *tabBar;
@property (nonatomic, strong) UIVisualEffectView *tabBarBlur;
@property (nonatomic, strong) UIStackView *tabStack;
@property (nonatomic, strong) NSArray<UIButton *> *tabButtons;

@property (nonatomic, strong) VLTPerformanceViewController *performanceVC;
@property (nonatomic, strong) VLTScriptsViewController *scriptsVC;
@property (nonatomic, strong) VLTBrowserViewController *browserVC;
@property (nonatomic, strong) VLTSettingsViewController *settingsVC;
@property (nonatomic, copy) NSArray<UIViewController *> *tabs;
@property (nonatomic, assign) NSInteger selectedIndex;
@end

@implementation VLTPanelViewController

#pragma mark - Lifecycle

- (instancetype)init {
	self = [super initWithNibName:nil bundle:nil];
	if (self) {
		_performanceVC = [[VLTPerformanceViewController alloc] initWithNibName:nil bundle:nil];
		_scriptsVC = [[VLTScriptsViewController alloc] initWithNibName:nil bundle:nil];
		_browserVC = [[VLTBrowserViewController alloc] initWithNibName:nil bundle:nil];
		_settingsVC = [[VLTSettingsViewController alloc] initWithNibName:nil bundle:nil];
		_tabs = @[_performanceVC, _scriptsVC, _browserVC, _settingsVC];
		_selectedIndex = 0;
	}
	return self;
}

- (void)loadView {
	UIView *root = [[UIView alloc] initWithFrame:CGRectZero];
	root.backgroundColor = [UIColor clearColor];
	self.view = root;

	_blurView = [VLTTheme panelBlurView];
	_blurView.translatesAutoresizingMaskIntoConstraints = NO;
	_blurView.layer.cornerRadius = 28.0;
	_blurView.layer.cornerCurve = kCACornerCurveContinuous;
	_blurView.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
	_blurView.clipsToBounds = YES;
	[root addSubview:_blurView];
	[NSLayoutConstraint activateConstraints:@[
		[_blurView.topAnchor constraintEqualToAnchor:root.topAnchor],
		[_blurView.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
		[_blurView.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
		[_blurView.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
	]];

	_tintOverlay = [[UIView alloc] init];
	_tintOverlay.translatesAutoresizingMaskIntoConstraints = NO;
	_tintOverlay.backgroundColor = VLTTheme.panelTintColor;
	_tintOverlay.userInteractionEnabled = NO;
	[_blurView.contentView addSubview:_tintOverlay];
	[NSLayoutConstraint activateConstraints:@[
		[_tintOverlay.topAnchor constraintEqualToAnchor:_blurView.contentView.topAnchor],
		[_tintOverlay.leadingAnchor constraintEqualToAnchor:_blurView.contentView.leadingAnchor],
		[_tintOverlay.trailingAnchor constraintEqualToAnchor:_blurView.contentView.trailingAnchor],
		[_tintOverlay.bottomAnchor constraintEqualToAnchor:_blurView.contentView.bottomAnchor],
	]];

	[self buildHeader];
	[self buildTabBar];
}

- (void)buildHeader {
	_headerView = [[UIView alloc] init];
	_headerView.translatesAutoresizingMaskIntoConstraints = NO;
	_headerView.backgroundColor = [UIColor clearColor];
	[self.view addSubview:_headerView];

	_grabberView = [[UIView alloc] init];
	_grabberView.translatesAutoresizingMaskIntoConstraints = NO;
	_grabberView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.28];
	_grabberView.layer.cornerRadius = 2.5;
	[_headerView addSubview:_grabberView];

	_logoView = [[UIImageView alloc] init];
	_logoView.translatesAutoresizingMaskIntoConstraints = NO;
	_logoView.image = [UIImage systemImageNamed:@"bolt.fill"
		withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:17.0 weight:UIImageSymbolWeightBold]];
	_logoView.tintColor = VLTTheme.accentColor;
	_logoView.contentMode = UIViewContentModeScaleAspectFit;
	[_headerView addSubview:_logoView];

	_titleLabel = VLTMakingLabel(@"Voltage", [VLTTheme roundedFontOfSize:19.0 weight:UIFontWeightBold], VLTTheme.primaryTextColor);
	_titleLabel.numberOfLines = 1;
	[_headerView addSubview:_titleLabel];

	_versionLabel = VLTMakingLabel(VLTFullVersionString(), [VLTTheme monoFontOfSize:11.0 weight:UIFontWeightMedium], VLTTheme.secondaryTextColor);
	_versionLabel.numberOfLines = 1;
	[_versionLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
	[_headerView addSubview:_versionLabel];

	_closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
	_closeButton.translatesAutoresizingMaskIntoConstraints = NO;
	[_closeButton setImage:[UIImage systemImageNamed:@"xmark.circle.fill"
		withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:24.0 weight:UIImageSymbolWeightMedium]]
				  forState:UIControlStateNormal];
	_closeButton.tintColor = [UIColor colorWithWhite:0.62 alpha:1.0];
	_closeButton.accessibilityLabel = @"Panel schließen";
	[_closeButton addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
	[_headerView addSubview:_closeButton];

	[NSLayoutConstraint activateConstraints:@[
		[_headerView.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:2.0],
		[_headerView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
		[_headerView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
		[_headerView.heightAnchor constraintEqualToConstant:58.0],

		[_grabberView.topAnchor constraintEqualToAnchor:_headerView.topAnchor constant:5.0],
		[_grabberView.centerXAnchor constraintEqualToAnchor:_headerView.centerXAnchor],
		[_grabberView.widthAnchor constraintEqualToConstant:38.0],
		[_grabberView.heightAnchor constraintEqualToConstant:5.0],

		[_logoView.leadingAnchor constraintEqualToAnchor:_headerView.leadingAnchor constant:18.0],
		[_logoView.topAnchor constraintEqualToAnchor:_headerView.topAnchor constant:21.0],
		[_logoView.widthAnchor constraintEqualToConstant:18.0],
		[_logoView.heightAnchor constraintEqualToConstant:18.0],

		[_titleLabel.leadingAnchor constraintEqualToAnchor:_logoView.trailingAnchor constant:6.0],
		[_titleLabel.centerYAnchor constraintEqualToAnchor:_logoView.centerYAnchor],

		[_versionLabel.leadingAnchor constraintEqualToAnchor:_titleLabel.trailingAnchor constant:8.0],
		[_versionLabel.centerYAnchor constraintEqualToAnchor:_logoView.centerYAnchor],
		[_versionLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_closeButton.leadingAnchor constant:-8.0],

		[_closeButton.trailingAnchor constraintEqualToAnchor:_headerView.trailingAnchor constant:-12.0],
		[_closeButton.centerYAnchor constraintEqualToAnchor:_logoView.centerYAnchor],
		[_closeButton.widthAnchor constraintEqualToConstant:36.0],
		[_closeButton.heightAnchor constraintEqualToConstant:36.0],
	]];

	UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(headerPanned:)];
	[_headerView addGestureRecognizer:pan];
	UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(headerSwipedDown)];
	swipe.direction = UISwipeGestureRecognizerDirectionDown;
	[_headerView addGestureRecognizer:swipe];
}

- (void)buildTabBar {
	_contentContainer = [[UIView alloc] init];
	_contentContainer.translatesAutoresizingMaskIntoConstraints = NO;
	_contentContainer.backgroundColor = [UIColor clearColor];
	[self.view addSubview:_contentContainer];

	_tabBar = [[UIView alloc] init];
	_tabBar.translatesAutoresizingMaskIntoConstraints = NO;
	_tabBar.backgroundColor = [UIColor clearColor];
	[self.view addSubview:_tabBar];

	_tabBarBlur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark]];
	_tabBarBlur.translatesAutoresizingMaskIntoConstraints = NO;
	_tabBarBlur.userInteractionEnabled = NO;
	[_tabBar addSubview:_tabBarBlur];
	UIView *hairline = [[UIView alloc] init];
	hairline.translatesAutoresizingMaskIntoConstraints = NO;
	hairline.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.09];
	[_tabBar addSubview:hairline];

	NSArray<NSString *> *titles = @[@"Performance", @"Scripts", @"Browser", @"Einstellungen"];
	NSArray<NSString *> *symbols = @[@"speedometer", @"terminal", @"globe", @"gearshape"];
	NSMutableArray<UIButton *> *buttons = [NSMutableArray array];
	for (NSUInteger index = 0; index < titles.count; index++) {
		UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
		button.translatesAutoresizingMaskIntoConstraints = NO;
		button.tag = (NSInteger)index;
		UIButtonConfiguration *configuration = [UIButtonConfiguration plainButtonConfiguration];
		configuration.title = titles[index];
		configuration.image = [UIImage systemImageNamed:symbols[index]
			withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:19.0 weight:UIImageSymbolWeightMedium]];
		configuration.imagePlacement = NSDirectionalRectEdgeTop;
		configuration.imagePadding = 3.0;
		configuration.contentInsets = NSDirectionalEdgeInsetsMake(3.0, 2.0, 3.0, 2.0);
		configuration.titleLineBreakMode = NSLineBreakByTruncatingTail;
		button.configuration = configuration;
		button.configurationUpdateHandler = ^(UIButton *updatedButton) {
			UIButtonConfiguration *updated = updatedButton.configuration;
			UIColor *accent = VLTTheme.accentColor;
			updated.baseForegroundColor = updatedButton.selected ? accent : [UIColor colorWithWhite:0.62 alpha:1.0];
			UIFont *font = [VLTTheme roundedFontOfSize:10.0 weight:(updatedButton.selected ? UIFontWeightSemibold : UIFontWeightMedium)];
			updated.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *incoming) {
				NSMutableDictionary<NSAttributedStringKey, id> *out = [incoming mutableCopy];
				out[NSFontAttributeName] = font;
				return out;
			};
			updatedButton.configuration = updated;
		};
		[button addTarget:self action:@selector(tabTapped:) forControlEvents:UIControlEventTouchUpInside];
		button.selected = (index == 0);
		[buttons addObject:button];
	}
	self.tabButtons = buttons;

	_tabStack = VLTMakingHorizontalStack(4.0);
	_tabStack.distribution = UIStackViewDistributionFillEqually;
	_tabStack.alignment = UIStackViewAlignmentFill;
	for (UIButton *button in buttons) [_tabStack addArrangedSubview:button];
	[_tabBar addSubview:_tabStack];

	[NSLayoutConstraint activateConstraints:@[
		[_contentContainer.topAnchor constraintEqualToAnchor:_headerView.bottomAnchor],
		[_contentContainer.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
		[_contentContainer.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
		[_contentContainer.bottomAnchor constraintEqualToAnchor:_tabBar.topAnchor],

		[_tabBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
		[_tabBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
		[_tabBar.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

		[_tabBarBlur.topAnchor constraintEqualToAnchor:_tabBar.topAnchor],
		[_tabBarBlur.leadingAnchor constraintEqualToAnchor:_tabBar.leadingAnchor],
		[_tabBarBlur.trailingAnchor constraintEqualToAnchor:_tabBar.trailingAnchor],
		[_tabBarBlur.bottomAnchor constraintEqualToAnchor:_tabBar.bottomAnchor],

		[hairline.topAnchor constraintEqualToAnchor:_tabBar.topAnchor],
		[hairline.leadingAnchor constraintEqualToAnchor:_tabBar.leadingAnchor],
		[hairline.trailingAnchor constraintEqualToAnchor:_tabBar.trailingAnchor],
		[hairline.heightAnchor constraintEqualToConstant:1.0 / UIScreen.mainScreen.scale],

		[_tabStack.topAnchor constraintEqualToAnchor:_tabBar.topAnchor constant:4.0],
		[_tabStack.leadingAnchor constraintEqualToAnchor:_tabBar.leadingAnchor constant:10.0],
		[_tabStack.trailingAnchor constraintEqualToAnchor:_tabBar.trailingAnchor constant:-10.0],
		[_tabStack.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
		[_tabStack.heightAnchor constraintEqualToConstant:46.0],
	]];
}

- (void)viewDidLoad {
	[super viewDidLoad];
	for (UIViewController *controller in self.tabs) {
		[self addChildViewController:controller];
		controller.view.translatesAutoresizingMaskIntoConstraints = NO;
		[self.contentContainer addSubview:controller.view];
		[NSLayoutConstraint activateConstraints:@[
			[controller.view.topAnchor constraintEqualToAnchor:self.contentContainer.topAnchor],
			[controller.view.leadingAnchor constraintEqualToAnchor:self.contentContainer.leadingAnchor],
			[controller.view.trailingAnchor constraintEqualToAnchor:self.contentContainer.trailingAnchor],
			[controller.view.bottomAnchor constraintEqualToAnchor:self.contentContainer.bottomAnchor],
		]];
		[controller didMoveToParentViewController:self];
	}
	self.view.tintColor = VLTTheme.accentColor;
	[self selectTab:0 animated:NO];
	[self applyTheme];
}

#pragma mark - Presentation

- (void)closeTapped {
	[self dismissKeyboard];
	if (self.onRequestClose) self.onRequestClose();
}

- (void)headerSwipedDown {
	[self dismissKeyboard];
	if (self.onRequestClose) self.onRequestClose();
}

- (void)headerPanned:(UIPanGestureRecognizer *)pan {
	UIView *container = self.view.superview ?: self.view;
	CGPoint translation = [pan translationInView:container];
	if (pan.state == UIGestureRecognizerStateBegan) {
		[self dismissKeyboard];
	} else if (pan.state == UIGestureRecognizerStateChanged) {
		CGFloat offset = MAX(0.0, translation.y);
		self.view.transform = CGAffineTransformMakeTranslation(0, offset);
	} else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
		CGFloat velocity = [pan velocityInView:container].y;
		if (pan.state == UIGestureRecognizerStateEnded && (translation.y > 70.0 || velocity > 600.0)) {
			if (self.onRequestClose) self.onRequestClose();
		} else {
			[UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0.4
								options:(UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState)
							 animations:^{
				self.view.transform = CGAffineTransformIdentity;
			} completion:nil];
		}
	}
}

- (void)dismissKeyboard {
	if (!self.isViewLoaded) return;
	[self.view endEditing:YES];
}

#pragma mark - Tabs and theme

- (void)tabTapped:(UIButton *)sender {
	if (sender.tag == self.selectedIndex) {
		VLTHapticImpact(UIImpactFeedbackStyleLight);
		return;
	}
	VLTHapticSelection();
	[self selectTab:sender.tag animated:YES];
}

- (void)selectTab:(NSInteger)index animated:(BOOL)animated {
	if (index < 0 || index >= (NSInteger)self.tabs.count) return;
	[self dismissKeyboard];
	NSInteger previous = self.selectedIndex;
	self.selectedIndex = index;
	if (animated && previous != index) {
		[UIView animateWithDuration:0.16 delay:0 options:(UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut) animations:^{
			self.contentContainer.alpha = 0.0;
		} completion:^(__unused BOOL finished) {
			for (NSInteger i = 0; i < (NSInteger)self.tabs.count; i++) {
				self.tabs[i].view.hidden = (i != index);
			}
			[UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.9 initialSpringVelocity:0.2 options:UIViewAnimationOptionAllowUserInteraction animations:^{
				self.contentContainer.alpha = 1.0;
			} completion:nil];
		}];
	} else {
		for (NSInteger i = 0; i < (NSInteger)self.tabs.count; i++) {
			self.tabs[i].view.hidden = (i != index);
		}
	}
	for (NSInteger i = 0; i < (NSInteger)self.tabButtons.count; i++) {
		UIButton *button = self.tabButtons[i];
		if (button.selected != (i == index)) {
			button.selected = (i == index);
			[button setNeedsUpdateConfiguration];
		}
	}
	UIViewController *visible = self.tabs[index];
	if ([visible isKindOfClass:VLTPerformanceViewController.class]) {
		[(VLTPerformanceViewController *)visible refreshFromConfig];
	} else if ([visible isKindOfClass:VLTScriptsViewController.class]) {
		[(VLTScriptsViewController *)visible refreshFromConfig];
	} else if ([visible isKindOfClass:VLTBrowserViewController.class]) {
		[(VLTBrowserViewController *)visible prepareForDisplay];
	} else if ([visible isKindOfClass:VLTSettingsViewController.class]) {
		[(VLTSettingsViewController *)visible refreshFromConfig];
	}
}

- (void)refreshFromConfig {
	if (!self.isViewLoaded) return;
	for (UIViewController *controller in self.tabs) {
		if ([controller isKindOfClass:VLTPerformanceViewController.class]) {
			[(VLTPerformanceViewController *)controller refreshFromConfig];
		} else if ([controller isKindOfClass:VLTScriptsViewController.class]) {
			[(VLTScriptsViewController *)controller refreshFromConfig];
		} else if ([controller isKindOfClass:VLTSettingsViewController.class]) {
			[(VLTSettingsViewController *)controller refreshFromConfig];
		}
	}
}

- (void)applyTheme {
	if (!self.isViewLoaded) return;
	UIColor *accent = VLTTheme.accentColor;
	self.view.tintColor = accent;
	self.logoView.tintColor = accent;
	self.titleLabel.textColor = VLTTheme.primaryTextColor;
	self.versionLabel.textColor = VLTTheme.secondaryTextColor;
	self.closeButton.tintColor = [UIColor colorWithWhite:0.62 alpha:1.0];
	for (UIButton *button in self.tabButtons) {
		button.selected = (button.tag == self.selectedIndex);
		[button setNeedsUpdateConfiguration];
	}
	for (UIViewController *controller in self.tabs) {
		if ([controller isKindOfClass:VLTPerformanceViewController.class]) {
			[(VLTPerformanceViewController *)controller applyTheme];
		} else if ([controller isKindOfClass:VLTScriptsViewController.class]) {
			[(VLTScriptsViewController *)controller applyTheme];
		} else if ([controller isKindOfClass:VLTBrowserViewController.class]) {
			[(VLTBrowserViewController *)controller applyTheme];
		} else if ([controller isKindOfClass:VLTSettingsViewController.class]) {
			[(VLTSettingsViewController *)controller applyTheme];
		}
	}
}

@end
