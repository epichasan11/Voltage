#import "VLTOverlayController.h"
#import "VLTPanelViewController.h"
#import "VLTHUDView.h"
#import "VLTScriptStore.h"
#import "VLTScriptEngine.h"
#import "VLTPerformanceEngine.h"
#import "VLTConfig.h"
#import "VLTTheme.h"
#import "VLTComponents.h"
#import "VLTToast.h"
#import "VLTHaptics.h"
#import "Tweak.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>

#pragma mark - Pass-through view and window

/** Root view that never handles touches itself; only its visible subviews do. */
@interface VLTPassThroughView : UIView
@end

@implementation VLTPassThroughView

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
	UIView *hit = [super hitTest:point withEvent:event];
	return hit == self ? nil : hit;
}

@end

@interface VLTWindow : UIWindow
@end

@implementation VLTWindow

- (BOOL)canBecomeKeyWindow {
	return YES;
}

@end

#pragma mark - Floating button

@interface VLTFloatingButton : UIView
@property (nonatomic, assign, readonly) CGFloat diameter;
@property (nonatomic, strong) UIView *backgroundView;
@property (nonatomic, strong) CAGradientLayer *gradientLayer;
@property (nonatomic, strong) CAGradientLayer *glowLayer;
@property (nonatomic, strong) UIImageView *iconView;
- (instancetype)initWithDiameter:(CGFloat)diameter;
- (void)setDiameter:(CGFloat)diameter;
- (void)applyTheme;
- (void)setDragging:(BOOL)dragging;
@end

@implementation VLTFloatingButton

- (instancetype)initWithDiameter:(CGFloat)diameter {
	self = [super initWithFrame:CGRectMake(0, 0, diameter, diameter)];
	if (self) {
		_diameter = diameter;
		self.backgroundColor = [UIColor clearColor];
		self.layer.shadowOpacity = 0.38;
		self.layer.shadowRadius = 11.0;
		self.layer.shadowOffset = CGSizeMake(0, 4);
		self.layer.masksToBounds = NO;

		_backgroundView = [[UIView alloc] initWithFrame:self.bounds];
		_backgroundView.userInteractionEnabled = NO;
		_backgroundView.layer.masksToBounds = YES;
		_backgroundView.backgroundColor = [UIColor colorWithWhite:0.06 alpha:1.0];
		[self addSubview:_backgroundView];

		_gradientLayer = [CAGradientLayer layer];
		_gradientLayer.colors = @[(id)[UIColor colorWithWhite:0.20 alpha:1.0].CGColor,
								  (id)[UIColor colorWithWhite:0.045 alpha:1.0].CGColor];
		_gradientLayer.locations = @[@0.0, @1.0];
		_gradientLayer.startPoint = CGPointMake(0.15, 0.0);
		_gradientLayer.endPoint = CGPointMake(0.9, 1.0);
		[_backgroundView.layer addSublayer:_gradientLayer];

		_glowLayer = [CAGradientLayer layer];
		_glowLayer.type = kCAGradientLayerRadial;
		_glowLayer.locations = @[@0.0, @1.0];
		_glowLayer.startPoint = CGPointMake(0.28, 0.2);
		_glowLayer.endPoint = CGPointMake(0.95, 1.0);
		[_backgroundView.layer addSublayer:_glowLayer];

		_iconView = [[UIImageView alloc] initWithFrame:self.bounds];
		_iconView.contentMode = UIViewContentModeCenter;
		_iconView.userInteractionEnabled = NO;
		[self addSubview:_iconView];

		self.layer.borderWidth = 1.5;
		self.isAccessibilityElement = YES;
		self.accessibilityTraits = UIAccessibilityTraitButton;
		self.accessibilityLabel = @"Voltage-Menü öffnen";
		[self applyTheme];
		[self setNeedsLayout];
		[self layoutIfNeeded];
	}
	return self;
}

- (void)setDiameter:(CGFloat)diameter {
	_diameter = diameter;
	CGRect bounds = self.bounds;
	bounds.size = CGSizeMake(diameter, diameter);
	self.bounds = bounds;
	[self applyTheme];
	[self setNeedsLayout];
}

- (void)applyTheme {
	UIColor *accent = VLTTheme.accentColor;
	CGFloat pointSize = MAX(17.0, self.diameter * 0.43);
	self.iconView.image = [UIImage systemImageNamed:@"bolt.fill"
		withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:pointSize weight:UIImageSymbolWeightBold]];
	self.iconView.tintColor = accent;
	self.glowLayer.colors = @[(id)[accent colorWithAlphaComponent:0.40].CGColor,
							  (id)[accent colorWithAlphaComponent:0.0].CGColor];
	self.layer.borderColor = [accent colorWithAlphaComponent:0.58].CGColor;
	self.layer.shadowColor = accent.CGColor;
}

