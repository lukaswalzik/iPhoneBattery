#import "BPCrashAnalyzer.h"

static NSString *BPExtractProcessNameFromLogFile(NSString *fileName) {
    // Typical iOS filenames:
    // SpringBoard-2026-11-29-041205.ips
    // mediaserverd-2026-11-29-041205.0003.ips
    // JetsamEvent-2026-11-29-041205.ips
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"^(.+?)-\\d{4}-\\d{2}-\\d{2}"
                                                                           options:0
                                                                             error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:fileName options:0 range:NSMakeRange(0, fileName.length)];
    if (match && match.numberOfRanges > 1) {
        return [fileName substringWithRange:[match rangeAtIndex:1]];
    }
    return [fileName stringByDeletingPathExtension];
}

@implementation BPCrashAnalyzer

+ (NSDictionary<NSString *, id> *)analyzeRecentCrashes {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *dirs = @[
        @"/var/mobile/Library/Logs/CrashReporter",
        @"/var/log/CrashReporter"
    ];

    NSDate *now = [NSDate date];
    NSTimeInterval window24h = 24.0 * 3600.0;
    NSTimeInterval window1h  = 3600.0;

    NSMutableDictionary<NSString *, NSMutableDictionary *> *grouped = [NSMutableDictionary dictionary];
    NSUInteger totalCrashes24h = 0;
    NSUInteger jetsamEvents24h = 0;

    for (NSString *dir in dirs) {
        NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:dir error:nil];
        if (!entries) continue;

        for (NSString *file in entries) {
            if (![file hasSuffix:@".ips"] && ![file hasSuffix:@".crash"] && ![file hasSuffix:@".ips.synced"]) {
                continue;
            }
            // Skip routine analytics/diagnostic files that are not crashes
            if ([file hasPrefix:@"Analytics-"] ||
                [file hasPrefix:@"log-aggregated"] ||
                [file hasPrefix:@"General-"] ||
                [file hasPrefix:@"CoreTime-"] ||
                [file hasPrefix:@"DifferentialPrivacy-"] ||
                [file hasPrefix:@"SiriSearchFeedback-"]) {
                continue;
            }

            NSString *fullPath = [dir stringByAppendingPathComponent:file];
            NSDictionary *attrs = [fm attributesOfItemAtPath:fullPath error:nil];
            NSDate *modDate = attrs[NSFileModificationDate];
            if (!modDate) continue;

            NSTimeInterval age = [now timeIntervalSinceDate:modDate];
            if (age < 0 || age > window24h) continue;

            NSString *procName = BPExtractProcessNameFromLogFile(file);
            BOOL isJetsam = [procName hasPrefix:@"JetsamEvent"];
            if (isJetsam) {
                jetsamEvents24h++;
            } else {
                totalCrashes24h++;
            }

            NSMutableDictionary *entry = grouped[procName];
            if (!entry) {
                entry = [NSMutableDictionary dictionaryWithDictionary:@{
                    @"processName": procName,
                    @"count24h": @(0),
                    @"count1h": @(0),
                    @"isJetsam": isJetsam ? @YES : @NO,
                    @"latestTimestamp": @(0.0),
                    @"latestFile": file
                }];
                grouped[procName] = entry;
            }

            entry[@"count24h"] = @([entry[@"count24h"] unsignedIntegerValue] + 1);
            if (age <= window1h) {
                entry[@"count1h"] = @([entry[@"count1h"] unsignedIntegerValue] + 1);
            }
            double ts = [modDate timeIntervalSince1970];
            if (ts > [entry[@"latestTimestamp"] doubleValue]) {
                entry[@"latestTimestamp"] = @(round(ts));
                entry[@"latestFile"] = file;
            }
        }
    }

    NSMutableArray<NSDictionary<NSString *, id> *> *items = [NSMutableArray array];
    NSUInteger crashLoopCount = 0;

    for (NSMutableDictionary *entry in grouped.allValues) {
        NSUInteger c24 = [entry[@"count24h"] unsignedIntegerValue];
        NSUInteger c1  = [entry[@"count1h"] unsignedIntegerValue];
        BOOL isJetsam = [entry[@"isJetsam"] boolValue];
        BOOL isCrashLoop = (!isJetsam && (c1 >= 2 || c24 >= 3));
        entry[@"isCrashLoop"] = isCrashLoop ? @YES : @NO;
        if (isCrashLoop) crashLoopCount++;
        [items addObject:entry];
    }

    [items sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        BOOL la = [a[@"isCrashLoop"] boolValue];
        BOOL lb = [b[@"isCrashLoop"] boolValue];
        if (la != lb) return la ? NSOrderedAscending : NSOrderedDescending;

        NSUInteger ca = [a[@"count24h"] unsignedIntegerValue];
        NSUInteger cb = [b[@"count24h"] unsignedIntegerValue];
        if (ca != cb) return (cb > ca) ? NSOrderedDescending : NSOrderedAscending;

        double ta = [a[@"latestTimestamp"] doubleValue];
        double tb = [b[@"latestTimestamp"] doubleValue];
        return (tb > ta) ? NSOrderedDescending : NSOrderedAscending;
    }];

    return @{
        @"totalCrashes24h": @(totalCrashes24h),
        @"jetsamEvents24h": @(jetsamEvents24h),
        @"crashLoopProcesses": @(crashLoopCount),
        @"entries": items
    };
}

@end
