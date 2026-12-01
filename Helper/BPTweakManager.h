#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BPTweakManager : NSObject

/// Returns YES for critical jailbreak / recovery tweaks that BatteryPulse refuses to disable.
+ (BOOL)isProtectedTweakName:(NSString *)displayName;

/// Safely enables or disables a tweak inside DynamicLibraries (.dylib <-> .dylib.disabled)
/// while maintaining a reversible backup journal at BPTweakChangesLogPath().
+ (NSDictionary<NSString *, id> *)toggleTweakFileName:(NSString *)fileName enable:(BOOL)enable;

/// Reverts all tweaks previously modified by BatteryPulse back to their original state.
+ (NSDictionary<NSString *, id> *)restoreAllManagedTweaks;

/// Reads the current BatteryPulse-managed tweak changes journal.
+ (NSDictionary<NSString *, id> *)readManagedChangesSummary;

/// Executes a rootless-safe SpringBoard reload (sbreload or killall fallback).
+ (BOOL)executeRespringWithMethodOut:(NSString * _Nullable * _Nullable)methodOut
                            errorOut:(NSString * _Nullable * _Nullable)errorOut;

@end

NS_ASSUME_NONNULL_END