- (void)setDragging:(BOOL)dragging {
	[UIView animateWithDuration:0.2 delay:0 options:(UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState) animations:^{
		self.transform = dragging ? CGAffineTransformMakeScale(1.08, 1.08) : CGAffineTransformIdentity;
	} completion:nil];
}

- (void)layoutSubviews {
	[super layoutSubviews];
	CGRect bounds = self.bounds;
	CGFloat radius = CGRectGetWidth(bounds) / 2.0;
	self.backgroundView.frame = bounds;
	self.backgroundView.layer.cornerRadius = radius;
	self.gradientLayer.frame = self.backgroundView.bounds;
	self.glowLayer.frame = self.backgroundView.bounds;
	self.iconView.frame = bounds;
	self.layer.cornerRadius = radius;
	self.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:bounds].CGPath;
}

@end

#pragma mark - Overlay root view controller

@interface VLTOverlayRootViewController : UIViewController <UIPopoverPresentationControllerDelegate>
@property (nonatomic, strong) VLTHUDView *hudView;
@property (nonatomic, strong) VLTFloatingButton *floatingButton;
@property (nonatomic, strong, nullable) VLTPanelViewController *panelVC;
@property (nonatomic, strong, nullable) NSLayoutConstraint *panelWidthConstraint;
@property (nonatomic, strong, nullable) NSLayoutConstraint *panelHeightConstraint;
@property (nonatomic, strong, nullable) NSLayoutConstraint *panelBottomConstraint;
@property (nonatomic, weak, nullable) UIWindow *previousKeyWindow;
@property (nonatomic, assign) BOOL panelVisible;
@property (nonatomic, assign) BOOL panelLoaded;
@property (nonatomic, assign) NSInteger panelAnimationGeneration;
@property (nonatomic, assign) BOOL draggingButton;
@property (nonatomic, assign) BOOL draggingHUD;
@property (nonatomic, assign) CGPoint buttonPanStartCenter;
@property (nonatomic, assign) CGPoint hudPanStartOrigin;
@property (nonatomic, assign) CGFloat keyboardOverlap;
@property (nonatomic, assign) CFTimeInterval ignoreTapsUntil;
@property (nonatomic, copy) NSString *lastAccentHex;
@property (nonatomic, assign) CGFloat lastOverlaySize;
@property (nonatomic, assign) CGFloat lastFloatingX;
@property (nonatomic, assign) CGFloat lastFloatingY;
@property (nonatomic, assign) CGFloat lastHUDX;
@property (nonatomic, assign) CGFloat lastHUDY;
@property (nonatomic, assign) BOOL lastHUDEnabled;
@end

@implementation VLTOverlayRootViewController

#pragma mark - Lifecycle

- (void)loadView {
	VLTPassThroughView *view = [[VLTPassThroughView alloc] initWithFrame:UIScreen.mainScreen.bounds];
	view.backgroundColor = [UIColor clearColor];
	view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	self.view = view;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	VLTConfig *config = VLTConfig.sharedConfig;
	self.view.tintColor = VLTTheme.accentColor;
	self.lastAccentHex = [config.accentHex copy] ?: @"#D7FF3F";
	self.lastOverlaySize = (CGFloat)config.overlaySize;
	self.lastFloatingX = (CGFloat)config.floatingX;
	self.lastFloatingY = (CGFloat)config.floatingY;
	self.lastHUDX = (CGFloat)config.hudX;
	self.lastHUDY = (CGFloat)config.hudY;
	self.lastHUDEnabled = config.hudEnabled;

	[self buildHUD];
	[self buildFloatingButton];

	NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
	[center addObserver:self selector:@selector(configChanged:) name:VLTConfigDidChangeNotification object:nil];
	[center addObserver:self selector:@selector(configChanged:) name:VLTConfigDidResetNotification object:nil];
	[center addObserver:self selector:@selector(metricsUpdated:) name:VLTMetricsDidUpdateNotification object:nil];
	[center addObserver:self selector:@selector(keyboardWillChangeFrame:) name:UIKeyboardWillChangeFrameNotification object:nil];
	[center addObserver:self selector:@selector(keyboardWillHide:) name:UIKeyboardWillHideNotification object:nil];

	__weak typeof(self) weakSelf = self;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		__strong typeof(weakSelf) strongSelf = weakSelf;
		if (strongSelf) [strongSelf ensurePanelLoaded];
	});
}

