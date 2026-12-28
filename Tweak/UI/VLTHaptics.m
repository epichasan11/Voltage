#import "VLTHaptics.h"

static void VLTHapticOnMain(dispatch_block_t block) {
	if ([NSThread isMainThread]) {
		block();
	} else {
		dispatch_async(dispatch_get_main_queue(), block);
	}
}

void VLTHapticImpact(UIImpactFeedbackStyle style) {
	VLTHapticOnMain(^{
		UIImpactFeedbackGenerator *generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:style];
		[generator prepare];
		[generator impactOccurred];
	});
}

void VLTHapticSelection(void) {
	VLTHapticOnMain(^{
		UISelectionFeedbackGenerator *generator = [[UISelectionFeedbackGenerator alloc] init];
		[generator prepare];
		[generator selectionChanged];
	});
}

void VLTHapticNotification(UINotificationFeedbackType type) {
	VLTHapticOnMain(^{
		UINotificationFeedbackGenerator *generator = [[UINotificationFeedbackGenerator alloc] init];
		[generator prepare];
		[generator notificationOccurred:type];
	});
}
