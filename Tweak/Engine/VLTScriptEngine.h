#import <Foundation/Foundation.h>
#import "VLTScriptStore.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^VLTScriptCompletion)(BOOL success, NSString *message, NSInteger line, double durationMs);

/**
 * Runs Lua scripts one after another on a private serial queue. The Lua state
 * is persistent, so scripts share getgenv() and hookfunction() changes.
 */
@interface VLTScriptEngine : NSObject

@property (class, nonatomic, readonly) VLTScriptEngine *shared;
@property (atomic, assign, readonly, getter=isRunning) BOOL running;

- (void)runScript:(VLTScript *)script completion:(nullable VLTScriptCompletion)completion;
- (void)runScript:(VLTScript *)script
		   source:(NSString *)source
	   completion:(nullable VLTScriptCompletion)completion;
- (void)runScript:(VLTScript *)script
		   source:(NSString *)source
updateLastExecuted:(BOOL)updateLastExecuted
	   completion:(nullable VLTScriptCompletion)completion;

@end

NS_ASSUME_NONNULL_END
