#import "VLTBridgeClient.h"
#import "VLTScriptStore.h"
#import "VLTLogger.h"
#import <unistd.h>

static NSString *const kBridgeURLDefaultsKey = @"Voltage.BridgeURL";
static NSString *const kLastJobCodeKey = @"Voltage.LastJob.Code";
static NSString *const kLastJobNameKey = @"Voltage.LastJob.Name";
static NSString *const kLastJobContextKey = @"Voltage.LastJob.Context";
static NSString *const kDefaultBridgeURL = @"http://127.0.0.1:8787";
static const NSUInteger kMaxBridgeEvents = 400;
static const NSTimeInterval kLongPollWaitSeconds = 15.0;

NSString *const VLTBridgeEventsDidChangeNotification = @"com.voltage.bridge.events.didChange";
NSString *const VLTBridgeStatusDidChangeNotification = @"com.voltage.bridge.status.didChange";

@implementation VLTBridgeEvent

+ (instancetype)eventWithDictionary:(NSDictionary *)dictionary {
	VLTBridgeEvent *event = [[VLTBridgeEvent alloc] init];
	if (![dictionary isKindOfClass:NSDictionary.class]) {
		event.kind = @"system";
		event.context = @"bridge";
		event.level = @"info";
		event.text = @"";
		return event;
	}
	event.seq = [dictionary[@"seq"] isKindOfClass:NSNumber.class] ? [dictionary[@"seq"] longLongValue] : 0;
	NSTimeInterval time = [dictionary[@"time"] isKindOfClass:NSNumber.class] ? [dictionary[@"time"] doubleValue] : 0.0;
	event.date = time > 0.0 ? [NSDate dateWithTimeIntervalSince1970:time] : [NSDate date];
	event.kind = [dictionary[@"kind"] isKindOfClass:NSString.class] ? dictionary[@"kind"] : @"system";
	event.context = [dictionary[@"context"] isKindOfClass:NSString.class] ? dictionary[@"context"] : @"bridge";
	event.level = [dictionary[@"level"] isKindOfClass:NSString.class] ? dictionary[@"level"] : @"info";
	event.text = [dictionary[@"text"] isKindOfClass:NSString.class] ? dictionary[@"text"] : @"";
	event.jobID = [dictionary[@"job_id"] isKindOfClass:NSString.class] ? dictionary[@"job_id"] : @"";
	event.name = [dictionary[@"name"] isKindOfClass:NSString.class] ? dictionary[@"name"] : @"";
	event.success = [dictionary[@"success"] isKindOfClass:NSNumber.class] ? [dictionary[@"success"] boolValue] : NO;
	event.durationMs = [dictionary[@"duration_ms"] isKindOfClass:NSNumber.class] ? [dictionary[@"duration_ms"] doubleValue] : 0.0;
	event.autoexec = [dictionary[@"autoexec"] isKindOfClass:NSNumber.class] ? [dictionary[@"autoexec"] boolValue] : NO;
	return event;
}

@end

@interface VLTBridgeClient ()
@property (atomic, assign, readwrite, getter=isConnected) BOOL connected;
@property (atomic, assign) NSUInteger generation;
@property (nonatomic, strong) NSMutableArray<VLTBridgeEvent *> *mutableEvents;
@property (nonatomic, assign) long long lastSeq;
@property (nonatomic, assign) BOOL loopActive;
@end

@implementation VLTBridgeClient {
	dispatch_queue_t _workerQueue;
	NSURLSession *_session;
}

+ (instancetype)shared {
	static VLTBridgeClient *instance;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{ instance = [[self alloc] initPrivate]; });
	return instance;
}

- (instancetype)initPrivate {
	self = [super init];
	if (self) {
		_workerQueue = dispatch_queue_create("com.voltage.bridge.loop", DISPATCH_QUEUE_SERIAL);
		_mutableEvents = [NSMutableArray array];
		_generation = 1;
		_lastSeq = 0;
		NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
		configuration.timeoutIntervalForRequest = kLongPollWaitSeconds + 12.0;
		configuration.timeoutIntervalForResource = kLongPollWaitSeconds + 20.0;
		configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
		configuration.HTTPAdditionalHeaders = @{ @"Accept": @"application/json" };
		_session = [NSURLSession sessionWithConfiguration:configuration];
	}
	return self;
}

- (void)dealloc {
	[_session invalidateAndCancel];
}

#pragma mark - Properties

- (NSString *)baseURLString {
	NSString *stored = [[NSUserDefaults standardUserDefaults] stringForKey:kBridgeURLDefaultsKey];
	return stored.length > 0 ? stored : kDefaultBridgeURL;
}

