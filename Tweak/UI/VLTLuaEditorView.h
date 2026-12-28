#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * Lua editor with regex syntax highlighting, layout-aware line numbers,
 * auto-indent, mono font, dark keyboard and a paste/copy accessory bar.
 */
@interface VLTLuaEditorView : UIView

@property (nonatomic, copy) NSString *text;

- (void)applyTheme;
- (void)dismissKeyboard;

@end

NS_ASSUME_NONNULL_END
