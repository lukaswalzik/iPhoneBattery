#import "BPTweakInspector.h"
#import "BPTweakManager.h"
#import "BPTelemetryTypes.h"

static BOOL BPArrayContainsCaseInsensitive(NSArray<NSString *> *array, NSString *target) {
    if (target.length == 0) return NO;
    for (id item in array) {
        if ([item isKindOfClass:[NSString class]] && [(NSString *)item caseInsensitiveCompare:target] == NSOrderedSame) {
            return YES;
        }
    }
    return NO;
}

static NSString *BPClassifyTweakScope(NSArray<NSString *> *bundles, NSArray<NSString *> *executables) {
    BOOL hasUIKit = BPArrayContainsCaseInsensitive(bundles, @"com.apple.UIKit");
    BOOL hasGlobal = BPArrayContainsCaseInsensitive(bundles, @"com.apple.CoreFoundation")
                  || BPArrayContainsCaseInsensitive(bundles, @"com.apple.Foundation")
                  || BPArrayContainsCaseInsensitive(bundles, @"com.apple.Security");
    BOOL hasSpringBoard = BPArrayContainsCaseInsensitive(bundles, @"com.apple.springboard")
                       || BPArrayContainsCaseInsensitive(executables, @"SpringBoard");

    if (hasGlobal) return @"global_system";
    if (hasUIKit) return @"global_uikit";
    if (executables.count > 0 && !hasSpringBoard) return @"daemon";
    if (hasSpringBoard && bundles.count <= 2 && executables.count == 0) return @"springboard";
    if (hasSpringBoard) return @"springboard_multi";
    if (bundles.count > 0) return @"app_specific";
    return @"unfiltered";
}

static BOOL BPTweakMatchesProcess(NSArray<NSString *> *bundles,
                                  NSArray<NSString *> *executables,
                                  NSDictionary<NSString *, id> *proc) {
    NSString *procName = proc[@"name"] ?: @"";
    NSString *bundleId = proc[@"bundleId"] ?: @"";
    NSString *category = proc[@"category"] ?: @"";

    // Global Foundation/CoreFoundation filters inject into almost every daemon & app
    if (BPArrayContainsCaseInsensitive(bundles, @"com.apple.CoreFoundation") ||
        BPArrayContainsCaseInsensitive(bundles, @"com.apple.Foundation") ||
        BPArrayContainsCaseInsensitive(bundles, @"com.apple.Security")) {
        return YES;
    }

    // com.apple.UIKit injects into SpringBoard and all UIKit apps
    if (BPArrayContainsCaseInsensitive(bundles, @"com.apple.UIKit")) {
        if ([category isEqualToString:@"app"] || [procName isEqualToString:@"SpringBoard"]) {
            return YES;
        }
    }

    // Direct SpringBoard bundle match
    if ([procName isEqualToString:@"SpringBoard"] &&
        BPArrayContainsCaseInsensitive(bundles, @"com.apple.springboard")) {
        return YES;
    }

    // Exact bundle ID match
    if (bundleId.length > 0 && BPArrayContainsCaseInsensitive(bundles, bundleId)) {
        return YES;
    }

    // Exact executable name match (e.g., backboardd, mediaserverd, CommCenter, SpringBoard)
    if (procName.length > 0 && BPArrayContainsCaseInsensitive(executables, procName)) {
        return YES;
    }

    return NO;
}

@implementation BPTweakInspector

