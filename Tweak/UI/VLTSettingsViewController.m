#import "VLTSettingsViewController.h"
#import "VLTConfig.h"
#import "VLTTheme.h"
#import "VLTComponents.h"
#import "VLTLogger.h"
#import "VLTHaptics.h"
#import "VLTToast.h"
#import "Tweak.h"
#import <math.h>

static NSString *const kVLTRepositoryURL = @"https://github.com/epichasan11/Voltage";

@interface VLTSettingsViewController ()
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIStackView *contentStack;

@property (nonatomic, copy) NSArray<NSString *> *accentPresets;
@property (nonatomic, strong) NSMutableArray<VLTSelectionRingButton *> *swatches;

@property (nonatomic, strong) UISlider *overlaySizeSlider;
@property (nonatomic, strong) UILabel *overlaySizeValueLabel;
@property (nonatomic, strong) UISwitch *hudSwitch;

@property (nonatomic, strong) UISwitch *autoApplySwitch;
@property (nonatomic, strong) VLTAccentSegmentedControl *logLevelSegmented;

@property (nonatomic, strong) VLTPillButton *repoButton;
@property (nonatomic, strong) VLTPillButton *resetPositionButton;
@property (nonatomic, strong) VLTPillButton *resetButton;
@property (nonatomic, strong) UILabel *versionLabel;

@property (nonatomic, assign) BOOL isSyncing;
@end

@implementation VLTSettingsViewController

#pragma mark - Helpers

