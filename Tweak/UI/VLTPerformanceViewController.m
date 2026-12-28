#import "VLTPerformanceViewController.h"
#import "VLTConfig.h"
#import "VLTPerformanceEngine.h"
#import "VLTTheme.h"
#import "VLTComponents.h"
#import "VLTHUDView.h"
#import "VLTToast.h"
#import "VLTHaptics.h"
#import <math.h>

@interface VLTPerformanceViewController ()
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIStackView *contentStack;

@property (nonatomic, strong) UISwitch *fpsSwitch;
@property (nonatomic, strong) VLTAccentSegmentedControl *fpsSegmented;
@property (nonatomic, strong) UILabel *fpsInfoLabel;
@property (nonatomic, copy) NSArray<NSNumber *> *fpsOptions;

@property (nonatomic, strong) UISlider *presetSlider;
@property (nonatomic, strong) UILabel *presetValueLabel;
@property (nonatomic, strong) UILabel *presetHintLabel;
@property (nonatomic, strong) UISlider *renderSlider;
@property (nonatomic, strong) UILabel *renderValueLabel;
@property (nonatomic, strong) VLTAccentSegmentedControl *textureSegmented;
@property (nonatomic, strong) UILabel *graphicsOverrideInfo;

@property (nonatomic, strong) UISwitch *networkSwitch;
@property (nonatomic, strong) UISwitch *nagleSwitch;
@property (nonatomic, strong) UISwitch *prioritySwitch;
@property (nonatomic, strong) UISlider *intervalSlider;
@property (nonatomic, strong) UILabel *intervalValueLabel;
@property (nonatomic, copy) NSArray<UIView *> *networkDependentViews;

@property (nonatomic, strong) UISwitch *autoCleanSwitch;
@property (nonatomic, strong) VLTPillButton *cleanButton;
@property (nonatomic, strong) UILabel *cleanResultLabel;
@property (nonatomic, assign) double lastCleanMB;

@property (nonatomic, strong) UISwitch *hudSwitch;
@property (nonatomic, strong) VLTMetricsContentView *hudPreview;

@property (nonatomic, assign) BOOL isSyncing;
@property (nonatomic, copy) NSArray<UILabel *> *accentLabels;
@end

@implementation VLTPerformanceViewController

#pragma mark - Helpers

