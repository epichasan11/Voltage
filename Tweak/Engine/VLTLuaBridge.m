#import "VLTLuaBridge.h"
#import "VLTPerformanceEngine.h"
#import "VLTScriptStore.h"
#import "VLTLogger.h"
#import "Tweak.h"

#import <limits.h>
#import <stdlib.h>
#import <string.h>

static const NSUInteger kMaxHTTPBytes = 4 * 1024 * 1024;
static const NSTimeInterval kHTTPRequestTimeout = 15.0;
static const NSTimeInterval kHTTPResourceTimeout = 25.0;
static const long kHTTPWaitSeconds = 30;

@interface VLTLuaBridge ()
@property (nonatomic, copy) NSString *versionString;
- (nullable NSData *)performHTTPGet:(nullable NSString *)urlString error:(NSString *_Nullable *_Nullable)errorMessage;
@end

@implementation VLTLuaBridge

- (instancetype)initWithVersionString:(NSString *)versionString {
	self = [super init];
	if (self) {
		_versionString = [(versionString.length > 0 ? versionString : VLTFullVersionString()) copy];
		_currentScriptName = @"Script";
	}
	return self;
}

#pragma mark - Native callbacks

static VLTLuaHttpResult VLTBridgeHTTPGet(void *context, const char *url) {
	VLTLuaHttpResult result;
	memset(&result, 0, sizeof(result));
	if (!context || !url) {
		result.error = strdup("HttpGet: invalid request");
		return result;
	}
	VLTLuaBridge *bridge = (__bridge VLTLuaBridge *)context;
	NSString *urlString = [NSString stringWithUTF8String:url];
	NSString *errorMessage = nil;
	NSData *data = [bridge performHTTPGet:urlString error:&errorMessage];
	if (!data || errorMessage) {
		const char *text = errorMessage.length > 0 ? errorMessage.UTF8String : "HttpGet fehlgeschlagen";
		result.error = text ? strdup(text) : NULL;
		return result;
	}
	if (data.length > 0) {
		char *buffer = (char *)malloc(data.length);
		if (!buffer) {
			result.error = strdup("HttpGet: nicht genug Speicher");
			return result;
		}
		memcpy(buffer, data.bytes, data.length);
		result.body = buffer;
		result.length = data.length;
	} else {
		/* The host treats a NULL body as failure; an empty successful body stays non-NULL. */
		result.body = (char *)malloc(1);
		if (!result.body) {
			result.error = strdup("HttpGet: nicht genug Speicher");
			return result;
		}
		result.length = 0;
	}
	return result;
}

static void VLTBridgeHTTPFree(void *context, VLTLuaHttpResult *result) {
	(void)context;
	if (!result) return;
	free(result->body);
	free(result->error);
	result->body = NULL;
	result->error = NULL;
	result->length = 0;
}

static void VLTBridgeLog(void *context, VLTLuaLogLevel level, const char *message) {
	if (!context) return;
	VLTLuaBridge *bridge = (__bridge VLTLuaBridge *)context;
	NSString *text = nil;
	if (message) {
		text = [NSString stringWithUTF8String:message];
		if (!text) text = [[NSString alloc] initWithBytes:message length:strlen(message) encoding:NSISOLatin1StringEncoding];
	}
	if (!text) text = @"";
	VLTConsoleLevel consoleLevel = VLTConsoleLevelOutput;
	switch (level) {
		case VLTLuaLogInfo: consoleLevel = VLTConsoleLevelInfo; break;
		case VLTLuaLogWarn: consoleLevel = VLTConsoleLevelWarn; break;
		case VLTLuaLogError: consoleLevel = VLTConsoleLevelError; break;
		case VLTLuaLogOutput:
		default: consoleLevel = VLTConsoleLevelOutput; break;
	}
	NSString *scriptName = [bridge.currentScriptName copy];
	NSString *copy = [text copy];
	dispatch_async(dispatch_get_main_queue(), ^{
		[[VLTScriptStore shared] appendConsoleMessage:copy level:consoleLevel scriptName:scriptName line:0];
	});
}

