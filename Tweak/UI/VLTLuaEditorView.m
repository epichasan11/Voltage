#import "VLTLuaEditorView.h"
#import "VLTTheme.h"
#import "VLTHaptics.h"
#import <math.h>

@class VLTLuaLineNumberView;

@interface VLTLuaLineNumberView : UIView
@property (nonatomic, weak, nullable) UITextView *textView;
@end

@implementation VLTLuaLineNumberView

- (instancetype)initWithFrame:(CGRect)frame {
	self = [super initWithFrame:frame];
	if (self) {
		self.backgroundColor = [UIColor clearColor];
		self.userInteractionEnabled = NO;
		self.contentMode = UIViewContentModeRedraw;
	}
	return self;
}

- (void)drawRect:(CGRect)rect {
	UITextView *textView = self.textView;
	if (!textView) return;
	[[UIColor colorWithWhite:0.02 alpha:0.35] setFill];
	UIRectFill(rect);
	CGFloat hairlineWidth = 1.0 / UIScreen.mainScreen.scale;
	[[UIColor colorWithWhite:1.0 alpha:0.07] setFill];
	UIRectFill(CGRectMake(CGRectGetWidth(self.bounds) - hairlineWidth, 0, hairlineWidth, CGRectGetHeight(self.bounds)));

	NSString *text = textView.text ?: @"";
	NSUInteger length = text.length;
	NSLayoutManager *layoutManager = textView.layoutManager;
	NSTextContainer *textContainer = textView.textContainer;
	[layoutManager ensureLayoutForTextContainer:textContainer];
	UIFont *font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightMedium];
	NSDictionary *attributes = @{
		NSFontAttributeName: font,
		NSForegroundColorAttributeName: [UIColor colorWithWhite:0.50 alpha:1.0],
	};
	CGFloat top = textView.textContainerInset.top - textView.contentOffset.y;
	CGFloat lineHeight = ceil(textView.font.lineHeight) + 3.0;
	CGFloat maxY = CGRectGetHeight(self.bounds) + 40.0;
	CGFloat minY = -40.0;
	NSUInteger cursor = 0;
	NSInteger lineNumber = 1;
	while (lineNumber <= 10000) {
		CGFloat y = top;
		if (length == 0) {
			y = top;
		} else if (cursor < length) {
			NSRange glyphRange = [layoutManager glyphRangeForCharacterRange:NSMakeRange(cursor, 1) actualCharacterRange:NULL];
			CGRect glyphRect = glyphRange.length > 0
				? [layoutManager boundingRectForGlyphRange:NSMakeRange(glyphRange.location, 1) inTextContainer:textContainer]
				: CGRectZero;
			y = glyphRect.origin.y + top;
		} else {
			/* Trailing empty line after the last newline. */
			CGFloat lastBaselineY = top;
			if (layoutManager.numberOfGlyphs > 0) {
				CGRect lastRect = [layoutManager boundingRectForGlyphRange:NSMakeRange(layoutManager.numberOfGlyphs - 1, 1) inTextContainer:textContainer];
				lastBaselineY = lastRect.origin.y + lastRect.size.height + top;
			}
			y = lastBaselineY;
		}
		if (y >= minY && y <= maxY) {
			NSString *number = [NSString stringWithFormat:@"%ld", (long)lineNumber];
			CGSize size = [number sizeWithAttributes:attributes];
			CGRect numberRect = CGRectMake(CGRectGetWidth(self.bounds) - size.width - 7.0, y, size.width, size.height);
			[number drawInRect:numberRect withAttributes:attributes];
		}
		if (cursor >= length) break;
		NSRange newline = [text rangeOfString:@"\n" options:0 range:NSMakeRange(cursor, length - cursor)];
		if (newline.location == NSNotFound) break;
		cursor = newline.location + 1;
		lineNumber++;
	}
}

@end

@interface VLTLuaEditorView () <UITextViewDelegate>
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) VLTLuaLineNumberView *gutterView;
@property (nonatomic, strong) UIToolbar *toolbar;
@property (nonatomic, strong) NSLayoutConstraint *gutterWidthConstraint;
@property (nonatomic, strong) NSRegularExpression *tokenizer;
@end

@implementation VLTLuaEditorView

