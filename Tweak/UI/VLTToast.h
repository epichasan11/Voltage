#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, VLTToastStyle) {
	VLTToastStyleInfo = 0,
	VLTToastStyleSuccess,
	VLTToastStyleWarning,
	VLTToastStyleError,
};

@interface VLTToast : NSObject

+ (void)showMessage:(NSString *)message style:(VLTToastStyle)style inView:(UIView *)view;
+ (void)showMessage:(NSString *)message style:(VLTToastStyle)style inView:(UIView *)view duration:(NSTimeInterval)duration;

@end

NS_ASSUME_NONNULL_END
