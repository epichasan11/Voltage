#import "VLTScriptStore.h"
#import "VLTConfig.h"
#import "VLTLogger.h"
#import "Tweak.h"

NSString *const VLTScriptsDidChangeNotification = @"com.voltage.scripts.didChange";
NSString *const VLTConsoleDidChangeNotification = @"com.voltage.console.didChange";

static NSString *const kHistoryDefaultsKey = @"Voltage.History.v1";
static NSString *const kSeededDefaultsKey = @"Voltage.Seeded.v1";
static const NSUInteger kMaxHistory = 100;
static const NSUInteger kMaxConsoleEntries = 300;
static const NSUInteger kMaxScriptBytes = 1024 * 1024;

static NSString *VLTTrimmed(NSString *value, NSUInteger maxLength) {
	NSString *trimmed = [(value ?: @"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if (trimmed.length > maxLength) trimmed = [trimmed substringToIndex:maxLength];
	return trimmed;
}

static NSArray<NSString *> *VLTSanitizedTags(NSArray<NSString *> *tags) {
	NSMutableArray<NSString *> *result = [NSMutableArray array];
	NSMutableSet<NSString *> *seen = [NSMutableSet set];
	for (id raw in tags ?: @[]) {
		if (![raw isKindOfClass:NSString.class]) continue;
		NSString *tag = VLTTrimmed(raw, 24);
		if (tag.length == 0) continue;
		NSString *key = tag.lowercaseString;
		if ([seen containsObject:key]) continue;
		[seen addObject:key];
		[result addObject:tag];
		if (result.count >= 8) break;
	}
	return result;
}

@implementation VLTScript
@end
@implementation VLTRunRecord
@end
@implementation VLTConsoleEntry
@end

@interface VLTScriptStore () {
	NSMutableArray<VLTScript *> *_scripts;
	NSMutableArray<VLTRunRecord *> *_history;
	NSMutableArray<VLTConsoleEntry *> *_console;
	dispatch_queue_t _importQueue;
}
@end

@implementation VLTScriptStore

+ (instancetype)shared {
	static VLTScriptStore *instance;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{ instance = [[self alloc] initPrivate]; });
	return instance;
}

- (instancetype)initPrivate {
	self = [super init];
	if (self) {
		_scripts = [NSMutableArray array];
		_history = [NSMutableArray array];
		_console = [NSMutableArray array];
		_importQueue = dispatch_queue_create("com.voltage.scripts.import", DISPATCH_QUEUE_SERIAL);
		[self loadScripts];
		[self loadHistory];
		[self seedExamplesIfNeeded];
		VLTConsoleEntry *welcome = [self entryWithMessage:[NSString stringWithFormat:@"Voltage %@ ist bereit.", VLTFullVersionString()]
													level:VLTConsoleLevelInfo
											   scriptName:@"Voltage"
													 line:0];
		[_console addObject:welcome];
	}
	return self;
}

- (NSString *)scriptsPath {
	return [VLTDataDirectory() stringByAppendingPathComponent:@"scripts.json"];
}

- (VLTConsoleEntry *)entryWithMessage:(NSString *)message level:(VLTConsoleLevel)level scriptName:(NSString *)scriptName line:(NSInteger)line {
	VLTConsoleEntry *entry = [[VLTConsoleEntry alloc] init];
	entry.date = [NSDate date];
	entry.level = level;
	entry.message = message ?: @"";
	entry.scriptName = scriptName ?: @"";
	entry.line = line;
	return entry;
}

#pragma mark - Model conversion

- (NSDictionary *)dictionaryForScript:(VLTScript *)script {
	return @{
		@"id": script.identifier,
		@"name": script.name,
		@"source": script.source,
		@"tags": script.tags,
		@"favorite": @(script.favorite),
		@"createdAt": @(script.createdAt),
		@"updatedAt": @(script.updatedAt),
		@"lastRunAt": @(script.lastRunAt),
	};
}

- (nullable VLTScript *)scriptFromDictionary:(NSDictionary *)dictionary {
	if (![dictionary isKindOfClass:NSDictionary.class]) return nil;
	id identifier = dictionary[@"id"];
	id name = dictionary[@"name"];
	id source = dictionary[@"source"];
	if (![identifier isKindOfClass:NSString.class] || [identifier length] == 0) return nil;
	VLTScript *script = [[VLTScript alloc] init];
	script.identifier = identifier;
	script.name = [name isKindOfClass:NSString.class] && [name length] > 0 ? name : @"Unbenannt";
	script.source = [source isKindOfClass:NSString.class] ? source : @"";
	NSArray *tags = dictionary[@"tags"];
	script.tags = [tags isKindOfClass:NSArray.class] ? VLTSanitizedTags(tags) : @[];
	script.favorite = [dictionary[@"favorite"] isKindOfClass:NSNumber.class] ? [dictionary[@"favorite"] boolValue] : NO;
	script.createdAt = [dictionary[@"createdAt"] isKindOfClass:NSNumber.class] ? [dictionary[@"createdAt"] doubleValue] : [[NSDate date] timeIntervalSince1970];
	script.updatedAt = [dictionary[@"updatedAt"] isKindOfClass:NSNumber.class] ? [dictionary[@"updatedAt"] doubleValue] : script.createdAt;
	script.lastRunAt = [dictionary[@"lastRunAt"] isKindOfClass:NSNumber.class] ? [dictionary[@"lastRunAt"] doubleValue] : 0.0;
	return script;
}

- (NSDictionary *)dictionaryForRun:(VLTRunRecord *)run {
	return @{
		@"id": run.identifier,
		@"scriptID": run.scriptID ?: @"",
		@"name": run.name ?: @"",
		@"date": @(run.date),
		@"success": @(run.success),
		@"message": run.message ?: @"",
		@"durationMs": @(run.durationMs),
	};
}

- (nullable VLTRunRecord *)runFromDictionary:(NSDictionary *)dictionary {
	if (![dictionary isKindOfClass:NSDictionary.class]) return nil;
	VLTRunRecord *run = [[VLTRunRecord alloc] init];
	run.identifier = [dictionary[@"id"] isKindOfClass:NSString.class] ? dictionary[@"id"] : [[NSUUID UUID] UUIDString];
	run.scriptID = [dictionary[@"scriptID"] isKindOfClass:NSString.class] ? dictionary[@"scriptID"] : @"";
	run.name = [dictionary[@"name"] isKindOfClass:NSString.class] ? dictionary[@"name"] : @"Unbenannt";
	run.date = [dictionary[@"date"] isKindOfClass:NSNumber.class] ? [dictionary[@"date"] doubleValue] : 0.0;
	run.success = [dictionary[@"success"] isKindOfClass:NSNumber.class] ? [dictionary[@"success"] boolValue] : NO;
	run.message = [dictionary[@"message"] isKindOfClass:NSString.class] ? dictionary[@"message"] : @"";
	run.durationMs = [dictionary[@"durationMs"] isKindOfClass:NSNumber.class] ? [dictionary[@"durationMs"] doubleValue] : 0.0;
	return run;
}

#pragma mark - Persistence

- (void)loadScripts {
	NSData *data = [NSData dataWithContentsOfFile:[self scriptsPath]];
	if (data.length == 0) return;
	id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
	if (![json isKindOfClass:NSArray.class]) {
		VLTLogWarn(@"scripts.json is corrupt; starting with an empty library");
		return;
	}
	for (id item in (NSArray *)json) {
		VLTScript *script = [self scriptFromDictionary:item];
		if (script) [_scripts addObject:script];
	}
}

- (void)saveScripts {
	NSMutableArray *array = [NSMutableArray arrayWithCapacity:_scripts.count];
	for (VLTScript *script in _scripts) [array addObject:[self dictionaryForScript:script]];
	NSError *error = nil;
	NSData *data = [NSJSONSerialization dataWithJSONObject:array
												   options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys)
													 error:&error];
	if (!data || ![data writeToFile:[self scriptsPath] atomically:YES]) {
		VLTLogError(@"Could not save script library: %@", error.localizedDescription ?: @"write failed");
	}
}

