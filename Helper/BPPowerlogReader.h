#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BPPowerlogReader : NSObject

/// Reads iOS's CurrentPowerlog.PLSQL (read-only) and extracts 24h hardware subsystem energy breakdown,
/// top 24h energy-consuming apps/daemons, and a downsampled 24h battery curve.
+ (NSDictionary<NSString *, id> *)readPowerlogSummary;

@end

NS_ASSUME_NONNULL_END
