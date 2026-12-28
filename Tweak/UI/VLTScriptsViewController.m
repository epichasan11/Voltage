#import "VLTScriptsViewController.h"
#import "VLTScriptStore.h"
#import "VLTScriptEngine.h"
#import "VLTLuaEditorView.h"
#import "VLTConfig.h"
#import "VLTTheme.h"
#import "VLTComponents.h"
#import "VLTHaptics.h"
#import "VLTToast.h"
#import <math.h>

static NSString *const kScriptCellID = @"VLTScriptCell";
static NSString *const kHistoryCellID = @"VLTHistoryCell";
static NSString *const kConsoleCellID = @"VLTConsoleCell";

#pragma mark - VLTEmptyStateView

@interface VLTEmptyStateView : UIView
@property (nonatomic, strong) UILabel *titleLabel;
- (instancetype)initWithText:(NSString *)text;
@end

@implementation VLTEmptyStateView

- (instancetype)initWithText:(NSString *)text {
	self = [super initWithFrame:CGRectZero];
	if (self) {
		_titleLabel = [[UILabel alloc] init];
		_titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
		_titleLabel.font = [VLTTheme roundedFontOfSize:13.0 weight:UIFontWeightMedium];
		_titleLabel.textColor = VLTTheme.secondaryTextColor;
		_titleLabel.numberOfLines = 0;
		_titleLabel.textAlignment = NSTextAlignmentCenter;
		_titleLabel.text = text;
		[self addSubview:_titleLabel];
		[NSLayoutConstraint activateConstraints:@[
			[_titleLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
			[_titleLabel.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
			[_titleLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:24.0],
			[_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-24.0],
		]];
	}
	return self;
}

@end

#pragma mark - VLTScriptCell

@interface VLTScriptCell : UITableViewCell
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UIButton *favoriteButton;
@property (nonatomic, strong) UIButton *autoButton;
@property (nonatomic, copy, nullable) void (^onFavorite)(void);
@property (nonatomic, copy, nullable) void (^onAuto)(void);
- (void)configureWithScript:(VLTScript *)script autoExec:(BOOL)autoExec;
@end

@implementation VLTScriptCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
	self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
	if (self) {
		self.backgroundColor = [UIColor clearColor];
		self.contentView.backgroundColor = [UIColor clearColor];
		UIView *selected = [[UIView alloc] init];
		selected.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
		selected.layer.cornerRadius = 12.0;
		selected.layer.cornerCurve = kCACornerCurveContinuous;
		self.selectedBackgroundView = selected;

		_nameLabel = VLTMakingLabel(@"", [VLTTheme roundedFontOfSize:14.5 weight:UIFontWeightSemibold], VLTTheme.primaryTextColor);
		_nameLabel.numberOfLines = 1;
		_nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
		_detailLabel = VLTMakingLabel(@"", [VLTTheme roundedFontOfSize:11.5 weight:UIFontWeightRegular], VLTTheme.secondaryTextColor);
		_detailLabel.numberOfLines = 1;
		_detailLabel.lineBreakMode = NSLineBreakByTruncatingTail;
		[ self.contentView addSubview:_nameLabel];
		[self.contentView addSubview:_detailLabel];

		_autoButton = [UIButton buttonWithType:UIButtonTypeSystem];
		_autoButton.translatesAutoresizingMaskIntoConstraints = NO;
		[_autoButton setTitle:@"Auto" forState:UIControlStateNormal];
		_autoButton.titleLabel.font = [VLTTheme roundedFontOfSize:10.0 weight:UIFontWeightBold];
		_autoButton.layer.cornerRadius = 8.0;
		_autoButton.layer.cornerCurve = kCACornerCurveContinuous;
		_autoButton.accessibilityLabel = @"Auto-Execute umschalten";
		[_autoButton addTarget:self action:@selector(autoTapped) forControlEvents:UIControlEventTouchUpInside];

		_favoriteButton = [UIButton buttonWithType:UIButtonTypeSystem];
		_favoriteButton.translatesAutoresizingMaskIntoConstraints = NO;
		_favoriteButton.accessibilityLabel = @"Favorit umschalten";
		[_favoriteButton addTarget:self action:@selector(favoriteTapped) forControlEvents:UIControlEventTouchUpInside];

		UIStackView *buttons = VLTMakingHorizontalStack(4.0);
		[buttons addArrangedSubview:_autoButton];
		[buttons addArrangedSubview:_favoriteButton];
		[self.contentView addSubview:buttons];

		[NSLayoutConstraint activateConstraints:@[
			[_autoButton.widthAnchor constraintEqualToConstant:44.0],
			[_autoButton.heightAnchor constraintEqualToConstant:26.0],
			[_favoriteButton.widthAnchor constraintEqualToConstant:30.0],
			[_favoriteButton.heightAnchor constraintEqualToConstant:30.0],
			[buttons.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-12.0],
			[buttons.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
			[_nameLabel.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:14.0],
			[_nameLabel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:11.0],
			[_nameLabel.trailingAnchor constraintLessThanOrEqualToAnchor:buttons.leadingAnchor constant:-8.0],
			[_detailLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
			[_detailLabel.topAnchor constraintEqualToAnchor:_nameLabel.bottomAnchor constant:3.0],
			[_detailLabel.trailingAnchor constraintLessThanOrEqualToAnchor:buttons.leadingAnchor constant:-8.0],
		]];
	}
	return self;
}

- (void)configureWithScript:(VLTScript *)script autoExec:(BOOL)autoExec {
	self.nameLabel.text = script.name;
	NSString *detail = @"Ohne Tags";
	if (script.tags.count > 0) {
		NSMutableArray<NSString *> *tagStrings = [NSMutableArray array];
		for (NSString *tag in script.tags) [tagStrings addObject:[@"#" stringByAppendingString:tag]];
		detail = [tagStrings componentsJoinedByString:@"  "];
	}
	self.detailLabel.text = detail;

	UIColor *accent = VLTTheme.accentColor;
	UIImageSymbolConfiguration *starConfig = [UIImageSymbolConfiguration configurationWithPointSize:16.0 weight:UIImageSymbolWeightSemibold];
	[self.favoriteButton setImage:[UIImage systemImageNamed:(script.favorite ? @"star.fill" : @"star") withConfiguration:starConfig] forState:UIControlStateNormal];
	self.favoriteButton.tintColor = script.favorite ? accent : VLTTheme.tertiaryTextColor;

	if (autoExec) {
		self.autoButton.backgroundColor = accent;
		[self.autoButton setTitleColor:VLTTheme.accentTextColor forState:UIControlStateNormal];
		self.autoButton.layer.borderWidth = 0.0;
		self.autoButton.layer.borderColor = [UIColor clearColor].CGColor;
	} else {
		self.autoButton.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
		[self.autoButton setTitleColor:VLTTheme.secondaryTextColor forState:UIControlStateNormal];
		self.autoButton.layer.borderWidth = 1.0;
		self.autoButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
	}
}

- (void)favoriteTapped {
	if (self.onFavorite) self.onFavorite();
}

- (void)autoTapped {
	if (self.onAuto) self.onAuto();
}

@end

#pragma mark - VLTHistoryCell

@interface VLTHistoryCell : UITableViewCell
@property (nonatomic, strong) UIImageView *statusView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *metaLabel;
@property (nonatomic, strong) UILabel *messageLabel;
- (void)configureWithRun:(VLTRunRecord *)run;
@end

@implementation VLTHistoryCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
	self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
	if (self) {
		self.backgroundColor = [UIColor clearColor];
		self.contentView.backgroundColor = [UIColor clearColor];
		self.selectionStyle = UITableViewCellSelectionStyleNone;
		_statusView = [[UIImageView alloc] init];
		_statusView.translatesAutoresizingMaskIntoConstraints = NO;
		_statusView.contentMode = UIViewContentModeScaleAspectFit;
		[self.contentView addSubview:_statusView];
		_nameLabel = VLTMakingLabel(@"", [VLTTheme roundedFontOfSize:14.0 weight:UIFontWeightSemibold], VLTTheme.primaryTextColor);
		_nameLabel.numberOfLines = 1;
		_metaLabel = VLTMakingLabel(@"", [VLTTheme monoFontOfSize:10.5 weight:UIFontWeightRegular], VLTTheme.secondaryTextColor);
		_metaLabel.numberOfLines = 1;
		_messageLabel = VLTMakingLabel(@"", [VLTTheme roundedFontOfSize:11.5 weight:UIFontWeightRegular], VLTTheme.secondaryTextColor);
		_messageLabel.numberOfLines = 2;
		[self.contentView addSubview:_nameLabel];
		[self.contentView addSubview:_metaLabel];
		[self.contentView addSubview:_messageLabel];
		[NSLayoutConstraint activateConstraints:@[
			[_statusView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:14.0],
			[_statusView.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:13.0],
			[_statusView.widthAnchor constraintEqualToConstant:18.0],
			[_statusView.heightAnchor constraintEqualToConstant:18.0],
			[_nameLabel.leadingAnchor constraintEqualToAnchor:_statusView.trailingAnchor constant:8.0],
			[_nameLabel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:10.0],
			[_nameLabel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-14.0],
			[_metaLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
			[_metaLabel.topAnchor constraintEqualToAnchor:_nameLabel.bottomAnchor constant:2.0],
			[_metaLabel.trailingAnchor constraintEqualToAnchor:_nameLabel.trailingAnchor],
			[_messageLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
			[_messageLabel.topAnchor constraintEqualToAnchor:_metaLabel.bottomAnchor constant:3.0],
			[_messageLabel.trailingAnchor constraintEqualToAnchor:_nameLabel.trailingAnchor],
			[_messageLabel.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-10.0],
		]];
	}
	return self;
}

- (void)configureWithRun:(VLTRunRecord *)run {
	UIColor *tint = run.success ? VLTTheme.successColor : VLTTheme.errorColor;
	NSString *symbol = run.success ? @"checkmark.circle.fill" : @"xmark.octagon.fill";
	self.statusView.image = [UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:16.0 weight:UIImageSymbolWeightSemibold]];
	self.statusView.tintColor = tint;
	self.nameLabel.text = run.name;

	static NSDateFormatter *timeFormatter;
	static NSDateFormatter *dateFormatter;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		timeFormatter = [[NSDateFormatter alloc] init];
		timeFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
		timeFormatter.dateFormat = @"HH:mm:ss";
		dateFormatter = [[NSDateFormatter alloc] init];
		dateFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
		dateFormatter.dateFormat = @"dd.MM. HH:mm";
	});
	NSDate *date = [NSDate dateWithTimeIntervalSince1970:run.date];
	NSString *stamp = [[NSCalendar currentCalendar] isDateInToday:date] ? [timeFormatter stringFromDate:date] : [dateFormatter stringFromDate:date];
	self.metaLabel.text = [NSString stringWithFormat:@"%@ · %.1f ms", stamp ?: @"", run.durationMs];
	self.messageLabel.text = run.success ? @"Erfolgreich abgeschlossen" : (run.message.length > 0 ? run.message : @"Fehlgeschlagen");
	self.messageLabel.textColor = run.success ? VLTTheme.secondaryTextColor : [VLTTheme.errorColor colorWithAlphaComponent:0.92];
}

@end

#pragma mark - VLTConsoleCell

@interface VLTConsoleCell : UITableViewCell
@property (nonatomic, strong) UILabel *entryLabel;
- (void)configureWithEntry:(VLTConsoleEntry *)entry;
@end

@implementation VLTConsoleCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
	self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
	if (self) {
		self.backgroundColor = [UIColor clearColor];
		self.contentView.backgroundColor = [UIColor clearColor];
		self.selectionStyle = UITableViewCellSelectionStyleNone;
		_entryLabel = VLTMakingLabel(@"", [VLTTheme monoFontOfSize:11.5 weight:UIFontWeightRegular], VLTTheme.primaryTextColor);
		_entryLabel.numberOfLines = 0;
		_entryLabel.lineBreakMode = NSLineBreakByWordWrapping;
		[self.contentView addSubview:_entryLabel];
		[NSLayoutConstraint activateConstraints:@[
			[_entryLabel.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:12.0],
			[_entryLabel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-12.0],
			[_entryLabel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:4.0],
			[_entryLabel.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-4.0],
		]];
	}
	return self;
}

