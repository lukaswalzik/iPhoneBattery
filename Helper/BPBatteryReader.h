#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BPBatteryReader : NSObject

/// Reads live hardware battery telemetry from IOKit (AppleSmartBattery / IOPMPowerSource)
/// plus thermal pressure and Low Power Mode status.
+ (NSDictionary<NSString *, id> *)readBatteryTelemetry;

@end

NS_ASSUME_NONNULL_END