- (instancetype)initWithFrame:(CGRect)frame {
	self = [super initWithFrame:frame];
	if (self) {
		self.translatesAutoresizingMaskIntoConstraints = NO;
		self.backgroundColor = [UIColor colorWithWhite:0.025 alpha:0.62];
		self.layer.cornerRadius = 14.0;
		self.layer.cornerCurve = kCACornerCurveContinuous;
		self.layer.borderWidth = 1.0;
		self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.09].CGColor;
		self.clipsToBounds = YES;

		static NSString *pattern = @"(--\\[\\[.*?\\]\\]|--[^\\n]*)|(\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*')|(\\b\\d+(?:\\.\\d+)?\\b)|(\\b(?:and|break|do|else|elseif|end|false|for|function|if|in|local|nil|not|or|repeat|return|then|true|until|while)\\b)|(\\b(?:print|warn|error|assert|pcall|tostring|tonumber|type|pairs|ipairs|next|select|unpack|setmetatable|getmetatable|rawget|rawset|rawequal|require|HttpGet|Instance|game|workspace|wait|task|getgenv|hookfunction|Voltage|string|table|math|os|debug|coroutine|bit)\\b)";
		_tokenizer = [NSRegularExpression regularExpressionWithPattern:pattern
															  options:NSRegularExpressionDotMatchesLineSeparators
																error:nil];

		_gutterView = [[VLTLuaLineNumberView alloc] initWithFrame:CGRectZero];
		_gutterView.translatesAutoresizingMaskIntoConstraints = NO;
		[self addSubview:_gutterView];

		_textView = [[UITextView alloc] initWithFrame:CGRectZero];
		_textView.translatesAutoresizingMaskIntoConstraints = NO;
		_textView.backgroundColor = [UIColor clearColor];
		_textView.textColor = [UIColor colorWithWhite:0.90 alpha:1.0];
		_textView.font = [VLTTheme monoFontOfSize:12.5 weight:UIFontWeightRegular];
		_textView.keyboardAppearance = UIKeyboardAppearanceDark;
		_textView.autocorrectionType = UITextAutocorrectionTypeNo;
		_textView.autocapitalizationType = UITextAutocapitalizationTypeNone;
		_textView.spellCheckingType = UITextSpellCheckingTypeNo;
		_textView.smartQuotesType = UITextSmartQuotesTypeNo;
		_textView.smartDashesType = UITextSmartDashesTypeNo;
		_textView.smartInsertDeleteType = UITextSmartInsertDeleteTypeNo;
		_textView.textContainerInset = UIEdgeInsetsMake(10.0, 6.0, 12.0, 8.0);
		_textView.textContainer.lineFragmentPadding = 0.0;
		_textView.textContainer.widthTracksTextView = YES;
		_textView.alwaysBounceVertical = YES;
		_textView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
		_textView.delegate = self;
		_textView.tintColor = VLTTheme.accentColor;
		[self addSubview:_textView];
		_gutterView.textView = _textView;

		_gutterWidthConstraint = [_gutterView.widthAnchor constraintEqualToConstant:34.0];
		[NSLayoutConstraint activateConstraints:@[
			[_gutterView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
			[_gutterView.topAnchor constraintEqualToAnchor:self.topAnchor],
			[_gutterView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
			_gutterWidthConstraint,
			[_textView.leadingAnchor constraintEqualToAnchor:_gutterView.trailingAnchor],
			[_textView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
			[_textView.topAnchor constraintEqualToAnchor:self.topAnchor],
			[_textView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
		]];

		[self buildToolbar];
		_textView.inputAccessoryView = _toolbar;
		[self applyTheme];
		[self updateLineNumbers];
	}
	return self;
}

- (void)dealloc {
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	_textView.delegate = nil;
}

#pragma mark - Toolbar

- (void)buildToolbar {
	_toolbar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, 320, 42)];
	_toolbar.barStyle = UIBarStyleBlack;
	_toolbar.translucent = YES;
	_toolbar.backgroundColor = [UIColor colorWithWhite:0.07 alpha:0.96];
	UIBarButtonItem *paste = [[UIBarButtonItem alloc] initWithTitle:@"Einfügen" style:UIBarButtonItemStylePlain target:self action:@selector(pasteTapped)];
	UIBarButtonItem *copy = [[UIBarButtonItem alloc] initWithTitle:@"Kopieren" style:UIBarButtonItemStylePlain target:self action:@selector(copyTapped)];
	UIBarButtonItem *copyAll = [[UIBarButtonItem alloc] initWithTitle:@"Alles" style:UIBarButtonItemStylePlain target:self action:@selector(copyAllTapped)];
	UIBarButtonItem *flexible = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
	UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithTitle:@"Fertig" style:UIBarButtonItemStyleDone target:self action:@selector(doneTapped)];
	_toolbar.items = @[paste, copy, copyAll, flexible, done];
	_toolbar.tintColor = VLTTheme.accentColor;
}

