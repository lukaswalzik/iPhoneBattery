#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BPCrashAnalyzer : NSObject

/// Scans CrashReporter directories for crashes & Jetsam events from the last 24 hours
/// and flags potential crash-looping daemons.
+ (NSDictionary<NSString *, id> *)analyzeRecentCrashes;

@end

NS_ASSUME_NONNULL_END
