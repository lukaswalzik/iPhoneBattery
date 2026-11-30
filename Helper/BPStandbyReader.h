#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BPStandbyReader : NSObject

/// Reads zero-overhead lock/unlock standby drain sessions logged by BatteryPulseTweak
/// and computes overall and LPM vs non-LPM standby drain averages.
+ (NSDictionary<NSString *, id> *)readStandbySummary;

@end

NS_ASSUME_NONNULL_END
