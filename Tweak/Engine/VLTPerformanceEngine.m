#import "VLTPerformanceEngine.h"
#import "VLTLogger.h"
#import "fishhook.h"

#import <arpa/inet.h>
#include <errno.h>
#import <fcntl.h>
#import <limits.h>
#import <mach/mach.h>
#import <mach/mach_host.h>
#import <mach/mach_time.h>
#import <mach/task_info.h>
#import <malloc/malloc.h>
#import <math.h>
#import <netdb.h>
#import <netinet/in.h>
#import <netinet/tcp.h>
#import <objc/runtime.h>
#import <poll.h>
#import <stdatomic.h>
#import <stdbool.h>
#import <sys/socket.h>
#import <unistd.h>

/* Darwin does not define the IPTOS_* DSCP presets that Linux ships. */
#ifndef IPTOS_LOWDELAY
#define IPTOS_LOWDELAY 0x10
#endif
#ifndef IPTOS_THROUGHPUT
#define IPTOS_THROUGHPUT 0x08
#endif

NSString *const VLTMetricsDidUpdateNotification = @"com.voltage.metrics.didUpdate";

/* ------------------------------------------------------------------------- */
#pragma mark - C hooks and counters

static _Atomic BOOL gNetOptActive = false;
static _Atomic BOOL gNetOptNagle = false;
static _Atomic BOOL gNetOptPriority = false;

static int (*gOriginalSocket)(int, int, int) = NULL;
static int (*gOriginalConnect)(int, const struct sockaddr *, socklen_t) = NULL;

static _Atomic uint64_t gFrameCounter = 0;
static _Atomic uint64_t gDisplayTickCounter = 0;
static _Atomic BOOL gMetalActivitySeen = false;
static _Atomic double gMetricFPS = 0.0;
static _Atomic double gMetricFrameMs = 0.0;
static _Atomic double gMetricRAMMB = 0.0;
static _Atomic double gMetricPingMs = -1.0;
static _Atomic double gMetricCPU = 0.0;

static char kBaseDrawableSizeKey;
static char kInternalDisplayLinkKey;

static void vltTuneSocket(int fd) {
	if (!atomic_load(&gNetOptActive) || fd < 0) return;
	int one = 1;
	if (atomic_load(&gNetOptNagle)) {
		setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, (socklen_t)sizeof(one));
	}
	if (atomic_load(&gNetOptPriority)) {
		int tos = IPTOS_LOWDELAY | IPTOS_THROUGHPUT;
		setsockopt(fd, IPPROTO_IP, IP_TOS, &tos, (socklen_t)sizeof(tos));
		int tclass = IPTOS_LOWDELAY | IPTOS_THROUGHPUT;
		setsockopt(fd, IPPROTO_IPV6, IPV6_TCLASS, &tclass, (socklen_t)sizeof(tclass));
		setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, (socklen_t)sizeof(one));
	}
}

static int vltSocketHook(int domain, int type, int protocol) {
	int fd = gOriginalSocket ? gOriginalSocket(domain, type, protocol) : -1;
	if (fd >= 0 && (type & 0xff) == SOCK_STREAM) {
		vltTuneSocket(fd);
	}
	return fd;
}

static int vltConnectHook(int fd, const struct sockaddr *address, socklen_t length) {
	vltTuneSocket(fd);
	return gOriginalConnect ? gOriginalConnect(fd, address, length) : -1;
}

static void vltInstallNetworkHooks(void) {
	struct rebinding bindings[2];
	memset(bindings, 0, sizeof(bindings));
	bindings[0].name = "socket";
	bindings[0].replacement = (void *)vltSocketHook;
	bindings[0].replaced = (void **)&gOriginalSocket;
	bindings[1].name = "connect";
	bindings[1].replacement = (void *)vltConnectHook;
	bindings[1].replaced = (void **)&gOriginalConnect;
	int result = rebind_symbols(bindings, 2);
	if (result != 0) {
		VLTLogWarn(@"fishhook could not install socket hooks (%d); network tuning is limited", result);
	} else {
		VLTLogDebug(@"fishhook installed socket/connect hooks");
	}
}

static double vltMachMillis(uint64_t start, uint64_t end) {
	static mach_timebase_info_data_t timebase;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{ mach_timebase_info(&timebase); });
	if (end <= start) return 0.0;
	double nanos = (double)(end - start) * (double)timebase.numer / (double)timebase.denom;
	return nanos / 1000000.0;
}

