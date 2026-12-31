#import "VLTBrowserViewController.h"
#import "VLTTheme.h"
#import "VLTComponents.h"
#import "VLTToast.h"
#import "VLTHaptics.h"
#import <WebKit/WebKit.h>

static NSString *const kVLTBrowserHomeURLString = @"https://www.google.com/";

@interface VLTBrowserViewController () <UITextFieldDelegate, WKNavigationDelegate, WKUIDelegate>
@property (nonatomic, strong) UIView *navBar;
@property (nonatomic, strong) UIButton *backButton;
@property (nonatomic, strong) UIButton *forwardButton;
@property (nonatomic, strong) UITextField *addressField;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIButton *reloadButton;
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, assign) BOOL didLoadHome;
@property (nonatomic, assign) BOOL loading;
@end

@implementation VLTBrowserViewController

#pragma mark - Lifecycle

- (void)loadView {
	UIView *root = [[UIView alloc] initWithFrame:CGRectZero];
	root.backgroundColor = [UIColor clearColor];
	self.view = root;

	_navBar = [[UIView alloc] init];
	_navBar.translatesAutoresizingMaskIntoConstraints = NO;
	_navBar.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.07];
	_navBar.layer.cornerRadius = 12.0;
	_navBar.layer.cornerCurve = kCACornerCurveContinuous;
	_navBar.layer.borderWidth = 1.0;
	_navBar.layer.borderColor = VLTTheme.cardBorderColor.CGColor;
	[root addSubview:_navBar];

	_backButton = VLTMakingIconButton(@"chevron.left", 14.0, VLTTheme.primaryTextColor);
	_backButton.accessibilityLabel = @"Zurück";
	_backButton.enabled = NO;
	[_backButton addTarget:self action:@selector(goBackTapped) forControlEvents:UIControlEventTouchUpInside];

	_forwardButton = VLTMakingIconButton(@"chevron.right", 14.0, VLTTheme.primaryTextColor);
	_forwardButton.accessibilityLabel = @"Vorwärts";
	_forwardButton.enabled = NO;
	[_forwardButton addTarget:self action:@selector(goForwardTapped) forControlEvents:UIControlEventTouchUpInside];

	_addressField = VLTMakingTextField(@"Google oder URL");
	_addressField.delegate = self;
	_addressField.returnKeyType = UIReturnKeyGo;
	_addressField.keyboardType = UIKeyboardTypeWebSearch;
	_addressField.font = [VLTTheme roundedFontOfSize:13.0 weight:UIFontWeightMedium];
	_addressField.text = @"google.com";
	[_addressField.heightAnchor constraintEqualToConstant:32.0].active = YES;

	UIView *reloadContainer = [[UIView alloc] init];
	reloadContainer.translatesAutoresizingMaskIntoConstraints = NO;
	[reloadContainer.widthAnchor constraintEqualToConstant:30.0].active = YES;
	[reloadContainer.heightAnchor constraintEqualToConstant:32.0].active = YES;

	_spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
	_spinner.translatesAutoresizingMaskIntoConstraints = NO;
	_spinner.hidesWhenStopped = YES;
	_spinner.color = VLTTheme.secondaryTextColor;
	[reloadContainer addSubview:_spinner];

	_reloadButton = VLTMakingIconButton(@"arrow.clockwise", 14.0, VLTTheme.accentColor);
	_reloadButton.accessibilityLabel = @"Neu laden";
	[_reloadButton addTarget:self action:@selector(reloadTapped) forControlEvents:UIControlEventTouchUpInside];
	[reloadContainer addSubview:_reloadButton];

	[NSLayoutConstraint activateConstraints:@[
		[_spinner.centerXAnchor constraintEqualToAnchor:reloadContainer.centerXAnchor],
		[_spinner.centerYAnchor constraintEqualToAnchor:reloadContainer.centerYAnchor],
		[_reloadButton.centerXAnchor constraintEqualToAnchor:reloadContainer.centerXAnchor],
		[_reloadButton.centerYAnchor constraintEqualToAnchor:reloadContainer.centerYAnchor],
		[_backButton.widthAnchor constraintEqualToConstant:30.0],
		[_backButton.heightAnchor constraintEqualToConstant:32.0],
		[_forwardButton.widthAnchor constraintEqualToConstant:30.0],
		[_forwardButton.heightAnchor constraintEqualToConstant:32.0],
	]];

	UIStackView *row = VLTMakingHorizontalStack(3.0);
	[row addArrangedSubview:_backButton];
	[row addArrangedSubview:_forwardButton];
	[row addArrangedSubview:_addressField];
	[row addArrangedSubview:reloadContainer];
	[_navBar addSubview:row];

	WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
	configuration.allowsInlineMediaPlayback = YES;
	configuration.defaultWebpagePreferences.allowsContentJavaScript = YES;
	_webView = [[WKWebView alloc] initWithFrame:CGRectZero configuration:configuration];
	_webView.translatesAutoresizingMaskIntoConstraints = NO;
	_webView.navigationDelegate = self;
	_webView.UIDelegate = self;
	_webView.allowsBackForwardNavigationGestures = YES;
	_webView.opaque = YES;
	_webView.backgroundColor = [UIColor colorWithWhite:0.09 alpha:1.0];
	_webView.scrollView.backgroundColor = [UIColor colorWithWhite:0.09 alpha:1.0];
	_webView.scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
	_webView.layer.cornerRadius = 14.0;
	_webView.layer.cornerCurve = kCACornerCurveContinuous;
	_webView.layer.borderWidth = 1.0;
	_webView.layer.borderColor = VLTTheme.cardBorderColor.CGColor;
	_webView.clipsToBounds = YES;
	[root addSubview:_webView];

	[NSLayoutConstraint activateConstraints:@[
		[_navBar.topAnchor constraintEqualToAnchor:root.topAnchor constant:8.0],
		[_navBar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:10.0],
		[_navBar.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-10.0],
		[_navBar.heightAnchor constraintEqualToConstant:42.0],

		[row.topAnchor constraintEqualToAnchor:_navBar.topAnchor constant:5.0],
		[row.bottomAnchor constraintEqualToAnchor:_navBar.bottomAnchor constant:-5.0],
		[row.leadingAnchor constraintEqualToAnchor:_navBar.leadingAnchor constant:5.0],
		[row.trailingAnchor constraintEqualToAnchor:_navBar.trailingAnchor constant:-5.0],

		[_webView.topAnchor constraintEqualToAnchor:_navBar.bottomAnchor constant:8.0],
		[_webView.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:10.0],
		[_webView.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-10.0],
		[_webView.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-10.0],
	]];
}