- (void)loadHistory {
	NSString *json = [[NSUserDefaults standardUserDefaults] stringForKey:kHistoryDefaultsKey];
	if (json.length == 0) return;
	NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
	id parsed = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
	if (![parsed isKindOfClass:NSArray.class]) return;
	for (id item in (NSArray *)parsed) {
		VLTRunRecord *run = [self runFromDictionary:item];
		if (run) [_history addObject:run];
		if (_history.count >= kMaxHistory) break;
	}
}

- (void)saveHistory {
	NSMutableArray *array = [NSMutableArray arrayWithCapacity:_history.count];
	for (VLTRunRecord *run in _history) [array addObject:[self dictionaryForRun:run]];
	NSData *data = [NSJSONSerialization dataWithJSONObject:array options:NSJSONWritingSortedKeys error:nil];
	if (!data) return;
	NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
	if (json) [[NSUserDefaults standardUserDefaults] setObject:json forKey:kHistoryDefaultsKey];
}

- (void)seedExamplesIfNeeded {
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	if ([defaults boolForKey:kSeededDefaultsKey]) return;
	[defaults setBool:YES forKey:kSeededDefaultsKey];
	if (_scripts.count > 0 || [[NSFileManager defaultManager] fileExistsAtPath:[self scriptsPath]]) return;

	NSString *hostDemo =
		@"-- Voltage Host-API Demo\n"
		@"-- Instance-Objekte leben in der Host-API, nicht in der echten Roblox-Welt.\n"
		@"print(\"Voltage \" .. Voltage.version)\n"
		@"\n"
		@"local folder = Instance.new(\"Folder\")\n"
		@"folder.Name = \"VoltageDemo\"\n"
		@"folder.Parent = workspace\n"
		@"\n"
		@"local part = Instance.new(\"Part\")\n"
		@"part.Name = \"DemoPart\"\n"
		@"part.Transparency = 0.25\n"
		@"part.Parent = folder\n"
		@"\n"
		@"print(\"Erstellt:\", part:GetFullName())\n"
		@"print(\"Ist BasePart?\", part:IsA(\"BasePart\"))\n"
		@"\n"
		@"local m = Voltage.getMetrics()\n"
		@"print(string.format(\"FPS: %.0f | Frame: %.1f ms | RAM: %.0f MB\", m.fps, m.frameTime, m.ramMB))\n";
	NSString *monitor =
		@"-- Liest drei Messwerte im Abstand von 0,5 Sekunden.\n"
		@"for i = 1, 3 do\n"
		@"    local m = Voltage.getMetrics()\n"
		@"    print(string.format(\"[%d] FPS %.0f | Ping %.0f ms | CPU %.0f%%\", i, m.fps, m.pingMs, m.cpuPercent))\n"
		@"    task.wait(0.5)\n"
		@"end\n"
		@"print(\"Fertig.\")\n";
	NSString *httpDemo =
		@"-- Einfacher HTTP-GET über die Host-API (max. 4 MB, nur http/https).\n"
		@"local body, err = HttpGet(\"https://example.com/\")\n"
		@"if body then\n"
		@"    print(\"Antwort erhalten:\", #body, \"Bytes\")\n"
		@"else\n"
		@"    warn(\"HTTP-Fehler:\", err)\n"
		@"end\n";

	[self createScriptWithName:@"Host-API Demo" source:hostDemo tags:@[@"Beispiel", @"Host-API"]];
	[self createScriptWithName:@"FPS & Ping Monitor" source:monitor tags:@[@"Beispiel", @"Monitoring"]];
	[self createScriptWithName:@"HttpGet Demo" source:httpDemo tags:@[@"Beispiel", @"HTTP"]];
}

