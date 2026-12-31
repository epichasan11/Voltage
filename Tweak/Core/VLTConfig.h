#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const VLTBundleIdentifier;
FOUNDATION_EXPORT NSString *const VLTConfigDidChangeNotification;
FOUNDATION_EXPORT NSString *const VLTConfigDidResetNotification;

/* Returns Application Support/Voltage inside the host app container (created on demand). */
FOUNDATION_EXPORT NSString *VLTDataDirectory(void);

@interface VLTConfig : NSObject <NSCopying>

@property (class, nonatomic, readonly) VLTConfig *sharedConfig;

@property (nonatomic, assign) BOOL fpsUnlockEnabled;
@property (nonatomic, assign) NSInteger fpsCap;                 // 30, 60, 90, 120, 144
@property (nonatomic, assign) NSInteger graphicsPreset;         // 0 Low ... 4 Ultra (= no override)
@property (nonatomic, assign) double renderDistance;            // 0.0 ... 1.0
@property (nonatomic, assign) NSInteger textureQuality;         // 0 ... 3
@property (nonatomic, assign) BOOL networkOptimizationEnabled;
@property (nonatomic, assign) BOOL disableNagle;
@property (nonatomic, assign) BOOL prioritizePackets;
@property (nonatomic, assign) BOOL autoMemoryClean;
@property (nonatomic, assign) BOOL hudEnabled;
@property (nonatomic, assign) double hudX;                      // normalized 0 ... 1
@property (nonatomic, assign) double hudY;
@property (nonatomic, assign) double floatingX;                 // normalized button center 0 ... 1
@property (nonatomic, assign) double floatingY;
@property (nonatomic, assign) BOOL autoApply;
@property (nonatomic, copy) NSString *accentHex;                 // "#RRGGBB"
@property (nonatomic, assign) double overlaySize;               // 44 ... 84 points
@property (nonatomic, assign) NSInteger logLevel;                // 0 Debug ... 3 Error
@property (nonatomic, copy) NSArray<NSString *> *autoExecIDs;
@property (nonatomic, copy) NSString *lastScriptID;

+ (instancetype)defaultProfile;
+ (NSArray<NSString *> *)accentPresets;
+ (NSArray<NSNumber *> *)fpsCapOptions;

- (void)load;
- (void)save;
- (void)resetToDefaults;

- (NSDictionary *)dictionaryRepresentation;
- (void)applyDictionary:(NSDictionary *)dictionary;
- (VLTConfig *)snapshot;

- (double)renderScale;
- (NSString *)graphicsPresetName;
- (NSString *)textureQualityName;
- (NSInteger)renderDistanceStuds;
- (BOOL)hasGraphicsOverrides;

/* Conservative Blox Fruits profile: low rendering preset, 60 FPS target, 576 studs, no network tweaks. */
- (void)applyBloxFruitsBoost;

- (BOOL)isAutoExecID:(NSString *)scriptID;
- (void)setAutoExecID:(NSString *)scriptID enabled:(BOOL)enabled;

@end

NS_ASSUME_NONNULL_END
