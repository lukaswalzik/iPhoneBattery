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

/// Returns YES if a process name is a critical iOS/jailbreak core process that must not be killed.
+ (BOOL)isProtectedProcessName:(NSString *)processName;

/// Safely sends SIGKILL to a non-critical runaway process by PID (requires root).
+ (NSDictionary<NSString *, id> *)terminateProcessWithPID:(pid_t)pid;

/// Clears the recorded standby session log (BPStandbyLogPath) to start a fresh baseline.
+ (NSDictionary<NSString *, id> *)clearStandbyLog;

/// Reads live launchd & process status for an allowlisted safe testable system daemon (e.g. nanotimekitcompaniond).
+ (NSDictionary<NSString *, id> *)systemDaemonStatus:(NSString *)name;

/// Temporarily pauses (launchctl bootout) or resumes (launchctl bootstrap) an allowlisted system daemon.
/// Never writes persistent disable overrides or modifies SSV — a reboot always restores cleanly.
+ (NSDictionary<NSString *, id> *)setSystemDaemon:(NSString *)name paused:(BOOL)paused;

@end

NS_ASSUME_NONNULL_END
