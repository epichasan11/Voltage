#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * Entry point of the injected dylib. startEarly runs from the Logos
 * constructor (dyld load time) so FastFlags and socket hooks are in place
 * before Roblox initializes its renderer and network stack.
 */
@interface VLTBootstrap : NSObject
+ (void)startEarly;
@end

NS_ASSUME_NONNULL_END
