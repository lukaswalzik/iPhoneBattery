#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BPTweakInspector : NSObject

/// Inspects installed tweaks in the rootless DynamicLibraries directory,
/// correlates them against running processes, populates each process's `injectedTweaks` list,
/// and returns an array of tweak inspection dictionaries.
+ (NSArray<NSDictionary<NSString *, id> *> *)inspectTweaksWithProcesses:(NSMutableArray<NSMutableDictionary<NSString *, id> *> *)processes;

@end

NS_ASSUME_NONNULL_END