- (void)dealloc {
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (BOOL)shouldAutorotate {
	return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
	return UIInterfaceOrientationMaskAll;
}

- (UIStatusBarStyle)preferredStatusBarStyle {
	return UIStatusBarStyleLightContent;
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	CGRect bounds = self.view.bounds;
	if (bounds.size.width < 1.0 || bounds.size.height < 1.0) return;
	if (!self.draggingButton) [self positionFloatingButton];
	if (!self.draggingHUD) [self positionHUD];
	if (self.panelLoaded) [self applyPanelConstraints];
}

#pragma mark - Construction

- (void)buildHUD {
	self.hudView = [[VLTHUDView alloc] initWithFrame:CGRectZero];
	self.hudView.translatesAutoresizingMaskIntoConstraints = YES;
	self.hudView.alpha = 0.94;
	self.hudView.hidden = !VLTConfig.sharedConfig.hudEnabled;
	[self.hudView applyTheme];
	UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(hudPanned:)];
	pan.maximumNumberOfTouches = 1;
	[self.hudView addGestureRecognizer:pan];
	[self.view addSubview:self.hudView];
}

- (void)buildFloatingButton {
	VLTConfig *config = VLTConfig.sharedConfig;
	self.floatingButton = [[VLTFloatingButton alloc] initWithDiameter:(CGFloat)config.overlaySize];
	self.floatingButton.alpha = 0.58;
	[self.floatingButton applyTheme];

	UITapGestureRecognizer *singleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(buttonSingleTapped:)];
	singleTap.numberOfTapsRequired = 1;
	UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(buttonDoubleTapped:)];
	doubleTap.numberOfTapsRequired = 2;
	[singleTap requireGestureRecognizerToFail:doubleTap];
	UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(buttonLongPressed:)];
	longPress.minimumPressDuration = 0.48;
	longPress.allowableMovement = 18.0;
	UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(buttonPanned:)];
	pan.maximumNumberOfTouches = 1;
	[self.floatingButton addGestureRecognizer:singleTap];
	[self.floatingButton addGestureRecognizer:doubleTap];
	[self.floatingButton addGestureRecognizer:longPress];
	[self.floatingButton addGestureRecognizer:pan];
	[self.view addSubview:self.floatingButton];
}

- (void)ensurePanelLoaded {
	if (self.panelLoaded) return;
	self.panelLoaded = YES;
	__weak typeof(self) weakSelf = self;
	VLTPanelViewController *panel = [[VLTPanelViewController alloc] init];
	panel.onRequestClose = ^{
		__strong typeof(weakSelf) strongSelf = weakSelf;
		if (strongSelf) [strongSelf closePanelAnimated:YES];
	};
	self.panelVC = panel;
	UIView *panelView = panel.view;
	panelView.translatesAutoresizingMaskIntoConstraints = NO;
	panelView.hidden = YES;
	panelView.layer.shadowColor = [UIColor blackColor].CGColor;
	panelView.layer.shadowOpacity = 0.45;
	panelView.layer.shadowRadius = 26.0;
	panelView.layer.shadowOffset = CGSizeMake(0, 10.0);
	panelView.layer.masksToBounds = NO;

	[self addChildViewController:panel];
	[self.view insertSubview:panelView belowSubview:self.floatingButton];
	self.panelWidthConstraint = [panelView.widthAnchor constraintEqualToConstant:MIN(MAX(280.0, self.view.bounds.size.width - 12.0), 620.0)];
	self.panelHeightConstraint = [panelView.heightAnchor constraintEqualToConstant:380.0];
	self.panelBottomConstraint = [panelView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:0.0];
	[NSLayoutConstraint activateConstraints:@[
		self.panelWidthConstraint,
		self.panelHeightConstraint,
		self.panelBottomConstraint,
		[panelView.centerXAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.centerXAnchor],
	]];
	[panel didMoveToParentViewController:self];
	[self applyPanelConstraints];
	[self.view layoutIfNeeded];
	[panel applyTheme];
}

#pragma mark - Geometry helpers

- (UIEdgeInsets)safeInsets {
	UIEdgeInsets insets = self.view.safeAreaInsets;
	insets.left = MAX(insets.left, 0.0);
	insets.right = MAX(insets.right, 0.0);
	insets.top = MAX(insets.top, 0.0);
	insets.bottom = MAX(insets.bottom, 0.0);
	return insets;
}

- (CGPoint)clampedButtonCenter:(CGPoint)center forDiameter:(CGFloat)diameter {
	CGRect bounds = self.view.bounds;
	UIEdgeInsets safe = [self safeInsets];
	CGFloat radius = diameter / 2.0;
	CGFloat minX = safe.left + 8.0 + radius;
	CGFloat maxX = bounds.size.width - safe.right - 8.0 - radius;
	if (maxX < minX) { minX = maxX = bounds.size.width / 2.0; }
	CGFloat minY = MAX(safe.top, 8.0) + 4.0 + radius;
	CGFloat maxY = bounds.size.height - MAX(safe.bottom, 8.0) - 4.0 - radius;
	if (maxY < minY) { minY = maxY = bounds.size.height / 2.0; }
	return CGPointMake(MAX(minX, MIN(maxX, center.x)), MAX(minY, MIN(maxY, center.y)));
}