/* ------------------------------------------------------------------------- */
#pragma mark - Display link proxy

@interface VLTDisplayLinkProxy : NSObject
@property (nonatomic, weak, nullable) id target;
+ (instancetype)proxyWithTarget:(id)target;
- (void)vlt_tick:(CADisplayLink *)link;
@end

@implementation VLTDisplayLinkProxy
+ (instancetype)proxyWithTarget:(id)target {
	VLTDisplayLinkProxy *proxy = [[self alloc] init];
	proxy.target = target;
	return proxy;
}
- (void)vlt_tick:(CADisplayLink *)link {
	id target = self.target;
	if ([target isKindOfClass:VLTPerformanceEngine.class]) {
		[(VLTPerformanceEngine *)target internalDisplayLinkTick:link];
	}
}
@end

@implementation VLTMetrics
@end

/* CAMetalLayer is looked up dynamically; this declaration avoids a hard link. */
@interface NSObject (VLTMetalDrawableSize)
- (void)setDrawableSize:(CGSize)size;
@end

@interface VLTPerformanceEngine () {
	dispatch_queue_t _samplerQueue;
	dispatch_queue_t _pingQueue;
	dispatch_source_t _sampleTimer;
	dispatch_source_t _pingTimer;
	dispatch_source_t _pressureSource;
	CADisplayLink *_internalDisplayLink;
	BOOL _started;

	NSHashTable<id> *_metalLayers;
	NSHashTable<CADisplayLink *> *_externalLinks;
	NSMapTable<CADisplayLink *, NSNumber *> *_requestedFPS;

	uint64_t _lastSampleMach;
	processor_info_array_t _previousCPUInfo;
	natural_t _previousCPUCount;
	mach_msg_type_number_t _previousCPUInfoCount;
	uint64_t _lastAutoCleanMach;
	double _lastAppliedRenderScale;
}
@property (atomic, strong, readwrite) VLTConfig *activeConfig;
@property (nonatomic, assign, readwrite) unsigned long long reclaimedBytesTotal;
@end

@implementation VLTPerformanceEngine

+ (instancetype)shared {
	static VLTPerformanceEngine *instance;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		instance = [[self alloc] init];
	});
	return instance;
}

- (instancetype)init {
	self = [super init];
	if (self) {
		_activeConfig = [VLTConfig defaultProfile];
		_metalLayers = [NSHashTable weakObjectsHashTable];
		_externalLinks = [NSHashTable weakObjectsHashTable];
		_requestedFPS = [NSMapTable weakToStrongObjectsMapTable];
		_samplerQueue = dispatch_queue_create("com.voltage.metrics.sampler", DISPATCH_QUEUE_SERIAL);
		_pingQueue = dispatch_queue_create("com.voltage.metrics.ping", DISPATCH_QUEUE_SERIAL);
		_lastAppliedRenderScale = 1.0;
	}
	return self;
}

- (void)dealloc {
	if (_sampleTimer) dispatch_source_cancel(_sampleTimer);
	if (_pingTimer) dispatch_source_cancel(_pingTimer);
	if (_pressureSource) dispatch_source_cancel(_pressureSource);
	if (_previousCPUInfo) {
		vm_deallocate(mach_task_self(), (vm_address_t)_previousCPUInfo,
					  (vm_size_t)(_previousCPUInfoCount * sizeof(integer_t)));
	}
}

+ (BOOL)isInternalDisplayLink:(id)link {
	if (!link) return NO;
	return [objc_getAssociatedObject(link, &kInternalDisplayLinkKey) boolValue];
}

