#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const VLTScriptsDidChangeNotification;
FOUNDATION_EXPORT NSString *const VLTConsoleDidChangeNotification;

typedef NS_ENUM(NSInteger, VLTConsoleLevel) {
	VLTConsoleLevelOutput = 0,
	VLTConsoleLevelInfo = 1,
	VLTConsoleLevelWarn = 2,
	VLTConsoleLevelError = 3,
	VLTConsoleLevelSuccess = 4,
	VLTConsoleLevelCommand = 5,
};

@interface VLTScript : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *source;
@property (nonatomic, copy) NSArray<NSString *> *tags;
@property (nonatomic, copy) NSString *context; // plugin, server, client (autoexec scripts)
@property (nonatomic, assign) BOOL favorite;
@property (nonatomic, assign) NSTimeInterval createdAt;
@property (nonatomic, assign) NSTimeInterval updatedAt;
@property (nonatomic, assign) NSTimeInterval lastRunAt;
@end

@interface VLTRunRecord : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *scriptID;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) NSTimeInterval date;
@property (nonatomic, assign) BOOL success;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, copy) NSString *context;
@property (nonatomic, assign) double durationMs;
@end

@interface VLTConsoleEntry : NSObject
@property (nonatomic, strong) NSDate *date;
@property (nonatomic, assign) VLTConsoleLevel level;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, copy) NSString *scriptName;
@property (nonatomic, assign) NSInteger line;
@end

@interface VLTScriptStore : NSObject

@property (class, nonatomic, readonly) VLTScriptStore *shared;

@property (nonatomic, copy, readonly) NSArray<VLTScript *> *scripts;
@property (nonatomic, copy, readonly) NSArray<VLTRunRecord *> *history;
@property (nonatomic, copy, readonly) NSArray<VLTConsoleEntry *> *consoleEntries;

- (nullable VLTScript *)scriptForIdentifier:(NSString *)identifier;
- (VLTScript *)createScriptWithName:(NSString *)name
							 source:(NSString *)source
							   tags:(NSArray<NSString *> *)tags;
- (VLTScript *)createScriptWithName:(NSString *)name
							 source:(NSString *)source
							context:(NSString *)context;
- (VLTScript *)addAutoexecScriptWithName:(NSString *)name
								  source:(NSString *)source
								 context:(NSString *)context;
- (VLTScript *)updateScriptWithIdentifier:(NSString *)identifier
									 name:(NSString *)name
								   source:(NSString *)source
									 tags:(NSArray<NSString *> *)tags;
- (void)deleteScriptWithIdentifier:(NSString *)identifier;
- (void)toggleFavoriteForIdentifier:(NSString *)identifier;
- (void)toggleAutoExecForIdentifier:(NSString *)identifier;
- (BOOL)isAutoExecIdentifier:(NSString *)identifier;

- (void)markLastExecutedScript:(VLTScript *)script;
- (nullable VLTScript *)lastExecutedScript;
- (NSArray<VLTScript *> *)autoExecScripts;
- (void)recordRunForScriptID:(NSString *)scriptID
						name:(NSString *)name
					 success:(BOOL)success
					 message:(NSString *)message
				  durationMs:(double)durationMs;
- (void)recordRunForScriptID:(NSString *)scriptID
						name:(NSString *)name
					 context:(NSString *)context
					 success:(BOOL)success
					 message:(NSString *)message
				  durationMs:(double)durationMs;
- (void)clearHistory;

- (void)importScriptFromURL:(NSURL *)url completion:(void (^)(VLTScript *_Nullable script, NSError *_Nullable error))completion;

- (void)appendConsoleMessage:(NSString *)message
					   level:(VLTConsoleLevel)level
				  scriptName:(NSString *)scriptName
						line:(NSInteger)line;
- (void)clearConsole;

@end

NS_ASSUME_NONNULL_END