- (void)positionFloatingButton {
	if (!self.floatingButton) return;
	CGRect bounds = self.view.bounds;
	if (bounds.size.width < 1.0 || bounds.size.height < 1.0) return;
	VLTConfig *config = VLTConfig.sharedConfig;
	CGFloat diameter = (CGFloat)config.overlaySize;
	if (fabs(self.floatingButton.diameter - diameter) > 0.01) {
		[self.floatingButton setDiameter:diameter];
	}
	CGPoint target = CGPointMake((CGFloat)config.floatingX * bounds.size.width, (CGFloat)config.floatingY * bounds.size.height);
	self.floatingButton.center = [self clampedButtonCenter:target forDiameter:diameter];
}

- (void)positionHUD {
	if (!self.hudView) return;
	CGRect bounds = self.view.bounds;
	if (bounds.size.width < 1.0 || bounds.size.height < 1.0) return;
	[self.hudView setNeedsLayout];
	[self.hudView layoutIfNeeded];
	CGSize size = [self.hudView systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
	if (size.width < 1.0 || size.height < 1.0) size = CGSizeMake(210.0, 56.0);
	self.hudView.bounds = CGRectMake(0.0, 0.0, ceil(size.width), ceil(size.height));
	[self.hudView layoutIfNeeded];
	UIEdgeInsets safe = [self safeInsets];
	CGFloat width = ceil(size.width);
	CGFloat height = ceil(size.height);
	CGFloat marginX = safe.left + 6.0;
	CGFloat maxX = bounds.size.width - safe.right - 6.0 - width;
	if (maxX < marginX) maxX = marginX = 0.0;
	CGFloat minY = MAX(safe.top, 6.0) + 2.0;
	CGFloat maxY = bounds.size.height - MAX(safe.bottom, 6.0) - 4.0 - height;
	if (maxY < minY) maxY = minY = MAX(safe.top, 6.0) + 2.0;
	VLTConfig *config = VLTConfig.sharedConfig;
	CGFloat x = (CGFloat)config.hudX * bounds.size.width;
	CGFloat y = (CGFloat)config.hudY * bounds.size.height;
	x = MAX(marginX, MIN(maxX, x));
	y = MAX(minY, MIN(maxY, y));
	self.hudView.frame = CGRectMake(floor(x), floor(y), width, height);
}

- (void)applyPanelConstraints {
	if (!self.panelLoaded) return;
	CGFloat boundsWidth = self.view.bounds.size.width;
	CGFloat boundsHeight = self.view.bounds.size.height;
	if (boundsWidth < 1.0 || boundsHeight < 1.0) return;
	UIEdgeInsets safe = [self safeInsets];
	CGFloat safeWidth = boundsWidth - safe.left - safe.right;
	CGFloat baseHeight = floor(boundsHeight * 0.78);
	if (baseHeight < 280.0) baseHeight = MIN(boundsHeight, 280.0);
	CGFloat desired = baseHeight;
	if (self.keyboardOverlap > 1.0) {
		CGFloat available = boundsHeight - self.keyboardOverlap;
		CGFloat topFloor = MAX(safe.top, 8.0) + 8.0;
		desired = MIN(baseHeight, MAX(200.0, available - topFloor));
		if (desired > available - 4.0) desired = MAX(120.0, available - 4.0);
	}
	CGFloat panelWidth = MIN(MAX(280.0, safeWidth - 12.0), 620.0);
	if (panelWidth > safeWidth) panelWidth = MAX(200.0, safeWidth);
	self.panelWidthConstraint.constant = panelWidth;
	self.panelHeightConstraint.constant = desired;
	self.panelBottomConstraint.constant = -(self.keyboardOverlap > 1.0 ? self.keyboardOverlap : 0.0);
}

#pragma mark - Panel presentation

- (UIWindow *)currentHostKeyWindow {
	for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
		if (![scene isKindOfClass:UIWindowScene.class]) continue;
		for (UIWindow *window in ((UIWindowScene *)scene).windows) {
			if (window != self.view.window && window.isKeyWindow) return window;
		}
	}
	return nil;
}

