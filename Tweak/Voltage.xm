#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

#import "Tweak.h"
#import "Core/VLTBootstrap.h"
#import "Engine/VLTPerformanceEngine.h"

%config(generator=internal)

/*
 * CADisplayLink: Roblox (and third-party game code) asks for a preferred
 * frame rate. In unlock mode Voltage overrides the requested value; when
 * unlock mode is off, the original request passes through unchanged.
 */
%hook CADisplayLink

- (void)setPreferredFramesPerSecond:(NSInteger)fps {
	if ([VLTPerformanceEngine isInternalDisplayLink:self]) {
		%orig;
		return;
	}
	[VLTPerformanceEngine.shared rememberRequestedFPS:fps forLink:self];
	%orig([VLTPerformanceEngine.shared effectiveFPSForRequested:fps]);
}

- (void)setPreferredFrameRateRange:(CAFrameRateRange)range {
	if ([VLTPerformanceEngine isInternalDisplayLink:self]) {
		%orig;
		return;
	}
	[VLTPerformanceEngine.shared rememberRequestedRange:range forLink:self];
	%orig([VLTPerformanceEngine.shared effectiveRangeForRequested:range]);
}

- (void)addToRunLoop:(NSRunLoop *)runloop forMode:(NSRunLoopMode)mode {
	if (![VLTPerformanceEngine isInternalDisplayLink:self]) {
		[VLTPerformanceEngine.shared prepareExternalDisplayLink:self];
	}
	%orig;
}

%end

/*
 * CAMetalLayer: every Roblox frame is presented through nextDrawable, which
 * gives the HUD a real, game-driven frame counter. drawableSize is scaled by
 * the graphics preset (resolution downgrade) while the layer's logical
 * bounds stay untouched, so touch input and layouts never change.
 */
%hook CAMetalLayer

- (void)setDrawableSize:(CGSize)size {
	%orig([VLTPerformanceEngine.shared adjustedDrawableSize:size forLayer:self]);
}

- (id)nextDrawable {
	[VLTPerformanceEngine.shared noteFramePresented];
	return %orig;
}

%end

/*
 * Network tuning applies to configurations at session creation time.
 * Existing sessions keep their options until Roblox creates a new one.
 */
%hook NSURLSession

+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration {
	[VLTPerformanceEngine.shared tuneSessionConfiguration:configuration];
	return %orig;
}

+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration
								  delegate:(id)delegate
							 delegateQueue:(NSOperationQueue *)queue {
	[VLTPerformanceEngine.shared tuneSessionConfiguration:configuration];
	return %orig;
}

%end

%ctor {
	@autoreleasepool {
		[VLTBootstrap startEarly];
	}
}
