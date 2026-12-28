#ifndef Voltage_Tweak_h
#define Voltage_Tweak_h

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#ifndef VOLTAGE_VERSION
#define VOLTAGE_VERSION "1.0.0"
#endif
#ifndef VOLTAGE_BUILD
#define VOLTAGE_BUILD "1"
#endif

NS_ASSUME_NONNULL_BEGIN

static inline NSString *VLTBundleVersionString(void) {
	return @VOLTAGE_VERSION;
}

static inline NSString *VLTBundleBuildString(void) {
	return @VOLTAGE_BUILD;
}

static inline NSString *VLTFullVersionString(void) {
	return [NSString stringWithFormat:@"v%@ (Build %@)", VLTBundleVersionString(), VLTBundleBuildString()];
}

NS_ASSUME_NONNULL_END

#endif