- (void)viewDidLoad {
	[super viewDidLoad];
	[self applyTheme];
	[self updateLoadingState:NO];
	[self updateNavButtons];
}

#pragma mark - Public

- (void)prepareForDisplay {
	if (self.didLoadHome) return;
	self.didLoadHome = YES;
	[self loadRequestForURLString:kVLTBrowserHomeURLString];
}

- (void)applyTheme {
	if (!self.isViewLoaded) return;
	UIColor *accent = VLTTheme.accentColor;
	self.navBar.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.07];
	self.navBar.layer.borderColor = VLTTheme.cardBorderColor.CGColor;
	self.addressField.textColor = VLTTheme.primaryTextColor;
	self.addressField.tintColor = accent;
	self.addressField.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.075];
	self.backButton.tintColor = VLTTheme.primaryTextColor;
	self.forwardButton.tintColor = VLTTheme.primaryTextColor;
	self.reloadButton.tintColor = accent;
	self.spinner.color = VLTTheme.secondaryTextColor;
	self.webView.layer.borderColor = VLTTheme.cardBorderColor.CGColor;
}

#pragma mark - Navigation helpers

- (void)loadRequestForURLString:(NSString *)urlString {
	NSURL *url = [NSURL URLWithString:urlString];
	if (!url) return;
	NSURLRequest *request = [NSURLRequest requestWithURL:url
											 cachePolicy:NSURLRequestUseProtocolCachePolicy
										 timeoutInterval:30.0];
	[self.webView loadRequest:request];
}

