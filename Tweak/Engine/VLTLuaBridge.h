#import <Foundation/Foundation.h>
#import "VLTLuaHost.h"

NS_ASSUME_NONNULL_BEGIN

/**
 * Connects the portable Lua 5.1 host (VLTLuaHost.c) to Foundation and the
 * Voltage engines. One bridge belongs to one lua_State and is only touched on
 * the script execution queue.
 */
@interface VLTLuaBridge : NSObject

@property (nonatomic, copy) NSString *currentScriptName;

- (instancetype)initWithVersionString:(NSString *)versionString;
- (void)installInState:(lua_State *)L;

@end

NS_ASSUME_NONNULL_END
