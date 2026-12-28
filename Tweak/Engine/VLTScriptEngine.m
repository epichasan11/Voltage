#import "VLTScriptEngine.h"
#import "VLTLuaBridge.h"
#import "VLTLuaHost.h"
#import "VLTConfig.h"
#import "VLTLogger.h"
#import "VLTScriptStore.h"
#import "Tweak.h"

#import <QuartzCore/QuartzCore.h>
#import <lua.h>
#import <lauxlib.h>

@interface VLTScriptEngine ()
@property (atomic, assign, readwrite, getter=isRunning) BOOL running;
@end

@implementation VLTScriptEngine {
	dispatch_queue_t _queue;
	lua_State *_lua;
	VLTLuaBridge *_bridge;
}

+ (instancetype)shared {
	static VLTScriptEngine *instance;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{ instance = [[self alloc] initPrivate]; });
	return instance;
}

- (instancetype)initPrivate {
	self = [super init];
	if (self) {
		_queue = dispatch_queue_create("com.voltage.scripts.executor", DISPATCH_QUEUE_SERIAL);
		_bridge = [[VLTLuaBridge alloc] initWithVersionString:VLTFullVersionString()];
	}
	return self;
}

- (void)dealloc {
	if (_lua) lua_close(_lua);
}

#pragma mark - Error helpers

static int VLTTracebackHandler(lua_State *L) {
	const char *message = lua_tostring(L, 1);
	if (!message) {
		message = lua_pushfstring(L, "(error object is a %s value)", luaL_typename(L, 1));
	}
	lua_getglobal(L, "debug");
	if (lua_istable(L, -1)) {
		lua_getfield(L, -1, "traceback");
		if (lua_isfunction(L, -1)) {
			lua_pushstring(L, message);
			lua_pushinteger(L, 1);
			if (lua_pcall(L, 2, 1, 0) == 0 && lua_isstring(L, -1)) {
				return 1;
			}
		}
		lua_pop(L, 1);
	}
	lua_pop(L, 1);
	lua_pushstring(L, message);
	return 1;
}

static NSInteger VLTErrorLine(NSString *message) {
	if (message.length == 0) return 0;
	static NSRegularExpression *regex;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		regex = [NSRegularExpression regularExpressionWithPattern:@":(\\d+):" options:0 error:nil];
	});
	NSTextCheckingResult *match = [regex firstMatchInString:message options:0 range:NSMakeRange(0, message.length)];
	if (!match || match.numberOfRanges < 2) return 0;
	return [[message substringWithRange:[match rangeAtIndex:1]] integerValue];
}

