#import "VLTScriptsViewController.h"
#import "VLTScriptStore.h"
#import "VLTBridgeClient.h"
#import "VLTLuaEditorView.h"
#import "VLTTheme.h"
#import "VLTComponents.h"
#import "VLTHaptics.h"
#import "VLTToast.h"
#import <math.h>

static NSString *const kOutputCellID = @"VLTBridgeOutputCell";
static NSString *const kHistoryCellID = @"VLTBridgeHistoryCell";
static NSString *const kAutoexecCellID = @"VLTBridgeAutoexecCell";
static NSString *const kContextDefaultsKey = @"Voltage.Bridge.Context";

static NSArray<NSString *> *VLTContextKeys(void) {
	return @[@"plugin", @"server", @"client"];
}

static NSString *VLTContextTitle(NSString *context) {
	NSString *lower = [(context ?: @"") lowercaseString];
	if ([lower isEqualToString:@"plugin"]) return @"Plugin";
	if ([lower isEqualToString:@"server"]) return @"Server";
	if ([lower isEqualToString:@"client"]) return @"Client";
	if ([lower isEqualToString:@"studio"]) return @"Studio";
	if ([lower isEqualToString:@"bridge"]) return @"Bridge";
	return lower.length > 0 ? lower.uppercaseString : @"INFO";
}

static UIColor *VLTContextColor(NSString *context) {
	NSString *lower = [(context ?: @"") lowercaseString];
	if ([lower isEqualToString:@"plugin"]) return VLTTheme.warningColor;
	if ([lower isEqualToString:@"server"]) return VLTTheme.successColor;
	if ([lower isEqualToString:@"client"]) return VLTTheme.accentColor;
	if ([lower isEqualToString:@"studio"]) return [UIColor colorWithWhite:0.72 alpha:1.0];
	return VLTTheme.secondaryTextColor;
}

static NSString *VLTTrimmedText(NSString *text) {
	return [(text ?: @"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSDateFormatter *VLTOutputTimeFormatter(void) {
	static NSDateFormatter *formatter;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		formatter = [[NSDateFormatter alloc] init];
		formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
		formatter.dateFormat = @"HH:mm:ss";
	});
	return formatter;
}

#pragma mark - VLTEmptyStateView

@interface VLTEmptyStateView : UIView
@property (nonatomic, strong) UILabel *titleLabel;
- (instancetype)initWithText:(NSString *)text;
@end

@implementation VLTEmptyStateView