- (void)restoreHostKeyWindow {
	UIWindow *host = self.previousKeyWindow;
	if (host && host.windowScene) {
		[host makeKeyWindow];
	} else {
		for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
			if (![scene isKindOfClass:UIWindowScene.class]) continue;
			for (UIWindow *window in ((UIWindowScene *)scene).windows) {
				if (window != self.view.window && window.windowLevel == UIWindowLevelNormal) {
					[window makeKeyWindow];
					self.previousKeyWindow = nil;
					return;
				}
			}
		}
	}
	self.previousKeyWindow = nil;
}

- (void)openPanelAnimated:(BOOL)animated {
	[self ensurePanelLoaded];
	if (self.panelVisible) return;
	self.panelVisible = YES;
	self.panelAnimationGeneration += 1;
	self.previousKeyWindow = [self currentHostKeyWindow];
	[self.view.window makeKeyWindow];
	[self applyPanelConstraints];
	[self.view layoutIfNeeded];
	UIView *panelView = self.panelVC.view;
	panelView.hidden = NO;
	if (animated) {
		panelView.transform = CGAffineTransformMakeTranslation(0, panelView.bounds.size.height);
		[UIView animateWithDuration:0.42 delay:0 usingSpringWithDamping:0.88 initialSpringVelocity:0.35
							options:(UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState)
						 animations:^{
			panelView.transform = CGAffineTransformIdentity;
		} completion:nil];
	} else {
		panelView.transform = CGAffineTransformIdentity;
	}
	self.floatingButton.alpha = 1.0;
	VLTHapticImpact(UIImpactFeedbackStyleMedium);
}

- (void)closePanelAnimated:(BOOL)animated {
	if (!self.panelVisible) return;
	self.panelVisible = NO;
	self.panelAnimationGeneration += 1;
	NSInteger generation = self.panelAnimationGeneration;
	[self.panelVC dismissKeyboard];
	UIView *panelView = self.panelVC.view;
	void (^finish)(void) = ^{
		panelView.hidden = YES;
		panelView.transform = CGAffineTransformIdentity;
		[self restoreHostKeyWindow];
		[self updateIdleButtonAlpha];
		VLTHapticImpact(UIImpactFeedbackStyleLight);
	};
	if (animated) {
		[UIView animateWithDuration:0.28 delay:0
							options:(UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState)
						 animations:^{
			panelView.transform = CGAffineTransformMakeTranslation(0, panelView.bounds.size.height + 24.0);
		} completion:^(__unused BOOL finished) {
			if (generation == self.panelAnimationGeneration) finish();
		}];
	} else {
		finish();
	}
}

#pragma mark - Button gestures

- (void)updateIdleButtonAlpha {
	CGFloat target = self.panelVisible ? 1.0 : 0.58;
	[UIView animateWithDuration:0.22 delay:0 options:(UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState) animations:^{
		self.floatingButton.alpha = target;
	} completion:nil];
}

- (void)buttonSingleTapped:(UITapGestureRecognizer *)recognizer {
	if (recognizer.state != UIGestureRecognizerStateEnded) return;
	if (CACurrentMediaTime() < self.ignoreTapsUntil) return;
	if (self.panelVisible) [self closePanelAnimated:YES];
	else [self openPanelAnimated:YES];
}

- (void)buttonDoubleTapped:(UITapGestureRecognizer *)recognizer {
	if (recognizer.state != UIGestureRecognizerStateEnded) return;
	if (CACurrentMediaTime() < self.ignoreTapsUntil) return;
	[self runLastScript];
}

- (void)runLastScript {
	VLTScript *script = [[VLTScriptStore shared] lastExecutedScript];
	if (!script) {
		VLTHapticNotification(UINotificationFeedbackTypeWarning);
		[VLTToast showMessage:@"Noch kein Script ausgeführt. Öffne das Panel und injiziere ein Script."
						 style:VLTToastStyleInfo inView:self.view duration:2.4];
		return;
	}
	VLTHapticImpact(UIImpactFeedbackStyleMedium);
	__weak typeof(self) weakSelf = self;
	[[VLTScriptEngine shared] runScript:script completion:^(BOOL success, NSString *message, NSInteger line, double durationMs) {
		__strong typeof(weakSelf) strongSelf = weakSelf;
		if (!strongSelf) return;
		if (success) {
			VLTHapticNotification(UINotificationFeedbackTypeSuccess);
			[VLTToast showMessage:[NSString stringWithFormat:@"%@ erneut ausgeführt (%.1f ms)", script.name, durationMs]
							 style:VLTToastStyleSuccess inView:strongSelf.view];
		} else {
			VLTHapticNotification(UINotificationFeedbackTypeError);
			NSString *text = line > 0
				? [NSString stringWithFormat:@"Fehler in Zeile %ld: %@", (long)line, message]
				: [NSString stringWithFormat:@"Fehler: %@", message];
			[VLTToast showMessage:text style:VLTToastStyleError inView:strongSelf.view duration:3.8];
		}
	}];
}