- (void)pasteTapped {
	NSString *string = UIPasteboard.generalPasteboard.string;
	if (string.length == 0) {
		VLTHapticNotification(UINotificationFeedbackTypeWarning);
		return;
	}
	[_textView insertText:string];
	[self highlightText];
	[self updateLineNumbers];
	VLTHapticImpact(UIImpactFeedbackStyleLight);
}

- (void)copyTapped {
	NSString *string = self.textView.text ?: @"";
	NSRange selection = _textView.selectedRange;
	if (selection.length > 0 && NSMaxRange(selection) <= string.length) {
		string = [string substringWithRange:selection];
	}
	UIPasteboard.generalPasteboard.string = string;
	VLTHapticImpact(UIImpactFeedbackStyleLight);
}

- (void)copyAllTapped {
	UIPasteboard.generalPasteboard.string = self.textView.text ?: @"";
	VLTHapticImpact(UIImpactFeedbackStyleLight);
}

- (void)doneTapped {
	[_textView resignFirstResponder];
}

#pragma mark - Text

- (NSString *)text {
	return self.textView.text ?: @"";
}

- (void)setText:(NSString *)text {
	_textView.text = text ?: @"";
	_textView.selectedRange = NSMakeRange(0, 0);
	_textView.contentOffset = CGPointZero;
	[self highlightText];
	[self updateLineNumbers];
	[_textView.layoutManager ensureLayoutForTextContainer:_textView.textContainer];
	[_gutterView setNeedsDisplay];
}

- (void)dismissKeyboard {
	[_textView resignFirstResponder];
}

- (void)applyTheme {
	UIColor *accent = VLTTheme.accentColor;
	_textView.tintColor = accent;
	_toolbar.tintColor = accent;
	_textView.font = [VLTTheme monoFontOfSize:12.5 weight:UIFontWeightRegular];
	[self highlightText];
	[_gutterView setNeedsDisplay];
}

#pragma mark - Syntax highlighting

- (NSMutableParagraphStyle *)editorParagraphStyle {
	NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
	style.lineSpacing = 3.0;
	style.lineBreakMode = NSLineBreakByWordWrapping;
	return style;
}

- (void)highlightText {
	UITextView *textView = self.textView;
	NSTextStorage *storage = textView.textStorage;
	NSString *text = textView.text ?: @"";
	NSUInteger length = text.length;
	NSRange savedSelection = textView.selectedRange;
	UIFont *regular = [VLTTheme monoFontOfSize:12.5 weight:UIFontWeightRegular];
	UIFont *bold = [VLTTheme monoFontOfSize:12.5 weight:UIFontWeightSemibold];
	UIFont *medium = [VLTTheme monoFontOfSize:12.5 weight:UIFontWeightMedium];
	NSMutableParagraphStyle *paragraph = [self editorParagraphStyle];
	NSDictionary *base = @{
		NSFontAttributeName: regular,
		NSForegroundColorAttributeName: [UIColor colorWithWhite:0.90 alpha:1.0],
		NSParagraphStyleAttributeName: paragraph,
	};
	UIColor *commentColor = [UIColor colorWithRed:0.46 green:0.57 blue:0.52 alpha:1.0];
	UIColor *stringColor = [UIColor colorWithRed:0.84 green:1.0 blue:0.56 alpha:1.0];
	UIColor *numberColor = [UIColor colorWithRed:1.0 green:0.73 blue:0.45 alpha:1.0];
	UIColor *keywordColor = [UIColor colorWithRed:1.0 green:0.46 blue:0.63 alpha:1.0];
	UIColor *builtinColor = [UIColor colorWithRed:0.45 green:0.82 blue:1.0 alpha:1.0];

	[storage beginEditing];
	if (length > 0) {
		[storage setAttributes:base range:NSMakeRange(0, length)];
		for (NSTextCheckingResult *match in [_tokenizer matchesInString:text options:0 range:NSMakeRange(0, length)]) {
			NSRange range = NSMakeRange(NSNotFound, 0);
			NSDictionary *attributes = nil;
			if ((range = [match rangeAtIndex:1]).location != NSNotFound) {
				attributes = @{NSForegroundColorAttributeName: commentColor};
			} else if ((range = [match rangeAtIndex:2]).location != NSNotFound) {
				attributes = @{NSForegroundColorAttributeName: stringColor};
			} else if ((range = [match rangeAtIndex:3]).location != NSNotFound) {
				attributes = @{NSForegroundColorAttributeName: numberColor};
			} else if ((range = [match rangeAtIndex:4]).location != NSNotFound) {
				attributes = @{NSForegroundColorAttributeName: keywordColor, NSFontAttributeName: bold};
			} else if ((range = [match rangeAtIndex:5]).location != NSNotFound) {
				attributes = @{NSForegroundColorAttributeName: builtinColor, NSFontAttributeName: medium};
			}
			if (attributes && range.location != NSNotFound && NSMaxRange(range) <= length) {
				[storage addAttributes:attributes range:range];
			}
		}
	}
	[storage endEditing];
	textView.typingAttributes = base;
	if (savedSelection.location != NSNotFound && NSMaxRange(savedSelection) <= length) {
		if (textView.selectedRange.location != savedSelection.location || textView.selectedRange.length != savedSelection.length) {
			textView.selectedRange = savedSelection;
		}
	}
}