#pragma mark - Library API

- (NSArray<VLTScript *> *)scripts {
	return [_scripts copy];
}

- (NSArray<VLTRunRecord *> *)history {
	return [_history copy];
}

- (NSArray<VLTConsoleEntry *> *)consoleEntries {
	return [_console copy];
}

- (nullable VLTScript *)scriptForIdentifier:(NSString *)identifier {
	if (identifier.length == 0) return nil;
	for (VLTScript *script in _scripts) {
		if ([script.identifier isEqualToString:identifier]) return script;
	}
	return nil;
}

- (VLTScript *)createScriptWithName:(NSString *)name source:(NSString *)source tags:(NSArray<NSString *> *)tags {
	VLTScript *script = [[VLTScript alloc] init];
	script.identifier = [[NSUUID UUID] UUIDString];
	NSString *cleanName = VLTTrimmed(name, 80);
	script.name = cleanName.length > 0 ? cleanName : @"Unbenannt";
	script.source = source ?: @"";
	script.tags = VLTSanitizedTags(tags);
	script.favorite = NO;
	NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
	script.createdAt = now;
	script.updatedAt = now;
	script.lastRunAt = 0.0;
	[_scripts insertObject:script atIndex:0];
	[self saveScripts];
	[self notifyScriptsChanged];
	return script;
}

