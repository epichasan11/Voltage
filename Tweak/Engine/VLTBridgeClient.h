#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const VLTBridgeEventsDidChangeNotification;
FOUNDATION_EXPORT NSString *const VLTBridgeStatusDidChangeNotification;

/** One line/event from the local VoltageBridge server. */
@interface VLTBridgeEvent : NSObject
@property (nonatomic, assign) long long seq;
@property (nonatomic, strong) NSDate *date;
@property (nonatomic, copy) NSString *kind;     // output, system, started, finished, ...
@property (nonatomic, copy) NSString *context;  // client, server, plugin, studio, bridge
@property (nonatomic, copy) NSString *level;    // out, warn, error, info, success, return
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *jobID;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) BOOL success;
@property (nonatomic, assign) double durationMs;
@property (nonatomic, assign) BOOL autoexec;
+ (instancetype)eventWithDictionary:(NSDictionary *)dictionary;
@end

/**
 * HTTP client for the local VoltageBridge (PC with Roblox Studio).
 * Keeps a long-poll connection to /api/events for output, status and history
 * and reconnects automatically.
 */
@interface VLTBridgeClient : NSObject

@property (class, nonatomic, readonly) VLTBridgeClient *shared;
@property (nonatomic, copy) NSString *baseURLString;
@property (atomic, assign, readonly, getter=isConnected) BOOL connected;
@property (nonatomic, copy, readonly) NSArray<VLTBridgeEvent *> *events;
@property (nonatomic, copy, readonly, nullable) NSString *lastJobName;

- (void)start;
- (void)stop;

- (void)executeCode:(NSString *)code
               name:(NSString *)name
            context:(NSString *)context
         completion:(void (^_Nullable)(NSString *_Nullable jobID, NSError *_Nullable error))completion;

- (void)rerunLastJobWithCompletion:(void (^_Nullable)(NSString *_Nullable jobID, NSError *_Nullable error))completion;
- (void)syncAutoexec;
- (void)clearEvents;

@end

NS_ASSUME_NONNULL_END
