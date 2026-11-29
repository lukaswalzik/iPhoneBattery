#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BPProcessMonitor : NSObject

/// Samples all running processes over `sampleMs` milliseconds and returns
/// an array of mutable process telemetry dictionaries sorted by drainScore descending.
+ (NSMutableArray<NSMutableDictionary<NSString *, id> *> *)sampleProcessesWithDurationMs:(NSUInteger)sampleMs
                                                                              summaryOut:(NSDictionary<NSString *, id> * _Nullable * _Nullable)summaryOut;

@end

NS_ASSUME_NONNULL_END
