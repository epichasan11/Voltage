#import "VLTBootstrap.h"
#import "VLTConfig.h"
#import "VLTLogger.h"
#import "VLTPerformanceEngine.h"
#import "VLTScriptStore.h"
#import "VLTScriptEngine.h"
#import "VLTOverlayController.h"
#import "Tweak.h"

#import <UIKit/UIKit.h>

@implementation VLTBootstrap

+ (void)startEarly {
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		VLTConfig *config = [VLTConfig sharedConfig];
		VLTLogSetLevel((VLTLogLevel)config.logLevel);
		VLTLogInfo(@"Voltage %@ loading (bundle %@, %@)", VLTFullVersionString(),
				   NSBundle.mainBundle.bundleIdentifier ?: @"unknown",
				   NSProcessInfo.processInfo.operatingSystemVersionString);

		VLTConfig *effective = config.autoApply ? [config snapshot] : [VLTConfig defaultProfile];
		VLTLogInfo(@"Startprofil: %@ (Auto-Apply %@)", config.autoApply ? @"gespeicherte Konfiguration" : @"Roblox-Standardwerte",
				   config.autoApply ? @"an" : @"aus");
		[[VLTPerformanceEngine shared] startWithConfig:effective];

		NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
		[center addObserver:self selector:@selector(configChanged:) name:VLTConfigDidChangeNotification object:nil];
		[center addObserver:self selector:@selector(configReset:) name:VLTConfigDidResetNotification object:nil];
		[center addObserver:self selector:@selector(applicationDidBecomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
		[center addObserver:self selector:@selector(sceneDidActivate:) name:UISceneDidActivateNotification object:nil];

		/* UIApplication is ready only after UIApplicationMain entered the run loop. */
		dispatch_async(dispatch_get_main_queue(), ^{
			[self attachOverlayIfPossibleAllowingFallback:NO];
		});
	});
}

+ (void)configChanged:(NSNotification *)notification {
	VLTConfig *config = VLTConfig.sharedConfig;
	VLTLogSetLevel((VLTLogLevel)config.logLevel);
	[[VLTPerformanceEngine shared] applyConfig:[config snapshot]];
}

+ (void)configReset:(NSNotification *)notification {
	VLTConfig *config = VLTConfig.sharedConfig;
	VLTLogSetLevel((VLTLogLevel)config.logLevel);
	VLTLogInfo(@"Einstellungen zurückgesetzt; wende Standardprofil an");
	[[VLTPerformanceEngine shared] applyConfig:[config snapshot]];
}

+ (void)applicationDidBecomeActive:(NSNotification *)notification {
	[self onMain:^{
		[self attachOverlayIfPossibleAllowingFallback:YES];
		[self runAutoExecIfNeeded];
	}];
}

+ (void)sceneDidActivate:(NSNotification *)notification {
	[self onMain:^{
		[self attachOverlayIfPossibleAllowingFallback:NO];
		[self runAutoExecIfNeeded];
	}];
}

+ (void)onMain:(dispatch_block_t)block {
	if ([NSThread isMainThread]) {
		block();
	} else {
		dispatch_async(dispatch_get_main_queue(), block);
	}
}

+ (void)attachOverlayIfPossibleAllowingFallback:(BOOL)allowFallback {
	if (VLTOverlayController.shared.isAttached) return;
	UIWindowScene *foregroundScene = nil;
	UIWindowScene *anyScene = nil;
	for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
		if (![scene isKindOfClass:UIWindowScene.class]) continue;
		UIWindowScene *windowScene = (UIWindowScene *)scene;
		if (!anyScene) anyScene = windowScene;
		if (windowScene.activationState == UISceneActivationStateForegroundActive ||
			windowScene.activationState == UISceneActivationStateForegroundInactive) {
			foregroundScene = windowScene;
			break;
		}
	}
	if (foregroundScene && [VLTOverlayController.shared attachToWindowScene:foregroundScene]) {
		VLTLogInfo(@"Overlay-Fenster an aktive Szene angehängt");
		return;
	}
	if (anyScene && [VLTOverlayController.shared attachToWindowScene:anyScene]) {
		VLTLogInfo(@"Overlay-Fenster an vorhandene Szene angehängt");
		return;
	}
	if (allowFallback && [VLTOverlayController.shared attachWithFallbackScreen]) {
		VLTLogInfo(@"Overlay-Fenster ohne Szene angehängt (Fallback)");
	}
}

+ (void)runAutoExecIfNeeded {
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		if (!VLTOverlayController.shared.isAttached) {
			/* Attach may still be waiting for the scene; try once more shortly. */
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
				if (!VLTOverlayController.shared.isAttached) {
					[self attachOverlayIfPossibleAllowingFallback:YES];
				}
			});
		}
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
			NSArray<VLTScript *> *scripts = [[VLTScriptStore shared] autoExecScripts];
			if (scripts.count == 0) {
				VLTLogDebug(@"Auto-Execute: keine Scripts markiert");
				return;
			}
			VLTLogInfo(@"Auto-Execute: starte %lu Script(s)", (unsigned long)scripts.count);
			for (VLTScript *script in scripts) {
				[[VLTScriptEngine shared] runScript:script source:script.source updateLastExecuted:NO completion:nil];
			}
		});
	});
}

@end