+ (void)markInternalDisplayLink:(CADisplayLink *)link {
	if (!link) return;
	objc_setAssociatedObject(link, &kInternalDisplayLinkKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)startWithConfig:(VLTConfig *)config {
	static dispatch_once_t hookOnce;
	dispatch_once(&hookOnce, ^{
		vltInstallNetworkHooks();
	});
	@synchronized (self) {
		if (_started) {
			[self applyConfig:config];
			return;
		}
		_started = YES;
	}
	[self applyConfig:config];
	[self startPressureSource];
	[self startSampling];
	dispatch_async(dispatch_get_main_queue(), ^{
		[self setupInternalDisplayLink];
	});
}

- (void)applyConfig:(VLTConfig *)config {
	VLTConfig *snapshot = [config snapshot];
	VLTConfig *previous = self.activeConfig;
	self.activeConfig = snapshot;

	atomic_store(&gNetOptActive, snapshot.networkOptimizationEnabled);
	atomic_store(&gNetOptNagle, snapshot.disableNagle);
	atomic_store(&gNetOptPriority, snapshot.prioritizePackets);

	[self writeGraphicsFlagsForConfig:snapshot];

	if (previous.fpsUnlockEnabled != snapshot.fpsUnlockEnabled || previous.fpsCap != snapshot.fpsCap) {
		dispatch_async(dispatch_get_main_queue(), ^{
			[self refreshExternalDisplayLinks];
		});
	}
	double newScale = snapshot.renderScale;
	if (fabs(newScale - _lastAppliedRenderScale) > 0.0001) {
		_lastAppliedRenderScale = newScale;
		dispatch_async(dispatch_get_main_queue(), ^{
			[self refreshMetalLayers];
		});
	}
}

/* ------------------------------------------------------------------------- */
#pragma mark - CADisplayLink policy

- (void)rememberRequestedFPS:(NSInteger)fps forLink:(CADisplayLink *)link {
	if (!link || fps <= 0) return;
	@synchronized (self) {
		[_requestedFPS setObject:@(fps) forKey:link];
		[_externalLinks addObject:link];
	}
}

- (NSInteger)effectiveFPSForRequested:(NSInteger)requested {
	VLTConfig *config = self.activeConfig;
	if (!config.fpsUnlockEnabled || requested <= 0) return requested;
	return MAX(1, config.fpsCap);
}

- (void)rememberRequestedRange:(CAFrameRateRange)range forLink:(CADisplayLink *)link {
	if (!link) return;
	NSInteger preferred = (NSInteger)llround((double)range.preferred);
	if (preferred <= 0) preferred = (NSInteger)llround((double)range.maximum);
	[self rememberRequestedFPS:preferred forLink:link];
}

- (CAFrameRateRange)effectiveRangeForRequested:(CAFrameRateRange)range {
	VLTConfig *config = self.activeConfig;
	if (!config.fpsUnlockEnabled || range.preferred <= 0.0f) return range;
	float cap = (float)MAX(1, config.fpsCap);
	return CAFrameRateRangeMake(cap, cap, cap);
}

- (void)prepareExternalDisplayLink:(CADisplayLink *)link {
	if (!link || [VLTPerformanceEngine isInternalDisplayLink:link]) return;
	NSInteger requested = 0;
	@synchronized (self) {
		[_externalLinks addObject:link];
		requested = [[_requestedFPS objectForKey:link] integerValue];
		if (requested <= 0) {
			requested = link.preferredFramesPerSecond > 0 ? link.preferredFramesPerSecond : 60;
			[_requestedFPS setObject:@(requested) forKey:link];
		}
	}
	/* Re-enters -setPreferredFramesPerSecond: so the current policy wins. */
	link.preferredFramesPerSecond = requested;
}

- (void)refreshExternalDisplayLinks {
	NSArray<CADisplayLink *> *links;
	@synchronized (self) {
		links = [_externalLinks.allObjects copy];
	}
	for (CADisplayLink *link in links) {
		if ([VLTPerformanceEngine isInternalDisplayLink:link]) continue;
		NSNumber *stored;
		@synchronized (self) {
			stored = [_requestedFPS objectForKey:link];
			if (!stored) {
				NSInteger current = link.preferredFramesPerSecond > 0 ? link.preferredFramesPerSecond : 60;
				stored = @(current);
				[_requestedFPS setObject:stored forKey:link];
			}
		}
		link.preferredFramesPerSecond = stored.integerValue;
	}
}

- (void)setupInternalDisplayLink {
	if (![NSThread isMainThread]) {
		dispatch_async(dispatch_get_main_queue(), ^{ [self setupInternalDisplayLink]; });
		return;
	}
	if (_internalDisplayLink) return;
	VLTDisplayLinkProxy *proxy = [VLTDisplayLinkProxy proxyWithTarget:self];
	_internalDisplayLink = [CADisplayLink displayLinkWithTarget:proxy selector:@selector(vlt_tick:)];
	[VLTPerformanceEngine markInternalDisplayLink:_internalDisplayLink];
	NSInteger maxFPS = (NSInteger)UIScreen.mainScreen.maximumFramesPerSecond;
	if (maxFPS <= 0) maxFPS = 60;
	if (@available(iOS 15.0, *)) {
		_internalDisplayLink.preferredFrameRateRange = CAFrameRateRangeMake((float)maxFPS, (float)maxFPS, (float)maxFPS);
	} else {
		_internalDisplayLink.preferredFramesPerSecond = maxFPS;
	}
	[_internalDisplayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
	VLTLogInfo(@"Internal metrics display link ready (%ld Hz screen)", (long)maxFPS);
}

- (void)internalDisplayLinkTick:(CADisplayLink *)link {
	atomic_fetch_add(&gDisplayTickCounter, 1);
}

/* ------------------------------------------------------------------------- */
#pragma mark - CAMetalLayer policy

- (CGSize)adjustedDrawableSize:(CGSize)size forLayer:(id)layer {
	if (!layer || size.width < 1.0 || size.height < 1.0) return size;
	if (size.width < 200.0 || size.height < 200.0) return size;
	@synchronized (self) {
		[_metalLayers addObject:layer];
	}
	VLTConfig *config = self.activeConfig;
	double scale = config.renderScale;
	objc_setAssociatedObject(layer, &kBaseDrawableSizeKey, [NSValue valueWithCGSize:size], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	if (scale >= 0.999) return size;
	return CGSizeMake(MAX(1.0, floor(size.width * scale)), MAX(1.0, floor(size.height * scale)));
}

- (void)refreshMetalLayers {
	NSArray *layers;
	@synchronized (self) {
		layers = [_metalLayers.allObjects copy];
	}
	for (id layer in layers) {
		NSValue *base = objc_getAssociatedObject(layer, &kBaseDrawableSizeKey);
		if (!base) continue;
		@try {
			/* Re-enters the hooked setter, which stores the base again and applies the new scale. */
			[(id)layer setDrawableSize:base.CGSizeValue];
		} @catch (__unused NSException *exception) {
			// A layer that vanished mid-update must never crash Roblox.
		}
	}
}

- (void)noteFramePresented {
	if (atomic_fetch_add(&gFrameCounter, 1) == 0) {
		atomic_store(&gMetalActivitySeen, true);
	}
}

/* ------------------------------------------------------------------------- */
#pragma mark - NSURLSessionConfiguration policy

- (void)tuneSessionConfiguration:(NSURLSessionConfiguration *)configuration {
	if (!configuration) return;
	VLTConfig *config = self.activeConfig;
	if (!config.networkOptimizationEnabled) return;
	double seconds = MAX(0.1, MIN(5.0, (double)config.networkIntervalMs / 1000.0));
	if (configuration.timeoutIntervalForRequest <= 0.0 || configuration.timeoutIntervalForRequest > seconds * 4.0) {
		configuration.timeoutIntervalForRequest = seconds * 4.0;
	}
	if (configuration.timeoutIntervalForResource <= 0.0 || configuration.timeoutIntervalForResource > MAX(15.0, seconds * 20.0)) {
		configuration.timeoutIntervalForResource = MAX(15.0, seconds * 20.0);
	}
	configuration.HTTPShouldUsePipelining = YES;
	configuration.HTTPMaximumConnectionsPerHost = MAX(configuration.HTTPMaximumConnectionsPerHost, 8);
	configuration.networkServiceType = NSURLNetworkServiceTypeResponsiveAV;
}

/* ------------------------------------------------------------------------- */
#pragma mark - FastFlags for graphics overrides

- (NSString *)clientSettingsPath {
	NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
	if (base.length == 0) return nil;
	return [[base stringByAppendingPathComponent:@"ClientSettings"] stringByAppendingPathComponent:@"ClientAppSettings.json"];
}

- (void)writeGraphicsFlagsForConfig:(VLTConfig *)config {
	NSString *path = [self clientSettingsPath];
	if (!path) return;
	NSFileManager *fm = [NSFileManager defaultManager];
	NSData *existingData = [NSData dataWithContentsOfFile:path];
	NSMutableDictionary *existing = nil;
	if (existingData.length > 0) {
		id parsed = [NSJSONSerialization JSONObjectWithData:existingData options:0 error:nil];
		if (![parsed isKindOfClass:NSDictionary.class]) {
			VLTLogWarn(@"ClientAppSettings.json is not a JSON object; leaving it untouched");
			return;
		}
		existing = [parsed mutableCopy];
	}

	NSArray<NSString *> *managedKeys = @[
		@"DFIntDebugFRMQualityLevelOverride",
		@"DFIntTextureQualityOverride",
		@"DFFlagTextureQualityOverrideEnabled",
		@"FIntDebugForceMSAASamples",
		@"DFIntCSGLevelOfDetailSwitchingDistance",
		@"DFIntCSGLevelOfDetailSwitchingDistanceL12",
		@"DFIntCSGLevelOfDetailSwitchingDistanceL23",
		@"DFIntCSGLevelOfDetailSwitchingDistanceL34",
	];
	NSDictionary *desired = @{};
	if (config.hasGraphicsOverrides) {
		NSInteger preset = MAX(0, MIN(4, config.graphicsPreset));
		static const NSInteger qualityLevels[] = {1, 3, 6, 8, 10};
		static const NSInteger msaaLevels[] = {1, 1, 2, 2, 4};
		NSInteger distance = MAX(128, config.renderDistanceStuds);
		desired = @{
			@"DFIntDebugFRMQualityLevelOverride": @(qualityLevels[preset]),
			@"DFIntTextureQualityOverride": @(MAX(0, MIN(3, config.textureQuality))),
			@"DFFlagTextureQualityOverrideEnabled": @YES,
			@"FIntDebugForceMSAASamples": @(msaaLevels[preset]),
			@"DFIntCSGLevelOfDetailSwitchingDistance": @(distance),
			@"DFIntCSGLevelOfDetailSwitchingDistanceL12": @(distance),
			@"DFIntCSGLevelOfDetailSwitchingDistanceL23": @(distance * 2),
			@"DFIntCSGLevelOfDetailSwitchingDistanceL34": @(distance * 3),
		};
	} else if (!existing) {
		return; /* Nothing to write and nothing to clean up. */
	}

	NSMutableDictionary *updated = existing ?: [NSMutableDictionary dictionary];
	for (NSString *key in managedKeys) {
		id replacement = desired[key];
		if (replacement) {
			updated[key] = replacement;
		} else {
			[updated removeObjectForKey:key];
		}
	}
	BOOL same = NO;
	if (existing) {
		same = [existing isEqualToDictionary:updated];
	} else {
		same = updated.count == 0;
	}
	if (same) return;

	NSError *error = nil;
	NSData *data = [NSJSONSerialization dataWithJSONObject:updated
												   options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys)
													 error:&error];
	if (!data) {
		VLTLogWarn(@"Could not encode ClientAppSettings.json: %@", error.localizedDescription);
		return;
	}
	NSString *directory = [path stringByDeletingLastPathComponent];
	[fm createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
	if (![data writeToFile:path atomically:YES]) {
		VLTLogWarn(@"Could not write %@", path);
	} else {
		VLTLogInfo(@"Graphics overrides %@ (preset %@, textures %@, distance %ld studs)",
				   config.hasGraphicsOverrides ? @"written" : @"cleared",
				   config.graphicsPresetName, config.textureQualityName, (long)config.renderDistanceStuds);
	}
}

/* ------------------------------------------------------------------------- */
#pragma mark - Memory cleaner

- (NSInteger)cleanMemory {
	size_t freed = 0;
	malloc_zone_t *zone = malloc_default_zone();
	if (zone) {
		freed = malloc_zone_pressure_relief(zone, 0);
	}
	@try {
		[[NSURLCache sharedURLCache] removeAllCachedResponses];
	} @catch (__unused NSException *exception) {
	}
	if (freed > (size_t)INT_MAX) freed = (size_t)INT_MAX;
	self.reclaimedBytesTotal = self.reclaimedBytesTotal + (unsigned long long)freed;
	VLTLogInfo(@"Memory cleaner released %.1f MB", (double)freed / 1048576.0);
	return (NSInteger)freed;
}

- (void)handleMemoryPressure {
	VLTConfig *config = self.activeConfig;
	if (!config.autoMemoryClean) return;
	[self cleanMemory];
}

- (void)startPressureSource {
	if (_pressureSource) return;
	_pressureSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0,
											 (DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL),
											 _samplerQueue);
	if (!_pressureSource) return;
	__weak typeof(self) weakSelf = self;
	dispatch_source_set_event_handler(_pressureSource, ^{
		__strong typeof(weakSelf) strongSelf = weakSelf;
		[strongSelf handleMemoryPressure];
	});
	dispatch_resume(_pressureSource);
}

/* ------------------------------------------------------------------------- */
#pragma mark - Metrics sampling

- (void)startSampling {
	if (_sampleTimer) return;

	_sampleTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _samplerQueue);
	if (_sampleTimer) {
		uint64_t interval = 500ULL * NSEC_PER_MSEC;
		dispatch_source_set_timer(_sampleTimer, dispatch_time(DISPATCH_TIME_NOW, 0), interval, 50ULL * NSEC_PER_MSEC);
		__weak typeof(self) weakSelf = self;
		dispatch_source_set_event_handler(_sampleTimer, ^{
			__strong typeof(weakSelf) strongSelf = weakSelf;
			[strongSelf sampleTick];
		});
		dispatch_resume(_sampleTimer);
	}

	_pingTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _pingQueue);
	if (_pingTimer) {
		uint64_t interval = 2ULL * NSEC_PER_SEC;
		dispatch_source_set_timer(_pingTimer, dispatch_time(DISPATCH_TIME_NOW, 0), interval, 100ULL * NSEC_PER_MSEC);
		dispatch_source_set_event_handler(_pingTimer, ^{
			double ping = [self measurePing];
			atomic_store(&gMetricPingMs, ping);
		});
		dispatch_resume(_pingTimer);
	}
}