- (void)setBaseURLString:(NSString *)baseURLString {
	NSString *normalized = [self normalizedURLString:baseURLString];
	if (normalized.length == 0) return;
	NSString *current = self.baseURLString;
	if ([current isEqualToString:normalized]) return;
	[[NSUserDefaults standardUserDefaults] setObject:normalized forKey:kBridgeURLDefaultsKey];
	[[NSUserDefaults standardUserDefaults] synchronize];
	self.lastSeq = 0;
	self.connected = NO;
	dispatch_async(dispatch_get_main_queue(), ^{
		[self.mutableEvents removeAllObjects];
		[[NSNotificationCenter defaultCenter] postNotificationName:VLTBridgeEventsDidChangeNotification object:self];
		[[NSNotificationCenter defaultCenter] postNotificationName:VLTBridgeStatusDidChangeNotification object:self];
	});
	self.generation += 1;
	self.loopActive = NO;
	[self start];
}

- (NSString *)normalizedURLString:(NSString *)raw {
	NSString *trimmed = [(raw ?: @"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	while ([trimmed hasSuffix:@"/"]) trimmed = [trimmed substringToIndex:trimmed.length - 1];
	if (trimmed.length == 0) return @"";
	NSURLComponents *components = [NSURLComponents componentsWithString:trimmed];
	NSString *scheme = components.scheme.lowercaseString;
	if (!components || components.host.length == 0) {
		if (![trimmed containsString:@"://"]) return [self normalizedURLString:[@"http://" stringByAppendingString:trimmed]];
		return @"";
	}
	if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return @"";
	return trimmed;
}

- (NSArray<VLTBridgeEvent *> *)events {
	@synchronized (self.mutableEvents) {
		return [self.mutableEvents copy];
	}
}

- (NSString *)lastJobName {
	NSString *name = [[NSUserDefaults standardUserDefaults] stringForKey:kLastJobNameKey];
	return name.length > 0 ? name : nil;
}

#pragma mark - Loop

- (void)start {
	if (![NSThread isMainThread]) {
		dispatch_async(dispatch_get_main_queue(), ^{ [self start]; });
		return;
	}
	if (self.loopActive) return;
	self.loopActive = YES;
	NSUInteger generation = self.generation;
	dispatch_async(_workerQueue, ^{
		[self runLoopWithGeneration:generation];
	});
}

- (void)stop {
	self.generation += 1;
	self.loopActive = NO;
	self.connected = NO;
}

- (void)runLoopWithGeneration:(NSUInteger)generation {
	BOOL firstAttempt = YES;
	while (generation == self.generation) {
		BOOL ok = [self pollOnceWithGeneration:generation];
		if (generation != self.generation) break;
		double delay = ok ? (firstAttempt ? 0.05 : 0.15) : 1.0;
		firstAttempt = NO;
		const useconds_t slice = 100000;
		NSInteger slices = MAX(1, (NSInteger)(delay * 1000000.0 / (double)slice));
		for (NSInteger i = 0; i < slices; i++) {
			if (generation != self.generation) break;
			usleep(slice);
		}
	}
	dispatch_async(dispatch_get_main_queue(), ^{
		if (self.generation == generation) {
			self.loopActive = NO;
			BOOL becameDisconnected = self.connected;
			self.connected = NO;
			if (becameDisconnected) {
				[[NSNotificationCenter defaultCenter] postNotificationName:VLTBridgeStatusDidChangeNotification object:self];
			}
		}
	});
}

- (void)setConnectedOnMain:(BOOL)connected {
	if ([NSThread isMainThread]) {
		BOOL changed = (self.connected != connected);
		self.connected = connected;
		if (changed) {
			[[NSNotificationCenter defaultCenter] postNotificationName:VLTBridgeStatusDidChangeNotification object:self];
			if (connected) [self syncAutoexec];
		}
	} else {
		dispatch_async(dispatch_get_main_queue(), ^{
			[self setConnectedOnMain:connected];
		});
	}
}

- (BOOL)pollOnceWithGeneration:(NSUInteger)generation {
	NSString *base = self.baseURLString;
	NSString *urlString = [NSString stringWithFormat:@"%@/api/events?since=%lld&wait=%.0f", base, self.lastSeq, kLongPollWaitSeconds];
	NSURL *url = [NSURL URLWithString:urlString];
	if (!url) {
		[self setConnectedOnMain:NO];
		return NO;
	}
	NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
	request.HTTPMethod = @"GET";
	request.timeoutInterval = kLongPollWaitSeconds + 12.0;
	__block NSData *body = nil;
	__block NSError *requestError = nil;
	__block NSHTTPURLResponse *httpResponse = nil;
	dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
	NSURLSessionDataTask *task = [_session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
		body = data;
		requestError = error;
		if ([response isKindOfClass:NSHTTPURLResponse.class]) httpResponse = (NSHTTPURLResponse *)response;
		dispatch_semaphore_signal(semaphore);
	}];
	[task resume];
	long waited = dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kLongPollWaitSeconds + 18.0) * NSEC_PER_SEC));
	if (waited != 0) {
		[task cancel];
		[self setConnectedOnMain:NO];
		return NO;
	}
	if (generation != self.generation) return NO;
	if (requestError || !body || (httpResponse && httpResponse.statusCode != 200)) {
		[self setConnectedOnMain:NO];
		return NO;
	}
	id parsed = [NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
	if (![parsed isKindOfClass:NSDictionary.class]) {
		[self setConnectedOnMain:NO];
		return NO;
	}
	NSDictionary *payload = (NSDictionary *)parsed;
	[self setConnectedOnMain:YES];

	long long latestSeq = [payload[@"seq"] isKindOfClass:NSNumber.class] ? [payload[@"seq"] longLongValue] : self.lastSeq;
	if ([payload[@"reset"] isKindOfClass:NSNumber.class] && [payload[@"reset"] boolValue]) {
		self.lastSeq = latestSeq;
		return YES;
	}
	NSArray *rawEvents = [payload[@"events"] isKindOfClass:NSArray.class] ? payload[@"events"] : @[];
	NSMutableArray<VLTBridgeEvent *> *newEvents = [NSMutableArray arrayWithCapacity:rawEvents.count];
	for (id raw in rawEvents) {
		if (![raw isKindOfClass:NSDictionary.class]) continue;
		VLTBridgeEvent *event = [VLTBridgeEvent eventWithDictionary:raw];
		if (event.seq > self.lastSeq) {
			[newEvents addObject:event];
			self.lastSeq = MAX(self.lastSeq, event.seq);
		}
	}
	if (latestSeq > self.lastSeq) self.lastSeq = latestSeq;
	if (newEvents.count == 0) return YES;

	dispatch_async(dispatch_get_main_queue(), ^{
		@synchronized (self.mutableEvents) {
			[self.mutableEvents addObjectsFromArray:newEvents];
			if (self.mutableEvents.count > kMaxBridgeEvents) {
				[self.mutableEvents removeObjectsInRange:NSMakeRange(0, self.mutableEvents.count - kMaxBridgeEvents)];
			}
		}
		for (VLTBridgeEvent *event in newEvents) {
			if ([event.kind isEqualToString:@"finished"]) {
				[[VLTScriptStore shared] recordRunForScriptID:@""
														 name:event.name.length > 0 ? event.name : @"Snippet"
													  context:event.context
													  success:event.success
													  message:event.text
												   durationMs:event.durationMs];
			}
		}
		[[NSNotificationCenter defaultCenter] postNotificationName:VLTBridgeEventsDidChangeNotification object:self];
	});
	return YES;
}

