#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, VLTLogLevel) {
	VLTLogLevelDebug = 0,
	VLTLogLevelInfo = 1,
	VLTLogLevelWarn = 2,
	VLTLogLevelError = 3,
};

FOUNDATION_EXPORT void VLTLogSetLevel(VLTLogLevel level);
FOUNDATION_EXPORT VLTLogLevel VLTLogGetLevel(void);
FOUNDATION_EXPORT void VLTLogMessage(VLTLogLevel level, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3);
FOUNDATION_EXPORT NSArray<NSString *> *VLTRecentLogLines(void);

#define VLTLogDebug(fmt, ...) VLTLogMessage(VLTLogLevelDebug, fmt, ##__VA_ARGS__)
#define VLTLogInfo(fmt, ...) VLTLogMessage(VLTLogLevelInfo, fmt, ##__VA_ARGS__)
#define VLTLogWarn(fmt, ...) VLTLogMessage(VLTLogLevelWarn, fmt, ##__VA_ARGS__)
#define VLTLogError(fmt, ...) VLTLogMessage(VLTLogLevelError, fmt, ##__VA_ARGS__)

NS_ASSUME_NONNULL_END