- (instancetype)initWithText:(NSString *)text {
	self = [super initWithFrame:CGRectZero];
	if (self) {
		_titleLabel = VLTMakingLabel(text, [VLTTheme roundedFontOfSize:13.0 weight:UIFontWeightMedium], VLTTheme.secondaryTextColor);
		_titleLabel.numberOfLines = 0;
		_titleLabel.textAlignment = NSTextAlignmentCenter;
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

#pragma mark - Badge helper

static void VLTAppendBadge(NSMutableAttributedString *result, NSString *badge, UIColor *color, NSParagraphStyle *paragraph, NSDate *date) {
	NSString *stamp = [VLTOutputTimeFormatter() stringFromDate:date ?: [NSDate date]] ?: @"";
	NSDictionary *stampAttrs = @{
		NSFontAttributeName: [VLTTheme monoFontOfSize:9.0 weight:UIFontWeightRegular],
		NSForegroundColorAttributeName: [UIColor colorWithWhite:0.42 alpha:1.0],
		NSParagraphStyleAttributeName: paragraph,
	};
	[result appendAttributedString:[[NSAttributedString alloc] initWithString:[stamp stringByAppendingString:@" "] attributes:stampAttrs]];
	NSDictionary *badgeAttrs = @{
		NSFontAttributeName: [VLTTheme monoFontOfSize:9.5 weight:UIFontWeightBold],
		NSForegroundColorAttributeName: color,
		NSParagraphStyleAttributeName: paragraph,
	};
	[result appendAttributedString:[[NSAttributedString alloc] initWithString:[badge stringByAppendingString:@" "] attributes:badgeAttrs]];
}

#pragma mark - VLTOutputCell

@interface VLTOutputCell : UITableViewCell
@property (nonatomic, strong) UILabel *entryLabel;
- (void)configureWithEvent:(VLTBridgeEvent *)event;
@end

@implementation VLTOutputCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
	self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
	if (self) {
		self.backgroundColor = [UIColor clearColor];
		self.contentView.backgroundColor = [UIColor clearColor];
		self.selectionStyle = UITableViewCellSelectionStyleNone;
		_entryLabel = VLTMakingLabel(@"", [VLTTheme monoFontOfSize:11.0 weight:UIFontWeightRegular], VLTTheme.primaryTextColor);
		_entryLabel.numberOfLines = 0;
		_entryLabel.lineBreakMode = NSLineBreakByWordWrapping;
		[self.contentView addSubview:_entryLabel];
		[NSLayoutConstraint activateConstraints:@[
			[_entryLabel.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:12.0],
			[_entryLabel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-12.0],
			[_entryLabel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:3.0],
			[_entryLabel.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-3.0],
		]];
	}
	return self;
}

- (void)configureWithEvent:(VLTBridgeEvent *)event {
	NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
	paragraph.lineSpacing = 2.0;
	paragraph.lineBreakMode = NSLineBreakByWordWrapping;

	NSString *badge = [NSString stringWithFormat:@"[%@]", VLTContextTitle(event.context)];
	UIColor *badgeColor = VLTContextColor(event.context);
	UIColor *messageColor = [UIColor colorWithWhite:0.93 alpha:1.0];
	UIFont *messageFont = [VLTTheme monoFontOfSize:11.0 weight:UIFontWeightRegular];
	NSString *message = event.text ?: @"";
	NSString *kind = event.kind ?: @"";

	if ([kind isEqualToString:@"started"]) {
		message = [@"▶ " stringByAppendingString:message];
		messageColor = VLTTheme.secondaryTextColor;
	} else if ([kind isEqualToString:@"finished"]) {
		if (event.success) {
			message = [NSString stringWithFormat:@"✓ %@ (%.1f ms)", message, event.durationMs];
			messageColor = VLTTheme.successColor;
			messageFont = [VLTTheme monoFontOfSize:11.0 weight:UIFontWeightMedium];
		} else {
			message = [NSString stringWithFormat:@"✗ %@", message];
			messageColor = VLTTheme.errorColor;
			messageFont = [VLTTheme monoFontOfSize:11.0 weight:UIFontWeightMedium];
		}
	} else if ([kind isEqualToString:@"system"]) {
		messageColor = VLTTheme.secondaryTextColor;
		badgeColor = VLTContextColor(event.context);
	} else {
		NSString *level = event.level ?: @"out";
		if ([level isEqualToString:@"error"]) {
			messageColor = VLTTheme.errorColor;
			messageFont = [VLTTheme monoFontOfSize:11.0 weight:UIFontWeightMedium];
		} else if ([level isEqualToString:@"warn"]) {
			messageColor = VLTTheme.warningColor;
		} else if ([level isEqualToString:@"success"]) {
			messageColor = VLTTheme.successColor;
		} else if ([level isEqualToString:@"info"]) {
			messageColor = [UIColor colorWithWhite:0.82 alpha:1.0];
		}
	}

	NSMutableAttributedString *result = [[NSMutableAttributedString alloc] init];
	VLTAppendBadge(result, badge, badgeColor, paragraph, event.date);
	[result appendAttributedString:[[NSAttributedString alloc] initWithString:message attributes:@{
		NSFontAttributeName: messageFont,
		NSForegroundColorAttributeName: messageColor,
		NSParagraphStyleAttributeName: paragraph,
	}]];
	self.entryLabel.attributedText = result;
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
		_nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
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
	NSString *context = run.context.length > 0 ? [NSString stringWithFormat:@" · [%@]", VLTContextTitle(run.context)] : @"";
	self.metaLabel.text = [NSString stringWithFormat:@"%@%@ · %.1f ms", stamp ?: @"", context, run.durationMs];
	self.metaLabel.textColor = run.context.length > 0 ? VLTContextColor(run.context) : VLTTheme.secondaryTextColor;
	self.messageLabel.text = run.success ? @"Erfolgreich abgeschlossen" : (run.message.length > 0 ? run.message : @"Fehlgeschlagen");
	self.messageLabel.textColor = run.success ? VLTTheme.secondaryTextColor : [VLTTheme.errorColor colorWithAlphaComponent:0.92];
}

@end

#pragma mark - VLTAutoexecCell

@interface VLTAutoexecCell : UITableViewCell
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *metaLabel;
- (void)configureWithScript:(VLTScript *)script;
@end

@implementation VLTAutoexecCell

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
		_nameLabel = VLTMakingLabel(@"", [VLTTheme roundedFontOfSize:14.0 weight:UIFontWeightSemibold], VLTTheme.primaryTextColor);
		_nameLabel.numberOfLines = 1;
		_nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
		_metaLabel = VLTMakingLabel(@"", [VLTTheme monoFontOfSize:10.5 weight:UIFontWeightRegular], VLTTheme.secondaryTextColor);
		_metaLabel.numberOfLines = 1;
		_metaLabel.lineBreakMode = NSLineBreakByTruncatingTail;
		[self.contentView addSubview:_nameLabel];
		[self.contentView addSubview:_metaLabel];
		[NSLayoutConstraint activateConstraints:@[
			[_nameLabel.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:14.0],
			[_nameLabel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-14.0],
			[_nameLabel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:9.0],
			[_metaLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
			[_metaLabel.trailingAnchor constraintEqualToAnchor:_nameLabel.trailingAnchor],
			[_metaLabel.topAnchor constraintEqualToAnchor:_nameLabel.bottomAnchor constant:3.0],
			[_metaLabel.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-9.0],
		]];
	}
	return self;
}