- (void)configureWithEntry:(VLTConsoleEntry *)entry {
	static NSDateFormatter *consoleFormatter;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		consoleFormatter = [[NSDateFormatter alloc] init];
		consoleFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
		consoleFormatter.dateFormat = @"HH:mm:ss";
	});
	UIColor *messageColor = [UIColor colorWithWhite:0.94 alpha:1.0];
	UIFont *messageFont = [VLTTheme monoFontOfSize:11.5 weight:UIFontWeightRegular];
	switch (entry.level) {
		case VLTConsoleLevelCommand:
			messageColor = VLTTheme.accentColor;
			messageFont = [VLTTheme monoFontOfSize:11.0 weight:UIFontWeightSemibold];
			break;
		case VLTConsoleLevelSuccess:
			messageColor = VLTTheme.successColor;
			break;
		case VLTConsoleLevelWarn:
			messageColor = VLTTheme.warningColor;
			break;
		case VLTConsoleLevelError:
			messageColor = VLTTheme.errorColor;
			messageFont = [VLTTheme monoFontOfSize:11.5 weight:UIFontWeightMedium];
			break;
		case VLTConsoleLevelInfo:
			messageColor = [UIColor colorWithWhite:0.82 alpha:1.0];
			break;
		case VLTConsoleLevelOutput:
		default:
			break;
	}
	NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
	paragraph.lineSpacing = 2.0;
	paragraph.lineBreakMode = NSLineBreakByWordWrapping;
	NSMutableAttributedString *result = [[NSMutableAttributedString alloc] init];
	UIFont *stampFont = [VLTTheme monoFontOfSize:9.5 weight:UIFontWeightRegular];
	NSDictionary *stampAttrs = @{
		NSFontAttributeName: stampFont,
		NSForegroundColorAttributeName: [UIColor colorWithWhite:0.44 alpha:1.0],
		NSParagraphStyleAttributeName: paragraph,
	};
	NSString *stamp = [consoleFormatter stringFromDate:entry.date] ?: @"";
	[result appendAttributedString:[[NSAttributedString alloc] initWithString:[stamp stringByAppendingString:@" "] attributes:stampAttrs]];
	if (entry.line > 0) {
		NSString *lineText = [NSString stringWithFormat:@"Zeile %ld · ", (long)entry.line];
		[result appendAttributedString:[[NSAttributedString alloc] initWithString:lineText attributes:@{
			NSFontAttributeName: [VLTTheme monoFontOfSize:10.5 weight:UIFontWeightBold],
			NSForegroundColorAttributeName: VLTTheme.warningColor,
			NSParagraphStyleAttributeName: paragraph,
		}]];
	}
	if (entry.level != VLTConsoleLevelCommand && entry.level != VLTConsoleLevelError && entry.scriptName.length > 0) {
		NSString *prefix = [NSString stringWithFormat:@"[%@] ", entry.scriptName];
		[result appendAttributedString:[[NSAttributedString alloc] initWithString:prefix attributes:@{
			NSFontAttributeName: [VLTTheme monoFontOfSize:10.0 weight:UIFontWeightMedium],
			NSForegroundColorAttributeName: [UIColor colorWithWhite:0.55 alpha:1.0],
			NSParagraphStyleAttributeName: paragraph,
		}]];
	}
	[result appendAttributedString:[[NSAttributedString alloc] initWithString:entry.message ?: @"" attributes:@{
		NSFontAttributeName: messageFont,
		NSForegroundColorAttributeName: messageColor,
		NSParagraphStyleAttributeName: paragraph,
	}]];
	self.entryLabel.attributedText = result;
}

