#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT UILabel *VLTMakingLabel(NSString *text, UIFont *font, UIColor *color);
FOUNDATION_EXPORT UIButton *VLTMakingIconButton(NSString *symbolName, CGFloat pointSize, UIColor *tint);
FOUNDATION_EXPORT UITextField *VLTMakingTextField(NSString *placeholder);
FOUNDATION_EXPORT UISwitch *VLTMakingSwitch(void);
FOUNDATION_EXPORT UISlider *VLTMakingSlider(void);
FOUNDATION_EXPORT UIStackView *VLTMakingVerticalStack(CGFloat spacing);
FOUNDATION_EXPORT UIStackView *VLTMakingHorizontalStack(CGFloat spacing);
FOUNDATION_EXPORT UIView *VLTMakingHairline(void);

typedef NS_ENUM(NSInteger, VLTPillStyle) {
	VLTPillStyleFilled = 0,
	VLTPillStyleSecondary,
	VLTPillStyleDestructive,
	VLTPillStyleGhost,
};

@interface VLTPillButton : UIButton
@property (nonatomic, assign, readonly) VLTPillStyle pillStyle;
@property (nonatomic, copy, readonly) NSString *titleText;
@property (nonatomic, copy, readonly, nullable) NSString *symbolName;
- (instancetype)initWithTitle:(NSString *)title symbol:(nullable NSString *)symbol style:(VLTPillStyle)style;
- (void)setTitleText:(NSString *)title;
- (void)setSymbolName:(nullable NSString *)symbol;
- (void)refreshAppearance;
@end

@interface VLTAccentSegmentedControl : UISegmentedControl
- (instancetype)initWithItems:(nullable NSArray<NSString *> *)items;
- (void)refreshAppearance;
@end

@interface VLTCardView : UIView
@property (nonatomic, strong, readonly) UIStackView *stack;
- (instancetype)initWithTitle:(nullable NSString *)title symbol:(nullable NSString *)symbolName;
@end

@interface VLTSelectionRingButton : UIButton
@property (nonatomic, strong) UIColor *swatchColor;
- (instancetype)initWithColor:(UIColor *)color;
- (void)setSelectedRing:(BOOL)selected;
@end

NS_ASSUME_NONNULL_END