+ (NSArray<NSDictionary<NSString *, id> *> *)inspectTweaksWithProcesses:(NSMutableArray<NSMutableDictionary<NSString *, id> *> *)processes {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *tweaksDir = BPTweaksDirectoryPath();

    NSError *err = nil;
    NSArray<NSString *> *files = [fm contentsOfDirectoryAtPath:tweaksDir error:&err];
    if (!files) {
        return @[];
    }

    NSMutableSet<NSString *> *seenNames = [NSMutableSet set];
    NSMutableArray<NSDictionary<NSString *, id> *> *tweaks = [NSMutableArray array];

    for (NSString *file in files) {
        BOOL enabled = NO;
        NSString *baseName = nil;

        if ([file hasSuffix:@".dylib"]) {
            enabled = YES;
            baseName = [file stringByDeletingPathExtension];
        } else if ([file hasSuffix:@".disabled"]) {
            enabled = NO;
            baseName = [file stringByDeletingPathExtension];
            if ([baseName hasSuffix:@".dylib"]) {
                baseName = [baseName stringByDeletingPathExtension];
            }
        } else {
            continue;
        }

        if (baseName.length == 0) {
            continue;
        }
        NSString *displayName = [baseName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (displayName.length == 0) displayName = baseName;

        if ([seenNames containsObject:displayName]) {
            continue;
        }
        [seenNames addObject:displayName];

        NSString *dylibPath = [tweaksDir stringByAppendingPathComponent:file];
        NSString *plistPath = [tweaksDir stringByAppendingPathComponent:[baseName stringByAppendingString:@".plist"]];

        NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:plistPath];
        NSDictionary *filter = [plist[@"Filter"] isKindOfClass:[NSDictionary class]] ? plist[@"Filter"] : @{};

        NSMutableArray<NSString *> *bundles = [NSMutableArray array];
        if ([filter[@"Bundles"] isKindOfClass:[NSArray class]]) {
            for (id b in filter[@"Bundles"]) {
                if ([b isKindOfClass:[NSString class]]) [bundles addObject:b];
            }
        }

        NSMutableArray<NSString *> *executables = [NSMutableArray array];
        if ([filter[@"Executables"] isKindOfClass:[NSArray class]]) {
            for (id e in filter[@"Executables"]) {
                if ([e isKindOfClass:[NSString class]]) [executables addObject:e];
            }
        }

        NSString *scope = BPClassifyTweakScope(bundles, executables);

        // File size & modification date
        NSDictionary *attrs = [fm attributesOfItemAtPath:dylibPath error:nil];
        unsigned long long fileSize = [attrs fileSize];

        // Correlate against live processes if enabled
        NSMutableArray<NSDictionary<NSString *, id> *> *matchedProcs = [NSMutableArray array];
        double maxDrainScore = 0.0;
        double combinedCpu = 0.0;
        double combinedWakeups = 0.0;

        if (enabled) {
            for (NSMutableDictionary<NSString *, id> *proc in processes) {
                if (BPTweakMatchesProcess(bundles, executables, proc)) {
                    NSMutableArray *injected = proc[@"injectedTweaks"];
                    if ([injected isKindOfClass:[NSMutableArray class]] && ![injected containsObject:displayName]) {
                        [injected addObject:displayName];
                    }

                    double ds = [proc[@"drainScore"] doubleValue];
                    double cpu = [proc[@"cpuPercent"] doubleValue];
                    double wk = [proc[@"wakeupsPerSec"] doubleValue];
                    if (ds > maxDrainScore) maxDrainScore = ds;
                    combinedCpu += cpu;
                    combinedWakeups += wk;

                    // Keep top matched process details (cap to keep JSON lean for global tweaks)
                    if (matchedProcs.count < 12 || ds >= 5.0) {
                        [matchedProcs addObject:@{
                            @"pid": proc[@"pid"] ?: @(0),
                            @"name": proc[@"name"] ?: @"",
                            @"cpuPercent": proc[@"cpuPercent"] ?: @(0),
                            @"wakeupsPerSec": proc[@"wakeupsPerSec"] ?: @(0),
                            @"drainScore": proc[@"drainScore"] ?: @(0)
                        }];
                    }
                }
            }
        }

        // Sort matched processes by drainScore descending and cap at 12
        [matchedProcs sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            double da = [a[@"drainScore"] doubleValue];
            double db = [b[@"drainScore"] doubleValue];
            if (da != db) return (db > da) ? NSOrderedDescending : NSOrderedAscending;
            return [a[@"name"] compare:b[@"name"]];
        }];
        if (matchedProcs.count > 12) {
            [matchedProcs removeObjectsInRange:NSMakeRange(12, matchedProcs.count - 12)];
        }

        NSString *impactLevel = @"inactive";
        if (enabled) {
            if (maxDrainScore >= 25.0 || [scope isEqualToString:@"global_system"]) {
                impactLevel = @"high";
            } else if (maxDrainScore >= 8.0 || [scope isEqualToString:@"global_uikit"] || [scope isEqualToString:@"daemon"]) {
                impactLevel = @"medium";
            } else if (matchedProcs.count > 0) {
                impactLevel = @"low";
            }
        }

        BOOL isProtected = [BPTweakManager isProtectedTweakName:displayName];

        [tweaks addObject:@{
            @"name": displayName,
            @"fileName": file,
            @"enabled": enabled ? @YES : @NO,
            @"isProtected": isProtected ? @YES : @NO,
            @"scope": scope,
            @"impactLevel": impactLevel,
            @"sizeKB": @(round((double)fileSize / 1024.0 * 10.0) / 10.0),
            @"targetBundles": bundles,
            @"targetExecutables": executables,
            @"matchedProcessCount": @(matchedProcs.count),
            @"maxProcessDrainScore": @(round(maxDrainScore * 10.0) / 10.0),
            @"combinedCpuPercent": @(round(combinedCpu * 10.0) / 10.0),
            @"combinedWakeupsPerSec": @(round(combinedWakeups * 10.0) / 10.0),
            @"matchedProcesses": matchedProcs
        }];
    }

    // Sort tweaks: enabled first, then highest maxProcessDrainScore, then name
    [tweaks sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        BOOL ea = [a[@"enabled"] boolValue];
        BOOL eb = [b[@"enabled"] boolValue];
        if (ea != eb) return ea ? NSOrderedAscending : NSOrderedDescending;

        double da = [a[@"maxProcessDrainScore"] doubleValue];
        double db = [b[@"maxProcessDrainScore"] doubleValue];
        if (da != db) return (db > da) ? NSOrderedDescending : NSOrderedAscending;

        return [a[@"name"] caseInsensitiveCompare:b[@"name"]];
    }];

    return tweaks;
}

@end