@end

#pragma mark - VLTScriptsViewController

@interface VLTScriptsViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
@property (nonatomic, strong) UIStackView *topRowStack;
@property (nonatomic, strong) UIStackView *tagsRowStack;
@property (nonatomic, strong) UITextField *nameField;
@property (nonatomic, strong) UITextField *tagsField;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *saveButton;
@property (nonatomic, strong) VLTPillButton *injectButton;
@property (nonatomic, strong) VLTLuaEditorView *editor;
@property (nonatomic, strong) NSLayoutConstraint *editorHeightConstraint;

@property (nonatomic, strong) VLTAccentSegmentedControl *segmentControl;
@property (nonatomic, strong) VLTPillButton *clearButton;
@property (nonatomic, strong) UIStackView *libraryToolbar;
@property (nonatomic, strong) VLTPillButton *createButton;
@property (nonatomic, strong) VLTPillButton *urlButton;
@property (nonatomic, strong) VLTPillButton *pasteButton;
@property (nonatomic, strong) UIButton *favoriteFilterButton;

@property (nonatomic, strong) UIView *paneContainer;
@property (nonatomic, strong) UITableView *libraryTable;
@property (nonatomic, strong) UITableView *historyTable;
@property (nonatomic, strong) UITableView *consoleTable;
@property (nonatomic, strong) VLTEmptyStateView *libraryEmptyView;
@property (nonatomic, strong) VLTEmptyStateView *historyEmptyView;
@property (nonatomic, strong) VLTEmptyStateView *consoleEmptyView;

@property (nonatomic, strong, nullable) VLTScript *currentScript;
@property (nonatomic, assign) NSInteger segmentIndex;
@property (nonatomic, assign) BOOL favoritesOnly;
@property (nonatomic, assign) BOOL injectInFlight;
@end

@implementation VLTScriptsViewController

#pragma mark - Lifecycle

- (void)loadView {
	UIView *root = [[UIView alloc] initWithFrame:CGRectZero];
	root.backgroundColor = [UIColor clearColor];
	self.view = root;

	UIStackView *mainStack = VLTMakingVerticalStack(8.0);
	[root addSubview:mainStack];
	[NSLayoutConstraint activateConstraints:@[
		[mainStack.topAnchor constraintEqualToAnchor:root.topAnchor constant:6.0],
		[mainStack.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:12.0],
		[mainStack.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-12.0],
		[mainStack.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-4.0],
	]];

	[self buildEditorControls];
	[mainStack addArrangedSubview:self.topRowStack];
	[mainStack addArrangedSubview:self.tagsRowStack];
	[mainStack addArrangedSubview:self.editor];
	[mainStack addArrangedSubview:self.segmentControl.superview];
	[mainStack addArrangedSubview:self.libraryToolbar];
	[mainStack addArrangedSubview:self.paneContainer];
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.segmentIndex = 0;
	self.favoritesOnly = NO;
	self.injectInFlight = NO;
	self.view.tintColor = VLTTheme.accentColor;

	NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
	[center addObserver:self selector:@selector(scriptsChanged:) name:VLTScriptsDidChangeNotification object:nil];
	[center addObserver:self selector:@selector(consoleChanged:) name:VLTConsoleDidChangeNotification object:nil];
	[center addObserver:self selector:@selector(themeChanged:) name:VLTThemeDidChangeNotification object:nil];
	[center addObserver:self selector:@selector(configChanged:) name:VLTConfigDidChangeNotification object:nil];
	[self setSegment:0 dismissKeyboard:NO];
	[self updateFilterButtonAppearance];
	[self startNewScriptAnimated:NO];
}