- (void)buttonLongPressed:(UILongPressGestureRecognizer *)recognizer {
	if (recognizer.state != UIGestureRecognizerStateBegan) return;
	self.ignoreTapsUntil = CACurrentMediaTime() + 0.9;
	[self showQuickActions];
}

- (void)buttonPanned:(UIPanGestureRecognizer *)pan {
	UIView *container = self.view;
	CGFloat diameter = self.floatingButton.diameter;
	if (pan.state == UIGestureRecognizerStateBegan) {
		self.draggingButton = YES;
		self.buttonPanStartCenter = self.floatingButton.center;
		self.floatingButton.alpha = 1.0;
		[self.floatingButton setDragging:YES];
	} else if (pan.state == UIGestureRecognizerStateChanged) {
		CGPoint translation = [pan translationInView:container];
		CGPoint center = CGPointMake(self.buttonPanStartCenter.x + translation.x, self.buttonPanStartCenter.y + translation.y);
		self.floatingButton.center = [self clampedButtonCenter:center forDiameter:diameter];
	} else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
		CGPoint center = self.floatingButton.center;
		CGRect bounds = container.bounds;
		UIEdgeInsets safe = [self safeInsets];
		if (pan.state == UIGestureRecognizerStateCancelled) {
			center = self.buttonPanStartCenter;
		}
		CGFloat radius = diameter / 2.0;
		CGFloat marginX = safe.left + 8.0;
		CGFloat targetX = center.x < bounds.size.width / 2.0 ? marginX + radius : bounds.size.width - safe.right - 8.0 - radius;
		CGFloat targetY = center.y;
		CGPoint target = [self clampedButtonCenter:CGPointMake(targetX, targetY) forDiameter:diameter];
		CGFloat normalizedX = bounds.size.width > 0.0 ? MAX(0.0, MIN(1.0, target.x / bounds.size.width)) : 0.9;
		CGFloat normalizedY = bounds.size.height > 0.0 ? MAX(0.0, MIN(1.0, target.y / bounds.size.height)) : 0.3;
		self.lastFloatingX = normalizedX;
		self.lastFloatingY = normalizedY;
		VLTConfig *config = VLTConfig.sharedConfig;
		config.floatingX = normalizedX;
		config.floatingY = normalizedY;
		[config save];
		self.draggingButton = NO;
		[self.floatingButton setDragging:NO];
		[self.floatingButton setNeedsLayout];
		VLTHapticImpact(UIImpactFeedbackStyleLight);
		__weak typeof(self) weakSelf = self;
		[UIView animateWithDuration:0.36 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0.2
							options:(UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState)
						 animations:^{
			__strong typeof(weakSelf) strongSelf = weakSelf;
			if (strongSelf) strongSelf.floatingButton.center = target;
		} completion:^(__unused BOOL finished) {
			__strong typeof(weakSelf) strongSelf = weakSelf;
			if (strongSelf) [strongSelf updateIdleButtonAlpha];
		}];
	}
}

#pragma mark - HUD dragging

- (void)hudPanned:(UIPanGestureRecognizer *)pan {
	if (!self.hudView || self.hudView.hidden) return;
	if (pan.state == UIGestureRecognizerStateBegan) {
		self.draggingHUD = YES;
		self.hudPanStartOrigin = self.hudView.frame.origin;
		self.hudView.alpha = 1.0;
	} else if (pan.state == UIGestureRecognizerStateChanged) {
		CGPoint translation = [pan translationInView:self.view];
		CGRect bounds = self.view.bounds;
		UIEdgeInsets safe = [self safeInsets];
		CGSize size = self.hudView.bounds.size;
		CGFloat minX = safe.left + 6.0;
		CGFloat maxX = bounds.size.width - safe.right - 6.0 - size.width;
		if (maxX < minX) maxX = minX = 0.0;
		CGFloat minY = MAX(safe.top, 6.0) + 2.0;
		CGFloat maxY = bounds.size.height - MAX(safe.bottom, 6.0) - 4.0 - size.height;
		if (maxY < minY) maxY = minY;
		CGFloat x = MAX(minX, MIN(maxX, self.hudPanStartOrigin.x + translation.x));
		CGFloat y = MAX(minY, MIN(maxY, self.hudPanStartOrigin.y + translation.y));
		self.hudView.frame = CGRectMake(x, y, size.width, size.height);
	} else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
		VLTConfig *config = VLTConfig.sharedConfig;
		CGRect bounds = self.view.bounds;
		CGRect frame = self.hudView.frame;
		CGFloat normalizedX = bounds.size.width > 0.0 ? MAX(0.0, MIN(1.0, frame.origin.x / bounds.size.width)) : (CGFloat)config.hudX;
		CGFloat normalizedY = bounds.size.height > 0.0 ? MAX(0.0, MIN(1.0, frame.origin.y / bounds.size.height)) : (CGFloat)config.hudY;
		self.lastHUDX = normalizedX;
		self.lastHUDY = normalizedY;
		config.hudX = normalizedX;
		config.hudY = normalizedY;
		[config save];
		self.draggingHUD = NO;
		[UIView animateWithDuration:0.2 delay:0 options:(UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState) animations:^{
			self.hudView.alpha = 0.94;
		} completion:nil];
		VLTHapticImpact(UIImpactFeedbackStyleLight);
	}
}