#pragma mark - Requests

- (void)postJSONToPath:(NSString *)path
				method:(NSString *)method
				  body:(NSDictionary *)body
			   timeout:(NSTimeInterval)timeout
			completion:(void (^)(id _Nullable responseObject, NSError *_Nullable error))completion {
	NSString *urlString = [self.baseURLString stringByAppendingString:path];
	NSURL *url = [NSURL URLWithString:urlString];
	if (!url) {
		if (completion) completion(nil, [self errorWithMessage:@"Ungültige Bridge-URL."]);
		return;
	}
	NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
	request.HTTPMethod = method;
	request.timeoutInterval = timeout;
	request.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
	NSError *encodeError = nil;
	request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:&encodeError];
	if (!request.HTTPBody) {
		if (completion) completion(nil, [self errorWithMessage:encodeError.localizedDescription ?: @"JSON-Fehler."]);
		return;
	}
	[request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
	NSURLSessionDataTask *task = [_session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
		NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
		id parsed = nil;
		if (data.length > 0) {
			parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
		}
		if (error) {
			dispatch_async(dispatch_get_main_queue(), ^{
				if (completion) completion(nil, [self errorWithMessage:[NSString stringWithFormat:@"Bridge nicht erreichbar: %@", error.localizedDescription]]);
				[self setConnectedOnMain:NO];
			});
			return;
		}
		if (status < 200 || status >= 300) {
			NSString *message = [self messageFromResponse:parsed fallback:[NSString stringWithFormat:@"Bridge antwortet mit HTTP %ld.", (long)status]];
			dispatch_async(dispatch_get_main_queue(), ^{
				if (completion) completion(nil, [self errorWithMessage:message]);
			});
			return;
		}
		dispatch_async(dispatch_get_main_queue(), ^{
			if (completion) completion(parsed, nil);
		});
	}];
	[task resume];
}

