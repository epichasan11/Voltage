#import "VLTLogger.h"
#import "VLTConfig.h"

static VLTLogLevel gLogLevel = VLTLogLevelInfo;
static NSMutableArray<NSString *> *gRecentLines = nil;
static dispatch_queue_t gLogQueue = nil;
static NSDateFormatter *gTimestampFormatter = nil;

static void VLTLogInitializeIfNeeded(void) {
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		gRecentLines = [NSMutableArray array];
		gLogQueue = dispatch_queue_create("com.voltage.logger", DISPATCH_QUEUE_SERIAL);
		gTimestampFormatter = [[NSDateFormatter alloc] init];
		gTimestampFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
		gTimestampFormatter.dateFormat = @"HH:mm:ss.SSS";
	});
}

void VLTLogSetLevel(VLTLogLevel level) {
	gLogLevel = level;
}

VLTLogLevel VLTLogGetLevel(void) {
	return gLogLevel;
}

static void VLTAppendLogToDisk(NSString *line) {
	VLTLogInitializeIfNeeded();
	dispatch_async(gLogQueue, ^{
		NSString *path = [VLTDataDirectory() stringByAppendingPathComponent:@"Voltage.log"];
		NSFileManager *fm = [NSFileManager defaultManager];
		NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
		if ([attrs[NSFileSize] unsignedLongLongValue] > 512 * 1024) {
			NSString *old = [path stringByAppendingPathExtension:@"1"];
			[fm removeItemAtPath:old error:nil];
			[fm moveItemAtPath:path toPath:old error:nil];
		}
		NSData *data = [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
		if (!data) return;
		if (![fm fileExistsAtPath:path]) {
			[data writeToFile:path atomically:YES];
			return;
		}
		NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
		if (!handle) return;
		@try {
			[handle seekToEndOfFile];
			[handle writeData:data];
		} @catch (__unused NSException *exception) {
			// Logging must never take the host app down.
		} @finally {
			[handle closeFile];
		}
	});
}

void VLTLogMessage(VLTLogLevel level, NSString *format, ...) {
	VLTLogInitializeIfNeeded();
	if (level < gLogLevel) return;
	va_list args;
	va_start(args, format);
	NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	if (!message) return;
	static NSString *const prefixes[] = {@"D", @"I", @"W", @"E"};
	NSString *stamp = [gTimestampFormatter stringFromDate:[NSDate date]];
	NSString *line = [NSString stringWithFormat:@"%@ [%@] %@", stamp, prefixes[MIN(3, MAX(0, level))], message];
	@synchronized (gRecentLines) {
		[gRecentLines addObject:line];
		if (gRecentLines.count > 300) {
			[gRecentLines removeObjectsInRange:NSMakeRange(0, gRecentLines.count - 300)];
		}
	}
	VLTAppendLogToDisk(line);
}

NSArray<NSString *> *VLTRecentLogLines(void) {
	VLTLogInitializeIfNeeded();
	@synchronized (gRecentLines) {
		return [gRecentLines copy];
	}
}