- (nullable NSURL *)URLFromInput:(NSString *)input {
	NSString *text = [input stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if (text.length == 0) return nil;
	NSString *lowercase = text.lowercaseString;
	BOOL hasHTTPScheme = [lowercase hasPrefix:@"http://"] || [lowercase hasPrefix:@"https://"];
	if ([text rangeOfString:@"://"].location != NSNotFound && !hasHTTPScheme) return nil;
	BOOL looksLikeURL = hasHTTPScheme ||
		([text rangeOfString:@" "].location == NSNotFound &&
		 ([text rangeOfString:@"."].location != NSNotFound || [lowercase hasPrefix:@"localhost"]));
	NSString *candidate = nil;
	if (looksLikeURL) {
		candidate = hasHTTPScheme ? text : [@"https://" stringByAppendingString:text];
	} else {
		NSMutableCharacterSet *queryAllowed = [[NSCharacterSet alphanumericCharacterSet] mutableCopy];
		[queryAllowed addCharactersInString:@"-._~"];
		NSString *query = [text stringByAddingPercentEncodingWithAllowedCharacters:queryAllowed] ?: @"";
		candidate = [NSString stringWithFormat:@"https://www.google.com/search?q=%@", query];
	}
	NSURL *url = [NSURL URLWithString:candidate];
	if (!url) {
		NSString *encoded = [candidate stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
		if (encoded) url = [NSURL URLWithString:encoded];
	}
	if (!url || url.host.length == 0) return nil;
	NSString *scheme = url.scheme.lowercaseString;
	if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return nil;
	return url;
}

- (void)updateLoadingState:(BOOL)loading {
	self.loading = loading;
	self.reloadButton.hidden = loading;
	if (loading) [self.spinner startAnimating];
	else [self.spinner stopAnimating];
	[self updateNavButtons];
}

- (void)updateNavButtons {
	self.backButton.enabled = self.webView.canGoBack;
	self.forwardButton.enabled = self.webView.canGoForward;
}

- (void)syncAddressFromWebView {
	if (self.addressField.isFirstResponder) return;
	NSString *text = self.webView.URL.absoluteString;
	if (text.length > 0) self.addressField.text = text;
}

#pragma mark - Actions

- (void)goBackTapped {
	if (!self.webView.canGoBack) return;
	VLTHapticSelection();
	[self.webView goBack];
}

- (void)goForwardTapped {
	if (!self.webView.canGoForward) return;
	VLTHapticSelection();
	[self.webView goForward];
}

- (void)reloadTapped {
	VLTHapticSelection();
	if (self.webView.isLoading) {
		[self.webView stopLoading];
		[self updateLoadingState:NO];
		return;
	}
	if (self.webView.URL) {
		[self.webView reload];
	} else {
		self.didLoadHome = NO;
		[self prepareForDisplay];
	}
}

#pragma mark - UITextFieldDelegate

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
	NSURL *url = [self URLFromInput:textField.text ?: @""];
	if (!url) {
		VLTHapticNotification(UINotificationFeedbackTypeError);
		[VLTToast showMessage:@"Ungültige Adresse. Nur http und https." style:VLTToastStyleError inView:self.view duration:2.6];
		return NO;
	}
	[textField resignFirstResponder];
	VLTHapticSelection();
	NSURLRequest *request = [NSURLRequest requestWithURL:url
											 cachePolicy:NSURLRequestUseProtocolCachePolicy
										 timeoutInterval:30.0];
	[self.webView loadRequest:request];
	return YES;
}

#pragma mark - WKNavigationDelegate

- (void)webView:(WKWebView *)webView didStartProvisionalNavigation:(WKNavigation *)navigation {
	[self updateLoadingState:YES];
}

- (void)webView:(WKWebView *)webView didCommitNavigation:(WKNavigation *)navigation {
	[self updateLoadingState:YES];
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
	[self updateLoadingState:NO];
	[self syncAddressFromWebView];
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
	[self handleNavigationError:error];
}

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
	[self handleNavigationError:error];
}

- (void)handleNavigationError:(NSError *)error {
	[self updateLoadingState:NO];
	if ([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled) return;
	VLTHapticNotification(UINotificationFeedbackTypeError);
	[VLTToast showMessage:@"Seite konnte nicht geladen werden." style:VLTToastStyleError inView:self.view duration:2.6];
}

- (void)webView:(WKWebView *)webView
	decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
	decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
	NSURL *url = navigationAction.request.URL;
	if (navigationAction.targetFrame == nil) {
		if (url) [webView loadRequest:navigationAction.request];
		decisionHandler(WKNavigationActionPolicyCancel);
		return;
	}
	NSString *scheme = url.scheme.lowercaseString;
	if (url && (scheme.length == 0 || [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"] || [scheme isEqualToString:@"about"])) {
		decisionHandler(WKNavigationActionPolicyAllow);
	} else {
		decisionHandler(WKNavigationActionPolicyCancel);
	}
}

@end