- (UIView *)switchRowWithTitle:(NSString *)title subtitle:(NSString *)subtitle toggle:(UISwitch *)toggle {
	UIStackView *textStack = VLTMakingVerticalStack(2.0);
	UILabel *titleLabel = VLTMakingLabel(title, [VLTTheme roundedFontOfSize:14.0 weight:UIFontWeightMedium], VLTTheme.primaryTextColor);
	[textStack addArrangedSubview:titleLabel];
	if (subtitle.length > 0) {
		UILabel *subtitleLabel = VLTMakingLabel(subtitle, [VLTTheme roundedFontOfSize:11.5 weight:UIFontWeightRegular], VLTTheme.secondaryTextColor);
		[textStack addArrangedSubview:subtitleLabel];
	}
	[textStack setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
	UIStackView *row = VLTMakingHorizontalStack(10.0);
	[row addArrangedSubview:textStack];
	[row addArrangedSubview:toggle];
	[toggle setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	[toggle setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	return row;
}

- (UIView *)sliderBlockWithTitle:(NSString *)title slider:(UISlider *)slider valueLabel:(UILabel *)valueLabel minText:(NSString *)minText maxText:(NSString *)maxText {
	UIStackView *block = VLTMakingVerticalStack(4.0);
	UILabel *titleLabel = VLTMakingLabel(title, [VLTTheme roundedFontOfSize:13.5 weight:UIFontWeightMedium], VLTTheme.primaryTextColor);
	[titleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
	UIStackView *header = VLTMakingHorizontalStack(8.0);
	[header addArrangedSubview:titleLabel];
	[header addArrangedSubview:valueLabel];
	[valueLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	[block addArrangedSubview:header];
	[block addArrangedSubview:slider];
	UIStackView *marks = VLTMakingHorizontalStack(4.0);
	UILabel *minLabel = VLTMakingLabel(minText, [VLTTheme roundedFontOfSize:10.0 weight:UIFontWeightMedium], VLTTheme.tertiaryTextColor);
	UILabel *maxLabel = VLTMakingLabel(maxText, [VLTTheme roundedFontOfSize:10.0 weight:UIFontWeightMedium], VLTTheme.tertiaryTextColor);
	maxLabel.textAlignment = NSTextAlignmentRight;
	[marks addArrangedSubview:minLabel];
	[marks addArrangedSubview:maxLabel];
	[block addArrangedSubview:marks];
	return block;
}

#pragma mark - Lifecycle

- (void)loadView {
	UIView *root = [[UIView alloc] initWithFrame:CGRectZero];
	root.backgroundColor = [UIColor clearColor];
	self.view = root;

	self.fpsOptions = [VLTConfig fpsCapOptions];
	self.lastCleanMB = -1.0;

	self.scrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
	self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
	self.scrollView.backgroundColor = [UIColor clearColor];
	self.scrollView.alwaysBounceVertical = YES;
	self.scrollView.showsVerticalScrollIndicator = YES;
	self.scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
	[root addSubview:self.scrollView];
	[NSLayoutConstraint activateConstraints:@[
		[self.scrollView.topAnchor constraintEqualToAnchor:root.topAnchor],
		[self.scrollView.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
		[self.scrollView.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
		[self.scrollView.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
	]];

	self.contentStack = VLTMakingVerticalStack(12.0);
	[self.scrollView addSubview:self.contentStack];
	[NSLayoutConstraint activateConstraints:@[
		[self.contentStack.topAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.topAnchor constant:10.0],
		[self.contentStack.leadingAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.leadingAnchor constant:12.0],
		[self.contentStack.trailingAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.trailingAnchor constant:-12.0],
		[self.contentStack.bottomAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.bottomAnchor constant:-22.0],
		[self.contentStack.widthAnchor constraintEqualToAnchor:self.scrollView.frameLayoutGuide.widthAnchor constant:-24.0],
	]];

	[self buildFPSCard];
	[self buildGraphicsCard];
	[self buildNetworkCard];
	[self buildMemoryCard];
	[self buildHUDCard];
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.tintColor = VLTTheme.accentColor;
	NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
	[center addObserver:self selector:@selector(configChanged:) name:VLTConfigDidChangeNotification object:nil];
	[center addObserver:self selector:@selector(configChanged:) name:VLTConfigDidResetNotification object:nil];
	[center addObserver:self selector:@selector(themeChanged:) name:VLTThemeDidChangeNotification object:nil];
	[center addObserver:self selector:@selector(metricsUpdated:) name:VLTMetricsDidUpdateNotification object:nil];
	[self refreshFromConfig];
}

- (void)dealloc {
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Cards

- (void)buildFPSCard {
	VLTCardView *card = [[VLTCardView alloc] initWithTitle:@"FPS-Unlocker" symbol:@"speedometer"];
	self.fpsSwitch = VLTMakingSwitch();
	[self.fpsSwitch addTarget:self action:@selector(fpsSwitchChanged:) forControlEvents:UIControlEventValueChanged];
	[card.stack addArrangedSubview:[self switchRowWithTitle:@"FPS-Cap überschreiben"
												  subtitle:@"CADisplayLink von Roblox auf den Zielwert setzen"
													toggle:self.fpsSwitch]];

	NSMutableArray<NSString *> *titles = [NSMutableArray array];
	for (NSNumber *option in self.fpsOptions) [titles addObject:[NSString stringWithFormat:@"%@", option]];
	self.fpsSegmented = [[VLTAccentSegmentedControl alloc] initWithItems:titles];
	[self.fpsSegmented addTarget:self action:@selector(fpsSegmentChanged:) forControlEvents:UIControlEventValueChanged];
	[self.fpsSegmented.heightAnchor constraintEqualToConstant:34.0].active = YES;
	[card.stack addArrangedSubview:self.fpsSegmented];

	self.fpsInfoLabel = VLTMakingLabel(@"", [VLTTheme roundedFontOfSize:11.5 weight:UIFontWeightRegular], VLTTheme.secondaryTextColor);
	[card.stack addArrangedSubview:self.fpsInfoLabel];
	[self.contentStack addArrangedSubview:card];
}

- (void)buildGraphicsCard {
	VLTCardView *card = [[VLTCardView alloc] initWithTitle:@"Grafik-Preset" symbol:@"sparkles"];
	self.presetValueLabel = VLTMakingLabel(@"", [VLTTheme monoFontOfSize:12.0 weight:UIFontWeightSemibold], VLTTheme.accentColor);
	self.presetValueLabel.textAlignment = NSTextAlignmentRight;
	self.presetSlider = VLTMakingSlider();
	self.presetSlider.minimumValue = 0.0;
	self.presetSlider.maximumValue = 4.0;
	self.presetSlider.continuous = YES;
	[self.presetSlider addTarget:self action:@selector(presetSliderChanged:) forControlEvents:UIControlEventValueChanged];
	[card.stack addArrangedSubview:[self sliderBlockWithTitle:@"Qualitätsstufe"
													   slider:self.presetSlider
												   valueLabel:self.presetValueLabel
													  minText:@"Niedrig"
													  maxText:@"Ultra"]];
	self.presetHintLabel = VLTMakingLabel(@"", [VLTTheme roundedFontOfSize:11.5 weight:UIFontWeightRegular], VLTTheme.secondaryTextColor);
	[card.stack addArrangedSubview:self.presetHintLabel];
	[card.stack addArrangedSubview:VLTMakingHairline()];

	self.renderValueLabel = VLTMakingLabel(@"", [VLTTheme monoFontOfSize:12.0 weight:UIFontWeightSemibold], VLTTheme.accentColor);
	self.renderValueLabel.textAlignment = NSTextAlignmentRight;
	self.renderSlider = VLTMakingSlider();
	self.renderSlider.minimumValue = 0.0;
	self.renderSlider.maximumValue = 1.0;
	self.renderSlider.continuous = YES;
	[self.renderSlider addTarget:self action:@selector(renderSliderChanged:) forControlEvents:UIControlEventValueChanged];
	[card.stack addArrangedSubview:[self sliderBlockWithTitle:@"Render-Distanz"
													   slider:self.renderSlider
												   valueLabel:self.renderValueLabel
													  minText:@"128 Studs"
													  maxText:@"1024 Studs"]];

	UILabel *textureTitle = VLTMakingLabel(@"Textur-Qualität", [VLTTheme roundedFontOfSize:13.5 weight:UIFontWeightMedium], VLTTheme.primaryTextColor);
	[card.stack addArrangedSubview:textureTitle];
	self.textureSegmented = [[VLTAccentSegmentedControl alloc] initWithItems:@[@"Niedrig", @"Mittel", @"Hoch", @"Ultra"]];
	[self.textureSegmented addTarget:self action:@selector(textureSegmentChanged:) forControlEvents:UIControlEventValueChanged];
	[self.textureSegmented.heightAnchor constraintEqualToConstant:32.0].active = YES;
	[card.stack addArrangedSubview:self.textureSegmented];

	self.graphicsOverrideInfo = VLTMakingLabel(@"", [VLTTheme roundedFontOfSize:11.5 weight:UIFontWeightRegular], VLTTheme.secondaryTextColor);
	[card.stack addArrangedSubview:self.graphicsOverrideInfo];
	[self.contentStack addArrangedSubview:card];
}

- (void)buildNetworkCard {
	VLTCardView *card = [[VLTCardView alloc] initWithTitle:@"Ping & Netzwerk" symbol:@"wifi"];
	self.networkSwitch = VLTMakingSwitch();
	[self.networkSwitch addTarget:self action:@selector(networkSwitchChanged:) forControlEvents:UIControlEventValueChanged];
	[card.stack addArrangedSubview:[self switchRowWithTitle:@"Optimierung aktiv"
												  subtitle:@"Sockets, Requests und Priorisierung anpassen"
													toggle:self.networkSwitch]];
	[card.stack addArrangedSubview:VLTMakingHairline()];

	self.nagleSwitch = VLTMakingSwitch();
	[self.nagleSwitch addTarget:self action:@selector(nagleSwitchChanged:) forControlEvents:UIControlEventValueChanged];
	UIView *nagleRow = [self switchRowWithTitle:@"Nagle deaktivieren"
									  subtitle:@"TCP_NODELAY für neue TCP-Streams"
										toggle:self.nagleSwitch];
	[card.stack addArrangedSubview:nagleRow];

	self.prioritySwitch = VLTMakingSwitch();
	[self.prioritySwitch addTarget:self action:@selector(prioritySwitchChanged:) forControlEvents:UIControlEventValueChanged];
	UIView *priorityRow = [self switchRowWithTitle:@"Pakete priorisieren"
										 subtitle:@"IP_TOS Low Delay + Throughput"
										   toggle:self.prioritySwitch];
	[card.stack addArrangedSubview:priorityRow];

	self.intervalValueLabel = VLTMakingLabel(@"", [VLTTheme monoFontOfSize:12.0 weight:UIFontWeightSemibold], VLTTheme.accentColor);
	self.intervalValueLabel.textAlignment = NSTextAlignmentRight;
	self.intervalSlider = VLTMakingSlider();
	self.intervalSlider.minimumValue = 100.0;
	self.intervalSlider.maximumValue = 2000.0;
	self.intervalSlider.continuous = YES;
	[self.intervalSlider addTarget:self action:@selector(intervalSliderChanged:) forControlEvents:UIControlEventValueChanged];
	UIView *intervalBlock = [self sliderBlockWithTitle:@"Request-Intervall"
												slider:self.intervalSlider
											valueLabel:self.intervalValueLabel
											   minText:@"100 ms"
											   maxText:@"2000 ms"];
	[card.stack addArrangedSubview:intervalBlock];

	UILabel *note = VLTMakingLabel(@"Wirkt auf neue Verbindungen und Requests: kürzere Timeouts, HTTP-Pipelining und Socket-Optionen. Bestehende Verbindungen behalten ihre Einstellungen.",
								   [VLTTheme roundedFontOfSize:11.5 weight:UIFontWeightRegular], VLTTheme.secondaryTextColor);
	[card.stack addArrangedSubview:note];
	self.networkDependentViews = @[nagleRow, priorityRow, intervalBlock];
	[self.contentStack addArrangedSubview:card];
}

- (void)buildMemoryCard {
	VLTCardView *card = [[VLTCardView alloc] initWithTitle:@"Memory-Cleaner" symbol:@"memorychip"];
	self.autoCleanSwitch = VLTMakingSwitch();
	[self.autoCleanSwitch addTarget:self action:@selector(autoCleanSwitchChanged:) forControlEvents:UIControlEventValueChanged];
	[card.stack addArrangedSubview:[self switchRowWithTitle:@"Automatisch bei Speicherdruck"
												  subtitle:@"Bereinigt zusätzlich, wenn der Speicherbedarf 65 % erreicht"
													toggle:self.autoCleanSwitch]];
	self.cleanButton = [[VLTPillButton alloc] initWithTitle:@"Jetzt bereinigen" symbol:@"sparkles" style:VLTPillStyleSecondary];
	[self.cleanButton addTarget:self action:@selector(cleanTapped) forControlEvents:UIControlEventTouchUpInside];
	[self.cleanButton.heightAnchor constraintGreaterThanOrEqualToConstant:38.0].active = YES;
	[card.stack addArrangedSubview:self.cleanButton];
	self.cleanResultLabel = VLTMakingLabel(@"", [VLTTheme roundedFontOfSize:11.5 weight:UIFontWeightMedium], VLTTheme.secondaryTextColor);
	[card.stack addArrangedSubview:self.cleanResultLabel];
	[self.contentStack addArrangedSubview:card];
}

- (void)buildHUDCard {
	VLTCardView *card = [[VLTCardView alloc] initWithTitle:@"Live-HUD" symbol:@"rectangle.topthird.inset.filled"];
	self.hudSwitch = VLTMakingSwitch();
	[self.hudSwitch addTarget:self action:@selector(hudSwitchChanged:) forControlEvents:UIControlEventValueChanged];
	[card.stack addArrangedSubview:[self switchRowWithTitle:@"HUD anzeigen"
												  subtitle:@"Schwebendes Widget mit FPS, Frame-Time, RAM, Ping und CPU"
													toggle:self.hudSwitch]];

	UIView *previewBackdrop = [[UIView alloc] init];
	previewBackdrop.translatesAutoresizingMaskIntoConstraints = NO;
	previewBackdrop.backgroundColor = [UIColor colorWithWhite:0.02 alpha:0.45];
	previewBackdrop.layer.cornerRadius = 16.0;
	previewBackdrop.layer.cornerCurve = kCACornerCurveContinuous;
	previewBackdrop.layer.borderWidth = 1.0;
	previewBackdrop.layer.borderColor = VLTTheme.cardBorderColor.CGColor;
	self.hudPreview = [[VLTMetricsContentView alloc] initWithFrame:CGRectZero];
	[previewBackdrop addSubview:self.hudPreview];
	[NSLayoutConstraint activateConstraints:@[
		[self.hudPreview.topAnchor constraintEqualToAnchor:previewBackdrop.topAnchor constant:16.0],
		[self.hudPreview.leadingAnchor constraintEqualToAnchor:previewBackdrop.leadingAnchor constant:16.0],
		[self.hudPreview.trailingAnchor constraintEqualToAnchor:previewBackdrop.trailingAnchor constant:-16.0],
		[self.hudPreview.bottomAnchor constraintEqualToAnchor:previewBackdrop.bottomAnchor constant:-16.0],
	]];
	[card.stack addArrangedSubview:previewBackdrop];
	UILabel *hint = VLTMakingLabel(@"Das Widget lässt sich frei verschieben und rastet an den Displayrändern ein. Die Position wird gespeichert.",
								   [VLTTheme roundedFontOfSize:11.5 weight:UIFontWeightRegular], VLTTheme.secondaryTextColor);
	[card.stack addArrangedSubview:hint];
	[self.contentStack addArrangedSubview:card];
}

#pragma mark - Config sync

- (void)configChanged:(NSNotification *)notification {
	[self refreshFromConfig];
}

- (void)refreshFromConfig {
	if (!self.isViewLoaded) return;
	VLTConfig *config = VLTConfig.sharedConfig;
	self.isSyncing = YES;
	self.fpsSwitch.on = config.fpsUnlockEnabled;
	NSInteger fpsIndex = [self.fpsOptions indexOfObject:@(config.fpsCap)];
	self.fpsSegmented.selectedSegmentIndex = fpsIndex == NSNotFound ? 1 : fpsIndex;
	self.presetSlider.value = (float)config.graphicsPreset;
	self.renderSlider.value = (float)config.renderDistance;
	self.textureSegmented.selectedSegmentIndex = MAX(0, MIN(3, config.textureQuality));
	self.networkSwitch.on = config.networkOptimizationEnabled;
	self.nagleSwitch.on = config.disableNagle;
	self.prioritySwitch.on = config.prioritizePackets;
	self.intervalSlider.value = (float)config.networkIntervalMs;
	self.autoCleanSwitch.on = config.autoMemoryClean;
	self.hudSwitch.on = config.hudEnabled;
	self.isSyncing = NO;
	[self updateDynamicUI];
	[self.hudPreview refresh];
}

- (void)updateDynamicUI {
	VLTConfig *config = VLTConfig.sharedConfig;
	self.fpsInfoLabel.text = config.fpsUnlockEnabled
		? [NSString stringWithFormat:@"Cap-Override aktiv: %ld Hz als Ziel für CADisplayLink. Die physische Bildschirmgrenze bleibt erhalten.", (long)config.fpsCap]
		: @"Deaktiviert – Roblox und iOS verwalten die Bildwiederholrate.";
	self.fpsSegmented.enabled = config.fpsUnlockEnabled;
	self.fpsSegmented.alpha = config.fpsUnlockEnabled ? 1.0 : 0.42;

	self.presetValueLabel.text = config.graphicsPresetName;
	if (config.graphicsPreset == 4) {
		self.presetHintLabel.text = @"Ultra entspricht dem Roblox-Standard: Voltage entfernt seine Grafik-Overrides.";
	} else {
		self.presetHintLabel.text = [NSString stringWithFormat:@"Overrides aktiv: Render-Auflösung ×%.2f, MSAA-Stufe %ld, FastFlags in ClientAppSettings.json.",
									 [config renderScale], (long)config.graphicsPreset];
	}
	self.renderValueLabel.text = [NSString stringWithFormat:@"%ld Studs (%ld %%)",
								  (long)config.renderDistanceStuds, (long)lround(config.renderDistance * 100.0)];
	BOOL graphicsEditable = config.graphicsPreset != 4;
	self.renderSlider.enabled = graphicsEditable;
	self.renderSlider.alpha = graphicsEditable ? 1.0 : 0.42;
	self.textureSegmented.enabled = graphicsEditable;
	self.textureSegmented.alpha = graphicsEditable ? 1.0 : 0.42;
	self.graphicsOverrideInfo.text = graphicsEditable
		? [NSString stringWithFormat:@"Texturen: %@. Änderungen werden sofort auf neue und vorhandene Metal-Layer angewendet.", config.textureQualityName]
		: @"Wähle ein Preset unter Ultra, um Render-Distanz und Texturen zu überschreiben.";

	self.intervalValueLabel.text = [NSString stringWithFormat:@"%ld ms", (long)config.networkIntervalMs];
	BOOL networkOn = config.networkOptimizationEnabled;
	for (UIView *view in self.networkDependentViews) {
		view.alpha = networkOn ? 1.0 : 0.42;
	}
	self.nagleSwitch.enabled = networkOn;
	self.prioritySwitch.enabled = networkOn;
	self.intervalSlider.enabled = networkOn;

	if (self.lastCleanMB >= 0.0) {
		self.cleanResultLabel.text = [NSString stringWithFormat:@"Zuletzt frei: %.1f MB • Insgesamt: %.1f MB",
									  self.lastCleanMB, (double)[VLTPerformanceEngine shared].reclaimedBytesTotal / 1048576.0];
	} else {
		self.cleanResultLabel.text = [NSString stringWithFormat:@"Insgesamt bereinigt: %.1f MB",
									  (double)[VLTPerformanceEngine shared].reclaimedBytesTotal / 1048576.0];
	}
}

- (void)applyTheme {
	UIColor *accent = VLTTheme.accentColor;
	self.view.tintColor = accent;
	UIColor *accentText = VLTTheme.accentColor;
	for (UILabel *label in @[self.presetValueLabel, self.renderValueLabel, self.intervalValueLabel]) {
		label.textColor = accentText;
	}
	NSArray<UISwitch *> *switches = @[self.fpsSwitch, self.networkSwitch, self.nagleSwitch, self.prioritySwitch, self.autoCleanSwitch, self.hudSwitch];
	for (UISwitch *toggle in switches) toggle.onTintColor = accent;
	NSArray<UISlider *> *sliders = @[self.presetSlider, self.renderSlider, self.intervalSlider];
	for (UISlider *slider in sliders) slider.minimumTrackTintColor = accent;
	[self.hudPreview applyTheme];
	[self refreshFromConfig];
}

- (void)themeChanged:(NSNotification *)notification {
	[self applyTheme];
}

- (void)metricsUpdated:(NSNotification *)notification {
	if (!self.isViewLoaded) return;
	[self.hudPreview refresh];
}

#pragma mark - Actions

- (void)fpsSwitchChanged:(UISwitch *)sender {
	if (self.isSyncing) return;
	VLTConfig *config = VLTConfig.sharedConfig;
	config.fpsUnlockEnabled = sender.on;
	[self updateDynamicUI];
	[config save];
	VLTHapticImpact(UIImpactFeedbackStyleLight);
}

- (void)fpsSegmentChanged:(UISegmentedControl *)sender {
	if (self.isSyncing) return;
	NSInteger index = sender.selectedSegmentIndex;
	if (index < 0 || index >= (NSInteger)self.fpsOptions.count) return;
	VLTConfig *config = VLTConfig.sharedConfig;
	config.fpsCap = self.fpsOptions[index].integerValue;
	[self updateDynamicUI];
	[config save];
	VLTHapticSelection();
}

- (void)presetSliderChanged:(UISlider *)sender {
	if (self.isSyncing) return;
	NSInteger preset = (NSInteger)llround((double)sender.value);
	preset = MAX(0, MIN(4, preset));
	VLTConfig *config = VLTConfig.sharedConfig;
	if (preset == config.graphicsPreset) {
		// Snap the thumb to the nearest detent even when the index did not change.
		[sender setValue:(float)preset animated:NO];
		return;
	}
	[self applyPreset:preset];
}

- (void)presetSteppedBy:(NSInteger)preset {
	[self applyPreset:MAX(0, MIN(4, preset))];
}

- (void)applyPreset:(NSInteger)preset {
	VLTConfig *config = VLTConfig.sharedConfig;
	config.graphicsPreset = preset;
	if (preset == 4) {
		config.renderDistance = 1.0;
		config.textureQuality = 3;
	}
	self.isSyncing = YES;
	self.presetSlider.value = (float)preset;
	self.renderSlider.value = (float)config.renderDistance;
	self.textureSegmented.selectedSegmentIndex = MAX(0, MIN(3, config.textureQuality));
	[self updateDynamicUI];
	self.isSyncing = NO;
	[config save];
	VLTHapticSelection();
}

- (void)renderSliderChanged:(UISlider *)sender {
	if (self.isSyncing) return;
	VLTConfig *config = VLTConfig.sharedConfig;
	config.renderDistance = MAX(0.0, MIN(1.0, (double)sender.value));
	[self updateDynamicUI];
	[config save];
}

- (void)textureSegmentChanged:(UISegmentedControl *)sender {
	if (self.isSyncing) return;
	VLTConfig *config = VLTConfig.sharedConfig;
	config.textureQuality = MAX(0, MIN(3, sender.selectedSegmentIndex));
	[self updateDynamicUI];
	[config save];
	VLTHapticSelection();
}

- (void)networkSwitchChanged:(UISwitch *)sender {
	if (self.isSyncing) return;
	VLTConfig *config = VLTConfig.sharedConfig;
	config.networkOptimizationEnabled = sender.on;
	[self updateDynamicUI];
	[config save];
	VLTHapticImpact(UIImpactFeedbackStyleLight);
}

- (void)nagleSwitchChanged:(UISwitch *)sender {
	if (self.isSyncing) return;
	VLTConfig *config = VLTConfig.sharedConfig;
	config.disableNagle = sender.on;
	[config save];
	VLTHapticSelection();
}

- (void)prioritySwitchChanged:(UISwitch *)sender {
	if (self.isSyncing) return;
	VLTConfig *config = VLTConfig.sharedConfig;
	config.prioritizePackets = sender.on;
	[config save];
	VLTHapticSelection();
}

- (void)intervalSliderChanged:(UISlider *)sender {
	if (self.isSyncing) return;
	NSInteger ms = (NSInteger)llround((double)sender.value / 50.0) * 50;
	ms = MAX(100, MIN(2000, ms));
	[sender setValue:(float)ms animated:NO];
	VLTConfig *config = VLTConfig.sharedConfig;
	config.networkIntervalMs = ms;
	[self updateDynamicUI];
	[config save];
}

- (void)autoCleanSwitchChanged:(UISwitch *)sender {
	if (self.isSyncing) return;
	VLTConfig *config = VLTConfig.sharedConfig;
	config.autoMemoryClean = sender.on;
	[config save];
	VLTHapticSelection();
}

- (void)cleanTapped {
	VLTHapticImpact(UIImpactFeedbackStyleMedium);
	NSInteger bytes = [[VLTPerformanceEngine shared] cleanMemory];
	self.lastCleanMB = (double)bytes / 1048576.0;
	[self updateDynamicUI];
	NSString *message = [NSString stringWithFormat:@"Speicher bereinigt: %.1f MB freigegeben", self.lastCleanMB];
	[VLTToast showMessage:message style:VLTToastStyleSuccess inView:self.view.window ?: self.view];
}

- (void)hudSwitchChanged:(UISwitch *)sender {
	if (self.isSyncing) return;
	VLTConfig *config = VLTConfig.sharedConfig;
	config.hudEnabled = sender.on;
	[config save];
	VLTHapticImpact(UIImpactFeedbackStyleLight);
}

@end