#pragma mark - Line numbers

- (void)updateLineNumbers {
	NSString *text = self.textView.text ?: @"";
	NSUInteger lineCount = 1;
	NSUInteger length = text.length;
	for (NSUInteger index = 0; index < length; index++) {
		if ([text characterAtIndex:index] == '\n') lineCount++;
	}
	CGFloat width = lineCount >= 1000 ? 44.0 : (lineCount >= 100 ? 38.0 : 32.0);
	if (fabs(self.gutterWidthConstraint.constant - width) > 0.5) {
		self.gutterWidthConstraint.constant = width;
	}
	[self.gutterView setNeedsDisplay];
}

#pragma mark - UITextViewDelegate

- (void)textViewDidChange:(UITextView *)textView {
	[self highlightText];
	[self updateLineNumbers];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
	[self.gutterView setNeedsDisplay];
}

- (BOOL)textView:(UITextView *)textView shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
	if (![text isEqualToString:@"\n"]) return YES;
	NSString *content = textView.text ?: @"";
	if (NSMaxRange(range) > content.length) return YES;

	/* Leading whitespace of the line that contains the insertion point. */
	NSUInteger lineStart = MIN(range.location, content.length);
	while (lineStart > 0) {
		if ([content characterAtIndex:lineStart - 1] == '\n') break;
		lineStart--;
	}
	NSString *prefix = [content substringWithRange:NSMakeRange(lineStart, range.location - lineStart)];
	NSUInteger indentLength = 0;
	while (indentLength < prefix.length) {
		unichar c = [prefix characterAtIndex:indentLength];
		if (c != ' ' && c != '\t') break;
		indentLength++;
	}
	NSString *indent = [prefix substringWithRange:NSMakeRange(0, indentLength)];
	NSString *trimmed = [prefix stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	NSString *trimmedRight = [trimmed stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];

	BOOL dedent = NO;
	BOOL opener = NO;
	if (trimmed.length > 0) {
		NSRegularExpression *dedentRegex = [NSRegularExpression regularExpressionWithPattern:@"^(end|until|\\}|\\)|\\])\\b" options:0 error:nil];
		dedent = [dedentRegex firstMatchInString:trimmed options:0 range:NSMakeRange(0, trimmed.length)] != nil;
		NSRegularExpression *openerRegex = [NSRegularExpression regularExpressionWithPattern:@"(\\b(then|do|function|repeat|else)\\b|\\{|\\[|\\(|--\\[\\[)[ \\t]*(--[^\\n]*)?$" options:0 error:nil];
		opener = [openerRegex firstMatchInString:trimmed options:0 range:NSMakeRange(0, trimmed.length)] != nil;
		(void)trimmedRight;
	}
	NSString *baseIndent = indent;
	if (dedent) {
		if ([baseIndent hasSuffix:@"\t"]) {
			baseIndent = [baseIndent substringToIndex:baseIndent.length - 1];
		} else if ([baseIndent hasSuffix:@"  "]) {
			baseIndent = [baseIndent substringToIndex:baseIndent.length - 2];
		} else if ([baseIndent hasSuffix:@" "]) {
			baseIndent = [baseIndent substringToIndex:baseIndent.length - 1];
		}
	}
	NSString *newIndent = opener ? [baseIndent stringByAppendingString:@"  "] : baseIndent;
	NSString *replacement = [@"\n" stringByAppendingString:newIndent];
	NSString *updated = [content stringByReplacingCharactersInRange:range withString:replacement];
	textView.text = updated;
	textView.selectedRange = NSMakeRange(range.location + replacement.length, 0);
	[self highlightText];
	[self updateLineNumbers];
	[textView.layoutManager ensureLayoutForTextContainer:textView.textContainer];
	[self.gutterView setNeedsDisplay];
	[textView scrollRangeToVisible:textView.selectedRange];
	return NO;
}

@end
