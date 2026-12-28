#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface VLTPanelViewController : UIViewController

@property (nonatomic, copy, nullable) void (^onRequestClose)(void);

- (void)selectTab:(NSInteger)index animated:(BOOL)animated;
- (void)refreshFromConfig;
- (void)applyTheme;
- (void)dismissKeyboard;

@end

NS_ASSUME_NONNULL_END