- (VLTScript *)updateScriptWithIdentifier:(NSString *)identifier
									 name:(NSString *)name
								   source:(NSString *)source
									 tags:(NSArray<NSString *> *)tags {
	VLTScript *script = [self scriptForIdentifier:identifier];
	if (!script) return [self createScriptWithName:name source:source tags:tags];
	NSString *cleanName = VLTTrimmed(name, 80);
	script.name = cleanName.length > 0 ? cleanName : script.name;
	script.source = source ?: @"";
	script.tags = VLTSanitizedTags(tags);
	script.updatedAt = [[NSDate date] timeIntervalSince1970];
	[self saveScripts];
	[self notifyScriptsChanged];
	return script;
}

- (void)deleteScriptWithIdentifier:(NSString *)identifier {
	VLTScript *script = [self scriptForIdentifier:identifier];
	if (!script) return;
	[_scripts removeObject:script];
	[self saveScripts];
	VLTConfig *config = VLTConfig.sharedConfig;
	[config setAutoExecID:identifier enabled:NO];
	if ([config.lastScriptID isEqualToString:identifier]) config.lastScriptID = @"";
	[config save];
	[self notifyScriptsChanged];
}

- (void)toggleFavoriteForIdentifier:(NSString *)identifier {
	VLTScript *script = [self scriptForIdentifier:identifier];
	if (!script) return;
	script.favorite = !script.favorite;
	script.updatedAt = [[NSDate date] timeIntervalSince1970];
	[self saveScripts];
	[self notifyScriptsChanged];
}

- (BOOL)isAutoExecIdentifier:(NSString *)identifier {
	return [VLTConfig.sharedConfig isAutoExecID:identifier];
}

- (void)toggleAutoExecForIdentifier:(NSString *)identifier {
	VLTScript *script = [self scriptForIdentifier:identifier];
	if (!script) return;
	VLTConfig *config = VLTConfig.sharedConfig;
	[config setAutoExecID:identifier enabled:![config isAutoExecID:identifier]];
	[config save];
	[self notifyScriptsChanged];
}

- (void)notifyScriptsChanged {
	[[NSNotificationCenter defaultCenter] postNotificationName:VLTScriptsDidChangeNotification object:self];
}

#pragma mark - Execution bookkeeping

- (void)markLastExecutedScript:(VLTScript *)script {
	if (!script) return;
	script.lastRunAt = [[NSDate date] timeIntervalSince1970];
	VLTConfig *config = VLTConfig.sharedConfig;
	if (![config.lastScriptID isEqualToString:script.identifier]) {
		config.lastScriptID = script.identifier;
		[config save];
	}
	[self saveScripts];
}

- (nullable VLTScript *)lastExecutedScript {
	return [self scriptForIdentifier:VLTConfig.sharedConfig.lastScriptID];
}

- (NSArray<VLTScript *> *)autoExecScripts {
	NSMutableArray<VLTScript *> *result = [NSMutableArray array];
	for (NSString *identifier in VLTConfig.sharedConfig.autoExecIDs) {
		VLTScript *script = [self scriptForIdentifier:identifier];
		if (script) [result addObject:script];
	}
	return result;
}

- (void)recordRunForScriptID:(NSString *)scriptID
						name:(NSString *)name
					 success:(BOOL)success
					 message:(NSString *)message
				  durationMs:(double)durationMs {
	VLTRunRecord *run = [[VLTRunRecord alloc] init];
	run.identifier = [[NSUUID UUID] UUIDString];
	run.scriptID = scriptID ?: @"";
	run.name = name.length > 0 ? name : @"Unbenannt";
	run.date = [[NSDate date] timeIntervalSince1970];
	run.success = success;
	run.message = message ?: @"";
	run.durationMs = durationMs;
	[_history insertObject:run atIndex:0];
	if (_history.count > kMaxHistory) {
		[_history removeObjectsInRange:NSMakeRange(kMaxHistory, _history.count - kMaxHistory)];
	}
	[self saveHistory];
	[self notifyScriptsChanged];
}

- (void)clearHistory {
	[_history removeAllObjects];
	[self saveHistory];
	[self notifyScriptsChanged];
}

#pragma mark - URL import