- (double)sampleCPULoad {
	natural_t cpuCount = 0;
	processor_info_array_t info = NULL;
	mach_msg_type_number_t infoCount = 0;
	kern_return_t result = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
											   &cpuCount, &info, &infoCount);
	if (result != KERN_SUCCESS || !info) return atomic_load(&gMetricCPU);
	double percent = atomic_load(&gMetricCPU);
	if (_previousCPUInfo && _previousCPUCount == cpuCount) {
		unsigned long long busyDelta = 0, totalDelta = 0;
		for (natural_t cpu = 0; cpu < cpuCount; cpu++) {
			natural_t *current = (natural_t *)info + cpu * CPU_STATE_MAX;
			natural_t *previous = (natural_t *)_previousCPUInfo + cpu * CPU_STATE_MAX;
			unsigned long long user = (unsigned long long)(current[CPU_STATE_USER] - previous[CPU_STATE_USER]);
			unsigned long long system = (unsigned long long)(current[CPU_STATE_SYSTEM] - previous[CPU_STATE_SYSTEM]);
			unsigned long long nice = (unsigned long long)(current[CPU_STATE_NICE] - previous[CPU_STATE_NICE]);
			unsigned long long idle = (unsigned long long)(current[CPU_STATE_IDLE] - previous[CPU_STATE_IDLE]);
			busyDelta += user + system + nice;
			totalDelta += user + system + nice + idle;
		}
		if (totalDelta > 0) {
			percent = 100.0 * (double)busyDelta / (double)totalDelta;
		}
	}
	if (_previousCPUInfo) {
		vm_deallocate(mach_task_self(), (vm_address_t)_previousCPUInfo,
					  (vm_size_t)(_previousCPUInfoCount * sizeof(integer_t)));
	}
	_previousCPUInfo = info;
	_previousCPUCount = cpuCount;
	_previousCPUInfoCount = infoCount;
	return MAX(0.0, MIN(100.0, percent));
}

