#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "VLTConfig.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const VLTMetricsDidUpdateNotification;

@interface VLTMetrics : NSObject
@property (nonatomic, assign) double fps;
@property (nonatomic, assign) double frameTimeMs;
@property (nonatomic, assign) double ramMB;
@property (nonatomic, assign) double pingMs;
@property (nonatomic, assign) double cpuPercent;
@end

@interface VLTPerformanceEngine : NSObject

@property (class, nonatomic, readonly) VLTPerformanceEngine *shared;
@property (atomic, strong, readonly) VLTConfig *activeConfig;
@property (nonatomic, assign, readonly) unsigned long long reclaimedBytesTotal;

- (void)startWithConfig:(VLTConfig *)config;
- (void)applyConfig:(VLTConfig *)config;
- (VLTMetrics *)metricsSnapshot;
- (double)metricValueForKey:(NSString *)key;
- (NSInteger)cleanMemory;
- (void)handleMemoryPressure;

/* CADisplayLink policy (called from Logos hooks in Voltage.xm). */
+ (BOOL)isInternalDisplayLink:(id)link;
+ (void)markInternalDisplayLink:(CADisplayLink *)link;
- (void)rememberRequestedFPS:(NSInteger)fps forLink:(CADisplayLink *)link;
- (NSInteger)effectiveFPSForRequested:(NSInteger)requested;
- (void)rememberRequestedRange:(CAFrameRateRange)range forLink:(CADisplayLink *)link;
- (CAFrameRateRange)effectiveRangeForRequested:(CAFrameRateRange)range;
- (void)prepareExternalDisplayLink:(CADisplayLink *)link;
- (void)internalDisplayLinkTick:(CADisplayLink *)link;

/* CAMetalLayer policy (called from Logos hooks in Voltage.xm). */
- (CGSize)adjustedDrawableSize:(CGSize)size forLayer:(id)layer;
- (void)noteFramePresented;

/* NSURLSessionConfiguration policy (called from Logos hook in Voltage.xm). */
- (void)tuneSessionConfiguration:(NSURLSessionConfiguration *)configuration;

@end

NS_ASSUME_NONNULL_END
