#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BPLaunchDaemonInspector : NSObject

/// Inspects rootless jailbreak LaunchDaemons in BPLaunchDaemonsDirectoryPath()
/// and correlates them with currently running processes (PID, live CPU, total CPU, RAM).
+ (NSArray<NSDictionary<NSString *, id> *> *)inspectLaunchDaemonsWithProcesses:(NSArray<NSDictionary<NSString *, id> *> *)processes;

@end

NS_ASSUME_NONNULL_END