- (void)configureWithScript:(VLTScript *)script {
	self.nameLabel.text = script.name;
	NSString *firstLine = script.source.length > 0 ? [script.source componentsSeparatedByString:@"\n"].firstObject : @"";
	firstLine = [firstLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if (firstLine.length > 56) firstLine = [[firstLine substringToIndex:56] stringByAppendingString:@"…"];
	self.metaLabel.text = [NSString stringWithFormat:@"[%@]  %@", VLTContextTitle(script.context), firstLine.length > 0 ? firstLine : @"Leer"];
	self.metaLabel.textColor = VLTContextColor(script.context);
}

@end

#pragma mark - VLTScriptsViewController

@interface VLTScriptsViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
@property (nonatomic, strong) UIStackView *bridgeRow;
@property (nonatomic, strong) UIStackView *executeRow;
@property (nonatomic, strong) UIStackView *paneHeader;
@property (nonatomic, strong) UIButton *bridgeButton;
@property (nonatomic, strong) UITextField *nameField;
@property (nonatomic, strong) VLTAccentSegmentedControl *contextControl;
@property (nonatomic, strong) VLTPillButton *executeButton;
@property (nonatomic, strong) VLTLuaEditorView *editor;
@property (nonatomic, strong) NSLayoutConstraint *editorHeightConstraint;

@property (nonatomic, strong) VLTAccentSegmentedControl *paneControl;
@property (nonatomic, strong) VLTPillButton *clearButton;
@property (nonatomic, strong) VLTPillButton *addAutoButton;

@property (nonatomic, strong) UIView *paneContainer;
@property (nonatomic, strong) UITableView *outputTable;
@property (nonatomic, strong) UITableView *historyTable;
@property (nonatomic, strong) UITableView *autoexecTable;
@property (nonatomic, strong) VLTEmptyStateView *outputEmptyView;
@property (nonatomic, strong) VLTEmptyStateView *historyEmptyView;
@property (nonatomic, strong) VLTEmptyStateView *autoexecEmptyView;

@property (nonatomic, assign) NSInteger paneIndex;
@property (nonatomic, assign) BOOL executeInFlight;
@property (nonatomic, copy) NSString *autoexecSignature;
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

	[self buildTopControls];
	[self buildEditor];
	[self buildPaneControls];
	[self buildPanes];

	[mainStack addArrangedSubview:self.bridgeRow];
	[mainStack addArrangedSubview:self.executeRow];
	[mainStack addArrangedSubview:self.editor];
	[mainStack addArrangedSubview:self.paneHeader];
	[mainStack addArrangedSubview:self.paneContainer];
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.paneIndex = 0;
	self.executeInFlight = NO;
	self.view.tintColor = VLTTheme.accentColor;

	NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
	[center addObserver:self selector:@selector(scriptsChanged:) name:VLTScriptsDidChangeNotification object:nil];
	[center addObserver:self selector:@selector(eventsChanged:) name:VLTBridgeEventsDidChangeNotification object:nil];
	[center addObserver:self selector:@selector(bridgeStatusChanged:) name:VLTBridgeStatusDidChangeNotification object:nil];
	[center addObserver:self selector:@selector(themeChanged:) name:VLTThemeDidChangeNotification object:nil];

	[self updateBridgeButton];
	[self updateContextControl];
	[self updatePaneHeader];
	[self setPane:0 dismissKeyboard:NO];
	self.autoexecSignature = [self currentAutoexecSignature];
	[[VLTBridgeClient shared] start];
}