- (void)sampleTick {
	uint64_t now = mach_absolute_time();
	uint64_t frames = atomic_exchange(&gFrameCounter, (uint64_t)0);
	uint64_t ticks = atomic_exchange(&gDisplayTickCounter, (uint64_t)0);
	BOOL metalSeen = atomic_load(&gMetalActivitySeen);

	if (_lastSampleMach != 0) {
		double elapsedMs = vltMachMillis(_lastSampleMach, now);
		if (elapsedMs > 1.0) {
			double fps = 0.0, frameMs = 0.0;
			if (metalSeen) {
				fps = (double)frames * 1000.0 / elapsedMs;
				frameMs = frames > 0 ? elapsedMs / (double)frames : 0.0;
			} else {
				fps = (double)ticks * 1000.0 / elapsedMs;
				frameMs = ticks > 0 ? elapsedMs / (double)ticks : 0.0;
			}
			atomic_store(&gMetricFPS, fps);
			atomic_store(&gMetricFrameMs, frameMs);
		}
	}
	_lastSampleMach = now;

	double ramMB = 0.0;
	task_vm_info_data_t vmInfo;
	mach_msg_type_number_t vmCount = TASK_VM_INFO_COUNT;
	if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vmInfo, &vmCount) == KERN_SUCCESS) {
		ramMB = (double)vmInfo.phys_footprint / 1048576.0;
		atomic_store(&gMetricRAMMB, ramMB);
	}
	double cpu = [self sampleCPULoad];
	atomic_store(&gMetricCPU, cpu);

	/* Automatic memory cleaner under sustained footprint pressure. */
	VLTConfig *config = self.activeConfig;
	uint64_t physical = [NSProcessInfo processInfo].physicalMemory;
	if (config.autoMemoryClean && physical > 0 && ramMB * 1048576.0 > (double)physical * 0.65) {
		uint64_t last = _lastAutoCleanMach;
		if (last == 0 || vltMachMillis(last, now) > 20000.0) {
			_lastAutoCleanMach = now;
			[self cleanMemory];
		}
	}

	VLTMetrics *snapshot = [[VLTMetrics alloc] init];
	snapshot.fps = atomic_load(&gMetricFPS);
	snapshot.frameTimeMs = atomic_load(&gMetricFrameMs);
	snapshot.ramMB = ramMB;
	snapshot.pingMs = atomic_load(&gMetricPingMs);
	snapshot.cpuPercent = cpu;
	dispatch_async(dispatch_get_main_queue(), ^{
		[[NSNotificationCenter defaultCenter] postNotificationName:VLTMetricsDidUpdateNotification object:self];
	});
}