- (UIView *)switchRowWithTitle:(NSString *)title subtitle:(NSString *)subtitle toggle:(UISwitch *)toggle {
	UIStackView *textStack = VLTMakingVerticalStack(2.0);
	[textStack addArrangedSubview:VLTMakingLabel(title, [VLTTheme roundedFontOfSize:14.0 weight:UIFontWeightMedium], VLTTheme.primaryTextColor)];
	if (subtitle.length > 0) {
		[textStack addArrangedSubview:VLTMakingLabel(subtitle, [VLTTheme roundedFontOfSize:11.5 weight:UIFontWeightRegular], VLTTheme.secondaryTextColor)];
	}
	[textStack setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
	UIStackView *row = VLTMakingHorizontalStack(10.0);
	[row addArrangedSubview:textStack];
	[row addArrangedSubview:toggle];
	[toggle setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	[toggle setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	return row;
}

#pragma mark - Lifecycle

- (void)loadView {
	UIView *root = [[UIView alloc] initWithFrame:CGRectZero];
	root.backgroundColor = [UIColor clearColor];
	self.view = root;

	self.accentPresets = [VLTConfig accentPresets];
	self.swatches = [NSMutableArray array];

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

	[self buildAppearanceCard];
	[self buildBehaviorCard];
	[self buildInfoCard];
	[self buildResetCard];
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.tintColor = VLTTheme.accentColor;
	NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
	[center addObserver:self selector:@selector(configChanged:) name:VLTConfigDidChangeNotification object:nil];
	[center addObserver:self selector:@selector(configChanged:) name:VLTConfigDidResetNotification object:nil];
	[center addObserver:self selector:@selector(themeChanged:) name:VLTThemeDidChangeNotification object:nil];
	[self refreshFromConfig];
}

- (void)dealloc {
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Cards

- (void)buildAppearanceCard {
	VLTCardView *card = [[VLTCardView alloc] initWithTitle:@"Darstellung" symbol:@"paintpalette"];
	[card.stack addArrangedSubview:VLTMakingLabel(@"Akzentfarbe", [VLTTheme roundedFontOfSize:13.5 weight:UIFontWeightMedium], VLTTheme.primaryTextColor)];

	UIStackView *swatchRow = VLTMakingHorizontalStack(6.0);
	for (NSUInteger index = 0; index < self.accentPresets.count; index++) {
		NSString *hex = self.accentPresets[index];
		UIColor *color = VLTColorFromHex(hex, VLTTheme.accentColor);
		VLTSelectionRingButton *swatch = [[VLTSelectionRingButton alloc] initWithColor:color];
		swatch.tag = (NSInteger)index;
		[swatch addTarget:self action:@selector(swatchTapped:) forControlEvents:UIControlEventTouchUpInside];
		[swatchRow addArrangedSubview:swatch];
		[self.swatches addObject:swatch];
	}
	[card.stack addArrangedSubview:swatchRow];
	[card.stack addArrangedSubview:VLTMakingHairline()];

	self.overlaySizeValueLabel = VLTMakingLabel(@"", [VLTTheme monoFontOfSize:12.0 weight:UIFontWeightSemibold], VLTTheme.accentColor);
	self.overlaySizeValueLabel.textAlignment = NSTextAlignmentRight;
	UILabel *sizeTitle = VLTMakingLabel(@"Overlay-Größe", [VLTTheme roundedFontOfSize:13.5 weight:UIFontWeightMedium], VLTTheme.primaryTextColor);
	UIStackView *sizeHeader = VLTMakingHorizontalStack(8.0);
	[sizeHeader addArrangedSubview:sizeTitle];
	[sizeHeader addArrangedSubview:self.overlaySizeValueLabel];
	[self.overlaySizeValueLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	[card.stack addArrangedSubview:sizeHeader];

	self.overlaySizeSlider = VLTMakingSlider();
	self.overlaySizeSlider.minimumValue = 44.0;
	self.overlaySizeSlider.maximumValue = 84.0;
	self.overlaySizeSlider.continuous = YES;
	[self.overlaySizeSlider addTarget:self action:@selector(overlaySizeChanged:) forControlEvents:UIControlEventValueChanged];
	[card.stack addArrangedSubview:self.overlaySizeSlider];

	UIStackView *marks = VLTMakingHorizontalStack(4.0);
	[marks addArrangedSubview:VLTMakingLabel(@"44 pt", [VLTTheme roundedFontOfSize:10.0 weight:UIFontWeightMedium], VLTTheme.tertiaryTextColor)];
	UILabel *maxLabel = VLTMakingLabel(@"84 pt", [VLTTheme roundedFontOfSize:10.0 weight:UIFontWeightMedium], VLTTheme.tertiaryTextColor);
	maxLabel.textAlignment = NSTextAlignmentRight;
	[marks addArrangedSubview:maxLabel];
	[card.stack addArrangedSubview:marks];
	[card.stack addArrangedSubview:VLTMakingHairline()];

	self.hudSwitch = VLTMakingSwitch();
	[self.hudSwitch addTarget:self action:@selector(hudSwitchChanged:) forControlEvents:UIControlEventValueChanged];
	[card.stack addArrangedSubview:[self switchRowWithTitle:@"Live-HUD anzeigen"
												  subtitle:@"Schwebendes Widget mit FPS, Frame-Time, RAM, Ping und CPU"
													toggle:self.hudSwitch]];
	[self.contentStack addArrangedSubview:card];
}

- (void)buildBehaviorCard {
	VLTCardView *card = [[VLTCardView alloc] initWithTitle:@"Verhalten" symbol:@"gearshape.2"];
	self.autoApplySwitch = VLTMakingSwitch();
	[self.autoApplySwitch addTarget:self action:@selector(autoApplySwitchChanged:) forControlEvents:UIControlEventValueChanged];
	[card.stack addArrangedSubview:[self switchRowWithTitle:@"Auto-Apply beim App-Start"
												  subtitle:@"Aus: Roblox startet mit Standardwerten, Änderungen im Panel wirken sofort."
													toggle:self.autoApplySwitch]];
	[card.stack addArrangedSubview:VLTMakingHairline()];

	[card.stack addArrangedSubview:VLTMakingLabel(@"Log-Level", [VLTTheme roundedFontOfSize:13.5 weight:UIFontWeightMedium], VLTTheme.primaryTextColor)];
	self.logLevelSegmented = [[VLTAccentSegmentedControl alloc] initWithItems:@[@"Debug", @"Info", @"Warn", @"Fehler"]];
	[self.logLevelSegmented addTarget:self action:@selector(logLevelChanged:) forControlEvents:UIControlEventValueChanged];
	[self.logLevelSegmented.heightAnchor constraintEqualToConstant:34.0].active = YES;
	[card.stack addArrangedSubview:self.logLevelSegmented];
	[card.stack addArrangedSubview:VLTMakingLabel(@"Debug schreibt am meisten. Logs liegen unter Application Support/Voltage/Voltage.log und rotieren bei 512 KB.",
												   [VLTTheme roundedFontOfSize:11.5 weight:UIFontWeightRegular], VLTTheme.secondaryTextColor)];
	[self.contentStack addArrangedSubview:card];
}

- (void)buildInfoCard {
	VLTCardView *card = [[VLTCardView alloc] initWithTitle:@"Info" symbol:@"bolt.fill"];
	UILabel *name = VLTMakingLabel(@"Voltage", [VLTTheme roundedFontOfSize:22.0 weight:UIFontWeightBold], VLTTheme.primaryTextColor);
	[card.stack addArrangedSubview:name];
	self.versionLabel = VLTMakingLabel(VLTFullVersionString(), [VLTTheme monoFontOfSize:12.5 weight:UIFontWeightSemibold], VLTTheme.accentColor);
	[card.stack addArrangedSubview:self.versionLabel];
	[card.stack addArrangedSubview:VLTMakingLabel(@"Performance-Client für Roblox · arm64 · iOS 15+ · Studio-Bridge · UIKit",
												   [VLTTheme roundedFontOfSize:11.5 weight:UIFontWeightRegular], VLTTheme.secondaryTextColor)];
	self.repoButton = [[VLTPillButton alloc] initWithTitle:@"Quellcode auf GitHub" symbol:@"link" style:VLTPillStyleSecondary];
	[self.repoButton addTarget:self action:@selector(repoTapped) forControlEvents:UIControlEventTouchUpInside];
	[card.stack addArrangedSubview:self.repoButton];
	[self.contentStack addArrangedSubview:card];
}

- (void)buildResetCard {
	VLTCardView *card = [[VLTCardView alloc] initWithTitle:@"Zurücksetzen" symbol:@"arrow.counterclockwise"];
	self.resetPositionButton = [[VLTPillButton alloc] initWithTitle:@"Overlay-Position zurücksetzen" symbol:@"scope" style:VLTPillStyleSecondary];
	[self.resetPositionButton addTarget:self action:@selector(resetPositionTapped) forControlEvents:UIControlEventTouchUpInside];
	[card.stack addArrangedSubview:self.resetPositionButton];
	self.resetButton = [[VLTPillButton alloc] initWithTitle:@"Einstellungen zurücksetzen" symbol:@"trash" style:VLTPillStyleDestructive];
	[self.resetButton addTarget:self action:@selector(resetTapped) forControlEvents:UIControlEventTouchUpInside];
	[card.stack addArrangedSubview:self.resetButton];
	[card.stack addArrangedSubview:VLTMakingLabel(@"Setzt Akzentfarbe, Overlay-Größe, HUD, Auto-Apply, Log-Level und Performance-Werte zurück. Scripts, Verlauf und Favoriten bleiben erhalten.",
												   [VLTTheme roundedFontOfSize:11.5 weight:UIFontWeightRegular], VLTTheme.secondaryTextColor)];
	[self.contentStack addArrangedSubview:card];
}

#pragma mark - Sync

- (void)configChanged:(NSNotification *)notification {
	[self refreshFromConfig];
}

- (void)themeChanged:(NSNotification *)notification {
	[self applyTheme];
}

- (void)refreshFromConfig {
	if (!self.isViewLoaded) return;
	VLTConfig *config = VLTConfig.sharedConfig;
	self.isSyncing = YES;
	for (VLTSelectionRingButton *swatch in self.swatches) {
		NSInteger index = swatch.tag;
		BOOL selected = index >= 0 && index < (NSInteger)self.accentPresets.count && [self.accentPresets[index] caseInsensitiveCompare:config.accentHex] == NSOrderedSame;
		[swatch setSelectedRing:selected];
	}
	self.overlaySizeSlider.value = (float)config.overlaySize;
	self.hudSwitch.on = config.hudEnabled;
	self.autoApplySwitch.on = config.autoApply;
	self.logLevelSegmented.selectedSegmentIndex = MAX(0, MIN(3, config.logLevel));
	self.isSyncing = NO;
	[self updateDynamicUI];
}

- (void)updateDynamicUI {
	VLTConfig *config = VLTConfig.sharedConfig;
	self.overlaySizeValueLabel.text = [NSString stringWithFormat:@"%.0f pt", config.overlaySize];
}

- (void)applyTheme {
	if (!self.isViewLoaded) return;
	UIColor *accent = VLTTheme.accentColor;
	self.view.tintColor = accent;
	self.overlaySizeValueLabel.textColor = accent;
	self.versionLabel.textColor = accent;
	self.overlaySizeSlider.minimumTrackTintColor = accent;
	self.hudSwitch.onTintColor = accent;
	self.autoApplySwitch.onTintColor = accent;
	[self refreshFromConfig];
}

#pragma mark - Actions

- (void)swatchTapped:(VLTSelectionRingButton *)sender {
	if (self.isSyncing) return;
	NSInteger index = sender.tag;
	if (index < 0 || index >= (NSInteger)self.accentPresets.count) return;
	VLTConfig *config = VLTConfig.sharedConfig;
	config.accentHex = self.accentPresets[index];
	for (VLTSelectionRingButton *swatch in self.swatches) {
		[swatch setSelectedRing:swatch == sender];
	}
	[config save];
	VLTHapticSelection();
}

- (void)overlaySizeChanged:(UISlider *)sender {
	if (self.isSyncing) return;
	double size = round((double)sender.value / 2.0) * 2.0;
	size = MAX(44.0, MIN(84.0, size));
	[sender setValue:(float)size animated:NO];
	VLTConfig *config = VLTConfig.sharedConfig;
	config.overlaySize = size;
	[self updateDynamicUI];
	[config save];
}

- (void)hudSwitchChanged:(UISwitch *)sender {
	if (self.isSyncing) return;
	VLTConfig *config = VLTConfig.sharedConfig;
	config.hudEnabled = sender.on;
	[config save];
	VLTHapticImpact(UIImpactFeedbackStyleLight);
}

- (void)autoApplySwitchChanged:(UISwitch *)sender {
	if (self.isSyncing) return;
	VLTConfig *config = VLTConfig.sharedConfig;
	config.autoApply = sender.on;
	[config save];
	VLTHapticSelection();
}

- (void)logLevelChanged:(UISegmentedControl *)sender {
	if (self.isSyncing) return;
	NSInteger level = MAX(0, MIN(3, sender.selectedSegmentIndex));
	VLTConfig *config = VLTConfig.sharedConfig;
	config.logLevel = level;
	VLTLogSetLevel((VLTLogLevel)level);
	[config save];
	VLTHapticSelection();
}

- (void)repoTapped {
	NSURL *url = [NSURL URLWithString:kVLTRepositoryURL];
	if (!url) return;
	[[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
}

- (void)resetPositionTapped {
	VLTConfig *config = VLTConfig.sharedConfig;
	VLTConfig *defaults = [VLTConfig defaultProfile];
	config.floatingX = defaults.floatingX;
	config.floatingY = defaults.floatingY;
	config.hudX = defaults.hudX;
	config.hudY = defaults.hudY;
	[config save];
	VLTHapticNotification(UINotificationFeedbackTypeSuccess);
	[VLTToast showMessage:@"Overlay-Position zurückgesetzt" style:VLTToastStyleSuccess inView:self.view.window ?: self.view];
}

- (void)resetTapped {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Einstellungen zurücksetzen?"
																   message:@"Performance-, Darstellungs- und Verhaltenswerte werden auf die Standardwerte gesetzt. Scripts, Verlauf und Favoriten bleiben erhalten."
															preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"Abbrechen" style:UIAlertActionStyleCancel handler:nil]];
	__weak typeof(self) weakSelf = self;
	[alert addAction:[UIAlertAction actionWithTitle:@"Zurücksetzen" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
		__strong typeof(weakSelf) strongSelf = weakSelf;
		if (!strongSelf) return;
		VLTConfig *config = VLTConfig.sharedConfig;
		[config resetToDefaults];
		VLTLogSetLevel((VLTLogLevel)config.logLevel);
		[strongSelf refreshFromConfig];
		VLTHapticNotification(UINotificationFeedbackTypeSuccess);
		[VLTToast showMessage:@"Einstellungen zurückgesetzt" style:VLTToastStyleSuccess inView:strongSelf.view.window ?: strongSelf.view];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

@end