- (NSError *)errorWithMessage:(NSString *)message {
	return [NSError errorWithDomain:@"com.voltage.bridge" code:1 userInfo:@{NSLocalizedDescriptionKey: message ?: @"Bridge-Fehler."}];
}

- (NSString *)messageFromResponse:(id)parsed fallback:(NSString *)fallback {
	if (![parsed isKindOfClass:NSDictionary.class]) return fallback;
	id error = parsed[@"error"];
	if ([error isKindOfClass:NSString.class]) return error;
	if ([error isKindOfClass:NSDictionary.class]) {
		NSDictionary *dictionary = (NSDictionary *)error;
		NSString *message = [dictionary[@"message"] isKindOfClass:NSString.class] ? dictionary[@"message"] : fallback;
		if ([dictionary[@"line"] isKindOfClass:NSNumber.class] && [dictionary[@"line"] integerValue] > 0) {
			return [NSString stringWithFormat:@"Zeile %ld: %@", (long)[dictionary[@"line"] integerValue], message];
		}
		return message;
	}
	return fallback;
}

#pragma mark - Public actions

- (void)executeCode:(NSString *)code
			   name:(NSString *)name
			context:(NSString *)context
		 completion:(void (^)(NSString *_Nullable, NSError *_Nullable))completion {
	NSString *source = code ?: @"";
	NSString *jobName = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if (jobName.length == 0) jobName = @"Snippet";
	NSString *target = context.length > 0 ? context : @"client";
	NSDictionary *body = @{@"code": source, @"name": jobName, @"context": target};
	__weak typeof(self) weakSelf = self;
	[self postJSONToPath:@"/api/execute" method:@"POST" body:body timeout:12.0 completion:^(id responseObject, NSError *error) {
		__strong typeof(weakSelf) strongSelf = weakSelf;
		if (!strongSelf) return;
		if (error || ![responseObject isKindOfClass:NSDictionary.class]) {
			if (completion) completion(nil, error ?: [strongSelf errorWithMessage:@"Ungültige Bridge-Antwort."]);
			return;
		}
		NSString *jobID = [responseObject[@"job_id"] isKindOfClass:NSString.class] ? responseObject[@"job_id"] : @"";
		NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
		[defaults setObject:source forKey:kLastJobCodeKey];
		[defaults setObject:jobName forKey:kLastJobNameKey];
		[defaults setObject:target forKey:kLastJobContextKey];
		if (completion) completion(jobID, nil);
	}];
}

- (void)rerunLastJobWithCompletion:(void (^)(NSString *_Nullable, NSError *_Nullable))completion {
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	NSString *code = [defaults stringForKey:kLastJobCodeKey];
	NSString *name = [defaults stringForKey:kLastJobNameKey];
	NSString *context = [defaults stringForKey:kLastJobContextKey];
	if (code.length == 0) {
		if (completion) {
			completion(nil, [NSError errorWithDomain:@"com.voltage.bridge" code:2 userInfo:@{NSLocalizedDescriptionKey: @"Noch kein Script ausgeführt. Öffne das Panel und führe ein Script aus."}]);
		}
		return;
	}
	[self executeCode:code name:name.length > 0 ? name : @"Snippet" context:context.length > 0 ? context : @"client" completion:completion];
}

- (void)syncAutoexec {
	NSMutableArray *scripts = [NSMutableArray array];
	for (VLTScript *script in [[VLTScriptStore shared] autoExecScripts]) {
		if (script.source.length == 0) continue;
		NSString *context = [script.context isEqualToString:@"server"] ? @"server" : @"client";
		[scripts addObject:@{
			@"id": script.identifier ?: [[NSUUID UUID] UUIDString],
			@"name": script.name.length > 0 ? script.name : @"Autoexec",
			@"context": context,
			@"code": script.source,
		}];
	}
	[self postJSONToPath:@"/api/autoexec" method:@"PUT" body:@{@"scripts": scripts} timeout:10.0 completion:nil];
}

- (void)clearEvents {
	if (![NSThread isMainThread]) {
		dispatch_async(dispatch_get_main_queue(), ^{ [self clearEvents]; });
		return;
	}
	@synchronized (self.mutableEvents) {
		[self.mutableEvents removeAllObjects];
	}
	[[NSNotificationCenter defaultCenter] postNotificationName:VLTBridgeEventsDidChangeNotification object:self];
}

@end
