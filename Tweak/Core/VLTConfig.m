#import "VLTConfig.h"
#import <UIKit/UIKit.h>
#include <math.h>

NSString *const VLTBundleIdentifier = @"com.roblox.robloxmobile";
NSString *const VLTConfigDidChangeNotification = @"com.voltage.config.didChange";
NSString *const VLTConfigDidResetNotification = @"com.voltage.config.didReset";

static NSString *const kConfigDefaultsKey = @"Voltage.Config.v1";
static const NSInteger kConfigSchema = 1;

static BOOL VLTIsHexColor(NSString *value) {
	if (![value isKindOfClass:NSString.class] || value.length != 7 || ![value hasPrefix:@"#"]) return NO;
	static NSString *const digits = @"0123456789abcdefABCDEF";
	NSCharacterSet *set = [NSCharacterSet characterSetWithCharactersInString:digits];
	NSCharacterSet *inverted = [set invertedSet];
	return [[value substringFromIndex:1] rangeOfCharacterFromSet:inverted].location == NSNotFound;
}

static double VLTClampDouble(id value, double fallback, double low, double high) {
	if (![value isKindOfClass:NSNumber.class]) return fallback;
	double number = [value doubleValue];
	if (!isfinite(number)) return fallback;
	return fmin(high, fmax(low, number));
}

static NSInteger VLTClampInteger(id value, NSInteger fallback, NSInteger low, NSInteger high) {
	if (![value isKindOfClass:NSNumber.class]) return fallback;
	long long number = [value longLongValue];
	if (number < low) number = low;
	if (number > high) number = high;
	return (NSInteger)number;
}

static BOOL VLTBoolValue(id value, BOOL fallback) {
	if (![value isKindOfClass:NSNumber.class]) return fallback;
	return [value boolValue];
}

FOUNDATION_EXPORT NSString *VLTDataDirectory(void) {
	NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
	if (base.length == 0) {
		base = NSTemporaryDirectory();
	}
	NSString *directory = [base stringByAppendingPathComponent:@"Voltage"];
	[[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
	return directory;
}

@interface VLTConfig ()
- (void)vlt_resetValues;
- (void)vlt_saveWithoutNotification;
@end

@implementation VLTConfig

+ (instancetype)sharedConfig {
	static VLTConfig *instance;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		instance = [[self alloc] initPrivate];
		[instance load];
	});
	return instance;
}

+ (instancetype)defaultProfile {
	return [[VLTConfig alloc] initPrivate];
}

- (instancetype)initPrivate {
	self = [super init];
	if (self) {
		[self vlt_resetValues];
	}
	return self;
}

- (instancetype)init {
	self = [super init];
	if (self) {
		[self vlt_resetValues];
		[self load];
	}
	return self;
}

- (void)vlt_resetValues {
	self.fpsUnlockEnabled = NO;
	self.fpsCap = 60;
	self.graphicsPreset = 4;
	self.renderDistance = 1.0;
	self.textureQuality = 3;
	self.networkOptimizationEnabled = NO;
	self.disableNagle = YES;
	self.prioritizePackets = YES;
	self.autoMemoryClean = YES;
	self.hudEnabled = YES;
	self.hudX = 0.16;
	self.hudY = 0.22;
	self.autoApply = YES;
	self.accentHex = @"#D7FF3F";
	self.overlaySize = 58.0;
	self.logLevel = 1;
	self.autoExecIDs = @[];
	self.lastScriptID = @"";
}

+ (NSArray<NSString *> *)accentPresets {
	return @[@"#D7FF3F", @"#36E7FF", @"#FF4FD8", @"#FFB020", @"#7C8CFF", @"#FF5A5F"];
}

+ (NSArray<NSNumber *> *)fpsCapOptions {
	return @[@30, @60, @90, @120, @144];
}

- (instancetype)copyWithZone:(NSZone *)zone {
	VLTConfig *copy = [[VLTConfig alloc] initPrivate];
	[copy applyDictionary:[self dictionaryRepresentation]];
	return copy;
}

- (VLTConfig *)snapshot {
	return [self copy];
}

- (NSString *)vlt_filePath {
	return [VLTDataDirectory() stringByAppendingPathComponent:@"config.json"];
}