- (void)dealloc {
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - UI construction

- (void)buildEditorControls {
	UITextField *nameField = VLTMakingTextField(@"Script-Name");
	nameField.returnKeyType = UIReturnKeyDone;
	nameField.delegate = self;
	[nameField.heightAnchor constraintEqualToConstant:38.0].active = YES;
	[nameField setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
	self.nameField = nameField;

	UIButton *saveButton = [UIButton buttonWithType:UIButtonTypeSystem];
	saveButton.translatesAutoresizingMaskIntoConstraints = NO;
	UIButtonConfiguration *saveConfig = [UIButtonConfiguration plainButtonConfiguration];
	saveConfig.image = [UIImage systemImageNamed:@"square.and.arrow.down"
		withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15.0 weight:UIImageSymbolWeightSemibold]];
	saveConfig.baseForegroundColor = [UIColor colorWithWhite:0.92 alpha:1.0];
	saveConfig.background.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
	saveConfig.background.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.14];
	saveConfig.background.strokeWidth = 1.0;
	saveConfig.background.cornerRadius = 10.0;
	saveConfig.contentInsets = NSDirectionalEdgeInsetsMake(10.0, 10.0, 10.0, 10.0);
	saveButton.configuration = saveConfig;
	saveButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
	saveButton.accessibilityLabel = @"Script speichern";
	[saveButton addTarget:self action:@selector(saveTapped) forControlEvents:UIControlEventTouchUpInside];
	[saveButton.widthAnchor constraintEqualToConstant:38.0].active = YES;
	[saveButton.heightAnchor constraintEqualToConstant:38.0].active = YES;
	self.saveButton = saveButton;

	VLTPillButton *inject = [[VLTPillButton alloc] initWithTitle:@"Injizieren" symbol:@"play.fill" style:VLTPillStyleFilled];
	[inject addTarget:self action:@selector(injectTapped) forControlEvents:UIControlEventTouchUpInside];
	[inject.heightAnchor constraintGreaterThanOrEqualToConstant:38.0].active = YES;
	[inject setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	[inject setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	self.injectButton = inject;

	UIStackView *topRow = VLTMakingHorizontalStack(8.0);
	[topRow addArrangedSubview:nameField];
	[topRow addArrangedSubview:saveButton];
	[topRow addArrangedSubview:inject];
	self.topRowStack = topRow;

	UITextField *tagsField = VLTMakingTextField(@"Tags, getrennt durch Komma");
	tagsField.returnKeyType = UIReturnKeyDone;
	tagsField.delegate = self;
	[tagsField.heightAnchor constraintEqualToConstant:34.0].active = YES;
	[tagsField setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
	self.tagsField = tagsField;

	UILabel *status = VLTMakingLabel(@"Neu", [VLTTheme roundedFontOfSize:10.5 weight:UIFontWeightMedium], VLTTheme.tertiaryTextColor);
	status.textAlignment = NSTextAlignmentRight;
	status.numberOfLines = 1;
	[status setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	[status setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	self.statusLabel = status;

	UIStackView *tagsRow = VLTMakingHorizontalStack(8.0);
	[tagsRow addArrangedSubview:tagsField];
	[tagsRow addArrangedSubview:status];
	self.tagsRowStack = tagsRow;

	self.editor = [[VLTLuaEditorView alloc] initWithFrame:CGRectZero];
	self.editorHeightConstraint = [self.editor.heightAnchor constraintEqualToConstant:180.0];
	self.editorHeightConstraint.priority = 750.0;
	self.editorHeightConstraint.active = YES;

	VLTAccentSegmentedControl *segments = [[VLTAccentSegmentedControl alloc] initWithItems:@[@"Bibliothek", @"Verlauf", @"Konsole"]];
	[segments addTarget:self action:@selector(segmentChanged:) forControlEvents:UIControlEventValueChanged];
	[segments setContentHuggingPriority:200.0 forAxis:UILayoutConstraintAxisHorizontal];
	[segments.heightAnchor constraintEqualToConstant:34.0].active = YES;
	self.segmentControl = segments;

	VLTPillButton *clear = [[VLTPillButton alloc] initWithTitle:@"Leeren" symbol:nil style:VLTPillStyleDestructive];
	[clear addTarget:self action:@selector(clearTapped) forControlEvents:UIControlEventTouchUpInside];
	[clear setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	[clear setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	clear.hidden = YES;
	self.clearButton = clear;

	UIStackView *paneHeader = VLTMakingHorizontalStack(8.0);
	[paneHeader addArrangedSubview:segments];
	[paneHeader addArrangedSubview:clear];

	VLTPillButton *createButton = [[VLTPillButton alloc] initWithTitle:@"Neu" symbol:nil style:VLTPillStyleSecondary];
	[createButton addTarget:self action:@selector(newTapped) forControlEvents:UIControlEventTouchUpInside];
	self.createButton = createButton;
	VLTPillButton *urlButton = [[VLTPillButton alloc] initWithTitle:@"URL" symbol:nil style:VLTPillStyleSecondary];
	[urlButton addTarget:self action:@selector(urlTapped) forControlEvents:UIControlEventTouchUpInside];
	self.urlButton = urlButton;
	VLTPillButton *pasteButton = [[VLTPillButton alloc] initWithTitle:@"Paste" symbol:nil style:VLTPillStyleSecondary];
	[pasteButton addTarget:self action:@selector(pasteImportTapped) forControlEvents:UIControlEventTouchUpInside];
	self.pasteButton = pasteButton;

	UIButton *filterButton = [UIButton buttonWithType:UIButtonTypeSystem];
	filterButton.translatesAutoresizingMaskIntoConstraints = NO;
	[filterButton addTarget:self action:@selector(favoriteFilterTapped) forControlEvents:UIControlEventTouchUpInside];
	filterButton.accessibilityLabel = @"Nur Favoriten anzeigen";
	[filterButton.widthAnchor constraintEqualToConstant:34.0].active = YES;
	[filterButton.heightAnchor constraintEqualToConstant:34.0].active = YES;
	[filterButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	self.favoriteFilterButton = filterButton;

	UIStackView *toolbar = VLTMakingHorizontalStack(6.0);
	[toolbar addArrangedSubview:createButton];
	[toolbar addArrangedSubview:urlButton];
	[toolbar addArrangedSubview:pasteButton];
	[toolbar addArrangedSubview:filterButton];
	UIView *toolbarSpacer = [[UIView alloc] init];
	toolbarSpacer.translatesAutoresizingMaskIntoConstraints = NO;
	[toolbarSpacer setContentHuggingPriority:1.0 forAxis:UILayoutConstraintAxisHorizontal];
	[toolbar addArrangedSubview:toolbarSpacer];
	self.libraryToolbar = toolbar;

	self.paneContainer = [[UIView alloc] initWithFrame:CGRectZero];
	self.paneContainer.translatesAutoresizingMaskIntoConstraints = NO;
	self.paneContainer.backgroundColor = [UIColor clearColor];
	[self.paneContainer setContentHuggingPriority:1.0 forAxis:UILayoutConstraintAxisVertical];
	[self.paneContainer setContentCompressionResistancePriority:1.0 forAxis:UILayoutConstraintAxisVertical];

	self.libraryTable = [self makeTableWithRowHeight:64.0 automatic:NO];
	self.libraryTable.rowHeight = 64.0;
	[self.libraryTable registerClass:VLTScriptCell.class forCellReuseIdentifier:kScriptCellID];
	self.historyTable = [self makeTableWithRowHeight:64.0 automatic:YES];
	[self.historyTable registerClass:VLTHistoryCell.class forCellReuseIdentifier:kHistoryCellID];
	self.consoleTable = [self makeTableWithRowHeight:30.0 automatic:YES];
	self.consoleTable.rowHeight = UITableViewAutomaticDimension;
	self.consoleTable.estimatedRowHeight = 30.0;
	self.consoleTable.separatorStyle = UITableViewCellSeparatorStyleNone;
	self.consoleTable.separatorColor = [UIColor clearColor];
	[self.consoleTable registerClass:VLTConsoleCell.class forCellReuseIdentifier:kConsoleCellID];

	for (UITableView *table in @[self.libraryTable, self.historyTable, self.consoleTable]) {
		[self.paneContainer addSubview:table];
		[NSLayoutConstraint activateConstraints:@[
			[table.topAnchor constraintEqualToAnchor:self.paneContainer.topAnchor],
			[table.leadingAnchor constraintEqualToAnchor:self.paneContainer.leadingAnchor],
			[table.trailingAnchor constraintEqualToAnchor:self.paneContainer.trailingAnchor],
			[table.bottomAnchor constraintEqualToAnchor:self.paneContainer.bottomAnchor],
		]];
	}
	self.historyTable.hidden = YES;
	self.consoleTable.hidden = YES;

	[self buildEmptyStates];
}

- (UITableView *)makeTableWithRowHeight:(CGFloat)rowHeight automatic:(BOOL)automatic {
	UITableView *table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
	table.translatesAutoresizingMaskIntoConstraints = NO;
	table.backgroundColor = [UIColor clearColor];
	table.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.08];
	table.separatorInset = UIEdgeInsetsMake(0.0, 14.0, 0.0, 14.0);
	table.rowHeight = automatic ? UITableViewAutomaticDimension : rowHeight;
	table.estimatedRowHeight = rowHeight;
	table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
	table.contentInset = UIEdgeInsetsMake(2.0, 0.0, 12.0, 0.0);
	table.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
	table.dataSource = self;
	table.delegate = self;
	return table;
}

- (void)buildEmptyStates {
	self.libraryEmptyView = [[VLTEmptyStateView alloc] initWithText:@""];
	self.historyEmptyView = [[VLTEmptyStateView alloc] initWithText:@"Noch keine Ausführungen.\nStarte ein Script über „Injizieren“."];
	self.consoleEmptyView = [[VLTEmptyStateView alloc] initWithText:@"Die Konsole ist leer."];
}

#pragma mark - Theme / config

- (void)applyTheme {
	if (!self.isViewLoaded) return;
	self.view.tintColor = VLTTheme.accentColor;
	self.nameField.tintColor = VLTTheme.accentColor;
	self.tagsField.tintColor = VLTTheme.accentColor;
	self.statusLabel.textColor = VLTTheme.tertiaryTextColor;
	[self.editor applyTheme];
	[self updateFilterButtonAppearance];
	[self reloadLibrary];
	[self reloadHistory];
	[self reloadConsole];
}

- (void)themeChanged:(NSNotification *)notification {
	[self applyTheme];
}

- (void)refreshFromConfig {
	if (!self.isViewLoaded) return;
	[self reloadLibrary];
}

- (void)configChanged:(NSNotification *)notification {
	[self reloadLibrary];
}

- (void)scriptsChanged:(NSNotification *)notification {
	if (!self.isViewLoaded) return;
	[self reloadLibrary];
	[self reloadHistory];
	if (self.currentScript && ![[VLTScriptStore shared] scriptForIdentifier:self.currentScript.identifier]) {
		self.currentScript = nil;
		self.statusLabel.text = @"Gelöscht – nicht gespeichert";
	}
}

- (void)consoleChanged:(NSNotification *)notification {
	if (!self.isViewLoaded) return;
	if (self.segmentIndex == 2) {
		[self reloadConsoleAndScrollToBottom];
	}
}

- (void)updateFilterButtonAppearance {
	UIColor *accent = VLTTheme.accentColor;
	UIButtonConfiguration *configuration = [UIButtonConfiguration plainButtonConfiguration];
	configuration.image = [UIImage systemImageNamed:(self.favoritesOnly ? @"star.fill" : @"star")
		withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:14.0 weight:UIImageSymbolWeightSemibold]];
	configuration.baseForegroundColor = self.favoritesOnly ? VLTTheme.accentTextColor : [UIColor colorWithWhite:0.85 alpha:1.0];
	configuration.background.backgroundColor = self.favoritesOnly ? accent : [UIColor colorWithWhite:1.0 alpha:0.10];
	configuration.background.strokeColor = self.favoritesOnly ? [UIColor clearColor] : [UIColor colorWithWhite:1.0 alpha:0.14];
	configuration.background.strokeWidth = 1.0;
	configuration.background.cornerRadius = 9.0;
	configuration.contentInsets = NSDirectionalEdgeInsetsMake(8.0, 8.0, 8.0, 8.0);
	self.favoriteFilterButton.configuration = configuration;
	self.favoriteFilterButton.tintColor = self.favoritesOnly ? VLTTheme.accentTextColor : [UIColor colorWithWhite:0.85 alpha:1.0];
}

- (void)segmentChanged:(UISegmentedControl *)sender {
	VLTHapticSelection();
	[self setSegment:sender.selectedSegmentIndex dismissKeyboard:YES];
}

- (void)setSegment:(NSInteger)index dismissKeyboard:(BOOL)dismissKeyboard {
	index = MAX(0, MIN(2, index));
	self.segmentIndex = index;
	if (self.segmentControl.selectedSegmentIndex != index) self.segmentControl.selectedSegmentIndex = index;
	self.libraryTable.hidden = index != 0;
	self.historyTable.hidden = index != 1;
	self.consoleTable.hidden = index != 2;
	self.libraryToolbar.hidden = index != 0;
	self.clearButton.hidden = index == 0;
	if (dismissKeyboard) [self.view endEditing:YES];
	if (index == 0) [self reloadLibrary];
	if (index == 1) [self reloadHistory];
	if (index == 2) [self reloadConsoleAndScrollToBottom];
}

- (void)updateEmptyStates {
	BOOL libraryEmpty = [self visibleScripts].count == 0;
	if (libraryEmpty) {
		self.libraryEmptyView.titleLabel.text = self.favoritesOnly
			? @"Keine Favoriten markiert.\nTippe auf den Stern eines Scripts, um es hier zu sammeln."
			: @"Noch keine Scripts.\nSpeichere dein erstes Script oder importiere per URL oder Paste.";
		self.libraryTable.backgroundView = self.libraryEmptyView;
	} else {
		self.libraryTable.backgroundView = nil;
	}
	self.historyTable.backgroundView = [VLTScriptStore shared].history.count == 0 ? self.historyEmptyView : nil;
	self.consoleTable.backgroundView = [VLTScriptStore shared].consoleEntries.count == 0 ? self.consoleEmptyView : nil;
}

#pragma mark - Data

- (NSArray<VLTScript *> *)visibleScripts {
	NSArray<VLTScript *> *all = [VLTScriptStore shared].scripts;
	if (!self.favoritesOnly) return all;
	NSMutableArray<VLTScript *> *filtered = [NSMutableArray array];
	for (VLTScript *script in all) {
		if (script.favorite) [filtered addObject:script];
	}
	return filtered;
}

- (void)reloadLibrary {
	if (!self.isViewLoaded) return;
	[self.libraryTable reloadData];
	[self updateEmptyStates];
}

- (void)reloadHistory {
	if (!self.isViewLoaded) return;
	[self.historyTable reloadData];
	[self updateEmptyStates];
}

- (void)reloadConsole {
	if (!self.isViewLoaded) return;
	[self.consoleTable reloadData];
	[self updateEmptyStates];
}

- (void)reloadConsoleAndScrollToBottom {
	if (!self.isViewLoaded) return;
	[self.consoleTable reloadData];
	[self updateEmptyStates];
	NSInteger count = (NSInteger)[VLTScriptStore shared].consoleEntries.count;
	if (count > 0) {
		dispatch_async(dispatch_get_main_queue(), ^{
			if (self.segmentIndex != 2) return;
			NSInteger current = (NSInteger)[VLTScriptStore shared].consoleEntries.count;
			if (current == 0) return;
			[self.consoleTable scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:current - 1 inSection:0]
									  atScrollPosition:UITableViewScrollPositionBottom
											  animated:NO];
		});
	}
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
	if (tableView == self.libraryTable) return (NSInteger)[self visibleScripts].count;
	if (tableView == self.historyTable) return (NSInteger)[VLTScriptStore shared].history.count;
	if (tableView == self.consoleTable) return (NSInteger)[VLTScriptStore shared].consoleEntries.count;
	return 0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	VLTScriptStore *store = [VLTScriptStore shared];
	if (tableView == self.libraryTable) {
		VLTScriptCell *cell = [tableView dequeueReusableCellWithIdentifier:kScriptCellID forIndexPath:indexPath];
		NSArray<VLTScript *> *scripts = [self visibleScripts];
		if (indexPath.row >= (NSInteger)scripts.count) return cell;
		VLTScript *script = scripts[indexPath.row];
		[cell configureWithScript:script autoExec:[store isAutoExecIdentifier:script.identifier]];
		NSString *identifier = [script.identifier copy];
		cell.onFavorite = ^{
			[[VLTScriptStore shared] toggleFavoriteForIdentifier:identifier];
			VLTHapticSelection();
		};
		cell.onAuto = ^{
			[[VLTScriptStore shared] toggleAutoExecForIdentifier:identifier];
			VLTHapticSelection();
		};
		return cell;
	}
	if (tableView == self.historyTable) {
		VLTHistoryCell *cell = [tableView dequeueReusableCellWithIdentifier:kHistoryCellID forIndexPath:indexPath];
		NSArray<VLTRunRecord *> *history = store.history;
		if (indexPath.row < (NSInteger)history.count) [cell configureWithRun:history[indexPath.row]];
		return cell;
	}
	VLTConsoleCell *cell = [tableView dequeueReusableCellWithIdentifier:kConsoleCellID forIndexPath:indexPath];
	NSArray<VLTConsoleEntry *> *entries = store.consoleEntries;
	if (indexPath.row < (NSInteger)entries.count) [cell configureWithEntry:entries[indexPath.row]];
	return cell;
}

#pragma mark - UITableViewDelegate

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
	if (tableView == self.libraryTable) return 64.0;
	return UITableViewAutomaticDimension;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	if (tableView == self.libraryTable) {
		NSArray<VLTScript *> *scripts = [self visibleScripts];
		if (indexPath.row < (NSInteger)scripts.count) [self loadScript:scripts[indexPath.row]];
	} else if (tableView == self.historyTable) {
		NSArray<VLTRunRecord *> *history = [VLTScriptStore shared].history;
		if (indexPath.row >= (NSInteger)history.count) return;
		VLTScript *script = [[VLTScriptStore shared] scriptForIdentifier:history[indexPath.row].scriptID];
		if (script) {
			[self loadScript:script];
			VLTHapticSelection();
		} else {
			VLTHapticNotification(UINotificationFeedbackTypeWarning);
			[VLTToast showMessage:@"Dieses Script ist nicht mehr in der Bibliothek." style:VLTToastStyleInfo inView:self.view.window ?: self.view];
		}
	}
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
	if (tableView != self.libraryTable) return nil;
	NSArray<VLTScript *> *scripts = [self visibleScripts];
	if (indexPath.row >= (NSInteger)scripts.count) return nil;
	NSString *identifier = [scripts[indexPath.row].identifier copy];
	NSString *name = [scripts[indexPath.row].name copy];
	UIContextualAction *delete = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Löschen" handler:^(__unused UIContextualAction *action, __unused UIView *sourceView, void (^completionHandler)(BOOL)) {
		[[VLTScriptStore shared] deleteScriptWithIdentifier:identifier];
		VLTHapticNotification(UINotificationFeedbackTypeWarning);
		[VLTToast showMessage:[NSString stringWithFormat:@"„%@“ gelöscht", name] style:VLTToastStyleInfo inView:self.view.window ?: self.view];
		completionHandler(YES);
	}];
	delete.backgroundColor = VLTTheme.errorColor;
	UISwipeActionsConfiguration *configuration = [UISwipeActionsConfiguration configurationWithActions:@[delete]];
	configuration.performsFirstActionWithFullSwipe = YES;
	return configuration;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
	if (tableView != self.libraryTable) return nil;
	NSArray<VLTScript *> *scripts = [self visibleScripts];
	if (indexPath.row >= (NSInteger)scripts.count) return nil;
	VLTScript *script = scripts[indexPath.row];
	NSString *identifier = [script.identifier copy];
	BOOL makeFavorite = !script.favorite;
	UIContextualAction *favorite = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:(makeFavorite ? @"Favorit" : @"Kein Favorit") handler:^(__unused UIContextualAction *action, __unused UIView *sourceView, void (^completionHandler)(BOOL)) {
		[[VLTScriptStore shared] toggleFavoriteForIdentifier:identifier];
		VLTHapticSelection();
		completionHandler(YES);
	}];
	favorite.backgroundColor = VLTTheme.accentColor;
	UISwipeActionsConfiguration *configuration = [UISwipeActionsConfiguration configurationWithActions:@[favorite]];
	configuration.performsFirstActionWithFullSwipe = NO;
	return configuration;
}

#pragma mark - Editor state

- (void)startNewScriptAnimated:(BOOL)animated {
	self.currentScript = nil;
	self.nameField.text = @"";
	self.tagsField.text = @"";
	self.editor.text = @"-- Neues Script\nprint(\"Hallo von \" .. Voltage.version)\n";
	self.statusLabel.text = @"Neu (nicht gespeichert)";
	if (animated) VLTHapticImpact(UIImpactFeedbackStyleLight);
}

- (void)loadScript:(VLTScript *)script {
	self.currentScript = script;
	self.nameField.text = script.name;
	self.tagsField.text = [script.tags componentsJoinedByString:@", "];
	self.editor.text = script.source;
	self.statusLabel.text = [self savedStatusText];
	VLTHapticSelection();
}

- (NSString *)savedStatusText {
	NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
	formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
	formatter.dateFormat = @"HH:mm";
	return [NSString stringWithFormat:@"Gespeichert %@", [formatter stringFromDate:[NSDate date]]];
}

- (NSArray<NSString *> *)parsedTags {
	NSString *raw = self.tagsField.text ?: @"";
	NSArray<NSString *> *parts = [raw componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",;"]];
	NSMutableArray<NSString *> *tags = [NSMutableArray array];
	for (NSString *part in parts) {
		NSString *trimmed = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		if (trimmed.length > 0) [tags addObject:trimmed];
	}
	return tags;
}