- (VLTMetrics *)metricsSnapshot {
	VLTMetrics *snapshot = [[VLTMetrics alloc] init];
	snapshot.fps = atomic_load(&gMetricFPS);
	snapshot.frameTimeMs = atomic_load(&gMetricFrameMs);
	snapshot.ramMB = atomic_load(&gMetricRAMMB);
	snapshot.pingMs = atomic_load(&gMetricPingMs);
	snapshot.cpuPercent = atomic_load(&gMetricCPU);
	return snapshot;
}

- (double)metricValueForKey:(NSString *)key {
	if ([key isEqualToString:@"fps"]) return atomic_load(&gMetricFPS);
	if ([key isEqualToString:@"frameTime"]) return atomic_load(&gMetricFrameMs);
	if ([key isEqualToString:@"ramMB"]) return atomic_load(&gMetricRAMMB);
	if ([key isEqualToString:@"pingMs"]) return atomic_load(&gMetricPingMs);
	if ([key isEqualToString:@"cpuPercent"]) return atomic_load(&gMetricCPU);
	return 0.0;
}

- (double)measurePing {
	struct addrinfo hints;
	memset(&hints, 0, sizeof(hints));
	hints.ai_family = AF_UNSPEC;
	hints.ai_socktype = SOCK_STREAM;
	struct addrinfo *addresses = NULL;
	if (getaddrinfo("www.roblox.com", "443", &hints, &addresses) != 0 || !addresses) {
		return -1.0;
	}
	double best = -1.0;
	for (struct addrinfo *address = addresses; address; address = address->ai_next) {
		int fd = socket(address->ai_family, address->ai_socktype, address->ai_protocol);
		if (fd < 0) continue;
		int flags = fcntl(fd, F_GETFL, 0);
		if (flags >= 0) fcntl(fd, F_SETFL, flags | O_NONBLOCK);
		uint64_t start = mach_absolute_time();
		int result = connect(fd, address->ai_addr, address->ai_addrlen);
		BOOL connected = (result == 0);
		if (!connected && errno == EINPROGRESS) {
			struct pollfd pfd;
			pfd.fd = fd;
			pfd.events = POLLOUT;
			pfd.revents = 0;
			int polled = poll(&pfd, 1, 1500);
			if (polled > 0) {
				int soError = 0;
				socklen_t length = (socklen_t)sizeof(soError);
				if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &length) == 0 && soError == 0) {
					connected = YES;
				}
			}
		}
		uint64_t end = mach_absolute_time();
		close(fd);
		if (connected) {
			double ms = vltMachMillis(start, end);
			if (best < 0.0 || ms < best) best = ms;
			break;
		}
	}
	freeaddrinfo(addresses);
	return best;
}

@end