- (void)load {
	NSDictionary *dictionary = nil;
	NSString *stored = [[NSUserDefaults standardUserDefaults] stringForKey:kConfigDefaultsKey];
	if (stored.length > 0) {
		NSData *data = [stored dataUsingEncoding:NSUTF8StringEncoding];
		id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
		if ([json isKindOfClass:NSDictionary.class]) dictionary = json;
	}
	if (!dictionary) {
		NSData *data = [NSData dataWithContentsOfFile:[self vlt_filePath]];
		if (data.length > 0) {
			id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
			if ([json isKindOfClass:NSDictionary.class]) dictionary = json;
		}
	}
	[self vlt_resetValues];
	if (dictionary) {
		[self applyDictionary:dictionary];
	} else {
		[self vlt_saveWithoutNotification];
	}
}

- (NSDictionary *)dictionaryRepresentation {
	return @{
		@"schema": @(kConfigSchema),
		@"fpsUnlockEnabled": @(self.fpsUnlockEnabled),
		@"fpsCap": @(self.fpsCap),
		@"graphicsPreset": @(self.graphicsPreset),
		@"renderDistance": @(self.renderDistance),
		@"textureQuality": @(self.textureQuality),
		@"networkOptimizationEnabled": @(self.networkOptimizationEnabled),
		@"disableNagle": @(self.disableNagle),
		@"prioritizePackets": @(self.prioritizePackets),
		@"autoMemoryClean": @(self.autoMemoryClean),
		@"hudEnabled": @(self.hudEnabled),
		@"hudX": @(self.hudX),
		@"hudY": @(self.hudY),
		@"floatingX": @(self.floatingX),
		@"floatingY": @(self.floatingY),
		@"autoApply": @(self.autoApply),
		@"accentHex": self.accentHex ?: @"#D7FF3F",
		@"overlaySize": @(self.overlaySize),
		@"logLevel": @(self.logLevel),
		@"autoExecIDs": self.autoExecIDs ?: @[],
		@"lastScriptID": self.lastScriptID ?: @"",
	};
}

- (void)applyDictionary:(NSDictionary *)dictionary {
	if (![dictionary isKindOfClass:NSDictionary.class]) return;
	self.fpsUnlockEnabled = VLTBoolValue(dictionary[@"fpsUnlockEnabled"], self.fpsUnlockEnabled);
	NSInteger fps = VLTClampInteger(dictionary[@"fpsCap"], self.fpsCap, 30, 144);
	if (![[VLTConfig fpsCapOptions] containsObject:@(fps)]) fps = 60;
	self.fpsCap = fps;
	self.graphicsPreset = VLTClampInteger(dictionary[@"graphicsPreset"], self.graphicsPreset, 0, 4);
	self.renderDistance = VLTClampDouble(dictionary[@"renderDistance"], self.renderDistance, 0.0, 1.0);
	self.textureQuality = VLTClampInteger(dictionary[@"textureQuality"], self.textureQuality, 0, 3);
	self.networkOptimizationEnabled = VLTBoolValue(dictionary[@"networkOptimizationEnabled"], self.networkOptimizationEnabled);
	self.disableNagle = VLTBoolValue(dictionary[@"disableNagle"], self.disableNagle);
	self.prioritizePackets = VLTBoolValue(dictionary[@"prioritizePackets"], self.prioritizePackets);
	self.autoMemoryClean = VLTBoolValue(dictionary[@"autoMemoryClean"], self.autoMemoryClean);
	self.hudEnabled = VLTBoolValue(dictionary[@"hudEnabled"], self.hudEnabled);
	self.hudX = VLTClampDouble(dictionary[@"hudX"], self.hudX, 0.0, 1.0);
	self.hudY = VLTClampDouble(dictionary[@"hudY"], self.hudY, 0.0, 1.0);
	self.floatingX = VLTClampDouble(dictionary[@"floatingX"], self.floatingX, 0.0, 1.0);
	self.floatingY = VLTClampDouble(dictionary[@"floatingY"], self.floatingY, 0.0, 1.0);
	/* Ultra is the neutral profile: it never keeps render or texture overrides. */
	if (self.graphicsPreset == 4) {
		self.renderDistance = 1.0;
		self.textureQuality = 3;
	}
	self.autoApply = VLTBoolValue(dictionary[@"autoApply"], self.autoApply);
	NSString *accent = dictionary[@"accentHex"];
	if (VLTIsHexColor(accent)) self.accentHex = accent;
	self.overlaySize = VLTClampDouble(dictionary[@"overlaySize"], self.overlaySize, 44.0, 84.0);
	self.logLevel = VLTClampInteger(dictionary[@"logLevel"], self.logLevel, 0, 3);
	NSArray *ids = dictionary[@"autoExecIDs"];
	if ([ids isKindOfClass:NSArray.class]) {
		NSMutableArray<NSString *> *clean = [NSMutableArray array];
		for (id item in ids) {
			if ([item isKindOfClass:NSString.class] && ((NSString *)item).length > 0 && ![clean containsObject:item]) {
				[clean addObject:item];
			}
		}
		self.autoExecIDs = clean;
	}
	id lastID = dictionary[@"lastScriptID"];
	if ([lastID isKindOfClass:NSString.class]) self.lastScriptID = lastID;
}