- (void)importScriptFromURL:(NSURL *)url completion:(void (^)(VLTScript *_Nullable, NSError *_Nullable))completion {
	NSString *scheme = url.scheme.lowercaseString;
	if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) {
		if (completion) {
			completion(nil, [NSError errorWithDomain:@"com.voltage.scripts" code:1 userInfo:@{NSLocalizedDescriptionKey: @"Nur http- und https-URLs werden unterstützt."}]);
		}
		return;
	}
	dispatch_async(_importQueue, ^{
		NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
		configuration.timeoutIntervalForRequest = 15.0;
		configuration.timeoutIntervalForResource = 25.0;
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
		long waited = dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, 30LL * NSEC_PER_SEC));
		if (waited != 0) {
			[task cancel];
			[session invalidateAndCancel];
			dispatch_async(dispatch_get_main_queue(), ^{
				if (completion) completion(nil, [NSError errorWithDomain:@"com.voltage.scripts" code:2 userInfo:@{NSLocalizedDescriptionKey: @"Zeitüberschreitung beim Laden der URL."}]);
			});
			return;
		}
		[session finishTasksAndInvalidate];

		NSError *failure = nil;
		NSString *source = nil;
		if (requestError) {
			failure = [NSError errorWithDomain:@"com.voltage.scripts" code:3 userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Download fehlgeschlagen: %@", requestError.localizedDescription]}];
		} else if (httpResponse && (httpResponse.statusCode < 200 || httpResponse.statusCode >= 300)) {
			failure = [NSError errorWithDomain:@"com.voltage.scripts" code:4 userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Server antwortet mit HTTP %ld.", (long)httpResponse.statusCode]}];
		} else if (body.length > kMaxScriptBytes) {
			failure = [NSError errorWithDomain:@"com.voltage.scripts" code:5 userInfo:@{NSLocalizedDescriptionKey: @"Script ist größer als 1 MB."}];
		} else if (body.length == 0) {
			failure = [NSError errorWithDomain:@"com.voltage.scripts" code:6 userInfo:@{NSLocalizedDescriptionKey: @"Die URL liefert keinen Inhalt."}];
		} else {
			source = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
			if (!source) source = [[NSString alloc] initWithData:body encoding:NSISOLatin1StringEncoding];
			if (!source) {
				failure = [NSError errorWithDomain:@"com.voltage.scripts" code:7 userInfo:@{NSLocalizedDescriptionKey: @"Der Inhalt ist kein Text."}];
			}
		}
		if (source.length > 0 && [source hasPrefix:@"\uFEFF"]) source = [source substringFromIndex:1];
		dispatch_async(dispatch_get_main_queue(), ^{
			if (failure || !source) {
				if (completion) completion(nil, failure ?: [NSError errorWithDomain:@"com.voltage.scripts" code:8 userInfo:@{NSLocalizedDescriptionKey: @"Import fehlgeschlagen."}]);
				return;
			}
			NSString *name = url.lastPathComponent.stringByDeletingPathExtension;
			if (name.length == 0) name = url.host ?: @"Import";
			VLTScript *script = [self createScriptWithName:name source:source tags:@[@"Import"]];
			VLTLogInfo(@"Imported script '%@' from URL (%lu bytes)", script.name, (unsigned long)source.length);
			if (completion) completion(script, nil);
		});
	});
}

#pragma mark - Console

- (void)appendConsoleMessage:(NSString *)message
					   level:(VLTConsoleLevel)level
				  scriptName:(NSString *)scriptName
						line:(NSInteger)line {
	if (![NSThread isMainThread]) {
		NSString *text = [message copy];
		NSString *name = [scriptName copy];
		dispatch_async(dispatch_get_main_queue(), ^{
			[self appendConsoleMessage:text level:level scriptName:name line:line];
		});
		return;
	}
	VLTConsoleEntry *entry = [self entryWithMessage:message level:level scriptName:scriptName line:line];
	[_console addObject:entry];
	if (_console.count > kMaxConsoleEntries) {
		[_console removeObjectsInRange:NSMakeRange(0, _console.count - kMaxConsoleEntries)];
	}
	[[NSNotificationCenter defaultCenter] postNotificationName:VLTConsoleDidChangeNotification object:self];
}

- (void)clearConsole {
	if (![NSThread isMainThread]) {
		dispatch_async(dispatch_get_main_queue(), ^{ [self clearConsole]; });
		return;
	}
	[_console removeAllObjects];
	[[NSNotificationCenter defaultCenter] postNotificationName:VLTConsoleDidChangeNotification object:self];
}

@end