static int VLTBridgeCleanMemory(void *context) {
	(void)context;
	NSInteger freed = [[VLTPerformanceEngine shared] cleanMemory];
	if (freed < 0) freed = 0;
	if (freed > INT_MAX) freed = INT_MAX;
	return (int)freed;
}

static double VLTBridgeGetMetric(void *context, const char *name) {
	(void)context;
	if (!name) return 0.0;
	NSString *key = [NSString stringWithUTF8String:name];
	if (!key) return 0.0;
	return [[VLTPerformanceEngine shared] metricValueForKey:key];
}

#pragma mark - Installation

- (void)installInState:(lua_State *)L {
	if (!L) return;
	VLTLuaHostCallbacks callbacks;
	memset(&callbacks, 0, sizeof(callbacks));
	callbacks.context = (__bridge void *)self;
	callbacks.http_get = VLTBridgeHTTPGet;
	callbacks.http_free = VLTBridgeHTTPFree;
	callbacks.log = VLTBridgeLog;
	callbacks.clean_memory = VLTBridgeCleanMemory;
	callbacks.get_metric = VLTBridgeGetMetric;
	callbacks.version = self.versionString.UTF8String;
	vlt_lua_host_install(L, &callbacks);
}

#pragma mark - Synchronous HTTP for HttpGet

- (nullable NSData *)performHTTPGet:(nullable NSString *)urlString error:(NSString *_Nullable *_Nullable)errorMessage {
	NSString *failure = nil;
	if (urlString.length == 0 || urlString.length > 2048) {
		failure = @"HttpGet: ungültige URL";
	} else {
		NSURLComponents *components = [NSURLComponents componentsWithString:urlString];
		NSString *scheme = components.scheme.lowercaseString;
		if (!components || components.URL == nil) {
			failure = @"HttpGet: URL konnte nicht gelesen werden";
		} else if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) {
			failure = @"HttpGet: nur http- und https-URLs sind erlaubt";
		} else if (components.host.length == 0) {
			failure = @"HttpGet: URL hat keinen Host";
		}
	}
	if (failure) {
		if (errorMessage) *errorMessage = failure;
		return nil;
	}

	NSURL *url = [NSURL URLWithString:urlString];
	if (!url) {
		if (errorMessage) *errorMessage = @"HttpGet: URL konnte nicht gelesen werden";
		return nil;
	}

	NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
	configuration.timeoutIntervalForRequest = kHTTPRequestTimeout;
	configuration.timeoutIntervalForResource = kHTTPResourceTimeout;
	configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
	configuration.HTTPAdditionalHeaders = @{@"User-Agent": [NSString stringWithFormat:@"Voltage/%@", self.versionString]};
	NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration];

	__block NSData *body = nil;
	__block NSError *requestError = nil;
	__block NSHTTPURLResponse *httpResponse = nil;
	dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
	NSURLSessionDataTask *task = [session dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
		body = data;
		requestError = error;
		if ([response isKindOfClass:NSHTTPURLResponse.class]) httpResponse = (NSHTTPURLResponse *)response;
		dispatch_semaphore_signal(semaphore);
	}];
	[task resume];
	long waited = dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, kHTTPWaitSeconds * NSEC_PER_SEC));
	if (waited != 0) {
		[task cancel];
		[session invalidateAndCancel];
		if (errorMessage) *errorMessage = @"HttpGet: Zeitüberschreitung";
		return nil;
	}
	[session finishTasksAndInvalidate];

	if (requestError) {
		if (errorMessage) *errorMessage = [NSString stringWithFormat:@"HttpGet: %@", requestError.localizedDescription];
		return nil;
	}
	if (httpResponse && (httpResponse.statusCode < 200 || httpResponse.statusCode >= 300)) {
		if (errorMessage) *errorMessage = [NSString stringWithFormat:@"HttpGet: HTTP %ld", (long)httpResponse.statusCode];
		return nil;
	}
	if (body.length > kMaxHTTPBytes) {
		if (errorMessage) *errorMessage = @"HttpGet: Antwort größer als 4 MB";
		return nil;
	}
	return body ?: [NSData data];
}

@end