- (void)vlt_saveWithoutNotification {
	NSDictionary *dictionary = [self dictionaryRepresentation];
	NSError *error = nil;
	NSData *data = [NSJSONSerialization dataWithJSONObject:dictionary
												   options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys)
													 error:&error];
	if (!data) {
		NSLog(@"[Voltage] Could not encode config: %@", error.localizedDescription);
		return;
	}
	if (![data writeToFile:[self vlt_filePath] atomically:YES]) {
		NSLog(@"[Voltage] Could not write config file");
	}
	NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
	if (json) {
		[[NSUserDefaults standardUserDefaults] setObject:json forKey:kConfigDefaultsKey];
	}
}

- (void)save {
	[self vlt_saveWithoutNotification];
	[[NSNotificationCenter defaultCenter] postNotificationName:VLTConfigDidChangeNotification object:self];
}

- (void)resetToDefaults {
	[self vlt_resetValues];
	[self save];
	[[NSNotificationCenter defaultCenter] postNotificationName:VLTConfigDidResetNotification object:self];
}

- (double)renderScale {
	static const double scales[] = {0.55, 0.68, 0.80, 0.90, 1.00};
	NSInteger index = MAX(0, MIN(4, self.graphicsPreset));
	return scales[index];
}

- (NSString *)graphicsPresetName {
	static NSArray<NSString *> *names;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		names = @[@"Niedrig", @"Mittel", @"Hoch", @"Sehr hoch", @"Ultra"];
	});
	return names[MAX(0, MIN(4, self.graphicsPreset))];
}

- (NSString *)textureQualityName {
	static NSArray<NSString *> *names;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		names = @[@"Niedrig", @"Mittel", @"Hoch", @"Ultra"];
	});
	return names[MAX(0, MIN(3, self.textureQuality))];
}

- (NSInteger)renderDistanceStuds {
	return 128 + (NSInteger)lround(MAX(0.0, MIN(1.0, self.renderDistance)) * 896.0);
}

- (BOOL)hasGraphicsOverrides {
	return self.graphicsPreset != 4;
}

- (void)applyBloxFruitsBoost {
	/* Rendering-only savings plus a steady 60 FPS target; network hooks stay disabled. */
	self.fpsUnlockEnabled = YES;
	self.fpsCap = 60;
	self.graphicsPreset = 0;
	self.renderDistance = 0.5;
	self.textureQuality = 0;
	self.networkOptimizationEnabled = NO;
	self.autoMemoryClean = YES;
}

- (BOOL)isAutoExecID:(NSString *)scriptID {
	return scriptID.length > 0 && [self.autoExecIDs containsObject:scriptID];
}

- (void)setAutoExecID:(NSString *)scriptID enabled:(BOOL)enabled {
	if (scriptID.length == 0) return;
	NSMutableArray<NSString *> *ids = [NSMutableArray arrayWithArray:self.autoExecIDs ?: @[]];
	if (enabled) {
		if (![ids containsObject:scriptID]) [ids addObject:scriptID];
	} else {
		[ids removeObject:scriptID];
	}
	self.autoExecIDs = ids;
}

@end
