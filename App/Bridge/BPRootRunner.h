#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BPRootRunner : NSObject

/// Runs the setuid-root `battmon` helper binary with `--json` and returns raw UTF-8 JSON bytes.
+ (nullable NSData *)fetchTelemetryJSONWithSampleMs:(NSUInteger)sampleMs
                                              limit:(NSUInteger)limit
                                    includePowerlog:(BOOL)includePowerlog
                                              error:(NSError * _Nullable * _Nullable)error;

/// Returns the rootless-aware preferences plist path shared with BatteryPulseTweak.
+ (NSString *)preferencesFilePath;

/// Returns YES if BatteryPulseTweak.dylib is present in the rootless DynamicLibraries directory.
+ (BOOL)isTweakInstalled;

/// Returns the resolved path of the `battmon` helper binary.
+ (NSString *)helperBinaryPath;

/// Posts Darwin notification telling SpringBoard BatteryPulseTweak to reload preferences live.
+ (void)postPreferencesChangedNotification;

/// Posts Darwin notification telling SpringBoard BatteryPulseTweak that the power profile changed.
+ (void)postPowerProfileChangedNotification;

/// Toggles a tweak (.dylib <-> .dylib.disabled) via setuid-root battmon and returns JSON result bytes.
+ (nullable NSData *)toggleTweakFileName:(NSString *)fileName
                                  enable:(BOOL)enable
                                   error:(NSError * _Nullable * _Nullable)error;

/// Reverts all BatteryPulse-managed tweak changes via setuid-root battmon and returns JSON result bytes.
+ (nullable NSData *)restoreManagedTweaksWithError:(NSError * _Nullable * _Nullable)error;

/// Reads BatteryPulse-managed tweak changes journal via battmon and returns JSON result bytes.
+ (nullable NSData *)fetchManagedTweakChangesWithError:(NSError * _Nullable * _Nullable)error;

/// Triggers a rootless-safe SpringBoard reload (sbreload) via setuid-root battmon.
+ (nullable NSData *)triggerRespringWithError:(NSError * _Nullable * _Nullable)error;

/// Safely terminates a non-critical process by PID (SIGKILL) via setuid-root battmon.
+ (nullable NSData *)terminateProcessWithPID:(int32_t)pid
                                       error:(NSError * _Nullable * _Nullable)error;

/// Clears the recorded standby session history via battmon.
+ (nullable NSData *)clearStandbyLogWithError:(NSError * _Nullable * _Nullable)error;

/// Queries live launchd & process status for an allowlisted system daemon via battmon.
+ (nullable NSData *)fetchSystemServiceStatus:(NSString *)serviceName
                                        error:(NSError * _Nullable * _Nullable)error;

/// Temporarily pauses or resumes an allowlisted system daemon via setuid-root battmon.
+ (nullable NSData *)setSystemService:(NSString *)serviceName
                               paused:(BOOL)paused
                                error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