- (void)dealloc {
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - UI construction

- (void)buildTopControls {
	UIButton *bridgeButton = [UIButton buttonWithType:UIButtonTypeSystem];
	bridgeButton.translatesAutoresizingMaskIntoConstraints = NO;
	bridgeButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
	[bridgeButton addTarget:self action:@selector(bridgeTapped) forControlEvents:UIControlEventTouchUpInside];
	[bridgeButton.heightAnchor constraintEqualToConstant:32.0].active = YES;
	[bridgeButton setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
	self.bridgeButton = bridgeButton;

	UITextField *nameField = VLTMakingTextField(@"Name");
	nameField.returnKeyType = UIReturnKeyDone;
	nameField.delegate = self;
	nameField.font = [VLTTheme roundedFontOfSize:12.0 weight:UIFontWeightMedium];
	[nameField.heightAnchor constraintEqualToConstant:32.0].active = YES;
	[nameField.widthAnchor constraintEqualToConstant:96.0].active = YES;
	[nameField setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	self.nameField = nameField;

	UIStackView *row = VLTMakingHorizontalStack(8.0);
	[row addArrangedSubview:bridgeButton];
	[row addArrangedSubview:nameField];
	self.bridgeRow = row;

	VLTAccentSegmentedControl *contexts = [[VLTAccentSegmentedControl alloc] initWithItems:@[@"Plugin", @"Server", @"Client"]];
	[contexts addTarget:self action:@selector(contextChanged:) forControlEvents:UIControlEventValueChanged];
	[contexts.heightAnchor constraintEqualToConstant:34.0].active = YES;
	[contexts setContentHuggingPriority:200.0 forAxis:UILayoutConstraintAxisHorizontal];
	self.contextControl = contexts;

	VLTPillButton *execute = [[VLTPillButton alloc] initWithTitle:@"Ausführen" symbol:@"play.fill" style:VLTPillStyleFilled];
	[execute addTarget:self action:@selector(executeTapped) forControlEvents:UIControlEventTouchUpInside];
	[execute.heightAnchor constraintGreaterThanOrEqualToConstant:34.0].active = YES;
	[execute setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	[execute setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	self.executeButton = execute;

	UIStackView *row2 = VLTMakingHorizontalStack(8.0);
	[row2 addArrangedSubview:contexts];
	[row2 addArrangedSubview:execute];
	self.executeRow = row2;
}

- (void)buildEditor {
	self.editor = [[VLTLuaEditorView alloc] initWithFrame:CGRectZero];
	self.editor.text = @"-- Luau (echte Studio-Kontexte)\nprint(\"PlaceId:\", game.PlaceId)\nlocal player = game:GetService(\"Players\").LocalPlayer\nprint(\"LocalPlayer:\", player and player.Name or \"kein LocalPlayer\")\n";
	self.editorHeightConstraint = [self.editor.heightAnchor constraintEqualToConstant:164.0];
	self.editorHeightConstraint.priority = 750.0;
	self.editorHeightConstraint.active = YES;
}

- (void)buildPaneControls {
	VLTAccentSegmentedControl *segments = [[VLTAccentSegmentedControl alloc] initWithItems:@[@"Output", @"Verlauf", @"Autoexec"]];
	[segments addTarget:self action:@selector(paneChanged:) forControlEvents:UIControlEventValueChanged];
	[segments.heightAnchor constraintEqualToConstant:34.0].active = YES;
	[segments setContentHuggingPriority:200.0 forAxis:UILayoutConstraintAxisHorizontal];
	self.paneControl = segments;

	VLTPillButton *clear = [[VLTPillButton alloc] initWithTitle:@"Leeren" symbol:nil style:VLTPillStyleDestructive];
	[clear addTarget:self action:@selector(clearTapped) forControlEvents:UIControlEventTouchUpInside];
	[clear setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	[clear setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	self.clearButton = clear;

	VLTPillButton *addAuto = [[VLTPillButton alloc] initWithTitle:@"Auto" symbol:@"plus" style:VLTPillStyleSecondary];
	[addAuto addTarget:self action:@selector(addAutoexecTapped) forControlEvents:UIControlEventTouchUpInside];
	[addAuto setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	[addAuto setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
	addAuto.hidden = YES;
	self.addAutoButton = addAuto;

	UIStackView *actions = VLTMakingHorizontalStack(4.0);
	[actions addArrangedSubview:clear];
	[actions addArrangedSubview:addAuto];

	UIStackView *header = VLTMakingHorizontalStack(8.0);
	[header addArrangedSubview:segments];
	[header addArrangedSubview:actions];
	self.paneHeader = header;
}

- (UITableView *)makeTableWithIdentifier:(NSString *)identifier estimatedHeight:(CGFloat)estimatedHeight {
	UITableView *table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
	table.translatesAutoresizingMaskIntoConstraints = NO;
	table.backgroundColor = [UIColor clearColor];
	table.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.08];
	table.separatorInset = UIEdgeInsetsMake(0.0, 14.0, 0.0, 14.0);
	table.rowHeight = UITableViewAutomaticDimension;
	table.estimatedRowHeight = estimatedHeight;
	table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
	table.contentInset = UIEdgeInsetsMake(2.0, 0.0, 12.0, 0.0);
	table.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
	table.dataSource = self;
	table.delegate = self;
	[table registerClass:VLTOutputCell.class forCellReuseIdentifier:kOutputCellID];
	[table registerClass:VLTHistoryCell.class forCellReuseIdentifier:kHistoryCellID];
	[table registerClass:VLTAutoexecCell.class forCellReuseIdentifier:kAutoexecCellID];
	return table;
}

- (void)buildPanes {
	self.paneContainer = [[UIView alloc] initWithFrame:CGRectZero];
	self.paneContainer.translatesAutoresizingMaskIntoConstraints = NO;
	self.paneContainer.backgroundColor = [UIColor clearColor];
	[self.paneContainer setContentHuggingPriority:1.0 forAxis:UILayoutConstraintAxisVertical];
	[self.paneContainer setContentCompressionResistancePriority:1.0 forAxis:UILayoutConstraintAxisVertical];

	self.outputTable = [self makeTableWithIdentifier:kOutputCellID estimatedHeight:28.0];
	self.outputTable.separatorStyle = UITableViewCellSeparatorStyleNone;
	self.historyTable = [self makeTableWithIdentifier:kHistoryCellID estimatedHeight:64.0];
	self.autoexecTable = [self makeTableWithIdentifier:kAutoexecCellID estimatedHeight:52.0];

	for (UITableView *table in @[self.outputTable, self.historyTable, self.autoexecTable]) {
		[self.paneContainer addSubview:table];
		[NSLayoutConstraint activateConstraints:@[
			[table.topAnchor constraintEqualToAnchor:self.paneContainer.topAnchor],
			[table.leadingAnchor constraintEqualToAnchor:self.paneContainer.leadingAnchor],
			[table.trailingAnchor constraintEqualToAnchor:self.paneContainer.trailingAnchor],
			[table.bottomAnchor constraintEqualToAnchor:self.paneContainer.bottomAnchor],
		]];
	}
	self.historyTable.hidden = YES;
	self.autoexecTable.hidden = YES;

	self.outputEmptyView = [[VLTEmptyStateView alloc] initWithText:@"Noch keine Ausgaben.\nFühre ein Script aus."];
	self.historyEmptyView = [[VLTEmptyStateView alloc] initWithText:@"Noch keine Ausführungen."];
	self.autoexecEmptyView = [[VLTEmptyStateView alloc] initWithText:@"Kein Autoexec.\nWähle Server oder Client, schreibe Code und tippe auf „Auto“."];
}

#pragma mark - Theme

- (void)applyTheme {
	if (!self.isViewLoaded) return;
	self.view.tintColor = VLTTheme.accentColor;
	self.nameField.tintColor = VLTTheme.accentColor;
	self.executeButton.enabled = !self.executeInFlight;
	[self.contextControl refreshAppearance];
	[self.paneControl refreshAppearance];
	[self.executeButton refreshAppearance];
	[self.clearButton refreshAppearance];
	[self.addAutoButton refreshAppearance];
	[self.editor applyTheme];
	[self updateBridgeButton];
	[self reloadAllPanes];
}

- (void)themeChanged:(NSNotification *)notification {
	[self applyTheme];
}

#pragma mark - Status and bridge

- (void)updateBridgeButton {
	VLTBridgeClient *bridge = VLTBridgeClient.shared;
	NSString *url = bridge.baseURLString;
	NSString *host = url;
	NSURLComponents *components = [NSURLComponents componentsWithString:url];
	if (components.host.length > 0) {
		host = components.port ? [NSString stringWithFormat:@"%@:%@", components.host, components.port] : components.host;
	}
	BOOL online = bridge.isConnected;
	UIButtonConfiguration *configuration = [UIButtonConfiguration plainButtonConfiguration];
	configuration.image = [UIImage systemImageNamed:(online ? @"network" : @"wifi.slash")
		withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12.0 weight:UIImageSymbolWeightSemibold]];
	configuration.imagePadding = 5.0;
	configuration.title = [NSString stringWithFormat:@"Bridge %@ · %@", host, online ? @"Online" : @"Offline"];
	configuration.titleLineBreakMode = NSLineBreakByTruncatingMiddle;
	configuration.baseForegroundColor = online ? VLTTheme.primaryTextColor : VLTTheme.warningColor;
	configuration.background.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
	configuration.background.strokeColor = online ? [VLTTheme.accentColor colorWithAlphaComponent:0.45] : [VLTTheme.warningColor colorWithAlphaComponent:0.4];
	configuration.background.strokeWidth = 1.0;
	configuration.background.cornerRadius = 9.0;
	configuration.contentInsets = NSDirectionalEdgeInsetsMake(6.0, 8.0, 6.0, 8.0);
	UIFont *font = [VLTTheme roundedFontOfSize:11.0 weight:UIFontWeightMedium];
	configuration.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *incoming) {
		NSMutableDictionary<NSAttributedStringKey, id> *out = [incoming mutableCopy];
		out[NSFontAttributeName] = font;
		return out;
	};
	self.bridgeButton.configuration = configuration;
	self.bridgeButton.tintColor = online ? VLTTheme.accentColor : VLTTheme.warningColor;
	self.bridgeButton.accessibilityLabel = [NSString stringWithFormat:@"Bridge-Server %@, %@. Tippen zum Ändern.", url, online ? @"verbunden" : @"nicht erreichbar"];
}

- (void)bridgeTapped {
	[self.view endEditing:YES];
	VLTBridgeClient *bridge = VLTBridgeClient.shared;
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Bridge-Server"
		message:@"Adresse des VoltageBridge auf dem PC mit Roblox Studio, z. B. http://192.168.1.50:8787"
		preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
		field.text = bridge.baseURLString;
		field.placeholder = @"http://192.168.1.50:8787";
		field.keyboardType = UIKeyboardTypeURL;
		field.autocapitalizationType = UITextAutocapitalizationTypeNone;
		field.autocorrectionType = UITextAutocorrectionTypeNo;
		field.clearButtonMode = UITextFieldViewModeWhileEditing;
	}];
	[alert addAction:[UIAlertAction actionWithTitle:@"Abbrechen" style:UIAlertActionStyleCancel handler:nil]];
	__weak typeof(self) weakSelf = self;
	[alert addAction:[UIAlertAction actionWithTitle:@"Speichern" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
		__strong typeof(weakSelf) strongSelf = weakSelf;
		if (!strongSelf) return;
		NSString *raw = VLTTrimmedText(alert.textFields.firstObject.text);
		if (raw.length == 0) {
			[VLTToast showMessage:@"Die Adresse ist leer." style:VLTToastStyleError inView:strongSelf.view.window ?: strongSelf.view];
			return;
		}
		NSString *lower = raw.lowercaseString;
		if (![lower hasPrefix:@"http://"] && ![lower hasPrefix:@"https://"]) raw = [@"http://" stringByAppendingString:raw];
		NSURLComponents *components = [NSURLComponents componentsWithString:raw];
		if (!components || components.host.length == 0) {
			[VLTToast showMessage:@"Ungültige Adresse. Beispiel: http://192.168.1.50:8787" style:VLTToastStyleError inView:strongSelf.view.window ?: strongSelf.view duration:3.4];
			return;
		}
	
		bridge.baseURLString = raw;
		[bridge start];
		[strongSelf updateBridgeButton];
		VLTHapticNotification(UINotificationFeedbackTypeSuccess);
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)bridgeStatusChanged:(NSNotification *)notification {
	if (!self.isViewLoaded) return;
	[self updateBridgeButton];
	if (VLTBridgeClient.shared.isConnected) [VLTBridgeClient.shared syncAutoexec];
}

#pragma mark - Context and panes

- (void)updateContextControl {
	NSInteger saved = [[NSUserDefaults standardUserDefaults] integerForKey:kContextDefaultsKey];
	if (saved < 0 || saved > 2) saved = 2;
	if (self.contextControl.selectedSegmentIndex != saved) self.contextControl.selectedSegmentIndex = saved;
}

- (void)contextChanged:(UISegmentedControl *)sender {
	[[NSUserDefaults standardUserDefaults] setInteger:sender.selectedSegmentIndex forKey:kContextDefaultsKey];
	VLTHapticSelection();
}

- (NSString *)selectedContext {
	NSArray<NSString *> *keys = VLTContextKeys();
	NSInteger index = MAX(0, MIN((NSInteger)keys.count - 1, self.contextControl.selectedSegmentIndex));
	return keys[(NSUInteger)index];
}

- (void)updatePaneHeader {
	self.outputTable.hidden = self.paneIndex != 0;
	self.historyTable.hidden = self.paneIndex != 1;
	self.autoexecTable.hidden = self.paneIndex != 2;
	self.clearButton.hidden = self.paneIndex == 2;
	self.addAutoButton.hidden = self.paneIndex != 2;
}

- (void)paneChanged:(UISegmentedControl *)sender {
	VLTHapticSelection();
	[self setPane:sender.selectedSegmentIndex dismissKeyboard:YES];
}

- (void)setPane:(NSInteger)index dismissKeyboard:(BOOL)dismissKeyboard {
	index = MAX(0, MIN(2, index));
	self.paneIndex = index;
	if (self.paneControl.selectedSegmentIndex != index) self.paneControl.selectedSegmentIndex = index;
	[self updatePaneHeader];
	if (dismissKeyboard) [self.view endEditing:YES];
	[self reloadPane:index];
	if (index == 0) [self scrollOutputToBottomAnimated:NO];
}

- (void)refreshFromConfig {
	if (!self.isViewLoaded) return;
	[[VLTBridgeClient shared] start];
	[self updateBridgeButton];
	[self reloadAllPanes];
}

- (void)reloadAllPanes {
	if (!self.isViewLoaded) return;
	[self reloadPane:0];
	[self reloadPane:1];
	[self updateEmptyStates];
}

- (void)reloadPane:(NSInteger)index {
	if (!self.isViewLoaded) return;
	if (index == 0) {
		[self.outputTable reloadData];
		self.outputTable.backgroundView = VLTBridgeClient.shared.events.count == 0 ? self.outputEmptyView : nil;
	} else if (index == 1) {
		[self.historyTable reloadData];
		self.historyTable.backgroundView = [VLTScriptStore shared].history.count == 0 ? self.historyEmptyView : nil;
	} else if (index == 2) {
		[self.autoexecTable reloadData];
		self.autoexecTable.backgroundView = [VLTScriptStore shared].autoExecScripts.count == 0 ? self.autoexecEmptyView : nil;
	}
}

- (void)updateEmptyStates {
	if (!self.isViewLoaded) return;
	self.outputTable.backgroundView = VLTBridgeClient.shared.events.count == 0 ? self.outputEmptyView : nil;
	self.historyTable.backgroundView = [VLTScriptStore shared].history.count == 0 ? self.historyEmptyView : nil;
	self.autoexecTable.backgroundView = [VLTScriptStore shared].autoExecScripts.count == 0 ? self.autoexecEmptyView : nil;
}

- (void)scrollOutputToBottomAnimated:(BOOL)animated {
	NSInteger count = (NSInteger)VLTBridgeClient.shared.events.count;
	if (count == 0) return;
	dispatch_async(dispatch_get_main_queue(), ^{
		if (self.paneIndex != 0 || !self.isViewLoaded) return;
		NSInteger current = (NSInteger)VLTBridgeClient.shared.events.count;
		if (current == 0) return;
		[self.outputTable scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:current - 1 inSection:0]
								  atScrollPosition:UITableViewScrollPositionBottom animated:animated];
	});
}

#pragma mark - Notifications

- (void)eventsChanged:(NSNotification *)notification {
	if (!self.isViewLoaded) return;
	if (self.paneIndex == 0) {
		[self reloadPane:0];
		[self scrollOutputToBottomAnimated:NO];
	}
}

- (NSString *)currentAutoexecSignature {
	NSMutableArray<NSString *> *parts = [NSMutableArray array];
	for (VLTScript *script in [VLTScriptStore shared].autoExecScripts) {
		[parts addObject:[NSString stringWithFormat:@"%@|%@|%@|%.0f", script.identifier ?: @"", script.context ?: @"", script.name ?: @"", script.updatedAt]];
	}
	return [parts componentsJoinedByString:@"\n"];
}

- (void)syncAutoexecIfNeeded {
	NSString *signature = [self currentAutoexecSignature];
	if ([signature isEqualToString:self.autoexecSignature]) return;
	self.autoexecSignature = signature;
	if (VLTBridgeClient.shared.isConnected) [VLTBridgeClient.shared syncAutoexec];
}

- (void)scriptsChanged:(NSNotification *)notification {
	if (!self.isViewLoaded) return;
	[self reloadPane:1];
	[self reloadPane:2];
	[self updateEmptyStates];
	[self syncAutoexecIfNeeded];
}

#pragma mark - Table data

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
	if (tableView == self.outputTable) return (NSInteger)VLTBridgeClient.shared.events.count;
	if (tableView == self.historyTable) return (NSInteger)[VLTScriptStore shared].history.count;
	if (tableView == self.autoexecTable) return (NSInteger)[VLTScriptStore shared].autoExecScripts.count;
	return 0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	if (tableView == self.outputTable) {
		VLTOutputCell *cell = [tableView dequeueReusableCellWithIdentifier:kOutputCellID forIndexPath:indexPath];
		NSArray<VLTBridgeEvent *> *events = VLTBridgeClient.shared.events;
		if (indexPath.row < (NSInteger)events.count) [cell configureWithEvent:events[(NSUInteger)indexPath.row]];
		return cell;
	}
	if (tableView == self.historyTable) {
		VLTHistoryCell *cell = [tableView dequeueReusableCellWithIdentifier:kHistoryCellID forIndexPath:indexPath];
		NSArray<VLTRunRecord *> *history = [VLTScriptStore shared].history;
		if (indexPath.row < (NSInteger)history.count) [cell configureWithRun:history[(NSUInteger)indexPath.row]];
		return cell;
	}
	VLTAutoexecCell *cell = [tableView dequeueReusableCellWithIdentifier:kAutoexecCellID forIndexPath:indexPath];
	NSArray<VLTScript *> *scripts = [VLTScriptStore shared].autoExecScripts;
	if (indexPath.row < (NSInteger)scripts.count) [cell configureWithScript:scripts[(NSUInteger)indexPath.row]];
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	if (tableView != self.autoexecTable) return;
	NSArray<VLTScript *> *scripts = [VLTScriptStore shared].autoExecScripts;
	if (indexPath.row >= (NSInteger)scripts.count) return;
	VLTScript *script = scripts[(NSUInteger)indexPath.row];
	self.editor.text = script.source ?: @"";
	self.nameField.text = script.name;
	NSUInteger contextIndex = [VLTContextKeys() indexOfObject:script.context];
	if (contextIndex != NSNotFound) {
		self.contextControl.selectedSegmentIndex = (NSInteger)contextIndex;
		[[NSUserDefaults standardUserDefaults] setInteger:(NSInteger)contextIndex forKey:kContextDefaultsKey];
	}
	VLTHapticSelection();
	[self.view endEditing:YES];
	[VLTToast showMessage:[NSString stringWithFormat:@"„%@“ in den Editor geladen", script.name] style:VLTToastStyleInfo inView:self.view.window ?: self.view];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
	if (tableView != self.autoexecTable) return nil;
	NSArray<VLTScript *> *scripts = [VLTScriptStore shared].autoExecScripts;
	if (indexPath.row >= (NSInteger)scripts.count) return nil;
	VLTScript *script = scripts[(NSUInteger)indexPath.row];
	NSString *identifier = [script.identifier copy];
	NSString *name = [script.name copy];
	UIContextualAction *delete = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Löschen"
		handler:^(__unused UIContextualAction *action, __unused UIView *sourceView, void (^completionHandler)(BOOL)) {
			[[VLTScriptStore shared] deleteScriptWithIdentifier:identifier];
			VLTHapticNotification(UINotificationFeedbackTypeWarning);
			[VLTToast showMessage:[NSString stringWithFormat:@"„%@“ aus Autoexec gelöscht", name] style:VLTToastStyleInfo inView:self.view.window ?: self.view];
			completionHandler(YES);
		}];
	delete.backgroundColor = VLTTheme.errorColor;
	UISwipeActionsConfiguration *configuration = [UISwipeActionsConfiguration configurationWithActions:@[delete]];
	configuration.performsFirstActionWithFullSwipe = YES;
	return configuration;
}

#pragma mark - Actions

- (void)setExecutingUI:(BOOL)running {
	if (running) {
		[self.executeButton setTitleText:@"Senden…"];
		[self.executeButton setSymbolName:@"hourglass"];
		self.executeButton.enabled = NO;
	} else {
		[self.executeButton setTitleText:@"Ausführen"];
		[self.executeButton setSymbolName:@"play.fill"];
		self.executeButton.enabled = YES;
	}
}

- (NSString *)defaultNameForSource:(NSString *)source {
	for (NSString *line in [source componentsSeparatedByString:@"\n"]) {
		NSString *trimmed = VLTTrimmedText(line);
		if (trimmed.length == 0 || [trimmed hasPrefix:@"--"]) continue;
		if (trimmed.length > 36) trimmed = [[trimmed substringToIndex:36] stringByAppendingString:@"…"];
		return trimmed;
	}
	return @"Snippet";
}

- (void)executeTapped {
	if (self.executeInFlight) return;
	NSString *source = self.editor.text ?: @"";
	NSString *trimmed = VLTTrimmedText(source);
	if (trimmed.length == 0) {
		VLTHapticNotification(UINotificationFeedbackTypeError);
		[VLTToast showMessage:@"Der Editor ist leer." style:VLTToastStyleError inView:self.view.window ?: self.view];
		return;
	}
	[self.view endEditing:YES];
	NSString *context = [self selectedContext];
	NSString *name = VLTTrimmedText(self.nameField.text);
	if (name.length == 0) name = [self defaultNameForSource:source];
	self.executeInFlight = YES;
	[self setExecutingUI:YES];
	VLTHapticImpact(UIImpactFeedbackStyleMedium);
	__weak typeof(self) weakSelf = self;
	[[VLTBridgeClient shared] executeCode:source name:name context:context completion:^(NSString *jobID, NSError *error) {
		__strong typeof(weakSelf) strongSelf = weakSelf;
		if (!strongSelf) return;
		strongSelf.executeInFlight = NO;
		[strongSelf setExecutingUI:NO];
		UIView *host = strongSelf.view.window ?: strongSelf.view;
		if (error || jobID.length == 0) {
			VLTHapticNotification(UINotificationFeedbackTypeError);
			[VLTToast showMessage:error.localizedDescription ?: @"Senden fehlgeschlagen." style:VLTToastStyleError inView:host duration:3.8];
			return;
		}
		VLTHapticNotification(UINotificationFeedbackTypeSuccess);
		[VLTToast showMessage:[NSString stringWithFormat:@"%@ → %@", name, VLTContextTitle(context)] style:VLTToastStyleSuccess inView:host];
		[strongSelf setPane:0 dismissKeyboard:NO];
	}];
}

- (void)clearTapped {
	UIView *host = self.view.window ?: self.view;
	if (self.paneIndex == 0) {
		[[VLTBridgeClient shared] clearEvents];
		VLTHapticImpact(UIImpactFeedbackStyleLight);
	} else if (self.paneIndex == 1) {
		if ([VLTScriptStore shared].history.count == 0) return;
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
	}
	(void)host;
}

- (void)addAutoexecTapped {
	NSString *source = self.editor.text ?: @"";
	if (VLTTrimmedText(source).length == 0) {
		VLTHapticNotification(UINotificationFeedbackTypeError);
		[VLTToast showMessage:@"Der Editor ist leer." style:VLTToastStyleError inView:self.view.window ?: self.view];
		return;
	}
	NSString *context = [self selectedContext];
	if ([context isEqualToString:@"plugin"]) {
		VLTHapticNotification(UINotificationFeedbackTypeWarning);
		[VLTToast showMessage:@"Autoexec läuft beim Play-Start. Wähle Server oder Client." style:VLTToastStyleWarning inView:self.view.window ?: self.view duration:3.0];
		return;
	}
	[self.view endEditing:YES];
	NSString *name = VLTTrimmedText(self.nameField.text);
	if (name.length == 0) name = [self defaultNameForSource:source];
	VLTScript *script = [[VLTScriptStore shared] addAutoexecScriptWithName:name source:source context:context];
	VLTHapticNotification(UINotificationFeedbackTypeSuccess);
	[VLTToast showMessage:[NSString stringWithFormat:@"Autoexec: %@ (%@)", script.name, VLTContextTitle(context)] style:VLTToastStyleSuccess inView:self.view.window ?: self.view];
	[self setPane:2 dismissKeyboard:NO];
}

#pragma mark - UITextFieldDelegate

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
	[textField resignFirstResponder];
	return YES;
}

@end