#pragma mark - Quick actions

- (void)presentPopoverFromButton:(UIViewController *)controller {
	UIPopoverPresentationController *popover = controller.popoverPresentationController;
	if (!popover) return;
	popover.sourceView = self.floatingButton;
	popover.sourceRect = self.floatingButton.bounds;
	popover.permittedArrowDirections = UIPopoverArrowDirectionAny;
	popover.delegate = self;
}

- (void)popoverPresentationControllerDidDismissPopover:(UIPopoverPresentationController *)popoverPresentationController {
	[self updateIdleButtonAlpha];
}

- (void)showQuickActions {
	self.floatingButton.alpha = 1.0;
	VLTHapticImpact(UIImpactFeedbackStyleMedium);
	VLTConfig *config = VLTConfig.sharedConfig;
	__weak typeof(self) weakSelf = self;
	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Voltage"
																   message:VLTFullVersionString()
															preferredStyle:UIAlertControllerStyleActionSheet];
	[sheet addAction:[UIAlertAction actionWithTitle:(self.panelVisible ? @"Panel schließen" : @"Panel öffnen")
											  style:UIAlertActionStyleDefault
											handler:^(__unused UIAlertAction *action) {
		__strong typeof(weakSelf) strongSelf = weakSelf;
		if (!strongSelf) return;
		if (strongSelf.panelVisible) [strongSelf closePanelAnimated:YES];
		else [strongSelf openPanelAnimated:YES];
	}]];
	VLTScript *last = [[VLTScriptStore shared] lastExecutedScript];
	NSString *rerunTitle = last ? [NSString stringWithFormat:@"Letztes Script: %@", last.name] : @"Letztes Script ausführen";
	UIAlertAction *rerun = [UIAlertAction actionWithTitle:rerunTitle style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
		__strong typeof(weakSelf) strongSelf = weakSelf;
		if (!strongSelf) return;
		[strongSelf runLastScript];
		[strongSelf updateIdleButtonAlpha];
	}];
	rerun.enabled = (last != nil);
	[sheet addAction:rerun];
	BOOL hudEnabled = config.hudEnabled;
	[sheet addAction:[UIAlertAction actionWithTitle:(hudEnabled ? @"HUD ausblenden" : @"HUD einblenden")
											  style:UIAlertActionStyleDefault
											handler:^(__unused UIAlertAction *action) {
		__strong typeof(weakSelf) strongSelf = weakSelf;
		if (!strongSelf) return;
		VLTConfig *current = VLTConfig.sharedConfig;
		current.hudEnabled = !hudEnabled;
		[current save];
		VLTHapticSelection();
		[strongSelf updateIdleButtonAlpha];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:@"Speicher bereinigen" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
		__strong typeof(weakSelf) strongSelf = weakSelf;
		if (!strongSelf) return;
		NSInteger bytes = [[VLTPerformanceEngine shared] cleanMemory];
		VLTHapticNotification(UINotificationFeedbackTypeSuccess);
		[VLTToast showMessage:[NSString stringWithFormat:@"Speicher bereinigt: %.1f MB freigegeben", (double)bytes / 1048576.0]
						 style:VLTToastStyleSuccess inView:strongSelf.view];
		[strongSelf updateIdleButtonAlpha];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:@"Abbrechen" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *action) {
		__strong typeof(weakSelf) strongSelf = weakSelf;
		if (strongSelf) [strongSelf updateIdleButtonAlpha];
	}]];
	[self presentPopoverFromButton:sheet];
	[self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Notifications

- (void)metricsUpdated:(NSNotification *)notification {
	if (!self.hudView || self.hudView.hidden) return;
	[self.hudView refresh];
}

- (void)configChanged:(NSNotification *)notification {
	if (!self.isViewLoaded) return;
	VLTConfig *config = VLTConfig.sharedConfig;

	BOOL accentChanged = !self.lastAccentHex || [self.lastAccentHex caseInsensitiveCompare:(config.accentHex ?: @"")] != NSOrderedSame;
	if (accentChanged) {
		self.lastAccentHex = [config.accentHex copy] ?: @"#D7FF3F";
		UIColor *accent = VLTTheme.accentColor;
		self.view.tintColor = accent;
		self.view.window.tintColor = accent;
		[self.floatingButton applyTheme];
		[self.hudView applyTheme];
		[self.panelVC applyTheme];
		[VLTTheme notifyThemeChanged];
	}

	if (fabs((CGFloat)config.overlaySize - self.lastOverlaySize) > 0.01) {
		self.lastOverlaySize = (CGFloat)config.overlaySize;
		[self.floatingButton setDiameter:self.lastOverlaySize];
		if (!self.draggingButton) [self positionFloatingButton];
	}

	if (config.hudEnabled != self.lastHUDEnabled) {
		self.lastHUDEnabled = config.hudEnabled;
		self.hudView.hidden = !config.hudEnabled;
		if (config.hudEnabled) {
			if (!self.draggingHUD) [self positionHUD];
			[self.hudView refresh];
		}
	}

	if (fabs((CGFloat)config.floatingX - self.lastFloatingX) > 0.0005 || fabs((CGFloat)config.floatingY - self.lastFloatingY) > 0.0005) {
		self.lastFloatingX = (CGFloat)config.floatingX;
		self.lastFloatingY = (CGFloat)config.floatingY;
		if (!self.draggingButton) [self positionFloatingButton];
	}

	if (fabs((CGFloat)config.hudX - self.lastHUDX) > 0.0005 || fabs((CGFloat)config.hudY - self.lastHUDY) > 0.0005) {
		self.lastHUDX = (CGFloat)config.hudX;
		self.lastHUDY = (CGFloat)config.hudY;
		if (!self.draggingHUD) [self positionHUD];
	}
}

#pragma mark - Keyboard

- (void)applyKeyboardNotification:(NSNotification *)notification overlap:(CGFloat)overlap {
	self.keyboardOverlap = overlap;
	if (!self.panelLoaded) return;
	[self applyPanelConstraints];
	if (!self.panelVisible) return;
	NSTimeInterval duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
	UIViewAnimationCurve curve = [notification.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue];
	if (duration <= 0.001) duration = 0.25;
	[UIView animateWithDuration:duration delay:0 options:(UIViewAnimationOptionAllowUserInteraction | (curve << 16)) animations:^{
		[self.view layoutIfNeeded];
	} completion:nil];
}

- (void)keyboardWillChangeFrame:(NSNotification *)notification {
	CGRect keyboardFrame = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
	CGRect converted = self.view.window ? [self.view.window convertRect:keyboardFrame fromWindow:nil] : keyboardFrame;
	CGFloat overlap = MAX(0.0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(converted));
	if (overlap < 1.0) overlap = 0.0;
	[self applyKeyboardNotification:notification overlap:overlap];
}

- (void)keyboardWillHide:(NSNotification *)notification {
	[self applyKeyboardNotification:notification overlap:0.0];
}

@end

#pragma mark - Overlay controller

@interface VLTOverlayController ()
@property (nonatomic, strong, nullable) VLTWindow *window;
@property (nonatomic, strong, nullable) VLTOverlayRootViewController *rootVC;
@property (nonatomic, assign, readwrite, getter=isAttached) BOOL attached;
@end

@implementation VLTOverlayController

+ (instancetype)shared {
	static VLTOverlayController *instance;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{ instance = [[self alloc] init]; });
	return instance;
}

- (instancetype)init {
	self = [super init];
	if (self) {
		_rootVC = [[VLTOverlayRootViewController alloc] initWithNibName:nil bundle:nil];
	}
	return self;
}

- (BOOL)attachToWindowScene:(UIWindowScene *)scene {
	if (self.attached || !scene) return NO;
	self.attached = YES;
	VLTWindow *window = [[VLTWindow alloc] initWithWindowScene:scene];
	window.frame = scene.coordinateSpace.bounds;
	window.windowLevel = UIWindowLevelAlert + 50.0;
	window.backgroundColor = [UIColor clearColor];
	window.rootViewController = self.rootVC;
	window.hidden = NO;
	self.window = window;
	// Force the root view to load so observers and the HUD are active before the first frame.
	(void)self.rootVC.view;
	return YES;
}

- (BOOL)attachWithFallbackScreen {
	if (self.attached) return NO;
	self.attached = YES;
	VLTWindow *window = [[VLTWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
	window.windowLevel = UIWindowLevelAlert + 50.0;
	window.backgroundColor = [UIColor clearColor];
	window.rootViewController = self.rootVC;
	window.hidden = NO;
	self.window = window;
	(void)self.rootVC.view;
	return YES;
}

@end