- (nullable VLTScript *)persistEditorWithToast:(BOOL)showToast {
	VLTScriptStore *store = [VLTScriptStore shared];
	NSString *source = self.editor.text;
	NSString *name = [self.nameField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if (name.length == 0) {
		name = (self.currentScript && self.currentScript.name.length > 0) ? self.currentScript.name : @"Unbenannt";
	}
	NSArray<NSString *> *tags = [self parsedTags];
	VLTScript *script = nil;
	if (self.currentScript && [store scriptForIdentifier:self.currentScript.identifier]) {
		script = [store updateScriptWithIdentifier:self.currentScript.identifier name:name source:source tags:tags];
	} else {
		script = [store createScriptWithName:name source:source tags:tags];
	}
	self.currentScript = script;
	self.nameField.text = script.name;
	self.tagsField.text = [script.tags componentsJoinedByString:@", "];
	self.statusLabel.text = [self savedStatusText];
	[self reloadLibrary];
	if (showToast) {
		VLTHapticNotification(UINotificationFeedbackTypeSuccess);
		[VLTToast showMessage:@"Script gespeichert" style:VLTToastStyleSuccess inView:self.view.window ?: self.view];
	}
	return script;
}

- (void)setInjectingUI:(BOOL)running {
	if (running) {
		[self.injectButton setTitleText:@"Läuft…"];
		[self.injectButton setSymbolName:@"hourglass"];
		self.injectButton.enabled = NO;
	} else {
		[self.injectButton setTitleText:@"Injizieren"];
		[self.injectButton setSymbolName:@"play.fill"];
		self.injectButton.enabled = YES;
	}
}

#pragma mark - Actions

- (void)saveTapped {
	[self.view endEditing:YES];
	[self persistEditorWithToast:YES];
}

- (void)injectTapped {
	if (self.injectInFlight) return;
	NSString *source = self.editor.text;
	NSString *trimmed = [source stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if (trimmed.length == 0) {
		VLTHapticNotification(UINotificationFeedbackTypeError);
		[VLTToast showMessage:@"Der Editor ist leer." style:VLTToastStyleError inView:self.view.window ?: self.view];
		return;
	}
	VLTScript *script = [self persistEditorWithToast:NO];
	if (!script) return;
	[self.view endEditing:YES];
	self.injectInFlight = YES;
	[self setInjectingUI:YES];
	VLTHapticImpact(UIImpactFeedbackStyleMedium);
	__weak typeof(self) weakSelf = self;
	[[VLTScriptEngine shared] runScript:script source:source completion:^(BOOL success, NSString *message, NSInteger line, double durationMs) {
		__strong typeof(weakSelf) strongSelf = weakSelf;
		if (!strongSelf) return;
		strongSelf.injectInFlight = NO;
		[strongSelf setInjectingUI:NO];
		UIView *host = strongSelf.view.window ?: strongSelf.view;
		if (success) {
			VLTHapticNotification(UINotificationFeedbackTypeSuccess);
			[VLTToast showMessage:[NSString stringWithFormat:@"%@ ausgeführt (%.1f ms)", script.name, durationMs]
							 style:VLTToastStyleSuccess inView:host];
		} else {
			VLTHapticNotification(UINotificationFeedbackTypeError);
			NSString *text = line > 0
				? [NSString stringWithFormat:@"Fehler in Zeile %ld: %@", (long)line, message]
				: [NSString stringWithFormat:@"Fehler: %@", message];
			[VLTToast showMessage:text style:VLTToastStyleError inView:host duration:3.8];
		}
	}];
}

- (void)newTapped {
	[self.view endEditing:YES];
	[self startNewScriptAnimated:YES];
	if (self.segmentIndex != 0) {
		[self setSegment:0 dismissKeyboard:YES];
	}
}

- (void)urlTapped {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Script per URL importieren"
																   message:@"Lädt eine Lua-Datei (max. 1 MB) von einer http- oder https-Adresse."
															preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
		field.placeholder = @"https://example.com/script.lua";
		field.keyboardType = UIKeyboardTypeURL;
		field.autocapitalizationType = UITextAutocapitalizationTypeNone;
		field.autocorrectionType = UITextAutocorrectionTypeNo;
		field.clearButtonMode = UITextFieldViewModeWhileEditing;
	}];
	[alert addAction:[UIAlertAction actionWithTitle:@"Abbrechen" style:UIAlertActionStyleCancel handler:nil]];
	__weak typeof(self) weakSelf = self;
	[alert addAction:[UIAlertAction actionWithTitle:@"Importieren" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
		__strong typeof(weakSelf) strongSelf = weakSelf;
		if (!strongSelf) return;
		NSString *urlString = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		NSURL *url = urlString.length > 0 ? [NSURL URLWithString:urlString] : nil;
		if (!url) {
			[VLTToast showMessage:@"Ungültige URL." style:VLTToastStyleError inView:strongSelf.view.window ?: strongSelf.view];
			return;
		}
		[VLTToast showMessage:@"Lade Script…" style:VLTToastStyleInfo inView:strongSelf.view.window ?: strongSelf.view duration:1.4];
		[[VLTScriptStore shared] importScriptFromURL:url completion:^(VLTScript *script, NSError *error) {
			UIView *host = strongSelf.view.window ?: strongSelf.view;
			if (error || !script) {
				VLTHapticNotification(UINotificationFeedbackTypeError);
				[VLTToast showMessage:error.localizedDescription ?: @"Import fehlgeschlagen." style:VLTToastStyleError inView:host duration:3.4];
				return;
			}
			VLTHapticNotification(UINotificationFeedbackTypeSuccess);
			[strongSelf loadScript:script];
			[VLTToast showMessage:[NSString stringWithFormat:@"Importiert: %@", script.name] style:VLTToastStyleSuccess inView:host];
		}];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)pasteImportTapped {
	[self.view endEditing:YES];
	NSString *string = UIPasteboard.generalPasteboard.string;
	if (string.length == 0) {
		VLTHapticNotification(UINotificationFeedbackTypeWarning);
		[VLTToast showMessage:@"Die Zwischenablage ist leer." style:VLTToastStyleWarning inView:self.view.window ?: self.view];
		return;
	}
	if ([string dataUsingEncoding:NSUTF8StringEncoding].length > 1024 * 1024) {
		VLTHapticNotification(UINotificationFeedbackTypeError);
		[VLTToast showMessage:@"Der Inhalt ist größer als 1 MB." style:VLTToastStyleError inView:self.view.window ?: self.view];
		return;
	}
	VLTScript *script = [[VLTScriptStore shared] createScriptWithName:@"Eingefügt" source:string tags:@[@"Import"]];
	[self loadScript:script];
	VLTHapticNotification(UINotificationFeedbackTypeSuccess);
	[VLTToast showMessage:@"Aus Zwischenablage importiert" style:VLTToastStyleSuccess inView:self.view.window ?: self.view];
}

- (void)favoriteFilterTapped {
	self.favoritesOnly = !self.favoritesOnly;
	[self updateFilterButtonAppearance];
	[self reloadLibrary];
	VLTHapticSelection();
}

- (void)clearTapped {
	if (self.segmentIndex == 1) {
		UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Verlauf löschen?"
																	   message:@"Alle Einträge der Ausführungs-Historie werden entfernt."
																preferredStyle:UIAlertControllerStyleAlert];
		[alert addAction:[UIAlertAction actionWithTitle:@"Abbrechen" style:UIAlertActionStyleCancel handler:nil]];
		__weak typeof(self) weakSelf = self;
		[alert addAction:[UIAlertAction actionWithTitle:@"Löschen" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
			__strong typeof(weakSelf) strongSelf = weakSelf;
			if (!strongSelf) return;
			[[VLTScriptStore shared] clearHistory];
			VLTHapticNotification(UINotificationFeedbackTypeWarning);
			[VLTToast showMessage:@"Verlauf gelöscht" style:VLTToastStyleInfo inView:strongSelf.view.window ?: strongSelf.view];
		}]];
		[self presentViewController:alert animated:YES completion:nil];
	} else if (self.segmentIndex == 2) {
		[[VLTScriptStore shared] clearConsole];
		VLTHapticImpact(UIImpactFeedbackStyleLight);
	}
}

#pragma mark - UITextFieldDelegate

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
	[textField resignFirstResponder];
	return YES;
}

@end