static NSString *VLTOneLineSummary(NSString *message) {
	if (message.length == 0) return @"Unbekannter Lua-Fehler.";
	NSRange tracebackRange = [message rangeOfString:@"\nstack traceback:"];
	NSString *summary = tracebackRange.location != NSNotFound
		? [message substringToIndex:tracebackRange.location]
		: [message componentsSeparatedByString:@"\n"].firstObject;
	summary = [summary stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if (summary.length > 500) summary = [[summary substringToIndex:500] stringByAppendingString:@"…"];
	return summary.length > 0 ? summary : @"Unbekannter Lua-Fehler.";
}

static NSString *VLTSafeChunkName(NSString *name) {
	NSString *cleaned = [(name ?: @"") stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
	cleaned = [cleaned stringByReplacingOccurrencesOfString:@"\r" withString:@" "];
	cleaned = [cleaned stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	if (cleaned.length == 0) cleaned = @"Script";
	if (cleaned.length > 64) cleaned = [cleaned substringToIndex:64];
	return cleaned;
}

#pragma mark - Lua state

- (BOOL)ensureLuaStateOnQueue {
	if (_lua) return YES;
	_lua = luaL_newstate();
	if (!_lua) {
		VLTLogError(@"Could not create Lua state");
		return NO;
	}
	[_bridge installInState:_lua];
	VLTLogInfo(@"Lua 5.1 state initialized (host API ready)");
	return YES;
}

#pragma mark - Execution

- (void)runScript:(VLTScript *)script completion:(VLTScriptCompletion)completion {
	[self runScript:script source:script.source updateLastExecuted:YES completion:completion];
}

- (void)runScript:(VLTScript *)script source:(NSString *)source completion:(VLTScriptCompletion)completion {
	[self runScript:script source:source updateLastExecuted:YES completion:completion];
}

- (void)runScript:(VLTScript *)script
		   source:(NSString *)source
updateLastExecuted:(BOOL)updateLastExecuted
	   completion:(VLTScriptCompletion)completion {
	NSString *name = [script.name copy] ?: @"Unbenannt";
	NSString *scriptID = [script.identifier copy] ?: @"";
	NSString *sourceCopy = [source copy] ?: @"";
	VLTScriptCompletion completionCopy = [completion copy];

	if (updateLastExecuted) {
		[[VLTScriptStore shared] markLastExecutedScript:script];
	}

	dispatch_async(_queue, ^{
		VLTScriptStore *store = [VLTScriptStore shared];
		NSString *commandLine = [NSString stringWithFormat:@"> %@ ausführen", name];
		dispatch_async(dispatch_get_main_queue(), ^{
			[store appendConsoleMessage:commandLine level:VLTConsoleLevelCommand scriptName:name line:0];
		});

		if (![self ensureLuaStateOnQueue]) {
			double durationMs = 0.0;
			dispatch_async(dispatch_get_main_queue(), ^{
				[store appendConsoleMessage:@"Lua-Engine konnte nicht initialisiert werden." level:VLTConsoleLevelError scriptName:name line:0];
				[store recordRunForScriptID:scriptID name:name success:NO message:@"Lua-Initialisierung fehlgeschlagen" durationMs:durationMs];
				if (completionCopy) completionCopy(NO, @"Lua-Initialisierung fehlgeschlagen", 0, durationMs);
			});
			return;
		}

		_bridge.currentScriptName = name;
		self.running = YES;
		CFTimeInterval startTime = CACurrentMediaTime();
		lua_State *L = _lua;
		int base = lua_gettop(L);
		lua_pushcfunction(L, VLTTracebackHandler);

		NSData *sourceData = [sourceCopy dataUsingEncoding:NSUTF8StringEncoding];
		NSString *chunkName = [@"@" stringByAppendingString:VLTSafeChunkName(name)];
		int loadStatus = -1;
		if (sourceData) {
			loadStatus = luaL_loadbuffer(L, (const char *)sourceData.bytes, sourceData.length, chunkName.UTF8String);
		}
		int callStatus = -1;
		if (loadStatus == 0) {
			/* base+1 is the traceback handler; it stays below the loaded chunk. */
			callStatus = lua_pcall(L, 0, 0, base + 1);
		}

		BOOL success = (loadStatus == 0 && callStatus == 0);
		NSString *fullMessage = nil;
		if (!success) {
			size_t length = 0;
			const char *text = lua_tolstring(L, -1, &length);
			if (text && length > 0) {
				fullMessage = [[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding];
				if (!fullMessage) fullMessage = [[NSString alloc] initWithBytes:text length:length encoding:NSISOLatin1StringEncoding];
			}
			if (fullMessage.length == 0) {
				fullMessage = sourceData ? @"Unbekannter Lua-Fehler." : @"Script enthält keinen gültigen UTF-8-Text.";
			}
		}
		lua_settop(L, base);
		double durationMs = (CACurrentMediaTime() - startTime) * 1000.0;
		self.running = NO;

		NSInteger line = success ? 0 : VLTErrorLine(fullMessage);
		NSString *summary = success ? @"OK" : VLTOneLineSummary(fullMessage);
		NSString *loggedError = [fullMessage copy];
		NSString *summaryCopy = [summary copy];

		dispatch_async(dispatch_get_main_queue(), ^{
			if (success) {
				NSString *done = [NSString stringWithFormat:@"%@ erfolgreich (%.1f ms)", name, durationMs];
				[store appendConsoleMessage:done level:VLTConsoleLevelSuccess scriptName:name line:0];
			} else {
				[store appendConsoleMessage:loggedError level:VLTConsoleLevelError scriptName:name line:line];
			}
			[store recordRunForScriptID:scriptID name:name success:success message:summaryCopy durationMs:durationMs];
			if (completionCopy) completionCopy(success, summaryCopy, line, durationMs);
		});
	});
}

@end
